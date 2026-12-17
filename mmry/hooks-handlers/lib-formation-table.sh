#!/usr/bin/env bash
# lib-formation-table.sh - which Formation a command is for: this session's Team, or the Coordination
# Formation that Team holds a seat in (#32010, DD-235 in MMRY-AI/mmry).
#
# A command acts on the Team. --coordination makes it act on the Coordination Formation, and the only
# place that says which one is the service, asked every time: nothing local records a seat. When the
# answer is anything but "your Team is seated there and this session leads it", the command stops and
# says so. It NEVER falls back to the Team: a message meant for other Teams' leads would then reach
# everybody in this one, and the sender would believe the other leads had it.
#
# Source it after mmry-client.sh. Shared by every formation script that takes the flag; #32011's Codex
# tools use it too.
set -euo pipefail

_MMRY_CF_DIR="${BASH_SOURCE[0]%/*}"
[[ "$_MMRY_CF_DIR" == "${BASH_SOURCE[0]}" ]] && _MMRY_CF_DIR="."
# shellcheck source=/dev/null
source "${_MMRY_CF_DIR}/lib-wording-32010.sh"

# One sentence from lib-wording-32010.sh, with its values filled in, and a newline.
# Usage: mmry_cf_say TEMPLATE [value...]
mmry_cf_say() {
    local template="$1"; shift
    # shellcheck disable=SC2059  # the template is one of this plugin's own fixed sentences
    printf "${template}\n" "$@"
}

# Takes --coordination out of the arguments. Sets MMRY_CF_FLAG ("1" or empty) and the array
# MMRY_CF_ARGS (the rest, in order). With FIRST_IS_TEXT "1" the first argument is never read as the
# flag, so a message that is exactly that text is still sent as a message (as --confirm is, #34466).
# Usage: mmry_cf_take_flag FIRST_IS_TEXT "$@"; set -- ${MMRY_CF_ARGS[@]+"${MMRY_CF_ARGS[@]}"}
mmry_cf_take_flag() {
    local first_is_text="$1" arg n=0; shift
    MMRY_CF_FLAG=""; MMRY_CF_ARGS=()
    for arg in "$@"; do
        n=$(( n + 1 ))
        if [[ "$arg" == "--coordination" && ! ( "$first_is_text" == "1" && "$n" -eq 1 ) ]]; then
            MMRY_CF_FLAG=1
        else
            MMRY_CF_ARGS+=("$arg")
        fi
    done
}

# Hands a command over to its Coordination Formation form when --coordination was given, and does not
# return then. Without the flag it does nothing and the script carries on with its own arguments, as
# they were typed. Call it before the script reads anything of its own.
# Usage: mmry_cf_hand_over NAME FIRST_IS_TEXT "$@"
mmry_cf_hand_over() {
    local name="$1" first_is_text="$2"; shift 2
    mmry_cf_take_flag "$first_is_text" "$@"
    [[ -n "$MMRY_CF_FLAG" ]] || return 0
    # shellcheck source=/dev/null
    source "${_MMRY_CF_DIR}/lib-formation-table-commands.sh"
    mmry_cf_command "$name" ${MMRY_CF_ARGS[@]+"${MMRY_CF_ARGS[@]}"}
}

# For a command that has no meaning at a Coordination Formation: given the flag, it says so and ends
# the script before anything is read or sent.
# Usage: mmry_cf_team_only "$@"
mmry_cf_team_only() {
    local arg
    for arg in "$@"; do
        if [[ "$arg" == "--coordination" ]]; then
            mmry_cf_say "$MMRY_CF_TEAM_ONLY"
            exit 1
        fi
    done
}

# A formation command as this host spells it, with the flag. On Codex the flag is the tool's own
# argument, so it is a phrase rather than a dash option.
# Usage: mmry_cf_ref SUBCOMMAND [arguments before the flag]
mmry_cf_ref() {
    local sub="$1" rest="${2:-}"
    if [[ "$(mmry_host)" == "codex" ]]; then
        printf '%s with coordination true' "$(mmry_host_formation_ref "$sub")"
    else
        mmry_host_formation_ref "$sub" "${rest:+$rest }--coordination"
    fi
}

# The two sentences that name the flag itself, as this host takes it.
mmry_cf_use_note() {
    if [[ "$(mmry_host)" == "codex" ]]; then mmry_cf_say "$MMRY_CF_STARTED_USE_CODEX"; else mmry_cf_say "$MMRY_CF_STARTED_USE"; fi
}
mmry_cf_id_or_flag() {
    if [[ "$(mmry_host)" == "codex" ]]; then mmry_cf_say "$MMRY_CF_ID_OR_FLAG_CODEX"; else mmry_cf_say "$MMRY_CF_ID_OR_FLAG"; fi
}

# Text a member or the service wrote, on one line and safe for a terminal.
mmry_cf_clean() { mmry_text_clean_line "${1:-}" "${2:-500}"; }

# A field of the last answer, or nothing.
mmry_cf_field() {
    [[ -n "${MMRY_JQ:-}" && -n "${MMRY_RESPONSE:-}" ]] || return 0
    printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r "${MMRY_JQ_NAME_DEFS}${1} // empty" 2>/dev/null | tr -d '\r' || true
}

# " (name)" for the sentences that name a Team or a Formation beside its number, or nothing.
mmry_cf_named() {
    local name; name="$(mmry_cf_clean "${1:-}" 60)"
    [[ -z "$name" ]] || printf ' (%s)' "$name"
}

# What a request that did not succeed is told as. The service's own sentence is printed as sent when it
# refused (4xx); without one, only what the status proves. A 5xx, or no answer, may have come after
# the change was made, so it is said to be unconfirmed and never said to have changed nothing (#31195).
mmry_cf_refusal() {
    local code="${MMRY_HTTP_CODE:-000}" said=""
    case "$code" in
        4[0-9][0-9])
            said="$(mmry_cf_field '(if type == "object" then (.error // .message // (if (.errors | type) == "object" then ([.errors[] | if type == "array" then .[] else . end | strings] | join(" ")) else null end)) else null end)')"
            said="$(mmry_cf_clean "$said")"
            case "$said" in
                "Invalid request"|"Access denied"|"Resource not found"|"Not found") said="" ;;
            esac
            if [[ -n "$said" ]]; then printf '%s\n' "$said"; else mmry_cf_say "$MMRY_CF_REFUSED" "$code"; fi
            ;;
        *) mmry_cf_say "$MMRY_CF_NOT_CONFIRMED" "$code" ;;
    esac
}

# Finds the Coordination Formation this session's Team sits at. One request: the Team's own record.
# On success sets MMRY_CF_ID, MMRY_CF_SEAT and MMRY_CF_NAME (cleaned) and returns 0. Otherwise it has
# printed why, nothing has been sent, and it returns 1; the caller exits.
# Usage: mmry_formation_target TEAM_FORMATION_ID SESSION_ID
mmry_formation_target() {
    local team_id="$1" session_id="$2" fields=""
    MMRY_CF_ID=""; MMRY_CF_SEAT=""; MMRY_CF_NAME=""
    if ! mmry_get_formation "$team_id" "$session_id" || [[ -z "${MMRY_JQ:-}" ]]; then
        if [[ "${MMRY_HTTP_CODE:-}" == "404" ]]; then
            # The service's one answer for "no such Formation" and "this session is not in it".
            echo "Formation ${team_id} was not found. Either it does not exist, it belongs to another account, or this session is not a current member of it. Nothing was sent."
        else
            mmry_cf_say "$MMRY_CF_UNREAD" "${MMRY_HTTP_CODE:-000}"
        fi
        return 1
    fi
    # One pass: whether this session is a live Lead, then the seat. The roster carries a session id only
    # on the caller's own entries, so this can only ever find this session.
    fields="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg s "$session_id" "${MMRY_JQ_NAME_DEFS}"'
        def num: if type == "number" and . > 0 and . == floor then tostring else "-" end;
        if type == "object" and (.formation | type) == "object" then
            (if ([(.members // [])[] | select(.sessionId == $s and .leftDate == null
                  and ((.role // "") | ascii_downcase) == "lead")] | length) > 0 then "lead" else "other" end)
            + " " + (.formation.seatedInFormationId | num) + " " + (.formation.seatId | num)
            + " " + ((.formation.seatedInFormationName // "") | mmry_name_clean | mmry_u16cut(60))
        else empty end' 2>/dev/null | tr -d '\r' || true)"
    local standing="" id="" seat="" name=""
    read -r standing id seat name <<< "$fields" || true
    if [[ -z "$standing" ]]; then
        mmry_cf_say "$MMRY_CF_UNREAD" "${MMRY_HTTP_CODE:-000}"
        return 1
    fi
    if [[ "$standing" != "lead" ]]; then
        mmry_cf_say "$MMRY_CF_NOT_LEAD"
        return 1
    fi
    if ! [[ "$id" =~ ^[1-9][0-9]*$ && "$seat" =~ ^[1-9][0-9]*$ ]]; then
        mmry_cf_say "$MMRY_CF_NO_SEAT" "$(mmry_host_formation_ref seat '<id>')" "$(mmry_cf_ref start '"what it is for"')"
        return 1
    fi
    MMRY_CF_ID="$id"; MMRY_CF_SEAT="$seat"; MMRY_CF_NAME="$name"
    return 0
}

# A seat id given by the person, checked before anything is sent. Returns 1 having said so.
mmry_cf_seat_id_ok() {
    [[ "${1:-}" =~ ^[1-9][0-9]{0,9}$ ]] && return 0
    mmry_cf_say "$MMRY_CF_SEAT_ID" "$(mmry_cf_ref roster)"
    return 1
}
