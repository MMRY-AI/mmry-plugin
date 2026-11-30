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
#
# FAIL OPEN, ALWAYS EXIT 0. A hook never fails its host. No Formation, a lead, or no session: nothing is
# sent and nothing printed. A refused or failed start prints W5 once on stderr.
set -euo pipefail

_fh_dir="${BASH_SOURCE[0]%/*}"
[[ "$_fh_dir" == "${BASH_SOURCE[0]}" ]] && _fh_dir="."
HANDLER_DIR="$_fh_dir"

action="${1:-}"
case "$action" in start|stop|reconcile) ;; *) exit 0 ;; esac

payload=""
if [[ ! -t 0 && -f "${HANDLER_DIR}/lib-hookread.sh" ]]; then
    # shellcheck source=/dev/null
    source "${HANDLER_DIR}/lib-hookread.sh" 2>/dev/null || exit 0
    mmry_read_hook_payload "${MMRY_HOOK_READ_TIMEOUT:-2}" || true
    payload="${MMRY_HOOK_PAYLOAD:-}"
fi
[[ -n "$payload" ]] || exit 0
if [[ "$action" == "reconcile" ]]; then
    [[ "$payload" != *'"agent_id"'* ]] || exit 0
else
    [[ "$payload" == *'"agent_id"'* ]] || exit 0
fi

[[ -f "${HANDLER_DIR}/lib-host.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-host.sh" 2>/dev/null || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-jq.sh" 2>/dev/null || exit 0
mmry_resolve_jq >/dev/null 2>&1 || exit 0
[[ -n "${MMRY_JQ:-}" ]] || exit 0

_fh_id_re='^[A-Za-z0-9._-]{1,128}$'
# session id, agent id, and the number of helpers the payload shows running (background_tasks entries
# whose status is running and whose type is subagent or absent; 0 when the field is absent or empty).
parsed="$("$MMRY_JQ" -r '[(.session_id // "" | tostring), (.agent_id // "" | tostring),
    ((.background_tasks // []) | if type == "array" then [.[] | select(type == "object"
        and ((.status // "") | tostring) == "running" and (((.type // "subagent") | tostring) == "subagent"))] | length else 0 end | tostring)]
    | map(gsub("[\u001f\r\n]"; " ")) | join("\u001f")' <<< "$payload" 2>/dev/null || true)"
parsed="${parsed//$'\r'/}"
[[ "$parsed" == *$'\037'* ]] || exit 0
IFS=$'\037' read -r payload_sid agent running_helpers <<< "$parsed" || true
[[ "$running_helpers" =~ ^[0-9]+$ ]] || running_helpers=0
if [[ "$action" != "reconcile" ]]; then
    [[ "$agent" =~ $_fh_id_re ]] || exit 0
fi

sid="$payload_sid"
[[ "$sid" =~ $_fh_id_re ]] || sid="$(mmry_session_id 2>/dev/null || true)"
[[ "$sid" =~ $_fh_id_re ]] || exit 0

# A member at all? One file test before any call.
[[ -f "${HANDLER_DIR}/formation-state.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/formation-state.sh" 2>/dev/null || exit 0
mmry_formation_state_read "$sid" || exit 0
fid="$MMRY_FS_FORMATION"
[[ "$fid" =~ ^[0-9]+$ ]] || exit 0

set_file="${TMPDIR:-/tmp}/.mmry-helpers-${sid}"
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

if [[ "$action" == "start" ]]; then
    if _fh_has "$agent" || _fh_tried "$agent"; then exit 0; fi
    if (( ${#known[@]} > 0 )); then
        # Another helper already runs and the server already knows: only remember this one.
        known+=("$agent"); _fh_write; exit 0
    fi
    running=true
elif [[ "$action" == "stop" ]]; then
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
else
    # reconcile: the member's own Stop. A helper still running keeps everything as it is.
    (( running_helpers == 0 )) || exit 0
    # #34906 (QA round 1, finding 1). Codex's Stop payload has no background_tasks, so running_helpers is
    # always 0 there. A helper this session saw starting and not yet stopping is still listed in the helpers
    # file: that helper is running, and the mark stays. Clearing it here made the real take refuse the piece
    # the idle check had just offered with 097's sentence (Migration109.ps1 612-647: the take lifts 097's
    # refusal only while the work keeps its helper mark). The mark is cleared when the helper's own
    # SubagentStop removes it from the file, or by this Stop once no helper is listed (clear:pending).
    if (( ${#known[@]} > 0 )) && [[ "$(mmry_host 2>/dev/null || true)" == "codex" ]]; then exit 0; fi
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
if [[ "$action" == "reconcile" && "${MMRY_FH_BUDGET_SECS:-}" =~ ^[0-9]+$ ]]; then
    if (( MMRY_FH_BUDGET_SECS < _FH_GET_MAX_TIME + _FH_PUT_MAX_TIME )); then
        known=(); pending=1; _fh_write; exit 0
    fi
    (( MMRY_FH_BUDGET_SECS >= _FH_GET_MAX_TIME + 2 * _FH_PUT_MAX_TIME )) || _fh_retry=""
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
