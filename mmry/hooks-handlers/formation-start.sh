#!/usr/bin/env bash
# formation-start.sh - start a formation and put this session in it as the lead (#31104).
#
# WHY THIS EXISTS, and it is the same reason as formation-say.sh one level up. v1.21 shipped join,
# leave, list and the delivery hook. It shipped no way to speak, and no way to start a formation
# either. So a plugin user could only ever join something that had been created elsewhere, by
# calling the API by hand. #31104 asks for a message to reach another session with no manual step,
# and creating the formation by hand is a manual step.
#
# The server enrols the creator as Lead as part of creating, so this records local state directly
# rather than calling the join handler, which would be refused: one live membership per session is
# enforced by a unique filtered index in the database and the creator already holds it.
#
# --coordination (#32010, DD-235 in MMRY-AI/mmry) starts a Coordination Formation, where the leads of
# several Teams work together, and seats this session's Team in it. A session in no Formation gets a
# Team in the same step, made by the service in one transaction; --team-name names it. The session is
# only ever IN the Team, so the local record is the Team's id and never the Coordination Formation's.
#
# Usage: formation-start.sh "objective" [taskId]
#        formation-start.sh --coordination "objective" [--team-name "name"]
set -euo pipefail

HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh"
mmry_formation_command  # #34285: an upgrade refusal ends this command with its sentence, once
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-roles.sh"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-table.sh"

mmry_cf_take_flag 0 "$@"
set -- ${MMRY_CF_ARGS[@]+"${MMRY_CF_ARGS[@]}"}
formation_type=""
[[ -z "$MMRY_CF_FLAG" ]] || formation_type="Coordination"

objective="${1:-}"
task_id=""
explicit_name=""
team_name=""
[[ $# -gt 0 ]] && shift
# The task id is the second positional argument; --name "<name>" may come anywhere after the
# objective (#31410). Without it the session's own name is used, as on join.
while [[ $# -gt 0 ]]; do
    case "$1" in
        --name) explicit_name="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        --team-name) team_name="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        *) [[ -z "$task_id" ]] && task_id="$1"; shift ;;
    esac
done
[[ -n "$formation_type" ]] || team_name=""

if [[ -z "$objective" ]]; then
    echo "What is the job? Usage: $(mmry_host_formation_ref start '"what the formation is for"')"
    exit 1
fi
if [[ "${#objective}" -lt 10 ]]; then
    echo "That objective is too short for anyone joining to know what the job is. Say what the formation is for."
    exit 1
fi

session_id="$(mmry_session_id)"  # CLAUDE_SESSION_ID is unset in the command runtime; the Bash tool provides CLAUDE_CODE_SESSION_ID (#31143)
if [[ -z "$session_id" ]]; then
    echo "No session id is available, so there is nothing to enrol as the lead. This needs to run inside a session."
    exit 1
fi

existing="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
# #32010: a lead starts a Coordination Formation FROM its Team, so being in one is no refusal here. The
# service decides who may, and its sentence is printed.
if [[ -n "$existing" && -z "$formation_type" ]]; then
    echo "This session is already in formation ${existing%% *}. Run $(mmry_host_formation_ref leave) first, or use that one."
    exit 1
fi

mmry_load_config || true

if ! command -v curl >/dev/null 2>&1; then
    echo "curl is not available, so a formation cannot be started."
    exit 1
fi

# The server refuses a session it has never seen, which would otherwise read as a permission
# problem. Same ordering as formation-join.sh.
# #31245 QA round 3: the client name is the HOST's, not the constant "claude-code". A Codex session
# registered as claude-code is a session the customer cannot find in their own session list - and
# docs/codex.md tells them, in as many words, that Codex sessions are listed as `codex`. The
# resolver is reached through mmry-client.sh; the fallback keeps the old literal if it is not.
if declare -F mmry_host_client_name >/dev/null 2>&1; then
    _mmry_client_name="$(mmry_host_client_name)"
else
    _mmry_client_name="claude-code"
fi
mmry_register_session "$session_id" "$_mmry_client_name" "$PWD" 2>/dev/null || true

# The lead's name (#31410): the one given, else the session's own, else none.
display_name="$explicit_name"
name_was_captured=""
if [[ -z "$display_name" ]]; then
    display_name="$(mmry_session_display_name "$session_id" 2>/dev/null || true)"
    [[ -n "$display_name" ]] && name_was_captured=1
fi
started=""
if mmry_create_formation "$objective" "$session_id" "$task_id" "$display_name" "$formation_type" "$team_name"; then
    started=1
elif [[ "${MMRY_HTTP_CODE:-0}" == "400" && -n "$name_was_captured" ]]; then
    # A captured name must never cost the formation; a refusal writes nothing, so try once without.
    display_name=""
    mmry_create_formation "$objective" "$session_id" "$task_id" "" "$formation_type" "$team_name" && started=1
fi

# ---- A Coordination Formation (#32010) -----------------------------------------------------------
if [[ -n "$formation_type" ]]; then
    if [[ -z "$started" ]]; then
        # A service older than Coordination Formations refuses a session already in one, and names it.
        if [[ "${MMRY_HTTP_CODE:-0}" == "409" && -z "$(mmry_cf_field '.code')" ]]; then
            mmry_formation_held_refusal; echo
        else
            mmry_cf_refusal
        fi
        exit 1
    fi
    c_id="$(mmry_cf_field '.id')"
    c_type="$(mmry_cf_field '.formationType')"
    if ! [[ "$c_id" =~ ^[0-9]+$ ]]; then
        mmry_cf_say "$MMRY_CF_STARTED_UNREAD" "$(mmry_host_formation_ref list)"
        exit 1
    fi
    # THE REPLY SAYS WHAT WAS STARTED. An older service ignores the type and starts an ordinary
    # Formation with this session in it, so nothing here claims a Coordination Formation exists unless
    # the service said so. The session IS in that Formation, so it is recorded.
    if [[ "$c_type" != "Coordination" ]]; then
        [[ -n "$existing" ]] || bash "${HANDLER_DIR}/formation-state.sh" set "$c_id" "$session_id"
        mmry_cf_say "$MMRY_CF_STARTED_OLDER" "$c_id"
        exit 1
    fi
    t_id="$(mmry_cf_field '.seatedTeam.teamFormationId')"
    t_seat="$(mmry_cf_field '.seatedTeam.seatId')"
    t_made="$(mmry_cf_field '.seatedTeam.teamCreated')"
    # THE RECORD IS THE TEAM'S ID, NEVER THE COORDINATION FORMATION'S. It is written when the service
    # made the Team just now. A lead that already had a Team keeps its record as it stands; only one
    # whose record had been lost gets it back, from the service's own answer.
    if [[ "$t_id" =~ ^[0-9]+$ ]] && [[ "$t_made" == "true" || -z "$existing" ]]; then
        bash "${HANDLER_DIR}/formation-state.sh" set "$t_id" "$session_id"
    fi
    mmry_cf_say "$MMRY_CF_STARTED" "$c_id" "$(mmry_cf_clean "$objective" 1000)"
    if [[ "$t_made" == "true" ]]; then
        mmry_cf_say "$MMRY_CF_STARTED_TEAM" "$t_id" "$(mmry_host_formation_ref join "$t_id")"
    fi
    if [[ "$t_id" =~ ^[0-9]+$ && "$t_seat" =~ ^[0-9]+$ ]]; then
        mmry_cf_say "$MMRY_CF_STARTED_SEAT" "$t_id" "$t_seat"
    fi
    mmry_cf_say "$MMRY_CF_STARTED_INVITE" "$(mmry_host_formation_ref seat "$c_id")"
    mmry_cf_use_note
    if [[ "$t_made" == "true" ]]; then
        # The lead of a new Team is told what any lead is.
        [[ -z "$display_name" ]] || echo "The others see you as \"${display_name}\"."
        echo "${MMRY_FORMATION_LEAD_RULE}"
        if declare -F mmry_host_lead_notice >/dev/null 2>&1; then mmry_host_lead_notice start || true; fi
    fi
    exit 0
fi

if [[ -z "$started" ]]; then
    code="${MMRY_HTTP_CODE:-0}"
    case "$code" in
        400) echo "The server refused the objective. ${MMRY_RESPONSE:-}" ;;
        409) mmry_formation_held_refusal; echo ;;   # names the formation that holds the session (#32401)
        *)   echo "Could not start a formation (HTTP ${code}). Nothing has been changed locally." ;;
    esac
    exit 1
fi

formation_id=""
if [[ -n "${MMRY_JQ:-}" && -n "${MMRY_RESPONSE:-}" ]]; then
    formation_id="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.id // empty' 2>/dev/null || true)"
fi

# Without an id there is nothing to record, and a formation the session cannot address is worse than
# a clean failure: the hook would never poll it and the lead would believe they were coordinating.
if ! [[ "$formation_id" =~ ^[0-9]+$ ]]; then
    echo "The formation was created but the server did not return an id this client could read, so this session has not been put in it. Run $(mmry_host_formation_ref list) and join it by id."
    exit 1
fi

bash "${HANDLER_DIR}/formation-state.sh" set "$formation_id" "$session_id"

echo "Started formation ${formation_id}: ${objective}"
if [[ -n "$display_name" ]]; then
    echo "The others see you as \"${display_name}\"."
fi
echo "You are the lead. Tell the others to run $(mmry_host_formation_ref join "${formation_id}"), then use $(mmry_host_formation_ref say) to keep them posted."
# #32683: the lead's own rule, held in lib-formation-roles.sh. The same text the service sends a
# member promoted to lead.
echo "${MMRY_FORMATION_LEAD_RULE}"
# #31789: on Codex the lead is told it hears its members only on its next action, what to do
# instead, and that a Claude Code session should lead. Prints nothing on Claude Code.
if declare -F mmry_host_lead_notice >/dev/null 2>&1; then
    mmry_host_lead_notice start || true
fi
exit 0
