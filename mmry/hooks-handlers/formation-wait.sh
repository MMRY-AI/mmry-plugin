#!/usr/bin/env bash
# formation-wait.sh - mark work as waiting on the person, and clear the mark (#34433, DD-216 in MMRY-AI/mmry).
#
# A member, or the lead, says what it needs from the person (an answer, a file, a sign-in), and its work is
# shown as waiting on the person. The roster lists every open wait under "Waiting on you:", the lead sees each
# one when it checks in, and the member is shown as free for other work (the queue offers it nothing; the lead
# assigns it by hand). When what was needed arrives, the member that set it or the lead clears it by number.
#
# WHO MAY DO WHAT IS THE SERVER'S DECISION, and so is the need's length: the server cleans the need and owns
# the 500-character limit (G's early review item 7, Seat C's call). This script cleans and sends, and keeps no
# count of its own, so 500 letters of any script pass whole. It refuses only a need with nothing left after
# cleaning, with the server's own R3, before asking.
#
# THIS DOES NOT FAIL OPEN (formation-remove.sh's rule): a refusal prints the server's sentence, as sent, on
# one line, and exits non-zero.
#
# Every customer string is cmo-mmry's APPROVED set, byte for byte (v1.39/wording-drafts-34433-cmo.md): A1 and A2
# the help, A3 and A4 the answers, A13 a malformed clear, R3 an empty need. R1 to R4 come from the server.
#
# Usage: formation-wait.sh "<what is needed>"
#        formation-wait.sh clear <number>
#        formation-wait.sh help
set -euo pipefail

HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh"
mmry_formation_command  # #34285: an upgrade refusal (R5) ends this command with its sentence, once
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-prompts.sh"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-table.sh"
mmry_cf_team_only "$@"  # #32010

# cmo-mmry A1 and A2 (the help text), A13 (a malformed clear) and R3 (an empty need).
WAIT_A1_TEXT='Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait.'
WAIT_A2_TEXT='Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster.'
WAIT_A13="wait clear needs the wait's number, shown on the roster beside each wait. Nothing was changed."
WAIT_R3='Say what you need from the person in 1 to 500 characters. Nothing was recorded.'

help_lines() {
    printf '%s: %s\n' "$(mmry_host_formation_ref wait '"<what is needed>"')" "$WAIT_A1_TEXT"
    printf '%s: %s\n' "$(mmry_host_formation_ref wait 'clear <number>')" "$WAIT_A2_TEXT"
}

# The need, cleaned as the server cleans it: line breaks and the Unicode line and paragraph separators and NEL
# become a space, every other control character (C0, DEL, C1) goes, and the ends are trimmed. Byte-wise under
# the C locale, so a multibyte letter passes through untouched and nothing is counted.
clean_need() {
    printf '%s' "$1" \
        | LC_ALL=C tr '\n\r\t\v\f' '     ' \
        | LC_ALL=C tr -d '\000-\010\013\016-\037\177' \
        | LC_ALL=C sed -e $'s/\xe2\x80\xa8/ /g' -e $'s/\xe2\x80\xa9/ /g' -e $'s/\xc2\x85/ /g' -e $'s/\xc2[\x80-\x9f]//g' \
        | LC_ALL=C sed -e 's/^ *//' -e 's/ *$//'
}

# A server sentence, printed on one line: control characters removed, line breaks become spaces.
one_line() { printf '%s' "$1" | LC_ALL=C tr '\n\r\t' '   ' | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed -e $'s/\xc2[\x80-\x9f]//g'; }

verb="${1:-}"
# No arguments at all is a request for the help (exit 1, nothing was asked); an empty or blank argument is an
# empty need, refused with R3 below (W-04).
if (( $# == 0 )); then
    help_lines
    exit 1
fi
case "$verb" in
    help|--help|-h) help_lines; exit 0 ;;
esac

wait_no=""
need=""
if [[ "$verb" == "clear" ]]; then
    wait_no="${2:-}"
    if (( $# != 2 )) || ! [[ "$wait_no" =~ ^[1-9][0-9]{0,17}$ ]]; then
        # cmo-mmry A13: what is wrong first, then the usage (34682's K11 pattern). Asks nothing.
        printf '%s\n' "$WAIT_A13"
        printf 'Usage: %s\n' "$(mmry_host_formation_ref wait 'clear <number>')"
        exit 1
    fi
else
    need="$(clean_need "$*")"
    if [[ -z "$need" ]]; then
        printf '%s\n' "$WAIT_R3"
        exit 1
    fi
fi

session_id="$(mmry_session_id)"
state=""
if [[ -n "$session_id" ]]; then
    state="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
fi
if [[ -z "$state" ]]; then
    echo "This session is not in a formation. Run $(mmry_host_formation_ref list) to see what is active, then $(mmry_host_formation_ref join "<id>")."
    exit 1
fi
formation_id="${state%% *}"
if ! [[ "$formation_id" =~ ^[0-9]+$ ]]; then
    echo "The local formation state is not a number, so it cannot be trusted. Run $(mmry_host_formation_ref leave) and join again."
    exit 1
fi

mmry_load_config || true

field() { printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r "$1 // empty" 2>/dev/null | tr -d '\r' || true; }

if [[ "$verb" == "clear" ]]; then
    # The DELETE answers 204 with no body, so the need A4 quotes is read from the roster first (W-06). A failed
    # read only leaves the need unknown; the clear is still sent, and the server decides.
    cleared_need=""
    if mmry_get_formation "$formation_id" 2>/dev/null && [[ -n "${MMRY_JQ:-}" ]]; then
        cleared_need="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg n "$wait_no" "${MMRY_JQ_WAIT_DEFS}"' mmry_wait_need($n)' 2>/dev/null | tr -d '\r' || true)"
    fi
    mmry_clear_formation_person_wait "$formation_id" "$session_id" "$wait_no" && ok=1 || ok=0
else
    mmry_add_formation_person_wait "$formation_id" "$session_id" "$need" && ok=1 || ok=0
fi

if (( ok == 0 )); then
    code="${MMRY_HTTP_CODE:-0}"
    server_said=""
    if [[ -n "${MMRY_RESPONSE:-}" && -n "${MMRY_JQ:-}" ]]; then
        server_said="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.error // .message // empty' 2>/dev/null || true)"
    fi
    case "$code" in
        # R1, R2, R3 and R4: the server's own sentence, as sent (W-08), on one line (W-09).
        400|403|409) printf '%s\n' "$(one_line "${server_said:-${MMRY_RESPONSE:-}}")" ;;
        # R6: the existing not-found answer of the Formation commands (formation-queue.sh).
        404) echo "Formation ${formation_id} no longer exists, or it belongs to another account. Nothing was changed." ;;
        # cmo-mmry ask 2, confirmed as is: formation-idle-limit.sh's pattern, with the roster as the place to check.
        *)   echo "MMRY AI did not answer (HTTP ${code}), so nothing is confirmed. Run $(mmry_host_formation_ref roster) to check before trying again." ;;
    esac
    exit 1
fi

if [[ "$verb" == "clear" ]]; then
    # cmo-mmry A4.
    # Ask 3: the short form whenever the need is unknown or empty, so ">>>  <<<" never prints.
    if [[ -z "${cleared_need//[[:space:]]/}" ]]; then
        printf 'Cleared. Wait %s on the person is closed.\n' "$wait_no"
    else
        printf 'Cleared. Wait %s on the person for >>> %s <<< is closed.\n' "$wait_no" "$cleared_need"
    fi
    exit 0
fi

number="$(field '.number')"
said_need="$(clean_need "$(field '.need')")"
[[ -n "$said_need" ]] || said_need="$need"
# cmo-mmry A3, with the wait's number from the 201.
printf 'Recorded as wait %s. Every member of this Formation and the person who started it can see that you are waiting on >>> %s <<<. You are shown as free for other work, so the lead can give you something else.\n' \
    "${number%.0}" "$said_need"
exit 0
