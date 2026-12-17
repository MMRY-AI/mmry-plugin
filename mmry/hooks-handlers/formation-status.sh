#!/usr/bin/env bash
# formation-status.sh - which formation this session is in, who it is in it, and who else is (#31410).
#
# WHY THIS EXISTS. The status command used to print the local state line and nothing else: a
# formation id and the time of the last message surfaced. A person overseeing several assistants
# asked for names, and the status view is the first thing they run. So it now shows, beside the
# formation id, this session's own member id and name, and every member with its name beside its
# member id, the same line the roster prints (mmry_member_line in mmry-client.sh). A member with no
# name is shown by role and member id.
#
# The local state comes first and is printed even when the service cannot be reached, because it
# is the part that answers "is this session listening at all". The roster is read from the service.
#
# Usage: formation-status.sh
# Exits 0 whenever it has told the truth, including "not in a formation" and "could not read the
# members", because there is no failure here a caller acts on differently.
set -euo pipefail

HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh"
mmry_formation_command  # #34285: an upgrade refusal ends this command with its sentence, once
# shellcheck source=/dev/null
# #33847: the availability label, duration and footer, held once.
source "${HANDLER_DIR}/lib-formation-prompts.sh"
# #32010: with --coordination, the seat this session's Team holds and where.
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-table.sh"
mmry_cf_hand_over status 0 "$@"

session_id="$(mmry_session_id)"  # #31143: the command runtime provides CLAUDE_CODE_SESSION_ID
if [[ -z "$session_id" ]]; then
    echo "No session id is available, so there is no formation state to show. This needs to run inside a session."
    exit 0
fi

state="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
if [[ -z "$state" ]]; then
    echo "This session is not in a formation. Run $(mmry_host_formation_ref list) to see what is active, then $(mmry_host_formation_ref join "<id>")."
    exit 0
fi

formation_id="${state%% *}"
last_seen="${state#* }"
[[ "$last_seen" == "$state" ]] && last_seen=""
if ! [[ "$formation_id" =~ ^[0-9]+$ ]]; then
    echo "The local formation state is not a number, so it cannot be trusted. Run $(mmry_host_formation_ref leave) and join again."
    exit 0
fi

echo "This session is in formation ${formation_id}."
if [[ -n "$last_seen" ]]; then
    echo "Last message shown here: ${last_seen}"
else
    echo "Last message shown here: none yet"
fi

mmry_load_config || true
if ! command -v curl >/dev/null 2>&1 || ! mmry_get_formation "$formation_id" || [[ -z "${MMRY_JQ:-}" ]]; then
    echo "The members could not be read from the service (HTTP ${MMRY_HTTP_CODE:-0}). Run $(mmry_host_formation_ref roster) to try again."
    exit 0
fi

# #34088, #34089 (DD-203): each member line carries the lead's state and the time since progress, in the
# roster's labels (lib-formation-prompts.sh), before the availability.
lines="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg sid "$session_id" --arg footer "$MMRY_FORMATION_AVAILABILITY_FOOTER" "${MMRY_JQ_NAME_DEFS}${MMRY_JQ_AVAILABILITY_DEFS}${MMRY_JQ_PROGRESS_DEFS}"'
    ([(.members // [])[] | select(.sessionId == $sid and .leftDate == null)] | last) as $me
    | (if (.formation.objective // "") != "" then "Objective: " + (.formation.objective | mmry_name_clean) else empty end),
      (if $me == null then "This session has no current place on the roster."
       elif (($me.displayName // "") | mmry_name_clean) != ""
       then "You are member \($me.id), shown to the others as \"\($me.displayName | mmry_name_label)\"."
       else "You are member \($me.id), shown to the others as \($me.role // "Member") \($me.id), because this session has no name." end),
      # #34682: cmo-mmry K5, the own work of this session and its number, only when the service returns one.
      (if $me != null and ($me | mmry_work_no) != null and (($me.assignment // "") | mmry_name_clean) != ""
       then "Your work: \($me | mmry_work_no) >>> \($me.assignment | mmry_name_clean) <<<" else empty end),
      "Members:",
      ((.members // []) | sort_by(.leftDate != null, .id) | .[]
       | (mmry_member_line + mmry_lead_state_suffix + mmry_progress_suffix + mmry_availability_suffix + (if .leftDate == null then "" else "   (has left)" end)),
         mmry_work_lines),
      (if mmry_roster_has_availability then $footer else empty end)
' 2>/dev/null || true)"

if [[ -z "$lines" ]]; then
    echo "The service answered, but the members could not be read from its answer. Run $(mmry_host_formation_ref roster) to see them."
    exit 0
fi
printf '%s\n' "${lines//$'\r'/}"

# #34433 (DD-216): THE PERSON'S VIEW, every open wait on the person in this Formation in one place (contract
# 4), whoever raised it, never only this session's own (Seat D's mutation 8). cmo-mmry's A9 with the A6
# lines, or A10 when none is open; placement approved in section 9. Only under a service that sends `waits`,
# so an older service reads exactly as before.
_mmry_has_waits="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r 'has("waits") and ((.waits | type) == "array")' 2>/dev/null | tr -d '\r' || true)"
if [[ "$_mmry_has_waits" == "true" ]]; then
    _mmry_wait_lines="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r "${MMRY_JQ_WAIT_DEFS}"' mmry_wait_lines' 2>/dev/null | tr -d '\r' || true)"
    if [[ -n "$_mmry_wait_lines" ]]; then
        printf '%s\n%s\n' "$MMRY_FORMATION_PERSON_VIEW_HEADING" "$_mmry_wait_lines"
    else
        printf '%s\n' "$MMRY_FORMATION_PERSON_VIEW_NONE"
    fi
fi
exit 0
