#!/usr/bin/env bash
# formation-seat.sh - give this session's Team a seat in a Coordination Formation, or give it up
# (#32010, DD-235 in MMRY-AI/mmry).
#
# A Coordination Formation has no members of its own. A Team takes a seat in it, and every live lead of
# that Team then speaks and listens there while staying in the Team. So this changes nothing about
# which Formation the session is in: the local record keeps naming the Team, and nothing records the
# seat here. The service is asked whenever it matters.
#
# WHO MAY DO IT IS THE SERVICE'S DECISION. Seating sends one request and prints the answer, a refusal
# of a Wingman included. Giving the seat up has to find it first, so that asks and then acts.
#
# THIS DOES NOT FAIL OPEN: somebody asked and is waiting to know (formation-say.sh's rule).
#
# Usage: formation-seat.sh <coordination formation id>
#        formation-seat.sh --release
set -euo pipefail

HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh"
mmry_formation_command  # #34285: an upgrade refusal ends this command with its sentence, once
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-table.sh"

arg="${1:-}"
if [[ "$arg" != "--release" ]] && ! [[ "$arg" =~ ^[1-9][0-9]{0,9}$ ]]; then
    mmry_cf_say "$MMRY_CF_SEAT_USAGE" "$(mmry_host_formation_ref seat '<id>')" "$(mmry_host_formation_ref list)"
    exit 1
fi

session_id="$(mmry_session_id)"  # the command runtime provides CLAUDE_CODE_SESSION_ID (#31143)
state=""
if [[ -n "$session_id" ]]; then
    state="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
fi
if [[ -z "$state" ]]; then
    mmry_cf_say "$MMRY_CF_SEAT_NO_TEAM" "$(mmry_host_formation_ref start '"what the formation is for"')"
    exit 1
fi
team_id="${state%% *}"
if ! [[ "$team_id" =~ ^[0-9]+$ ]]; then
    echo "The local formation state is not a number, so it cannot be trusted. Run $(mmry_host_formation_ref leave) and join again."
    exit 1
fi

mmry_load_config || true
if ! command -v curl >/dev/null 2>&1; then
    echo "curl is not available, so nothing was changed."
    exit 1
fi

if [[ "$arg" == "--release" ]]; then
    mmry_formation_target "$team_id" "$session_id" || exit 1
    if ! mmry_release_formation_seat "$MMRY_CF_ID" "$MMRY_CF_SEAT" "$session_id"; then
        mmry_cf_refusal
        exit 1
    fi
    # Where this session had read to there is no use to anybody now.
    # shellcheck source=/dev/null
    source "${HANDLER_DIR}/formation-state.sh"
    mmry_formation_table_clear "$session_id"
    mmry_cf_say "$MMRY_CF_UNSEATED" "$MMRY_CF_SEAT" "$MMRY_CF_ID" "$(mmry_cf_named "$MMRY_CF_NAME")"
    exit 0
fi

if ! mmry_seat_formation_team "$arg" "$team_id" "$session_id"; then
    if [[ "${MMRY_HTTP_CODE:-}" == "403" && "$(mmry_cf_field '.code')" == "start_your_formation_first" ]]; then
        # The service does not count this session in a Formation (contract 1.5): row 25, as above.
        mmry_cf_say "$MMRY_CF_SEAT_NO_TEAM" "$(mmry_host_formation_ref start '"what the formation is for"')"
    else
        mmry_cf_refusal
    fi
    exit 1
fi

# Reported from what the service says now stands, never from what was asked (#31192).
seat_id="$(mmry_cf_field '.seatId')"
seated_at="$(mmry_cf_field '.coordinationFormationId')"
if ! [[ "$seat_id" =~ ^[0-9]+$ && "$seated_at" =~ ^[0-9]+$ ]]; then
    mmry_cf_say "$MMRY_CF_NOT_CONFIRMED" "${MMRY_HTTP_CODE:-000}"
    exit 1
fi
mmry_cf_say "$MMRY_CF_SEATED" "$team_id" "$seat_id" "$seated_at" "$(mmry_cf_named "$(mmry_cf_field '.coordinationName')")"
mmry_cf_say "$MMRY_CF_SEATED_HISTORY"
mmry_cf_use_note
exit 0
