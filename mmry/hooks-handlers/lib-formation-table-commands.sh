#!/usr/bin/env bash
# lib-formation-table-commands.sh - what each formation command does with --coordination (#32010,
# DD-235 in MMRY-AI/mmry).
#
# Each formation script hands over here once it has seen the flag, so its own code, which acts on the
# Team, is not touched by it and cannot be reached with it. Every function below resolves the
# Coordination Formation first (mmry_formation_target, lib-formation-table.sh) and stops when it cannot:
# nothing here ever sends anything to the Team.
#
# Everything there is addressed by SEAT id. A Coordination Formation has no members of its own.
# The session's local record, and the number of the work it holds in its Team, are never read into a
# request here and never changed by an answer.
#
# None of this fails open: somebody asked and is waiting (formation-say.sh's rule). And every
# confirmation is built from what the service says now stands, never from what was asked (#31192).
set -euo pipefail

# Usage: mmry_cf_command NAME [arguments without the flag]     does not return
mmry_cf_command() {
    local name="$1"; shift
    "_mmry_cf_${name}" "$@"
    exit 0
}

# The Team this session is in, and the Coordination Formation it sits at. Sets session_id and team_id
# for the caller, and MMRY_CF_ID, MMRY_CF_SEAT and MMRY_CF_NAME. Ends the script when it cannot.
_mmry_cf_open() {
    session_id="$(mmry_session_id)"
    if [[ -z "$session_id" ]]; then
        echo "No session id is available. This needs to run inside a session."
        exit 1
    fi
    local state; state="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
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
        echo "curl is not available, so nothing was sent."
        exit 1
    fi
    mmry_formation_target "$team_id" "$session_id" || exit 1
}

# say "<message>" [seatId]
_mmry_cf_say() {
    local message="$1" seat="" arg session_id="" team_id=""; shift
    for arg in "$@"; do
        # The wrong-member check is the Team's; here --confirm has nothing to confirm.
        [[ "$arg" == "--confirm" ]] && continue
        [[ -n "$seat" ]] && { mmry_cf_seat_id_ok "" || exit 1; }
        mmry_cf_seat_id_ok "$arg" || exit 1
        seat="$arg"
    done
    _mmry_cf_open
    if ! mmry_send_formation_seat_transmission "$MMRY_CF_ID" "$session_id" "$message" "$PWD" "$seat"; then
        mmry_cf_refusal
        exit 1
    fi
    # A 2xx is not delivery: the service says how many it recorded (#31012, DD-70).
    if ! [[ "${MMRY_TRANSMISSION_STORED:-}" =~ ^[1-9][0-9]*$ ]]; then
        echo "The server accepted the request but recorded nothing, so nobody will see this. Try again shortly."
        exit 1
    fi
    if [[ -n "$seat" ]]; then
        mmry_cf_say "$MMRY_CF_SAID_SEAT" "$seat" "$MMRY_CF_ID"
    else
        mmry_cf_say "$MMRY_CF_SAID_ALL" "$MMRY_CF_ID"
    fi
}

# assign <seatId> "<work>"
_mmry_cf_assign() {
    local seat="${1:-}" work="${2:-}" arg before="" after="" session_id="" team_id=""
    # A role and a name belong to a Team's own members. Refused before anything is sent.
    for arg in "$@"; do
        [[ "$arg" == "--name" ]] && { mmry_cf_say "$MMRY_CF_ASSIGN_WORK_ONLY"; exit 1; }
    done
    mmry_cf_seat_id_ok "$seat" || exit 1
    if [[ -z "${work//[[:space:]]/}" ]] || (( $# > 2 )); then
        mmry_cf_say "$MMRY_CF_ASSIGN_WORK_ONLY"
        exit 1
    fi
    _mmry_cf_open
    # THE SEAT IS TOLD ONLY OF A CHANGE (contract section 8), and the answer does not say whether there
    # was one, so what it held is read first. When that cannot be read, nothing is claimed about it.
    if mmry_get_formation "$MMRY_CF_ID" "$session_id" 2>/dev/null; then
        before="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg s "$seat" \
            '[(.seats // [])[] | select((.seatId | tostring) == $s)] | if length > 0 then "had:" + (.[0].assignment // "") else empty end' 2>/dev/null | tr -d '\r' || true)"
    fi
    if ! mmry_assign_formation_seat "$MMRY_CF_ID" "$seat" "$session_id" "$work"; then
        mmry_cf_refusal
        exit 1
    fi
    after="$(mmry_cf_field '.assignment')"
    if [[ -z "$after" ]]; then
        mmry_cf_say "$MMRY_CF_NOT_CONFIRMED" "${MMRY_HTTP_CODE:-000}"
        exit 1
    fi
    mmry_cf_say "$MMRY_CF_ASSIGNED" "$seat" "$(mmry_cf_named "$(mmry_cf_field '.teamName')")" "$MMRY_CF_ID" "$(mmry_cf_clean "$after")"
    if [[ -n "$before" && "${before#had:}" != "$after" ]]; then
        mmry_cf_say "$MMRY_CF_ASSIGNED_TOLD"
    fi
}

# progress <state> ["note"]             for this Team's own seat
# progress <seatId> <state> ["note"]    for another seat
_mmry_cf_progress() {
    local seat="" state="" note="" arg applied="" session_id="" team_id=""
    for arg in "$@"; do
        # A work number belongs to the work a member holds in its Team.
        [[ "$arg" == "--work" ]] && { mmry_cf_say "$MMRY_CF_TEAM_ONLY"; exit 1; }
    done
    if [[ "${1:-}" =~ ^[0-9]+$ ]]; then
        mmry_cf_seat_id_ok "$1" || exit 1
        seat="$1"; shift
    fi
    state="${1:-}"; note="${2:-}"
    if [[ -z "$state" || $# -gt 2 ]]; then
        echo "Say how it is going. Usage: $(mmry_cf_ref progress '<Accepted|Done|Blocked|Abandoned> "optional note"')."
        exit 1
    fi
    if [[ "$(printf '%s' "$state" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')" == "free" ]]; then
        mmry_cf_say "$MMRY_CF_NO_FREE"
        exit 1
    fi
    _mmry_cf_open
    [[ -n "$seat" ]] || seat="$MMRY_CF_SEAT"
    if ! mmry_update_formation_seat_progress "$MMRY_CF_ID" "$seat" "$session_id" "$state" "$note"; then
        mmry_cf_refusal
        exit 1
    fi
    applied="$(mmry_cf_field '.progress')"
    if [[ -z "$applied" ]]; then
        mmry_cf_say "$MMRY_CF_NOT_CONFIRMED" "${MMRY_HTTP_CODE:-000}"
        exit 1
    fi
    mmry_cf_say "$MMRY_CF_PROGRESS" "$seat" "$(mmry_cf_named "$(mmry_cf_field '.teamName')")" "$MMRY_CF_ID" "$(mmry_cf_clean "$applied" 40)"
}

# claim "<path>" [repository] | --list | --release <claimId>
_mmry_cf_claim() {
    local session_id="" team_id="" lines="" path="" repo=""
    case "${1:-}" in
        --list)
            _mmry_cf_open
            if ! mmry_get_formation_claims "$MMRY_CF_ID" "$session_id"; then mmry_cf_refusal; exit 1; fi
            lines="$(_mmry_cf_claim_lines '(if type == "array" then .[] else empty end) | [.claimId, .seatId, .repository, .pathPrefix]')"
            if [[ -z "$lines" ]]; then mmry_cf_say "$MMRY_CF_CLAIMS_NONE" "$MMRY_CF_ID"; return 0; fi
            mmry_cf_say "$MMRY_CF_CLAIMS_HEAD" "$MMRY_CF_ID"
            printf '%s\n' "$lines"
            return 0 ;;
        --release)
            if ! [[ "${2:-}" =~ ^[1-9][0-9]*$ ]]; then
                mmry_cf_say "$MMRY_CF_CLAIM_ID" "$(mmry_cf_ref claim --list)"
                exit 1
            fi
            _mmry_cf_open
            if ! mmry_release_formation_claim "$MMRY_CF_ID" "$2" "$session_id"; then mmry_cf_refusal; exit 1; fi
            mmry_cf_say "$MMRY_CF_CLAIM_RELEASED" "$2" "$MMRY_CF_ID"
            return 0 ;;
    esac
    path="${1:-}"; repo="${2:-}"
    if [[ -z "$path" ]]; then
        echo "Which area? Usage: $(mmry_cf_ref claim '"src/Billing"'). Use . for the whole repository if that is really what you mean."
        exit 1
    fi
    # Derived, as for the Team: two leads who type it differently would never be warned.
    [[ -n "$repo" ]] || repo="$(basename "$(git rev-parse --show-toplevel 2>/dev/null || printf '%s' "$PWD")")"
    _mmry_cf_open
    if ! mmry_add_formation_claim "$MMRY_CF_ID" "$session_id" "$repo" "$path"; then mmry_cf_refusal; exit 1; fi
    if [[ "$(mmry_cf_field '.isNew')" == "true" ]]; then
        mmry_cf_say "$MMRY_CF_CLAIMED" "$repo" "$path" "$MMRY_CF_ID"
    else
        mmry_cf_say "$MMRY_CF_CLAIMED_ALREADY" "$repo" "$path" "$MMRY_CF_ID"
    fi
    lines="$(_mmry_cf_claim_lines '(.overlaps // [])[] | [null, .otherSeatId, .otherRepository, .otherPathPrefix]')"
    if [[ -z "$lines" ]]; then
        mmry_cf_say "$MMRY_CF_CLAIM_CLEAR"
    else
        mmry_cf_say "$MMRY_CF_CLAIM_OVERLAP"
        printf '%s\n' "$lines"
    fi
}

# One line per area: its id when it has one, the seat that holds it, the repository and the path.
_mmry_cf_claim_lines() {
    printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r "${MMRY_JQ_NAME_DEFS}${1}"'
        | "  " + (if .[0] != null then (.[0] | tostring) + "  " else "" end) + "seat " + ((.[1] // "?") | tostring)
          + "  " + ((.[2] // "?") | mmry_name_clean) + " :: " + ((.[3] // "?") | mmry_name_clean)' 2>/dev/null | tr -d '\r' || true
}

# report
_mmry_cf_report() {
    local session_id="" team_id="" record=""
    (( $# == 0 )) || { mmry_cf_id_or_flag; exit 1; }
    _mmry_cf_open
    if ! mmry_get_formation_close_out "$MMRY_CF_ID" "$session_id"; then mmry_cf_refusal; exit 1; fi
    # The service's own rendering, as formation-report.sh prints it.
    record="$(_mmry_cf_text_block '.record')"
    if [[ -z "$record" ]]; then mmry_cf_say "$MMRY_CF_NOT_CONFIRMED" "${MMRY_HTTP_CODE:-000}"; exit 1; fi
    printf '%s\n' "$record"
}

# A record of several lines that members typed into, safe for a terminal.
_mmry_cf_text_block() {
    printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r "${MMRY_JQ_NAME_DEFS}(${1} // empty) | mmry_text_clean" 2>/dev/null | tr -d '\r' || true
}

# roster
_mmry_cf_roster() {
    # "--to" is what the person types on Claude Code, as in the Team's own roster; commands/formation.md
    # turns it into the script's second argument. mmry_cf_ref leaves it out on Codex, which has no flags.
    local session_id="" team_id="" live="" gone="" example='"..." --to <seatId>'
    (( $# == 0 )) || { mmry_cf_id_or_flag; exit 1; }
    _mmry_cf_open
    if ! mmry_get_formation "$MMRY_CF_ID" "$session_id"; then mmry_cf_refusal; exit 1; fi
    mmry_cf_say "$MMRY_CF_ROSTER_HEAD" "$MMRY_CF_ID" "$(mmry_cf_clean "$(mmry_cf_field '.formation.objective')" 1000)"
    # CLOSED (contract 1.7 and 1.8, section 9): the answer is the saved record's fields only. Every seat
    # there has ended, nobody leads at it now, the creator's name is not sent and nothing can be sent
    # there, so only the seats are printed, under the heading that says their seat has ended.
    if [[ "$(mmry_cf_field '((.formation.status // "Active") | if type == "string" then ascii_downcase else "active" end)')" != "active" ]]; then
        gone="$(_mmry_cf_seat_lines '.')"
        if [[ -n "$gone" ]]; then
            mmry_cf_say "$MMRY_CF_ROSTER_LEFT"
            printf '%s\n' "$gone"
        fi
        return 0
    fi
    # Who started it (contract 1.4: createdBy is always an object at a Coordination Formation, its name may
    # be null). Said only when the service names the creator. Its display name only, never an email.
    case "$(mmry_cf_field '.formation.createdBy | if type == "object" then (if ((.displayName // "") | mmry_name_clean) != "" then "named" else "nameless" end) else empty end')" in
        named)    mmry_cf_say "$MMRY_CF_ROSTER_CREATOR" "$(mmry_cf_clean "$(mmry_cf_field '.formation.createdBy.displayName | mmry_name_clean')" 100)" ;;
        nameless) mmry_cf_say "$MMRY_CF_ROSTER_CREATOR_NAMELESS" ;;
    esac
    live="$(_mmry_cf_seat_lines 'select(.leftDate == null)')"
    gone="$(_mmry_cf_seat_lines 'select(.leftDate != null)')"
    printf '\n'
    mmry_cf_say "$MMRY_CF_ROSTER_SEATS"
    [[ -z "$live" ]] || printf '%s\n' "$live"
    if [[ -n "$gone" ]]; then
        mmry_cf_say "$MMRY_CF_ROSTER_LEFT"
        printf '%s\n' "$gone"
    fi
    printf '\n'
    mmry_cf_say "$MMRY_CF_ROSTER_SAY" "$(mmry_cf_ref say "$example")"
}

# One line per seat (its id first, because that is what a command needs), then one per live lead:
#   31  MMRY 1.42 (Formation 145)  - Build the plugin  [not started]
#       PM MMRY Lead
# A lead is shown by display name, or as "Lead of <Team>" (row 50) when it has none. NEVER AN EMAIL (the
# privacy ruling, 32005\lead-rulings-3-privacy.md): no field but the name is read, whatever else is sent.
_mmry_cf_seat_lines() {
    printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg lead_of "$MMRY_CF_LEAD_OF" "${MMRY_JQ_NAME_DEFS}"'
        (.members // []) as $m
        | [(.seats // [])[] | '"$1"'] | sort_by(.seatId)[]
        | .seatId as $id
        | ((.teamName // "") | mmry_name_clean | mmry_u16cut(100)) as $team
        | ("  " + ($id | tostring) + "  " + $team
            + (if (.teamFormationId | type) == "number" and .teamFormationId > 0 then " (Formation " + (.teamFormationId | tostring) + ")" else "" end)
            + (if ((.assignment // "") | mmry_name_clean) != "" then "  - " + (.assignment | mmry_name_clean) else "" end)
            + (if ((.progress // "") | type) != "string" or (.progress // "") == "" then
                 # A closed Coordination Formation sends the outcome its record gives a seat in place of progress.
                 (if ((.outcome // "") | mmry_name_clean) != "" then "  [" + (.outcome | mmry_name_clean) + "]" else "" end)
               elif .progress == "Assigned" then "  [not started]" else "  [" + (.progress | mmry_name_clean) + "]" end)),
          (if .leftDate == null then
             ($m[] | select(.seatId == $id and .leftDate == null)
              | "      " + (if ((.displayName // "") | mmry_name_clean) != "" then (.displayName | mmry_name_label)
                           else ($lead_of | sub("%s"; $team)) end))
           else empty end)' 2>/dev/null | tr -d '\r' || true
}

# status
_mmry_cf_status() {
    local session_id="" team_id=""
    _mmry_cf_open
    mmry_cf_say "$MMRY_CF_STATUS" "$team_id" "$MMRY_CF_SEAT" "$MMRY_CF_ID" "$MMRY_CF_NAME"
}

# debrief "<summary>"
_mmry_cf_debrief() {
    local summary="$1" record="" session_id="" team_id="" ok=1
    _mmry_cf_open
    # Said before the summary leaves (contract 1.7 section 9): it is saved as typed, for every reader of the
    # record. After the Coordination Formation is resolved, so a command that sends nothing says nothing.
    mmry_cf_say "$MMRY_CF_DEBRIEF_SAVED_AS_TYPED"
    mmry_debrief_formation "$MMRY_CF_ID" "$summary" || ok=0
    if [[ "$ok" -eq 0 && "${MMRY_HTTP_CODE:-}" != "409" ]]; then mmry_cf_refusal; exit 1; fi
    # Closed out, now or already. The session is still in its Team, so its record stays; only how far
    # it had read there is of no more use.
    # shellcheck source=/dev/null
    source "${HANDLER_DIR}/formation-state.sh"
    mmry_formation_table_clear "$session_id"
    if [[ "$ok" -eq 0 ]]; then mmry_cf_say "$MMRY_CF_DEBRIEF_CLOSED" "$MMRY_CF_ID"; exit 1; fi
    record="$(_mmry_cf_text_block '.closeOut.record')"
    [[ -z "$record" ]] || printf '%s\n\n' "$record"
    mmry_cf_say "$MMRY_CF_DEBRIEFED" "$MMRY_CF_ID"
}
