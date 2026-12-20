#!/usr/bin/env bash
# formation-waiting-limit.sh - read or set the Formation's waiting limit (#36175, DD-256 in MMRY-AI/mmry).
#
# How long a member's work can only wait (reported Blocked, waiting on the person, or running only in its
# helper) before the lead is told: 5 to 1440 minutes, 15 by default. The lead is told once per waiting
# stretch, with work the member can do now. Any member can read the limit; only the lead of this Formation,
# from its own session, can set it, and the server decides that (usp_Mnemo_SetFormationWorkWaitLimit), so
# this sends the session. The refusals and the success sentence are the server's, cmo-mmry's approved
# wording (v1.45/36175/wording-draft.md L1 to L4, X1 to X4), printed as they come.
#
# A copy of formation-progress-limit.sh's pattern (#34089). The command is /mmry:formation waiting-limit
# (H1), documented in commands/formation.md and commands/help.md; on Codex it is the formation_waiting_limit
# tool in mcp-server.sh, which runs this script. The set call is mmry-client.sh's
# mmry_set_formation_waiting_limit.
#
# THIS DOES NOT FAIL OPEN (formation-remove.sh's rule): it runs because somebody asked and is waiting
# to know whether it worked, so a refusal prints the reason and exits non-zero.
#
# Usage: formation-waiting-limit.sh            the current limit
#        formation-waiting-limit.sh <minutes>  set it, 5 to 1440
#        formation-waiting-limit.sh default    back to 15 minutes
set -euo pipefail

HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh"
mmry_formation_command  # #34285: an upgrade refusal ends this command with its sentence, once
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-table.sh"
mmry_cf_team_only "$@"  # #32010

# cmo-mmry H1, the help line naming all three forms.
WAITING_LIMIT_HELP="waiting-limit <minutes> sets how long a member's work can wait (reported Blocked, waiting on the person, or running only in its helper) before the lead is told, from 5 to 1440 minutes (15 by default). Use waiting-limit default to go back to 15, or waiting-limit alone to see the current limit."
# cmo-mmry L1, out of range. The server says the same; this answers before asking it.
WAITING_LIMIT_RANGE="The waiting limit is between 5 and 1440 minutes. Leave it unset to use the default of 15 minutes."
WAITING_DEFAULT_SECONDS=900

arg="${1:-}"
mode="read"
minutes=""
case "$arg" in
    "") mode="read" ;;
    default) mode="set"; minutes="null" ;;
    -h|--help|help) echo "$WAITING_LIMIT_HELP"; exit 0 ;;
    *)
        if [[ "$arg" =~ ^[0-9]{1,6}$ ]]; then
            minutes="$((10#$arg))"
            if (( minutes < 5 || minutes > 1440 )); then echo "$WAITING_LIMIT_RANGE"; exit 1; fi
            mode="set"
        else
            echo "$WAITING_LIMIT_HELP"
            exit 1
        fi
        ;;
esac

session_id="$(mmry_session_id)"
state=""
if [[ -n "$session_id" ]]; then
    state="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
fi
if [[ -z "$state" ]]; then
    echo "This session is not in a Formation, so it has no waiting limit. Run $(mmry_host_formation_ref list) to see what is active."
    exit 1
fi
formation_id="${state%% *}"
if ! [[ "$formation_id" =~ ^[0-9]+$ ]]; then
    echo "The local formation state is not a number, so it cannot be trusted. Run $(mmry_host_formation_ref leave) and join again."
    exit 1
fi

mmry_load_config || true

if ! command -v curl >/dev/null 2>&1; then
    echo "curl is not available, so the waiting limit cannot be reached."
    exit 1
fi

# The sentence for an effective limit in seconds, "1 minute" for one. A change says "is now" (L3); a
# read says "is" (L4), since nothing changed.
sentence() {
    local m=$(( $1 / 60 )) verb="$2"
    if (( m == 1 )); then echo "This Formation's waiting limit ${verb} 1 minute."; else echo "This Formation's waiting limit ${verb} ${m} minutes."; fi
}
# The server's sentence, one line, shortened to whole characters by the shared rule (#34563).
server_line() { mmry_text_clean_line "$1" 500; }

if [[ "$mode" == "read" ]]; then
    ok=0; mmry_get_formation "$formation_id" "$session_id" && ok=1
else
    ok=0; mmry_set_formation_waiting_limit "$formation_id" "$session_id" "$minutes" && ok=1
fi

if (( ok == 0 )); then
    code="${MMRY_HTTP_CODE:-0}"
    server_said=""
    if [[ -n "${MMRY_RESPONSE:-}" && -n "${MMRY_JQ:-}" ]]; then
        server_said="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.error // .message // (.errors // {} | [.[]] | flatten | join(" ")) // empty' 2>/dev/null || true)"
    fi
    case "$code" in
        400|403) [[ -n "$server_said" ]] && echo "$(server_line "$server_said")" || echo "MMRY AI refused the change (HTTP ${code}). Nothing was changed." ;;
        404) echo "Formation ${formation_id} no longer exists, or it belongs to another account. Nothing was changed." ;;
        *)   echo "MMRY AI did not answer (HTTP ${code}), so nothing is confirmed. Run $(mmry_host_formation_ref waiting-limit) to check the limit before trying again." ;;
    esac
    exit 1
fi

seconds=""
if [[ -n "${MMRY_JQ:-}" ]]; then
    if [[ "$mode" == "read" ]]; then
        seconds="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r '.waitingNoticeAfterSeconds // empty' 2>/dev/null | tr -d '\r' || true)"
    else
        said="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r '.message // empty' 2>/dev/null | tr -d '\r' || true)"
        if [[ -n "$said" ]]; then echo "$(server_line "$said")"; exit 0; fi
        seconds="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r '.waitingNoticeAfterSeconds // empty' 2>/dev/null | tr -d '\r' || true)"
    fi
fi
# A server whose Formation answer carries no waiting limit (before migration 130) reports the default.
[[ "$seconds" =~ ^[0-9]+$ ]] || seconds=$WAITING_DEFAULT_SECONDS
if [[ "$mode" == "read" ]]; then sentence "$seconds" "is"; else sentence "$seconds" "is now"; fi
exit 0
