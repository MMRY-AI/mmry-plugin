#!/usr/bin/env bash
# formation-hold.sh - hold, resume and stop the helper agents this session started, and the lead's hold
# on a member (#34465, DD-218 in MMRY-AI/mmry).
#
# WHAT A HOLD IS. A file, .mmry-hold-<session> in ${TMPDIR:-/tmp}, holding who set it: self (this
# member's own hold command), lead (the lead's HOLD notice, set by formation-check.sh), both (the lead's
# HOLD reached a member already holding its own), or stop (set by stop-agents for as long as it takes
# to see the agents gone). The member's own hold turns stop into self, lead into both, and leaves both (R1-1);
# the member's resume never removes lead or both (H20); the lead's HOLD
# LIFTED removes lead and turns both back into self. While it exists, the PreToolUse gate
# below refuses every tool call a helper agent makes (a payload carrying agent_id), and passes every
# call the member makes itself (no agent_id; a --agent session carries agent_type and no agent_id,
# measured on Claude Code 2.1.306 and recorded in formation-check.sh). So the member keeps talking,
# reporting and working while its helpers take no further action.
#
# THE GATE COSTS NOTHING WITHOUT A HOLD. The registered command is an inline sh test of the marker
# (hooks/hooks.json, hooks/codex-hooks.json, and codex-hook.cmd on Windows) and only then starts this
# file; --gate repeats the same test first, with builtins only, before it reads a byte of the payload.
# No jq, no node, no network and no sleep is started unless this session is held.
#
# THE TWO SHAPES (plan-34465-C.md design item 2). A refusal stops one action; it does not freeze the
# agent. (b) wait-while-held: the hook re-checks the marker every MMRY_HOLD_POLL_SECONDS (2, at most 5)
# for up to MMRY_HOLD_WAIT_SECONDS (50, at most 45 by the clock) and lets the call run the moment the
# hold is lifted, so resume really continues it; still held at the end, it refuses with H6. (a)
# refuse-every-call: refused at once with H6a, and a helper may end instead of waiting, so resume says
# H5a. Claude Code runs (b).
#
# THE WAIT ENDS BY THE CLOCK, 45 s FROM THE HOOK'S LAUNCH (#34465 round 7). Both hosts register this
# hook with a 60 s timeout, and on Codex 0.171.0 a PreToolUse hook that runs past it is ended and the
# held call GOES AHEAD (v1.39/codex-session-result-139.md, B8), while a deny or exit 2 is honoured.
# Counting sleeps cannot keep that promise: each sleep is a process start, about 1.5 s on a loaded
# Windows machine, and Codex's cmd launch can take 4 to 7 s before this file runs. So the wait is
# bash's own clock (SECONDS, no process) against a deadline of 45 s less the launch seconds already
# spent (Codex on Windows: since codex-hook.cmd's MMRY_CODEX_HOOK_STARTED stamp; elsewhere 0), never
# sleeps past it, and leaves 15 s for the refusal to be printed and read.
#
# THE CODEX SWITCH, ONE PLACE: MMRY_HOLD_CODEX_DEFAULT below, overridable per run by MMRY_HOLD_CODEX_MODE
# (the probe and the tests). Its value is <shape>-<output>, shape wait or refuse, output json (a
# PreToolUse permissionDecision deny on stdout, exit 0) or exit2 (the sentence on stderr, exit 2), or
# off (the gate passes everything: hold not available on Codex). Its default is the Claude Code
# behaviour, wait-json, until the Codex probe (v1.39/codex-probe-34465-E.md, M1 to M5) measures which
# shape and which output Codex honours; then this one line is set and nothing else changes.
#
# STOP NEVER CLAIMS SUCCESS IT CANNOT SEE (lead ruling 2026-11-28). A hook cannot end an agent; on
# Claude Code the member's model does, with TaskStop. stop-agents sets the hold, records a stop request
# (.mmry-holdstop-<session>) and tells the model to stop them. At the end of that turn the Stop hook
# (--stop-report) reads the payload's background_tasks: no entry running prints H8, and only then; some
# still running prints H7 with the list, and still running at the next turn's end prints H9 and points
# the person at /tasks. A payload with no background_tasks list says nothing and keeps the request.
#
# A STALE HOLD IS WORSE THAN NONE. The marker goes on a new session start (--session-start), on leave
# (formation-leave.sh), when the membership ends (formation-check.sh), and on the lead's HOLD LIFTED.
#
# Usage: formation-hold.sh hold                 pause this session's helper agents (H4)
#        formation-hold.sh resume               let them continue (H5, or H5a under shape a; H20 and
#                                               nothing changed while the lead holds this member)
#        formation-hold.sh stop-agents          hold, then ask the model to stop them
#        formation-hold.sh hold <memberId>      the lead holds a member (H11)
#        formation-hold.sh hold lift <memberId> the lead lifts it (H11)
#        formation-hold.sh --gate               PreToolUse hook; payload on stdin
#        formation-hold.sh --stop-report        Stop hook; payload on stdin
#        formation-hold.sh --session-start      SessionStart hook; payload on stdin
set -euo pipefail

# THE SWITCH (see the header). Claude Code is always wait-json.
MMRY_HOLD_CODEX_DEFAULT="wait-json"

_h_dir="${TMPDIR:-/tmp}"
_h_mode="${1:-}"

# A session id is used in a file name only when it holds nothing but these characters.
_h_sid_ok() { case "${1:-}" in ""|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) return 1 ;; esac; return 0; }

# This session's id from the environment, with builtins: Codex, else Claude Code.
_h_env_sid() {
    _h_sid=""
    if [[ "${MMRY_HOST:-}" == "codex" ]]; then
        _h_sid="${CODEX_SESSION_ID:-}"
    else
        _h_sid="${CLAUDE_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}}"
    fi
    _h_sid_ok "$_h_sid" || _h_sid=""
}

# The payload's own session_id, read with a bash regex: no process.
_h_payload_sid() {
    local re='"session_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
    _h_psid=""
    if [[ "${_h_payload:-}" =~ $re ]]; then _h_psid="${BASH_REMATCH[1]}"; fi
    _h_sid_ok "$_h_psid" || _h_psid=""
}

_h_words() {
    # shellcheck source=/dev/null
    source "$(dirname "${BASH_SOURCE[0]}")/lib-formation-prompts.sh"
}

# Shape and output for this host: Claude Code wait-json; Codex the switch.
_h_shape() {
    _h_how="wait-json"
    if [[ "${MMRY_HOST:-}" == "codex" ]]; then
        _h_how="${MMRY_HOLD_CODEX_MODE:-$MMRY_HOLD_CODEX_DEFAULT}"
        case "$_h_how" in wait-json|wait-exit2|refuse-json|refuse-exit2|off) ;; *) _h_how="$MMRY_HOLD_CODEX_DEFAULT" ;; esac
    fi
}

# ---- --gate: the PreToolUse hook --------------------------------------------------------------
if [[ "$_h_mode" == "--gate" ]]; then
    # 1. The marker, BEFORE the payload is read. With the session in the environment, its own marker;
    #    without one, any marker at all (the payload then decides whose it is).
    _h_env_sid
    if [[ -n "$_h_sid" ]]; then
        [[ -f "$_h_dir/.mmry-hold-$_h_sid" ]] || exit 0
    else
        _h_any=""
        for _h_f in "$_h_dir"/.mmry-hold-*; do [[ -f "$_h_f" ]] && { _h_any=1; break; }; done
        [[ -n "$_h_any" ]] || exit 0
    fi
    # 2. The payload, read by a builtin, and whose session it is.
    _h_payload=""
    IFS= read -r -d '' _h_payload || true
    _h_payload_sid
    [[ -n "$_h_psid" ]] || _h_psid="$_h_sid"
    [[ -n "$_h_psid" ]] || exit 0
    _h_marker="$_h_dir/.mmry-hold-$_h_psid"
    [[ -f "$_h_marker" ]] || exit 0
    # 3. Only a helper agent is held: a payload carrying a non-empty agent_id.
    _h_re_agent='"agent_id"[[:space:]]*:[[:space:]]*"[^"]+"'
    [[ "$_h_payload" =~ $_h_re_agent ]] || exit 0
    # 4. The shape.
    _h_shape
    [[ "$_h_how" == "off" ]] && exit 0
    if [[ "$_h_how" == wait-* ]]; then
        _h_wait="${MMRY_HOLD_WAIT_SECONDS:-50}"; _h_poll="${MMRY_HOLD_POLL_SECONDS:-2}"
        [[ "$_h_wait" =~ ^[0-9]{1,5}$ ]] || _h_wait=50
        [[ "$_h_poll" =~ ^[1-9][0-9]{0,4}$ ]] || _h_poll=2
        _h_wait=$(( 10#$_h_wait )); _h_poll=$(( 10#$_h_poll ))
        (( _h_wait <= 45 )) || _h_wait=45
        (( _h_poll <= 5 )) || _h_poll=5
        # The launch seconds already spent: codex-hook.cmd's %TIME% stamp to now, by builtins (the same
        # reading codex-hook.sh makes for the per-message checks). Unreadable, or over 120 s, is 0.
        _h_launch=0
        if [[ "${MMRY_HOST:-}" == "codex" ]]; then
            _h_t0="${MMRY_CODEX_HOOK_STARTED:-}"; _h_t0="${_h_t0// /}"; _h_t0="${_h_t0%%[.,]*}"
            _h_re_t='^([0-9]{1,2}):([0-9]{2}):([0-9]{2})$'
            if [[ "$_h_t0" =~ $_h_re_t ]]; then
                _h_t0s=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} ))
                _h_now=""
                printf -v _h_now '%(%H:%M:%S)T' -1 2>/dev/null || _h_now=""
                if [[ "$_h_now" =~ $_h_re_t ]]; then
                    _h_launch=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} - _h_t0s ))
                    (( _h_launch >= 0 )) || _h_launch=$(( _h_launch + 86400 ))
                    (( _h_launch <= 120 )) || _h_launch=0
                fi
            fi
        fi
        # This hook's seconds to wait: the smaller of the setting and what the 45 s from launch leaves.
        (( _h_wait <= 45 - _h_launch )) || _h_wait=$(( 45 - _h_launch ))
        _h_t1=$SECONDS
        while [[ -f "$_h_marker" ]]; do
            _h_left=$(( _h_wait - (SECONDS - _h_t1) ))
            (( _h_left > 0 )) || break
            _h_nap=$_h_poll
            (( _h_nap <= _h_left )) || _h_nap=$_h_left
            sleep "$_h_nap" || true
        done
        # Lifted inside the wait: the call runs, so the helper resumes where it was.
        [[ -f "$_h_marker" ]] || exit 0
    fi
    _h_words
    if [[ "$_h_how" == wait-* ]]; then _h_reason="$MMRY_HOLD_REFUSAL"; else _h_reason="$MMRY_HOLD_REFUSAL_A"; fi
    if [[ "$_h_how" == *-exit2 ]]; then
        printf '%s\n' "$_h_reason" >&2
        exit 2
    fi
    # The sentences hold no quote, backslash or control character, so they sit in JSON as they are.
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$_h_reason"
    exit 0
fi

# ---- --stop-report: the Stop hook, only while a stop is requested ---------------------------------
if [[ "$_h_mode" == "--stop-report" ]]; then
    _h_env_sid
    if [[ -n "$_h_sid" ]]; then
        [[ -f "$_h_dir/.mmry-holdstop-$_h_sid" ]] || exit 0
    else
        _h_any=""
        for _h_f in "$_h_dir"/.mmry-holdstop-*; do [[ -f "$_h_f" ]] && { _h_any=1; break; }; done
        [[ -n "$_h_any" ]] || exit 0
    fi
    _h_payload=""
    IFS= read -r -d '' _h_payload || true
    _h_payload_sid
    [[ -n "$_h_psid" ]] || _h_psid="$_h_sid"
    [[ -n "$_h_psid" ]] || exit 0
    _h_req="$_h_dir/.mmry-holdstop-$_h_psid"
    _h_marker="$_h_dir/.mmry-hold-$_h_psid"
    [[ -f "$_h_req" ]] || exit 0
    # shellcheck source=/dev/null
    source "$(dirname "${BASH_SOURCE[0]}")/lib-jq.sh" 2>/dev/null || exit 0
    mmry_resolve_jq >/dev/null 2>&1 || exit 0
    # "none" when the payload carries no background_tasks list (nothing can be said), else the
    # running entries, each its description or else its id, control characters removed.
    _h_list="$(printf '%s' "$_h_payload" | "$MMRY_JQ" -r '
        if (type == "object" and ((.background_tasks // null) | type) == "array") then
            "list:" + ([.background_tasks[] | select(((.status // "") | tostring) == "running")
                        | ((.description // "") | tostring | gsub("[[:cntrl:]]"; " ") | gsub("^ +| +$"; "")) as $d
                        | if $d != "" then $d else ((.id // "") | tostring | gsub("[[:cntrl:]]"; " ")) end
                        | select(. != "")] | join(", "))
        else "none" end' 2>/dev/null | tr -d '\r' || true)"
    [[ "$_h_list" == list:* ]] || exit 0
    _h_list="${_h_list#list:}"
    _h_words
    _h_n=""
    IFS= read -r _h_n < "$_h_req" || true
    [[ "$_h_n" =~ ^[0-9]+$ ]] || _h_n=0
    if [[ -z "$_h_list" ]]; then
        # H8, ONLY ON AN EMPTY LIST. The hold stop-agents set for itself goes with the request; a hold
        # the member or the lead set stays.
        _h_who=""
        [[ -f "$_h_marker" ]] && { IFS= read -r _h_who < "$_h_marker" || true; }
        rm -f "$_h_req"
        [[ "${_h_who%$'\r'}" == "stop" ]] && rm -f "$_h_marker"
        "$MMRY_JQ" -cn --arg m "$MMRY_HOLD_NONE_RUNNING" '{systemMessage: $m}' | tr -d '\r'
        exit 0
    fi
    if (( _h_n == 0 )); then
        # H7, and the turn goes on once so the model can stop what is left.
        printf '1\n' > "$_h_req"
        "$MMRY_JQ" -cn --arg m "${MMRY_HOLD_STILL_RUNNING_PREFIX}${_h_list}." \
            '{decision: "block", reason: $m, systemMessage: $m}' | tr -d '\r'
        exit 0
    fi
    # H9: asked twice and still running. Said once; the request ends, and the hold stays so the helpers
    # still take no further action while the person stops them with /tasks.
    rm -f "$_h_req"
    "$MMRY_JQ" -cn --arg m "${MMRY_HOLD_STILL_RUNNING_PREFIX}${_h_list}. ${MMRY_HOLD_CANNOT_STOP}" '{systemMessage: $m}' | tr -d '\r'
    exit 0
fi

# ---- --session-start: a new session holds nothing -----------------------------------------------
if [[ "$_h_mode" == "--session-start" ]]; then
    _h_env_sid
    _h_payload=""
    IFS= read -r -d '' _h_payload || true
    _h_payload_sid
    for _h_s in "$_h_psid" "$_h_sid"; do
        [[ -n "$_h_s" ]] || continue
        rm -f "$_h_dir/.mmry-hold-$_h_s" "$_h_dir/.mmry-holdstop-$_h_s"
    done
    exit 0
fi

# ---- The commands -------------------------------------------------------------------------------
HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_h_words
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-host.sh"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-table.sh"
mmry_cf_team_only "$@"  # #32010: hold, resume and stop-agents are about this session's own Team

# Each host is handed the command it can use: the slash commands on Claude Code, the mmry_plugin
# tools on Codex (codex-customer-strings.bats, "every formation handler hands each host a command").
_h_usage() {
    echo "Usage: $(mmry_host_formation_ref hold) | $(mmry_host_formation_ref resume) | $(mmry_host_formation_ref stop-agents) | $(mmry_host_formation_ref hold '<memberId>') | $(mmry_host_formation_ref hold lift '<memberId>')"
}

_h_own_sid() {
    _h_sid="$(mmry_session_id)"
    if ! _h_sid_ok "$_h_sid"; then
        echo "This session has no id MMRY AI can use, so its helper agents cannot be held from here. Nothing was changed."
        exit 1
    fi
}

case "$_h_mode" in
    hold)
        if (( $# == 1 )); then
            _h_own_sid
            _h_marker="$_h_dir/.mmry-hold-$_h_sid"
            # The member's own hold is recorded whoever else holds it. On the lead's hold (lead) it
            # becomes both, so the lead's HOLD LIFTED leaves self and the helpers stay held until the
            # member resumes them (QA finding R1-1, second case); both stays both. Otherwise (no marker,
            # or the stop hold stop-agents set for itself) it becomes self, so the Stop report's H8
            # (which removes only a stop hold) cannot end a hold the member asked for (QA finding R1-1).
            _h_who=""
            [[ -f "$_h_marker" ]] && { IFS= read -r _h_who < "$_h_marker" || true; }
            _h_who="${_h_who%$'\r'}"
            case "$_h_who" in
                both) ;;
                lead) printf 'both\n' > "$_h_marker" ;;
                *)    printf 'self\n' > "$_h_marker" ;;
            esac
            printf '%s\n' "$MMRY_HOLD_HELD"
            exit 0
        fi
        ;;
    resume)
        _h_own_sid
        # The lead's hold is the lead's to lift (QA finding R3-1): a marker owned by lead, or by both
        # (the lead's HOLD reached a member already holding its own), stays as it is, with the stop
        # request beside it, and the member is told so (H20; H20b for both, which also names its own hold).
        # Only the member's own hold (self, or the stop hold stop-agents set) is removed here.
        _h_who=""
        [[ -f "$_h_dir/.mmry-hold-$_h_sid" ]] && { IFS= read -r _h_who < "$_h_dir/.mmry-hold-$_h_sid" || true; }
        _h_who="${_h_who%$'\r'}"
        if [[ "$_h_who" == "lead" || "$_h_who" == "both" ]]; then
            if [[ "$_h_who" == "both" ]]; then
                printf '%s\n' "$MMRY_HOLD_RESUMED_BOTH_KEEPS"
            else
                printf '%s\n' "$MMRY_HOLD_RESUMED_LEAD_KEEPS"
            fi
            exit 0
        fi
        rm -f "$_h_dir/.mmry-hold-$_h_sid" "$_h_dir/.mmry-holdstop-$_h_sid"
        _h_shape
        if [[ "$_h_how" == refuse-* ]]; then printf '%s\n' "$MMRY_HOLD_RESUMED_A"; else printf '%s\n' "$MMRY_HOLD_RESUMED"; fi
        exit 0
        ;;
    stop-agents)
        _h_own_sid
        _h_marker="$_h_dir/.mmry-hold-$_h_sid"
        [[ -f "$_h_marker" ]] || printf 'stop\n' > "$_h_marker"
        printf '0\n' > "$_h_dir/.mmry-holdstop-$_h_sid"
        if [[ "${MMRY_HOST:-}" == "codex" ]]; then
            # Codex: how a conversation stops its own sub-agents is what the probe measures (M6). Until
            # then the helpers are held (H4) and the limit is named (cmo-mmry 1E, H9-Codex): nothing
            # is claimed stopped, and the person is told to stop them in the Codex window.
            printf '%s %s\n' "$MMRY_HOLD_HELD" "$MMRY_HOLD_CODEX_CANNOT_STOP"
        else
            printf '%s\n' "$MMRY_HOLD_STOP_INSTRUCTION"
        fi
        exit 0
        ;;
    *)
        _h_usage
        exit 1
        ;;
esac

# ---- The lead: hold <memberId> and hold lift <memberId> -------------------------------------------
shift
_h_lift=""
if [[ "${1:-}" == "lift" ]]; then _h_lift=1; shift; fi
_h_member="${1:-}"
if ! [[ "$_h_member" =~ ^[1-9][0-9]*$ ]] || (( $# != 1 )); then
    echo "A member id is a positive whole number from the roster. Nothing was changed."
    exit 1
fi

# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh"
mmry_formation_command  # #34285: an upgrade refusal ends this command with its sentence, once

session_id="$(mmry_session_id)"
state=""
if [[ -n "$session_id" ]]; then
    state="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
fi
if [[ -z "$state" ]]; then
    echo "This session is not in a formation, so it cannot hold a member. Nothing was changed."
    exit 1
fi
formation_id="${state%% *}"
if ! [[ "$formation_id" =~ ^[0-9]+$ ]]; then
    echo "The local formation state is not a number, so it cannot be trusted. Nothing was changed."
    exit 1
fi

mmry_load_config || true
if ! command -v curl >/dev/null 2>&1; then
    echo "curl is not available, so the hold cannot be sent. Nothing was changed."
    exit 1
fi

# One line, control characters removed, at most 300 characters, so a server sentence is printed whole
# (cmo-mmry, wording-34465-hold-cmo.md F4 side note: the limit other handlers use for server sentences).
clean() { printf '%s' "$1" | tr -d '\000-\010\013-\037\177' | tr '\n\t' '  ' | cut -c1-300; }

if [[ -n "$_h_lift" ]]; then
    mmry_lift_formation_member_hold "$formation_id" "$_h_member" "$session_id" && ok=1 || ok=0
else
    mmry_hold_formation_member "$formation_id" "$_h_member" "$session_id" && ok=1 || ok=0
fi

if (( ok == 0 )); then
    code="${MMRY_HTTP_CODE:-0}"
    server_said=""
    if [[ -n "${MMRY_RESPONSE:-}" && -n "${MMRY_JQ:-}" ]]; then
        server_said="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.error // .message // (.errors // {} | [.[]] | flatten | join(" ")) // empty' 2>/dev/null | tr -d '\r' || true)"
    fi
    [[ -n "$server_said" ]] || server_said="${MMRY_RESPONSE:-}"
    case "$code" in
        400|403|409) echo "Refused. $(clean "$server_said")" ;;
        # 404 carries H18 when the member id is not a current member; the Formation itself not being
        # found is the service's short "Formation not found.", which is said in full here instead.
        404) case "$server_said" in
                 *"current member"*) clean "$server_said"; echo ;;
                 *) echo "Formation ${formation_id} no longer exists, or it belongs to another account. Nothing was changed." ;;
             esac ;;
        *)   echo "The hold did not answer (HTTP ${code}), so nothing is confirmed. Check $(mmry_host_formation_ref roster) before trying again." ;;
    esac
    exit 1
fi

name=""
if [[ -n "${MMRY_JQ:-}" && -n "${MMRY_RESPONSE:-}" ]]; then
    name="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.displayName // empty' 2>/dev/null | tr -d '\r' || true)"
fi
name="$(clean "$name")"
name="${name#"${name%%[! ]*}"}"; name="${name%"${name##*[! ]}"}"
[[ -n "$name" ]] || name="Member ${_h_member}"

outcome=""
if [[ -n "${MMRY_JQ:-}" && -n "${MMRY_RESPONSE:-}" ]]; then
    outcome="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.outcome // empty' 2>/dev/null | tr -d '\r' || true)"
fi

if [[ -n "$_h_lift" && "$outcome" == "NotHeld" ]]; then
    # H17: there was no hold, so nothing changed and no notice went to the member.
    printf '%s%s\n' "$name" "$MMRY_HOLD_LEAD_NOT_HELD_SUFFIX"
elif [[ -n "$_h_lift" ]]; then
    printf '%s%s%s\n' "$MMRY_HOLD_LEAD_LIFTED_PREFIX" "$name" "$MMRY_HOLD_LEAD_LIFTED_SUFFIX"
else
    printf '%s%s\n' "$name" "$MMRY_HOLD_LEAD_HELD_SUFFIX"
fi
exit 0
