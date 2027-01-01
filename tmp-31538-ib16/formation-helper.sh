#!/usr/bin/env bash
# formation-helper.sh - tell MMRY AI when this member's work is running in a helper agent (#34678,
# DD-209 in MMRY-AI/mmry).
#
# WHY. A member that starts long work in a helper agent is free while the helper runs. The queue offers
# such a member one more piece, and lets it take one, only when MMRY AI knows the helper is running. The
# server stores that as HelperSince on the member's current work, set only by the member itself from its
# own session (PUT /api/formations/{id}/members/{memberId}/helper).
#
# USAGE (from a hook, the payload on stdin)
#   formation-helper.sh start      SubagentStart (Claude Code, measured on 2.1.332; Codex, wired but its
#                                  firing NOT measured: the Codex probe is booked for a later session with
#                                  Eric). On Codex the first helper tool-stamp (formation-check.sh) also
#                                  calls this, the fallback in case SubagentStart does not fire there.
#   formation-helper.sh stop       SubagentStop.
#   formation-helper.sh reconcile  the member's OWN Stop (QA round 1, F1): when no helper is running, a
#                                  mark the server may still hold is cleared. See THE MARK NEVER OUTLIVES
#                                  THE HELPER below.
#                                  On Codex it runs inside the one Stop handler, AFTER the idle check
#                                  (codex-hook.sh, #34678 round 2), never as its own Stop registration.
#   formation-helper.sh tool       Codex only: the member's own PostToolUse of a collaboration tool, handed
#                                  on by formation-check.sh. See THE CODEX INTERRUPT IS A STOP below.
#
# KEYED BY agent_id. A start or stop payload without agent_id is not a helper and is ignored; a reconcile
# payload WITH agent_id is a helper's own turn ending, not the member's, and is ignored too. This session
# keeps ${TMPDIR}/.mmry-helpers-<session>, one entry per line:
#   <agent_id>          a helper seen starting and still running; the server was told at the first one
#   lead:<agent_id>     tried once: this session is the lead, which never has a mark (F3)
#   notkept:<agent_id>  tried once: the server refused or could not be reached; W5 was printed (F3)
#   clear:pending       a stop could not be recorded, or a start failed without a definite refusal (400,
#                       403, 404), so the server may still hold the mark (F1; QA round 2, B1)
# The server is told only at the edges: the first helper starting (running true) and the last one stopping
# (running false). A second helper starting, one of two stopping, or a stop for an agent never seen
# starting sends nothing. Background shell commands raise no hook and are not helpers.
#
# EACH agent_id IS TRIED ONCE (QA round 1, F3). The Codex fallback calls this on a helper's every tool
# call until the agent_id is in the file in any of its three forms. Before F3 a lead, or a member whose
# call was refused, left nothing there, so every helper tool call paid a roster read again.
#
# THE MARK NEVER OUTLIVES THE HELPER (QA round 1, F1). A mark left set lets the take procedure lift
# migration 097's refusal for a member whose own session is still working (requirement 4). Three things
# keep it from sticking:
#   1. a call answered 409 (the server's 10-second Formation lock was not granted) is sent once more;
#   2. the client limit for the call, _FH_PUT_MAX_TIME, is above that 10-second wait, so a call the server
#      completes is not taken for a failure;
#   3. a stop that still could not be recorded leaves clear:pending, and the member's own Stop, when its
#      payload shows no helper running (background_tasks empty or absent; Claude Code measured,
#      docs/evidence/31991), sends running false. A helper whose SubagentStop never came is cleared the
#      same way. On Codex the Stop payload has no background_tasks, so the helpers file decides (#34906,
#      QA round 1, finding 1): while it lists a helper that started and has not stopped, the Stop keeps the
#      mark, because clearing it made the real take refuse the piece the Stop's idle check had just offered;
#      once no helper is listed, a clear:pending is cleared at the Stop as on Claude Code.
#   4. on Codex, the member interrupting its helper is that helper's stop (below).
#
# THE CODEX INTERRUPT IS A STOP (#34678, measured live 2026-12-01 on Codex 0.172.0, codex-session-result-139.md
# "(b2)"; payloads in tests/fixtures/codex-interrupt-34678). When the model stops a helper with Codex's own
# interrupt tool, Codex fires the main thread's PostToolUse and Stop and NO SubagentStop, so the helper stayed
# listed, the mark stayed set, and a take that must be refused went through (Requirement 4). The interrupt names
# the helper by its TASK NAME ({"target":"tick_loop"}), which no other helper event carries next to the agent id:
#   - the main-thread PostToolUse of "collaborationspawn_agent" has the task name (tool_input.task_name, and
#     "/root/<name>" in tool_response) and no agent id;
#   - the SubagentStart that follows has the agent id and no task name.
# So the two are linked here, in their own file, ${TMPDIR}/.mmry-helpernames-<session>, one entry per line:
#   spawn:<name>         a spawn seen, its SubagentStart not yet
#   await:<agent_id>     a start seen, its spawn not yet (the two hooks run at once and may finish either way)
#   task:<agent_id>:<name>
# A file of its own, not the helpers file: the helpers file's lines and readers stay exactly as they were (a
# line without a name is simply a helper with no link), and a start, which rewrites the helpers file only after
# its service calls, cannot overwrite a name a spawn wrote meanwhile; each change here is one quick read and
# write. A main-thread PostToolUse of "collaborationinterrupt_agent" whose target resolves ("name",
# "/root/name", or a listed agent id) to a listed helper is then that helper's stop: it leaves the helpers file,
# and when none is left the mark is cleared through the same call, retry and clear:pending rules as a
# SubagentStop, inside the 15-second PostToolUse registration (MMRY_FH_BUDGET_SECS, from formation-check.sh).
# The interrupted agent is kept as notkept:<agent_id>, so the helper resumed by a later followup is not marked
# again (the Codex fallback start counts it as tried); its eventual SubagentStop removes that record. Clearing at
# the interrupt errs toward refusal, the safe side of Requirement 4. A payload carrying agent_id (a helper's own
# call), a target naming no listed helper, or no target at all changes nothing.
#
# FAIL OPEN, ALWAYS EXIT 0. A hook never fails its host. No Formation, a lead, or no session: nothing is
# sent and nothing printed. A refused or failed start prints W5 once on stderr.
set -euo pipefail

_fh_dir="${BASH_SOURCE[0]%/*}"
[[ "$_fh_dir" == "${BASH_SOURCE[0]}" ]] && _fh_dir="."
HANDLER_DIR="$_fh_dir"

action="${1:-}"
case "$action" in start|stop|reconcile|tool|send) ;; *) exit 0 ;; esac
# TEMPORARY #31538 (R88 probes, never product code): one line per decision to IB_PROBE (a file outside the test folder).
_ibp() { [[ -n "${IB_PROBE:-}" ]] || return 0; printf '%s pid=%s deferred=%s action=%s %s\n' "${EPOCHREALTIME:-}" "${BASHPID:-$$}" "${MMRY_FH_DEFERRED:-0}" "${action:-}" "$*" >> "$IB_PROBE" 2>/dev/null || true; return 0; }
_ibp "start"

payload=""
if [[ ! -t 0 && -f "${HANDLER_DIR}/lib-hookread.sh" ]]; then
    # shellcheck source=/dev/null
    source "${HANDLER_DIR}/lib-hookread.sh" 2>/dev/null || exit 0
    mmry_read_hook_payload "${MMRY_HOOK_READ_TIMEOUT:-2}" || true
    payload="${MMRY_HOOK_PAYLOAD:-}"
fi
[[ -n "$payload" ]] || { _ibp "EXIT no payload (97) read=${MMRY_HOOK_READ_STATUS:-}"; exit 0; }
if [[ "$action" == "reconcile" || "$action" == "send" ]]; then
    [[ "$payload" != *'"agent_id"'* ]] || exit 0
elif [[ "$action" != "tool" ]]; then
    [[ "$payload" == *'"agent_id"'* ]] || exit 0
fi

[[ -f "${HANDLER_DIR}/lib-host.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-host.sh" 2>/dev/null || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-jq.sh" 2>/dev/null || exit 0
mmry_resolve_jq >/dev/null 2>&1 || { _ibp "EXIT jq not resolved (109)"; exit 0; }
[[ -n "${MMRY_JQ:-}" ]] || exit 0

_fh_id_re='^[A-Za-z0-9._-]{1,128}$'
# session id, agent id, and the number of helpers the payload shows running (background_tasks entries
# whose status is running and whose type is subagent or absent; 0 when the field is absent or empty).
if [[ "$action" == "tool" ]]; then
    # #35032 (a), lead 439: ONE jq for the tool action. Each process start cost about a second on a loaded
    # Windows host (r1-35032-windows-A-r4.md), so the session, the agent and the tool's own fields are read
    # together: tool_name; the spawn's task name or the interrupt's target (tool_input); the task name in the
    # spawn's tool_response, "-" when there is no response at all. tool_input and tool_response may arrive as
    # JSON text (measured: tool_response does). A tool call carries no background_tasks count: 0.
    parsed="$("$MMRY_JQ" -r 'def obj: if type == "string" then (try fromjson catch null) else . end;
        [(.session_id // "" | tostring), (.agent_id // "" | tostring), "0",
         (.tool_name // "" | tostring),
         ((.tool_input | obj) as $i | if ($i | type) == "object" then ($i.task_name // $i.target // "" | tostring) else "" end),
         (.tool_response as $raw | ($raw | obj) as $r
            | if $raw == null then "-" elif ($r | type) == "object" then ($r.task_name // "" | tostring) else "" end)]
        | map(gsub("[\u001f\r\n]"; " ")) | join("\u001f")' <<< "$payload" 2>/dev/null || true)"
    parsed="${parsed//$'\r'/}"
    [[ "$parsed" == *$'\037'*$'\037'*$'\037'* ]] || { _ibp "EXIT payload did not parse (129)"; exit 0; }
    IFS=$'\037' read -r payload_sid agent running_helpers tool_name tool_arg tool_resp <<< "$parsed" || true
else
    parsed="$("$MMRY_JQ" -r '[(.session_id // "" | tostring), (.agent_id // "" | tostring),
        ((.background_tasks // []) | if type == "array" then [.[] | select(type == "object"
            and ((.status // "") | tostring) == "running" and (((.type // "subagent") | tostring) == "subagent"))] | length else 0 end | tostring)]
        | map(gsub("[\u001f\r\n]"; " ")) | join("\u001f")' <<< "$payload" 2>/dev/null || true)"
    parsed="${parsed//$'\r'/}"
    [[ "$parsed" == *$'\037'* ]] || exit 0
    IFS=$'\037' read -r payload_sid agent running_helpers <<< "$parsed" || true
fi
[[ "$running_helpers" =~ ^[0-9]+$ ]] || running_helpers=0
if [[ "$action" == "tool" ]]; then
    # The member's own call only: a helper's payload carries its agent_id.
    [[ -z "$agent" ]] || exit 0
    case "$tool_name" in
        collaborationspawn_agent)
            # The name the spawn answered with; the one asked for only when there is no answer at all. An
            # answer without a task name (a spawn that failed) records nothing.
            if [[ "$tool_resp" != "-" ]]; then tool_arg="$tool_resp"; fi
            tool_kind=spawn ;;
        collaborationinterrupt_agent) tool_kind=interrupt ;;
        *) exit 0 ;;
    esac
    tool_arg="${tool_arg#/root/}"
    [[ "$tool_arg" =~ $_fh_id_re ]] || exit 0
elif [[ "$action" != "reconcile" && "$action" != "send" ]]; then
    [[ "$agent" =~ $_fh_id_re ]] || exit 0
fi

sid="$payload_sid"
[[ "$sid" =~ $_fh_id_re ]] || sid="$(mmry_session_id 2>/dev/null || true)"
[[ "$sid" =~ $_fh_id_re ]] || { _ibp "EXIT no session id (161)"; exit 0; }

# A member at all? One file test before any call.
[[ -f "${HANDLER_DIR}/formation-state.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/formation-state.sh" 2>/dev/null || exit 0
# TEMPORARY #31538: a planted pause before the deferred copy reads the state file (IB_DEFERRED_PRE seconds), deferred copy only.
if [[ -n "${MMRY_FH_DEFERRED:-}" && "${IB_DEFERRED_PRE:-}" =~ ^[0-9.]+$ ]]; then sleep "$IB_DEFERRED_PRE"; fi
mmry_formation_state_read "$sid" || { _ibp "EXIT state read found no Formation (167) state_bytes=$(wc -c < "$MMRY_FS_PATH" 2>/dev/null || echo gone)"; exit 0; }
fid="$MMRY_FS_FORMATION"
[[ "$fid" =~ ^[0-9]+$ ]] || { _ibp "EXIT bad Formation id (169)"; exit 0; }
_ibp "state read ok fid=$fid"

set_file="${TMPDIR:-/tmp}/.mmry-helpers-${sid}"

# THE SESSION'S HELPERS LOCK (#35032, lead 439, 2026-12-02). Every read, change and service call on the helpers
# file below is made while holding it, so the detached sender (send, below) and a hook that starts or stops a
# helper never interleave: a helper that starts after a clear is queued is listed before the sender re-reads the
# file, and the sender then sends nothing. A directory whose stamp file 'at', created with bash noclobber (O_EXCL,
# no flock on stock macOS or Git for Windows), is the lock and holds the second it was taken (_fh_try_take: mkdir
# alone is not atomic under the Rust coreutils Ubuntu ships); one older than 90 seconds is a holder that died
# and is taken over. The sender waits up to 60 seconds for it; every other action
# up to 20, and then goes on without it rather than lose the event.
lock_dir="${set_file}.lock"
_fh_locked=""
# Whole seconds, from the shared clock in lib-helper-clear.sh (#35032: bash 3.2 has no printf %(...)T); date when
# that library is not loaded.
_fh_now_s() { if _fh_epoch_v 2>/dev/null; then printf '%s' "$_fh_epoch"; else date +%s 2>/dev/null; fi; }
_fh_unlock() {
    [[ -n "$_fh_locked" ]] || return 0
    _fh_release "$lock_dir" "$_fh_locked"; _fh_locked=""
}
# A STALE LOCK, AND ONE TAKER (#35032: D's F5, I's R2, lead 439). A lock is stale when its stamp is older than
# the limit, or, when it has no readable stamp (its holder was cut off between mkdir and the stamp, or between
# removing the stamp and the folder), when the folder itself is older than the limit: its own modification
# time, read with stat only on this slow path (GNU stat -c, then BSD stat -f). Without that, a stamp-less
# folder was never stale, and every later deferred copy and detached sender waited 60 s and gave up, so marks
# stopped for the session.
#
# ONE TAKER, AND NEVER A LIVE LOCK (I's R2 and D's F7, lead 439). The takeover is serialised by a guard file
# keyed by the stale lock's own stamp (its 'at', or with none its folder age): <lock>.take.<stamp>, created with
# noclobber, so for one stale lock only one waiter holds the guard. Inside it the stamp file is read again, and
# the lock is removed only if that file still carries the same stamp; a lock taken meanwhile has a new stamp
# and is left alone, and a stamp-less folder is never removed here, because it holds nobody: the next
# _fh_try_take stamps it. A rename was tried first (3b6f11d) and could move a live lock away: I measured two or
# three holders in 13 of 20 rounds on the Mac. A guard left by a taker that died is cleared once it is older
# than 10 seconds. The takeover answers 0 only when the lock folder is gone, so the caller goes straight back to
# _fh_try_take; otherwise 1, and the caller's sleep and limit apply, so a lock that cannot be removed or stamped
# (a folder held open, a permission refusal) never spins a hook.
_fh_mtime() {
    local m=""
    m="$(stat -c %Y "$1" 2>/dev/null)" || m=""
    [[ "$m" =~ ^[0-9]+$ ]] || m="$(stat -f %m "$1" 2>/dev/null)" || m=""
    printf '%s' "$m"
}
_fh_stamp() { # $1 the lock folder: its stamp, or with none its folder age (empty when it is gone)
    local at=""
    [[ -f "$1/at" ]] && read -r at < "$1/at" 2>/dev/null
    [[ "$at" =~ ^[0-9]+$ ]] || at="$(_fh_mtime "$1")"
    printf '%s' "$at"
}
_fh_takeover() { # $1 the lock folder, $2 the limit in seconds
    local at now g ga cur
    at="$(_fh_stamp "$1")"; now="$(_fh_now_s)"
    [[ "$at" =~ ^[0-9]+$ && "$now" =~ ^[0-9]+$ ]] && (( now - at > $2 )) || return 1
    # Test only: a pause between finding the lock stale and taking it over (IB24 part 4), never set in use.
    if [[ "${MMRY_FH_TEST_TAKEOVER_DELAY:-}" =~ ^[0-9]+$ ]]; then sleep "$MMRY_FH_TEST_TAKEOVER_DELAY"; fi
    # The guard is a file made with noclobber (O_EXCL in bash itself), never a mkdir: see _fh_try_take.
    g="$1.take.$at"
    if ( set -C; : > "$g" ) 2>/dev/null; then
        # Only a stamp that is still in the lock's file is removed. A stamp-less folder holds nobody (the stamp is
        # the lock, _fh_try_take), so it is left for the next taker to stamp, and a fresh stamp written into it
        # meanwhile is never removed.
        cur=""
        [[ -f "$1/at" ]] && read -r cur < "$1/at" 2>/dev/null
        if [[ -n "$cur" && "$cur" == "$at" ]]; then
            rm -f "$1/at" 2>/dev/null; rmdir "$1" 2>/dev/null
        fi
        rm -f "$g" 2>/dev/null
    else
        ga="$(_fh_mtime "$g")"
        if [[ "$ga" =~ ^[0-9]+$ ]] && (( now - ga > 10 )); then rm -f "$g" 2>/dev/null; fi
    fi
    [[ ! -e "$1" ]]
}
# TAKE A LOCK (#35032 IB27): make the folder, or find it, then create its stamp file with noclobber. Whoever creates
# the stamp holds the lock, whatever mkdir answered. The Rust coreutils that Ubuntu now ships has a mkdir that
# reports success to two processes for one folder (390 of 400 two-process trials on the CI runner, uutils 0.10.0),
# so a folder mkdir says it made is no proof of holding it; bash's own O_EXCL create let two through in 0 of 400.
# On success the stamp it wrote is in _fh_took, which the holder keeps to release with.
_fh_try_take() { # $1 the lock folder
    local now
    _fh_took=""
    mkdir "$1" 2>/dev/null
    [[ -d "$1" ]] || return 1
    now="$(_fh_now_s)"
    [[ "$now" =~ ^[0-9]+$ ]] || return 1
    ( set -C; printf '%s\n' "$now" > "$1/at" ) 2>/dev/null || return 1
    _fh_took="$now"
}
# RELEASE ONLY ONE'S OWN LOCK (J's review of 6241b91, lead 439). A holder that stalled past the limit was taken over,
# and the lock is now another's; its release must leave that alone. So the stamp file and the folder are removed
# only while 'at' still reads the stamp this holder wrote ($2), the compare _fh_takeover makes.
_fh_release() { # $1 the lock folder, $2 the stamp this holder wrote
    local cur=""
    [[ -f "$1/at" ]] && read -r cur < "$1/at" 2>/dev/null
    [[ -n "$2" && "$cur" == "$2" ]] || return 0
    rm -f "$1/at" 2>/dev/null; rmdir "$1" 2>/dev/null
    return 0
}
_fh_lock() { # $1: the seconds to wait
    local waited=0
    while ! _fh_try_take "$lock_dir"; do
        _fh_takeover "$lock_dir" 90 && continue
        (( waited < $1 )) || return 1
        sleep 1; waited=$(( waited + 1 ))
    done
    _fh_locked="$_fh_took"   # the stamp this holder wrote, kept to release with (_fh_release)
    trap '_fh_unlock' EXIT
    return 0
}
if [[ "$action" == "send" ]]; then
    _fh_lock 60 || exit 0
elif [[ "$action" == "tool" && "${tool_kind:-}" == "spawn" ]]; then
    # A spawn writes only its name link (the names file, below): it takes no lock, so a sender holding the
    # lock never makes the spawn's hook outrun its 15-second registration (Seat D's F3, 21 s measured).
    :
elif [[ -n "${MMRY_FH_DEFERRED:-}" ]]; then
    # The deferred copy of a hook's action (below): no hook clock is waiting on it.
    if _fh_lock 60; then _ibp "lock taken (287)"; else _ibp "EXIT lock wait gave up (287)"; exit 0; fi
else
    # A HOOK NEVER WAITS ON THE LOCK PAST ITS OWN TIME (Seat D's F3, lead 439). A start, stop, interrupt or
    # Stop reconcile waits at most 3 seconds; if the lock is still held (a detached sender's roster read and
    # clear can take up to 17), the same action is handed, with its payload, to a detached copy of this handler
    # that waits for the lock with no hook clock on it (MMRY_FH_DEFERRED) and does exactly what this would
    # have done, at full limits. The hook returns at once, inside its registration, and nothing is lost.
    if ! _fh_lock 3; then
        _ibp "hook: lock held past 3 s, handing to a deferred copy (294)"
        ( printf '%s' "$payload" | env -u MMRY_FH_BUDGET_SECS -u MMRY_FH_DEADLINE_SOD MMRY_FH_DEFERRED=1 \
            bash "${HANDLER_DIR}/formation-helper.sh" "$action" >/dev/null 2>&1 & ) </dev/null >/dev/null 2>&1
        exit 0
    fi
fi

known=()      # running helpers
records=()    # lead:<id> and notkept:<id>
pending=""    # clear:pending
if [[ -f "$set_file" ]]; then
    while IFS= read -r _line || [[ -n "$_line" ]]; do
        _line="${_line%$'\r'}"
        if [[ "$_line" =~ $_fh_id_re ]]; then known+=("$_line")
        elif [[ "$_line" == "clear:pending" ]]; then pending=1
        elif [[ "$_line" == lead:* || "$_line" == notkept:* ]] && [[ "${_line#*:}" =~ $_fh_id_re ]]; then records+=("$_line")
        fi
    done < "$set_file"
fi
_fh_has() { local a; for a in ${known[@]+"${known[@]}"}; do [[ "$a" == "$1" ]] && return 0; done; return 1; }
_fh_tried() { local a; for a in ${records[@]+"${records[@]}"}; do [[ "${a#*:}" == "$1" ]] && return 0; done; return 1; }
_fh_forget() { # drop agent $1's outcome record
    local a rest=()
    for a in ${records[@]+"${records[@]}"}; do [[ "${a#*:}" == "$1" ]] || rest+=("$a"); done
    records=(${rest[@]+"${rest[@]}"})
}

_fh_write() {
    # Every entry, one per line; the file is removed when nothing is left.
    local lines=(${known[@]+"${known[@]}"} ${records[@]+"${records[@]}"})
    [[ -n "$pending" ]] && lines+=("clear:pending")
    if (( ${#lines[@]} == 0 )); then rm -f "$set_file" 2>/dev/null || true; return 0; fi
    ( umask 077; printf '%s\n' "${lines[@]}" > "$set_file" ) 2>/dev/null || true
}

# THE DETACHED SENDER (#35032). A clear the hook cannot finish in its own time is handed to `send`, started so it
# outlives the hook: in a subshell that returns at once, with stdin from a two-field payload and stdout and
# stderr to /dev/null, so it holds nothing Codex waits on (no setsid, no GNU-only flag: stock macOS bash 3.2
# and Git for Windows both run it). Measured 2026-12-02 (v1.39.1/r1-35032-diag-A.md): on a loaded Windows host
# the hook itself started 8 to 20 s after Codex launched it, so no budget inside it could fit the clear, while a
# process it started kept running past the hook's registration. The sender waits for this session's lock, which
# this process releases when it exits.
#
# ROUND 3 (lead 439, after r1-35032-windows-A-r2.md: a new bash for the sender cost 8 to 14 s of a 10 s target).
# The clear is sent by THIS handler, already running with the client library loaded: a forked subshell that is
# backgrounded with every descriptor redirected, so it outlives the hook's own exit and holds nothing Codex
# waits on. No new bash, no library load, no jq for the member id: the member id comes from the session's cache
# (.mmry-helpermid-<session>, "<formation> <member>", written by every roster read below), and only when it is
# missing or for another Formation is the roster read here. THE LOCK PASSES TO THE SUBSHELL: this process holds
# it, has just written clear:pending with no helper listed, and leaves it to the subshell, which releases it when
# the clear is answered. So nothing can list a helper between that write and the send (a start or interrupt that
# arrives meanwhile waits up to 3 s, then defers itself, and runs after the clear).
_fh_mid_file="${TMPDIR:-/tmp}/.mmry-helpermid-${sid}"
# THE CLEAR'S OWN SENDER (#35032, lead 439; Seat D's Round 4 checklist). R1 run 5 (7ee92ed): loading the client
# library in the detached child, and its config parse with jq, put 6 to 11 s between the helper's start and its
# send on a loaded Windows host. So the child sends the clear with one curl and nothing else, from the member-id
# cache (the Formation and member ids only) and what it reads at send time:
# - THE ADDRESS AND THE KEY ARE READ AT SEND TIME, as the client reads them: from the environment, or else from
#   the same config file the client would read, by a plain bash read with no eval and no jq. Nothing in the temp
#   folder names a host (Seat D's F8 at 3df9736: a cached address let a planted file send the key elsewhere).
#   The reader takes exactly one apiUrl, a plain http(s) address with no space, quote or trailing slash, and
#   exactly one apiKey made only of [A-Za-z0-9._~+/=-]; the auth method must be apikey or absent. Anything else,
#   and a config with no address (the fast route never falls back to a default host), is refused: the clear goes
#   the client's way, whose jq reader is exact, so a clear is never sent on a guess and never lost.
# - THE MEMBER-ID CACHE MUST BE THIS USER'S OWN (-O) and name this Formation; another account's file on a shared
#   /tmp is refused, and the client's route, which reads the roster, sends.
# - THE KEY NEVER REACHES AN ARGUMENT LIST: the header goes to curl on its stdin as a config ("-K -"), written
#   by printf, a builtin, so no process carries it; curl's output goes nowhere and it runs with no -v. Nothing
#   new holds the key.
# - THE SAME REQUEST AND RULES AS THE CLIENT'S: PUT to this session's own member with the sessionId in the body
#   (the server's own-member rule still answers anybody else 403), the same session header, a 12 s limit, a
#   409 asked once more, clear:pending dropped only on a 2xx. A 403 or 404 drops the member-id cache, so the next
#   send reads the roster again.
_fh_cache_member() { # $1 formation, $2 member: the member-id cache (ids only)
    ( umask 077; printf '%s %s\n' "$1" "$2" > "$_fh_mid_file" ) 2>/dev/null || true
}
# The address and key reader (_fh_creds_v) and the early clear live in lib-helper-clear.sh, shared with
# codex-hook.sh. Without it the detached child falls back to the client's route.
if [[ -f "${HANDLER_DIR}/lib-helper-clear.sh" ]]; then
    # shellcheck source=/dev/null
    source "${HANDLER_DIR}/lib-helper-clear.sh" 2>/dev/null || true
fi
declare -F _fh_creds_v >/dev/null 2>&1 || _fh_creds_v() { return 1; }
# THE EARLY CLEAR'S ANSWER (#35032, lead 439, condition 3). codex-hook.sh may already have sent this clear
# (lib-helper-clear.sh, mmry_helper_early_clear), recording .mmry-helperearly-<session> and its answer in .code.
# The normal path sends nothing more after a 2xx: it waits for an answer still on the wire (up to 15 s from the
# early send), then drops clear:pending on a 2xx; on anything else, a stale or foreign record, or none at all,
# it answers 1 and the clear is sent as before. The record is this user's own (-O) and is removed once read.
_fh_early_file="${TMPDIR:-/tmp}/.mmry-helperearly-${sid}"
_fh_early_cleared=""
_fh_early_done() {
    local cf="${_fh_early_file}.code" e_agent="" e_fid="" e_mid="" e_at="" code="" now="" i
    [[ -f "$_fh_early_file" && -O "$_fh_early_file" && -f "$cf" && -O "$cf" ]] || return 1
    read -r e_agent e_fid e_mid e_at < "$_fh_early_file" || true
    # Only for the helper it was sent for: another clear (a Stop's, or a later interrupt's) removes a record that
    # is answered or stale, and leaves one still on the wire for another helper alone.
    if [[ "$e_agent" != "${agent:-}" ]]; then
        code=""; IFS= read -r code < "$cf" || true
        now=""; _fh_epoch_v 2>/dev/null && now="$_fh_epoch"
        if [[ -n "$code" || ! "$e_at" =~ ^[0-9]+$ || ! "$now" =~ ^[0-9]+$ ]] || (( now - e_at > 15 )); then
            rm -f "$_fh_early_file" "$cf" 2>/dev/null || true
        fi
        return 1
    fi
    if [[ "$e_fid" == "$fid" && "$e_at" =~ ^[0-9]+$ ]]; then
        for (( i = 0; i < 40; i++ )); do
            code=""; IFS= read -r code < "$cf" || true
            [[ -z "$code" ]] || break
            now=""; _fh_epoch_v 2>/dev/null && now="$_fh_epoch"
            [[ "$now" =~ ^[0-9]+$ ]] && (( now - e_at <= 15 )) || break
            sleep 0.5 2>/dev/null || sleep 1
        done
    fi
    rm -f "$_fh_early_file" "$cf" 2>/dev/null || true
    [[ "$code" =~ ^2[0-9][0-9]$ ]] || return 1
    pending=""; _fh_write
    return 0
}
# A HELPER'S START WAITS FOR AN EARLY CLEAR STILL ON THE WIRE (#35032, lead 439, condition 2: IB10's race on the
# early path). The server compares nothing but the session and true or false, so a running false sent for the
# helper just interrupted must reach it before this start's running true, or it would clear the new helper's
# mark. While the early clear has no answer (and was sent less than 15 s ago), a start in a hook hands itself to
# a deferred copy, as it does when the lock is held, and the deferred copy waits for the answer. Answers 1 when
# the caller must stop here (a deferred copy took over).
_fh_early_wait() {
    local cf="${_fh_early_file}.code" e_agent="" e_fid="" e_mid="" e_at="" code="" now="" i
    [[ -f "$_fh_early_file" && -f "$cf" ]] || return 0
    read -r e_agent e_fid e_mid e_at < "$_fh_early_file" || true
    [[ "$e_at" =~ ^[0-9]+$ ]] || return 0
    for (( i = 0; i < 40; i++ )); do
        code=""; IFS= read -r code < "$cf" || true
        if [[ -n "$code" ]]; then
            # Answered. A 2xx cleared the server's mark for the helper it stopped: this start must send its own
            # running true whatever is listed (the start branch reads _fh_early_cleared), and the record is done.
            if [[ "$code" =~ ^2[0-9][0-9]$ && "$e_fid" == "$fid" ]]; then
                _fh_early_cleared=1
                rm -f "$_fh_early_file" "$cf" 2>/dev/null || true
            fi
            return 0
        fi
        _fh_epoch_v 2>/dev/null || return 0
        now="$_fh_epoch"
        [[ "$now" =~ ^[0-9]+$ ]] && (( now - e_at <= 15 )) || return 0
        if [[ -z "${MMRY_FH_DEFERRED:-}" ]]; then
            ( printf '%s' "$payload" | env -u MMRY_FH_BUDGET_SECS -u MMRY_FH_DEADLINE_SOD MMRY_FH_DEFERRED=1 \
                bash "${HANDLER_DIR}/formation-helper.sh" "$action" >/dev/null 2>&1 & ) </dev/null >/dev/null 2>&1
            return 1
        fi
        sleep 0.5 2>/dev/null || sleep 1
    done
    return 0
}
_fh_send_fast() { # 0: sent, whatever the answer; 1: not possible here, and the client's route sends
    local c_fid="" c_mid="" url="" body="" sh="" s="" code="000" try bodyf
    [[ -f "$_fh_mid_file" && -O "$_fh_mid_file" ]] || return 1
    read -r c_fid c_mid < "$_fh_mid_file" || true
    [[ "$c_fid" == "$fid" && "$c_mid" =~ ^[0-9]+$ ]] || return 1
    command -v curl >/dev/null 2>&1 || return 1
    _fh_creds_v || return 1
    url="${_fh_base}/api/formations/${fid}/members/${c_mid}/helper"
    body="{\"sessionId\":\"${sid}\",\"running\":false}"
    # The session header the client sends (_mmry_session_header_v), from the same variables.
    if [[ "${MMRY_HOST:-}" == "codex" && -n "${CODEX_SESSION_ID:-}" ]]; then s="$CODEX_SESSION_ID"
    elif [[ -n "${CLAUDE_SESSION_ID:-}" ]]; then s="$CLAUDE_SESSION_ID"
    elif [[ -n "${CLAUDE_CODE_SESSION_ID:-}" ]]; then s="$CLAUDE_CODE_SESSION_ID"
    elif [[ -n "${CODEX_SESSION_ID:-}" ]]; then s="$CODEX_SESSION_ID"
    fi
    [[ "$s" =~ ^[A-Za-z0-9._-]{1,128}$ ]] && sh="X-MMRY-Session: ${s}"
    bodyf="${TMPDIR:-/tmp}/.mmry-helperbody-${sid}-${BASHPID:-$$}-${RANDOM}"
    ( umask 077; printf '%s' "$body" > "$bodyf" ) 2>/dev/null || { _fh_key=""; return 1; }
    _ibp "send_fast: PUT running false (464)"
    for try in 1 2; do
        code="$( { printf 'header = "X-Api-Key: %s"\n' "$_fh_key"
                   if [[ -n "$sh" ]]; then printf 'header = "%s"\n' "$sh"; fi; } \
                 | curl -s -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 12 -X PUT -K - \
                     -H "Content-Type: application/json; charset=utf-8" --data-binary "@${bodyf}" "$url" 2>/dev/null )" \
            || code="000"
        [[ "$code" == "409" && "$try" == 1 ]] || break
    done
    rm -f "$bodyf" 2>/dev/null || true
    _fh_key=""
    MMRY_HTTP_CODE="$code"
    case "$code" in
        2??) pending=""; _fh_write ;;
        403|404) rm -f "$_fh_mid_file" 2>/dev/null || true ;;
    esac
    return 0
}
_fh_send_later() {
    (
        trap '_fh_unlock' EXIT
        _fh_send_now || true
    ) </dev/null >/dev/null 2>&1 &
    _fh_locked=""   # the subshell owns the lock now; this process must not release it on exit
    return 0
}
_fh_send_now() {
    [[ -n "$pending" && ${#known[@]} -eq 0 ]] || return 0
    _fh_early_done && return 0
    _fh_send_fast && return 0
    if ! declare -F mmry_set_formation_member_helper >/dev/null 2>&1; then
        [[ -f "${HANDLER_DIR}/mmry-client.sh" ]] || return 0
        # shellcheck source=/dev/null
        source "${HANDLER_DIR}/mmry-client.sh" 2>/dev/null || return 0
        mmry_load_config >/dev/null 2>&1 || true
    fi
    command -v curl >/dev/null 2>&1 || return 0
    local c_fid="" c_mid="" smid="" own="" srole=""
    [[ -f "$_fh_mid_file" ]] && { read -r c_fid c_mid < "$_fh_mid_file" || true; }
    if [[ "$c_fid" == "$fid" && "$c_mid" =~ ^[0-9]+$ ]]; then
        smid="$c_mid"
    else
        MMRY_HTTP_CONNECT_TIMEOUT=3 MMRY_HTTP_MAX_TIME=5
        mmry_get_formation "$fid" "$sid" >/dev/null 2>&1 || return 0
        own="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg s "$sid" \
            '[(.members // [])[] | select(.sessionId == $s and .leftDate == null)][0] | "\(.id // "") \(.role // "")"' 2>/dev/null || true)"
        own="${own//$'\r'/}"; smid="${own%% *}"; srole="${own#* }"
        if [[ ! "$smid" =~ ^[0-9]+$ ]] || [[ "$(printf '%s' "$srole" | tr '[:upper:]' '[:lower:]')" == "lead" ]]; then
            # No live entry, or a lead: nothing the server holds for this session.
            pending=""; _fh_write; return 0
        fi
        _fh_cache_member "$fid" "$smid"
    fi
    # Not bound by the hook's clock: the full limit, and a busy Formation (409) is asked once more.
    MMRY_HTTP_CONNECT_TIMEOUT=3 MMRY_HTTP_MAX_TIME=12 MMRY_RETRY_AFTER_MAX=0
    if mmry_set_formation_member_helper "$fid" "$smid" "$sid" false >/dev/null 2>&1 \
       || { [[ "${MMRY_HTTP_CODE:-}" == "409" ]] && mmry_set_formation_member_helper "$fid" "$smid" "$sid" false >/dev/null 2>&1; }; then
        pending=""; _fh_write
    fi
    return 0
}

# The task-name links (THE CODEX INTERRUPT IS A STOP, above). Read, changed and written back at once, before
# any service call. At most 32 entries are kept, the newest.
names_file="${TMPDIR:-/tmp}/.mmry-helpernames-${sid}"
names=()
# THE NAMES FILE HAS A LOCK OF ITS OWN (#35032 (b), lead 439). A spawn takes no helpers lock (IB14: a sender can
# hold that one for 17 s), and a SubagentStart pairs under it, so the two read-modify-writes of this file could
# interleave and lose a link: R1 run 4 round 7 (9aac7fc), where the spawn and its start fired together and the
# interrupt then named no helper. Every read-modify-write here takes this lock, which is held only for the
# read and the write: up to 5 seconds of waiting, a holder older than 10 seconds is taken as dead, and past
# the wait the change goes ahead without it, as before, rather than lose the event.
names_lock="${names_file}.lock"
_fh_nlocked=""
_fh_nlock() {
    local tries=0
    while ! _fh_try_take "$names_lock"; do
        _fh_takeover "$names_lock" 10 && continue
        (( tries < 25 )) || return 1
        sleep 0.2 2>/dev/null || sleep 1; tries=$(( tries + 1 ))
    done
    _fh_nlocked="$_fh_took"   # the stamp this holder wrote, kept to release with (_fh_release)
    return 0
}
_fh_nunlock() {
    [[ -n "$_fh_nlocked" ]] || return 0
    _fh_release "$names_lock" "$_fh_nlocked"; _fh_nlocked=""
}
_fh_names_read() {
    names=()
    [[ -f "$names_file" ]] || return 0
    local l
    while IFS= read -r l || [[ -n "$l" ]]; do
        l="${l%$'\r'}"
        case "$l" in spawn:*|await:*|task:*) names+=("$l") ;; esac
    done < "$names_file"
}
_fh_names_write() {
    while (( ${#names[@]} > 32 )); do names=("${names[@]:1}"); done
    if (( ${#names[@]} == 0 )); then rm -f "$names_file" 2>/dev/null || true; return 0; fi
    ( umask 077; printf '%s\n' "${names[@]}" > "$names_file" ) 2>/dev/null || true
}
# Pair $1 ("spawn:<name>" or "await:<agent>") with the oldest waiting entry of the other kind, or add it.
_fh_names_pair() {
    local want i
    case "$1" in spawn:*) want="await:" ;; *) want="spawn:" ;; esac
    _fh_nlock || true
    _fh_names_read
    for (( i = 0; i < ${#names[@]}; i++ )); do
        if [[ "${names[$i]}" == "$want"* ]]; then
            if [[ "$want" == "await:" ]]; then names[$i]="task:${names[$i]#await:}:${1#spawn:}"
            else names[$i]="task:${1#await:}:${names[$i]#spawn:}"; fi
            _fh_names_write; _fh_nunlock; return 0
        fi
    done
    names+=("$1"); _fh_names_write; _fh_nunlock
}
# Drop every link of agent $1.
_fh_names_forget() {
    [[ -f "$names_file" ]] || return 0
    _fh_nlock || true
    _fh_names_read
    local a rest=()
    for a in ${names[@]+"${names[@]}"}; do [[ "$a" == "await:$1" || "$a" == "task:$1:"* ]] || rest+=("$a"); done
    names=(${rest[@]+"${rest[@]}"}); _fh_names_write; _fh_nunlock
}

if [[ "$action" == "tool" && "$tool_kind" == "spawn" ]]; then
    _fh_names_pair "spawn:${tool_arg}"
    exit 0
fi

if [[ "$action" == "tool" ]]; then
    # The interrupt: which listed helper does the target name?
    agent=""
    if _fh_has "$tool_arg"; then
        agent="$tool_arg"
    else
        _fh_names_read
        for _n in ${names[@]+"${names[@]}"}; do
            [[ "$_n" == task:*":${tool_arg}" ]] || continue
            _a="${_n#task:}"; _a="${_a%%:*}"
            _fh_has "$_a" && agent="$_a"
        done
    fi
    # A target naming no helper this session lists changes nothing.
    [[ -n "$agent" ]] || { _ibp "EXIT no listed helper for the target (609) known=${#known[@]}"; exit 0; }
    _fh_names_forget "$agent"
    # As a SubagentStop: the helper leaves the list. It is kept as tried, so the helper a followup resumes is
    # not marked again.
    rest=()
    for a in ${known[@]+"${known[@]}"}; do [[ "$a" == "$agent" ]] || rest+=("$a"); done
    known=(${rest[@]+"${rest[@]}"})
    records+=("notkept:${agent}")
    if (( ${#known[@]} > 0 )); then _fh_write; exit 0; fi
    # The last one: the clear is owed. Recorded as pending FIRST, so a hook cut off at its registration's limit
    # before the answer still leaves the member's next Stop to clear the mark.
    pending=1; _fh_write
    running=false
    # #35032 (a), lead 439: DECIDED FROM THE CACHE. When the member-id cache names this Formation (written only
    # after a roster read found this session's own live, non-lead entry), the clear goes at once to the detached
    # sender, which keeps the lock, reads the cache and sends; this hook loads no client and no config and reads
    # no roster before the fork. Without the cache, or with one for another Formation, the hook goes on as before.
    _c_fid=""; _c_mid=""
    [[ -f "$_fh_mid_file" ]] && { read -r _c_fid _c_mid < "$_fh_mid_file" || true; }
    if [[ "$_c_fid" == "$fid" && "$_c_mid" =~ ^[0-9]+$ ]]; then _ibp "send_later from the member-id cache (628)"; _fh_send_later; exit 0; fi
elif [[ "$action" == "start" ]]; then
    if _fh_has "$agent" || _fh_tried "$agent"; then exit 0; fi
    # THE START'S INTENT FIRST, THEN THE LOOK (F's Round 5 point 1): written before this start looks for an
    # early clear's record, so an early clear that writes its record and then looks for an intent sees this one
    # and is not sent (lib-helper-clear.sh, _fh_early_quiet). Removed when this process ends; a deferred copy
    # writes its own.
    _fh_start_intent="${TMPDIR:-/tmp}/.mmry-helperstarting-${sid}"
    _fh_si_now=""; _fh_epoch_v 2>/dev/null && _fh_si_now="$_fh_epoch"
    if [[ "$_fh_si_now" =~ ^[0-9]+$ ]]; then
        ( umask 077; printf '%s\n' "$_fh_si_now" > "$_fh_start_intent" ) 2>/dev/null || true
        trap '_fh_unlock; rm -f "$_fh_start_intent" 2>/dev/null' EXIT
    fi
    _fh_early_wait || exit 0
    # Codex only: link this agent to its spawn's task name. Claude Code has no spawn entry to pair with.
    [[ "$(mmry_host 2>/dev/null || true)" == "codex" ]] && _fh_names_pair "await:${agent}"
    # #35032: an early clear answered 2xx while this start waited has cleared the server's mark for the helper it
    # stopped, which may still be listed here (its interrupt's own path has not run yet). The server holds no mark
    # now, so this start sends running true whatever is listed, and the list becomes this helper alone.
    if [[ -n "$_fh_early_cleared" ]]; then known=()
    fi
    if (( ${#known[@]} > 0 )); then
        # Another helper already runs and the server already knows: only remember this one.
        known+=("$agent"); _fh_write; exit 0
    fi
    running=true
elif [[ "$action" == "stop" ]]; then
    _fh_names_forget "$agent"
    if ! _fh_has "$agent"; then
        # A lead's or a refused helper ending: its record has done its work.
        if _fh_tried "$agent"; then _fh_forget "$agent"; _fh_write; fi
        exit 0
    fi
    rest=()
    for a in ${known[@]+"${known[@]}"}; do [[ "$a" == "$agent" ]] || rest+=("$a"); done
    known=(${rest[@]+"${rest[@]}"})
    if (( ${#known[@]} > 0 )); then _fh_write; exit 0; fi
    running=false
elif [[ "$action" == "send" ]]; then
    # The detached sender (#35032), and the Stop's first step. Under the lock, from the file as it is NOW: a
    # helper listed since the clear was queued is running, so its mark stays and nothing is sent; no
    # clear:pending means another sender already cleared it (a double send sends nothing).
    (( ${#known[@]} == 0 )) || exit 0
    [[ -n "$pending" ]] || exit 0
    running=false
else
    # reconcile: the member's own Stop. A helper still running keeps everything as it is.
    (( running_helpers == 0 )) || exit 0
    # #34906 (QA round 1, finding 1). Codex's Stop payload has no background_tasks, so running_helpers is
    # always 0 there. A helper this session saw starting and not yet stopping is still listed in the helpers
    # file: that helper is running, and the mark stays. Clearing it here made the real take refuse the piece
    # the idle check had just offered with 097's sentence (Migration109.ps1 612-647: the take lifts 097's
    # refusal only while the work keeps its helper mark). The mark is cleared when the helper's own
    # SubagentStop removes it from the file, or by this Stop once no helper is listed (clear:pending).
    if (( ${#known[@]} > 0 )) && [[ "$(mmry_host 2>/dev/null || true)" == "codex" ]]; then _ibp "EXIT reconcile keeps the mark: a helper is still listed on Codex (682) known=${known[*]}"; exit 0; fi
    # Nothing the server may hold: nothing to send.
    if (( ${#known[@]} == 0 )) && [[ -z "$pending" ]]; then exit 0; fi
    known=()
    running=false
fi

# The edge: one roster read for this session's own live entry, then the helper call.
[[ -f "${HANDLER_DIR}/mmry-client.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh" 2>/dev/null || exit 0
command -v curl >/dev/null 2>&1 || exit 0
mmry_load_config >/dev/null 2>&1 || true
# The roster read is short. The helper call waits up to 10 seconds for the Formation's lock on the
# server, so its client limit must be above that (F1): a call the server completes is never read here as
# failed. With one retry on 409, the worst case (5 + 12 + 12 seconds) sits inside the hooks' 35-second
# registrations.
_FH_GET_MAX_TIME=5
_FH_PUT_MAX_TIME=12
MMRY_HTTP_CONNECT_TIMEOUT=3 MMRY_HTTP_MAX_TIME=$_FH_GET_MAX_TIME

# WHAT IS LEFT OF THE CODEX STOP (#34678 round 2, lead 439). On Codex the reconcile runs inside the one Stop
# handler, after the idle check (codex-hook.sh formation-check --then-helper-reconcile), and that handler
# hands it MMRY_FH_BUDGET_SECS, the seconds left of the registration. It never starts what it cannot
# finish: with less than a roster read and a clear (17 s) it sends nothing and leaves clear:pending, so the
# member's next Stop clears the mark; with less than both and the 409 retry (29 s) it does not retry, and a
# clear still busy is left pending the same way. Unset (Claude Code, and every start and stop): as before.
_fh_retry=1
# #35032: the seconds left until MMRY_FH_DEADLINE_SOD (formation-check.sh's deadline for the interrupt's clear,
# a second of the day), in _fh_left, never below 0. Fails, changing nothing, when there is no deadline, no
# printf clock (bash 3.2), or a deadline more than two minutes away either way (a stale or foreign value).
_fh_deadline_left() {
    [[ "$action" == "tool" && "${MMRY_FH_DEADLINE_SOD:-}" =~ ^[0-9]+$ ]] || return 1
    local now=""
    printf -v now '%(%H:%M:%S)T' -1 2>/dev/null || return 1
    [[ "$now" =~ ^([0-9]{1,2}):([0-9]{2}):([0-9]{2})$ ]] || return 1
    _fh_left=$(( MMRY_FH_DEADLINE_SOD - (10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]}) ))
    (( _fh_left > -43200 )) || _fh_left=$(( _fh_left + 86400 ))
    (( _fh_left < 43200 )) || _fh_left=$(( _fh_left - 86400 ))
    (( _fh_left >= -120 && _fh_left <= 120 )) || return 1
    (( _fh_left >= 0 )) || _fh_left=0
    return 0
}
if [[ "$action" == "reconcile" && "${MMRY_FH_BUDGET_SECS:-}" =~ ^[0-9]+$ ]]; then
    if (( MMRY_FH_BUDGET_SECS < _FH_GET_MAX_TIME + _FH_PUT_MAX_TIME )); then
        # #35032: no time left of the Stop for the clear; the detached sender sends it (when no helper is listed).
        known=(); pending=1; _fh_write; _fh_send_later; exit 0
    fi
    (( MMRY_FH_BUDGET_SECS >= _FH_GET_MAX_TIME + 2 * _FH_PUT_MAX_TIME )) || _fh_retry=""
elif [[ "$action" == "tool" && "${MMRY_FH_BUDGET_SECS:-}" =~ ^[0-9]+$ ]]; then
    # THE INTERRUPT'S CLEAR (#34678, 2026-12-01) runs inside Codex's 15-second PostToolUse registration, before
    # the after-tool message check, and is handed what is left of it after a 4-second reserve. A 3-second roster
    # read (the after-tool check's own request limit) and a clear limited to the rest, at most 12; under 3
    # seconds for the clear it is not started. The clear's limit may then be under the server's 10-second lock
    # wait (F1): a clear that runs out is left pending, the pending entry is already written, and the member's
    # next Stop sends running false, which changes nothing if this one went through. No 409 retry unless both
    # fit, and no Retry-After wait.
    _FH_GET_MAX_TIME=3
    # #35032: COUNTED FROM THE DEADLINE formation-check.sh hands over (MMRY_FH_DEADLINE_SOD, a second of the
    # day by printf's clock), so this handler's own start is counted: on a loaded Windows host that start
    # alone took 6.5 to 9.6 seconds, and the budget in seconds was spent again from it. The smaller of the two
    # is used. Unset, or without a printf clock (bash 3.2): MMRY_FH_BUDGET_SECS as before. A deadline more than
    # two minutes away either way is ignored. With too little left, nothing is started, and the clear:pending
    # written above leaves the clear to the member's next Stop.
    # The same deadline is read again just before the clear (below), since on a loaded host the roster read's
    # answer and its parse can take seconds of their own.
    if _fh_deadline_left; then
        (( _fh_left >= MMRY_FH_BUDGET_SECS )) || MMRY_FH_BUDGET_SECS=$_fh_left
    fi
    # #35032: too little left in the hook: the detached sender sends the clear after it (pending is written).
    if (( MMRY_FH_BUDGET_SECS < _FH_GET_MAX_TIME + 3 )); then _fh_send_later; exit 0; fi
    _FH_PUT_MAX_TIME=$(( MMRY_FH_BUDGET_SECS - _FH_GET_MAX_TIME ))
    (( _FH_PUT_MAX_TIME <= 12 )) || _FH_PUT_MAX_TIME=12
    (( MMRY_FH_BUDGET_SECS >= _FH_GET_MAX_TIME + 2 * _FH_PUT_MAX_TIME )) || _fh_retry=""
    MMRY_HTTP_MAX_TIME=$_FH_GET_MAX_TIME
    MMRY_RETRY_AFTER_MAX=0
fi

_fh_not_kept() {
    # A start: W5, and this agent is not tried again. A stop or reconcile: say nothing, and leave
    # clear:pending so the member's own Stop tries again.
    #
    # A START THAT FAILED WITHOUT A DEFINITE REFUSAL ALSO LEAVES clear:pending (QA round 2, B1). Only 400,
    # 403 and 404 say the server changed nothing. Anything else (a timeout or curl failure, read here as
    # 000, a 5xx, a 409 still busy after the retry) may be a start the server COMMITTED whose answer never
    # arrived; with only notkept:<agent> recorded, nothing would ever clear that mark, and it would lift
    # migration 097's refusal for a member whose own session is working. So the member's own Stop, when no
    # helper is running, sends running false once. A false clear changes nothing on the server.
    if [[ "$running" == "true" ]]; then
        [[ -f "${HANDLER_DIR}/lib-wording-34678.sh" ]] && source "${HANDLER_DIR}/lib-wording-34678.sh" 2>/dev/null || true
        printf '%s\n' "${MMRY_QUEUE_HELPER_NOT_KEPT:-}" >&2
        known=(); records+=("notkept:${agent}")
        case "${MMRY_HTTP_CODE:-}" in
            400|403|404) ;;
            *) pending=1 ;;
        esac
    else
        known=(); pending=1
    fi
    _fh_write
    exit 0
}

_fh_outcome_unreached() {
    # No roster entry could be read: a start is recorded as tried (F3); a clear stays pending.
    if [[ "$running" == "true" ]]; then known=(); records+=("notkept:${agent}"); else known=(); pending=1; fi
    _fh_write
    exit 0
}

mmry_get_formation "$fid" "$sid" >/dev/null 2>&1 || _fh_outcome_unreached
own="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg s "$sid" \
    '[(.members // [])[] | select(.sessionId == $s and .leftDate == null)][0] | "\(.id // "") \(.role // "")"' 2>/dev/null || true)"
own="${own//$'\r'/}"
mid="${own%% *}"; role="${own#* }"
if [[ ! "$mid" =~ ^[0-9]+$ ]]; then
    # No live entry for this session: nothing the server could hold for it.
    if [[ "$running" == "true" ]]; then records+=("notkept:${agent}"); fi
    known=(); pending=""; _fh_write; exit 0
fi
if [[ "$(printf '%s' "$role" | tr '[:upper:]' '[:lower:]')" == "lead" ]]; then
    # A lead never has a mark: record it so this agent_id is not tried again (F3).
    if [[ "$running" == "true" ]]; then records+=("lead:${agent}"); fi
    known=(); pending=""; _fh_write; exit 0
fi
# #35032 round 3: this session's member id, for a later clear sent from a hook with no time for a roster read.
_fh_cache_member "$fid" "$mid"

# #35032: the interrupt's clear is limited again to what is left of its deadline now, after the roster read.
# Under 3 seconds it is not started here: it stays pending (written above) and the detached sender sends it.
if _fh_deadline_left; then
    if (( _fh_left < 3 )); then known=(); pending=1; _fh_write; _fh_send_later; exit 0; fi
    (( _fh_left >= _FH_PUT_MAX_TIME )) || _FH_PUT_MAX_TIME=$_fh_left
    (( _fh_left >= 2 * _FH_PUT_MAX_TIME )) || _fh_retry=""
fi
MMRY_HTTP_MAX_TIME=$_FH_PUT_MAX_TIME
_fh_put() {
    mmry_set_formation_member_helper "$fid" "$mid" "$sid" "$running" >/dev/null 2>&1 && return 0
    # Busy: the server's lock was not granted and nothing changed. Once more (F1), when there is time.
    [[ "${MMRY_HTTP_CODE:-}" == "409" && -n "$_fh_retry" ]] || return 1
    mmry_set_formation_member_helper "$fid" "$mid" "$sid" "$running" >/dev/null 2>&1
}

if _fh_put; then
    if [[ "$running" == "true" ]]; then known=("$agent"); else known=(); fi
    pending=""
    _fh_write
    exit 0
fi
_fh_not_kept
