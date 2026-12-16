#!/usr/bin/env bash
# formation-roster.sh - who is in this session's formation, and the id to address each of them by.
#
# WHY THIS EXISTS (#31045). A message can now be directed at ONE member, and the address is that
# member's roster entry id. Without a way to see the roster, a sender has no way to learn the id,
# and a feature nobody can invoke is a feature that shipped inert - which is exactly what happened
# to formation transmissions in v1.21, when the whole receiving half was delivered with no way to
# speak into it.
#
# THE ROSTER ENTRY, NOT THE SESSION STRING. A session id is secret-adjacent and a sender has no
# legitimate way to learn somebody else's, so it could never be the address. The roster entry is
# the formation's own identifier for one participation and is already visible to its members.
#
# LEAVING IS SHOWN, NOT HIDDEN. Since #31194 a session releases its place when it moves on, and a
# message cannot be directed at a member who has gone: the server refuses it. Showing who has left,
# rather than silently omitting them, is what makes that refusal legible instead of baffling.
#
# THIS DOES NOT FAIL OPEN. It runs because somebody asked and is waiting for an answer, so a
# failure is reported with the status that caused it, the same rule formation-list.sh follows.
#
# Usage: formation-roster.sh [formationId]
#        With no argument it reads this session's own formation from local state.
set -euo pipefail

HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh"
mmry_formation_command  # #34285: an upgrade refusal ends this command with its sentence, once
# shellcheck source=/dev/null
# #33847: the availability label, duration and footer, held once.
source "${HANDLER_DIR}/lib-formation-prompts.sh"
# #32010: with --coordination, the Teams with a seat at the Coordination Formation and their leads.
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-formation-table.sh"
mmry_cf_hand_over roster 0 "$@"

formation_id="${1:-}"

if [[ -z "$formation_id" ]]; then
    session_id="$(mmry_session_id)"  # #31143: the command runtime provides CLAUDE_CODE_SESSION_ID
    if [[ -z "$session_id" ]]; then
        echo "No session id is available and no formation id was given, so there is no roster to show."
        exit 1
    fi
    state="$(bash "${HANDLER_DIR}/formation-state.sh" get "$session_id" 2>/dev/null || true)"
    if [[ -z "$state" ]]; then
        echo "This session is not in a formation. Run $(mmry_host_formation_ref list) to see what is active, then $(mmry_host_formation_ref join "<id>")."
        exit 1
    fi
    formation_id="${state%% *}"
fi

if ! [[ "$formation_id" =~ ^[1-9][0-9]*$ ]]; then
    echo "A formation id is a positive whole number. Run $(mmry_host_formation_ref list) to see what is active."
    exit 1
fi

mmry_load_config || true

if ! command -v curl >/dev/null 2>&1; then
    echo "curl is not available, so the roster cannot be read."
    exit 1
fi

if ! mmry_get_formation "$formation_id"; then
    # #31195: a status is evidence about the server's answer, not about the state of the world.
    # HTTP 000 is the only status that proves nothing was reached, and mmry-client puts its
    # explanation in MMRY_RESPONSE, so that one is passed through as the unreachable case.
    if [[ "${MMRY_HTTP_CODE:-0}" == "000" ]]; then
        echo "Could not reach the service. ${MMRY_RESPONSE:-}"
    elif [[ "${MMRY_HTTP_CODE:-0}" == "404" ]]; then
        echo "Formation ${formation_id} was not found. Either it does not exist, it belongs to another account, or this session is not a current member of it."
    else
        echo "Could not read the roster for formation ${formation_id} (HTTP ${MMRY_HTTP_CODE:-0}). ${MMRY_RESPONSE:-}"
    fi
    exit 1
fi

# #33847: kept apart, because the read-status call below replaces MMRY_RESPONSE before the footer.
_mmry_roster_response="$MMRY_RESPONSE"

if [[ -z "${MMRY_JQ:-}" ]]; then
    # No safe way to read it, so hand over what came back rather than half-parsing it.
    echo "$MMRY_RESPONSE"
    exit 0
fi

printf 'Formation %s: %s\n\n' "$formation_id" \
    "$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.formation.objective // "(no objective)"' 2>/dev/null || printf '?')"

# The id first, because it is the thing the sender is here to get. Members who have left are listed
# last and marked, so "left" reads as a fact about the formation rather than as a missing row.
# #32270: a member somebody else took off is marked REMOVED, with who did it, because "has left"
# would say the member chose to go. A server too old to send removedByEmail shows "has left", which
# is still true.
# #31410: each member's NAME sits beside its member id ("  12  Shopware V1.5 PM #1  Lead"); a member
# with no name reads as its role and id ("  13  Wingman"). mmry_member_line is shared with the
# status view, so the two cannot describe a member differently.
# #32683: a member with no active work (no assignment, Done or Abandoned) carries idleSince from the
# service, and its line says since when. A server that does not send the field shows no mark.
# #33452: a member waiting on a permission prompt in its own window carries waitingSince (and the
# tool's bare name in waitingTool when its client knew it), and its line says so, so the lead knows
# to ask the person at that window. A server that does not send the fields shows no mark.
# #33847 (DD-191): each live member's availability, the word the service sends and how long it has
# held, from lib-formation-prompts.sh. A server that does not send it shows no mark.
# #34521 (DD-202): how long the member has been idle in this Formation, in total, as the service
# writes it (idleTotal, cmo-mmry's "idle for {duration} in total"), in brackets beside the marks above
# and before the availability, so the line still ends with its availability. The service sends null
# for a lead and for a member never idle, and nothing is shown then. It is the service's text, so its
# control characters are removed, and a value that is not text is not shown.
# #34088, #34089 (DD-203): the lead's state and each member's time since progress, in cmo-mmry's labels
# from lib-formation-prompts.sh, after the idle total and before the availability. A server that sends
# neither shows neither.
# #34466 (DD-205): the bracket is what the service derives, progressShown: Blocked, Done or Abandoned as
# the member reported it; otherwise working once MMRY AI has recorded activity from the member since its
# work was given, or not started if it has recorded none. The stored progress is unchanged and is not
# shown in its place. On a roster that carries progressShown on any member, a member whose value is null
# (a lead, a member that has left, an inactive account) shows no bracket. A roster with no progressShown
# anywhere, from an older service or one whose activity read is missing, reads exactly as before. The
# word is the service's text, so its control characters are removed, and a value that is not text is
# not shown.
# #34434 (DD-217): on the lead's own roster the service sends needsWake, true while that member's unread
# spell is open; the line then carries cmo-mmry's mark "needs a wake". No other value shows anything.
printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r "${MMRY_JQ_NAME_DEFS}${MMRY_JQ_AVAILABILITY_DEFS}${MMRY_JQ_PROGRESS_DEFS}"'
    (.members // [])
    | ([.[] | select((.progressShown | type) == "string")] | length > 0) as $shown
    | sort_by(.leftDate != null, .id)
    | .[]
    | (mmry_member_line
      + "  " + (.email // "?")
      + (if .assignment then "  - " + .assignment + mmry_work_suffix else "" end)
      + (if $shown then
            (if (.progressShown | type) == "string"
             then (.progressShown | gsub("[\u0000-\u001f\u007f-\u009f]"; "")) as $p
                  | (if $p != "" then "  [" + $p + "]" else "" end)
             else "" end)
         elif .progress then "  [" + (if .progress == "Assigned" then "not started" else .progress end) + "]"
         else "" end)
      + (if (.idleSince // null) != null and .leftDate == null
         then "  (no active assignment since " + ((.idleSince | tostring)[11:16]) + " UTC)" else "" end)
      + (if (.waitingSince // null) != null and .leftDate == null
         then "  (waiting on a permission prompt since " + ((.waitingSince | tostring)[11:16]) + " UTC"
              + (if (.waitingTool // null) != null then ", for " + (.waitingTool | tostring) else "" end) + ")"
         else "" end)
      + (if (.idleTotal | type) == "string"
         then (.idleTotal | gsub("[\u0000-\u001f\u007f-\u009f]"; "")) as $idle
              | (if $idle != "" then "  (" + $idle + ")" else "" end)
         else "" end)
      + (if .needsWake == true and .leftDate == null then "  (needs a wake)" else "" end)
      + mmry_lead_state_suffix
      + mmry_progress_suffix
      + mmry_availability_suffix
      + (if .leftDate == null then ""
         elif .removedByEmail then "   (removed by " + .removedByEmail + "; cannot be addressed)"
         elif .removedByUserId then "   (removed; cannot be addressed)"
         else "   (has left; cannot be addressed)" end)),
      mmry_work_lines
' 2>/dev/null || { echo "$MMRY_RESPONSE"; exit 0; }

# #34433 (DD-216): the open waits on the person, under cmo-mmry's A5 heading as A6 lines, only when one is
# open. A service that sends no `waits` shows nothing, and the roster reads as before.
_mmry_wait_lines="$(printf '%s' "$_mmry_roster_response" | "$MMRY_JQ" -r "${MMRY_JQ_WAIT_DEFS}"' mmry_wait_lines' 2>/dev/null | tr -d '\r' || true)"
if [[ -n "$_mmry_wait_lines" ]]; then
    printf '\n%s\n%s\n' "$MMRY_FORMATION_WAITS_HEADING" "$_mmry_wait_lines"
fi

# WHETHER WHAT THIS SESSION SENT HAS BEEN READ (#31721). A sender used to have no way to tell "I sent
# it" from "they have read it", and on 2026-10-04 that cost a formation an hour of unread questions
# and assignments. Each directed message this session sent is listed with whether its recipient
# has been shown it yet, newest first, read back from the service rather than remembered here.
#
# Supplementary to the roster, so it never stands in its way: if the service cannot answer, or is
# too old to have the route, the section is left out and the roster above stands on its own. An
# empty list prints nothing, because most sessions have sent no directed message.
_mmry_sender_sid="$(mmry_session_id 2>/dev/null || true)"
if [[ -n "$_mmry_sender_sid" ]] && mmry_get_formation_sent "$formation_id" "$_mmry_sender_sid" 2>/dev/null \
    && [[ "${MMRY_HTTP_CODE:-}" =~ ^2[0-9][0-9]$ ]]; then
    _mmry_sent_lines="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r '
        if type == "object" and .member == true and ((.messages // []) | length) > 0 then
            "Directed messages this session sent, newest first:",
            (.messages[]
             | "  to member " + (.recipientMemberId | tostring)
               + (if .recipientRole then " (" + .recipientRole + ")" else "" end)
               + "  " + (if .read == true then "READ " + ((.readDate // "") | tostring | .[0:19] | sub("T"; " ")) + " UTC"
                         else "NOT READ YET" end)
               + (if .recipientHasLeft == true then "  (has since left)" else "" end)
               + "  \"" + ((.preview // "") | tostring) + "\"")
        else empty end' 2>/dev/null || true)"
    if [[ -n "$_mmry_sent_lines" ]]; then
        # jq.exe on Windows writes CRLF; the CRs go so the lines read the same on every platform.
        printf '\n%s\n' "${_mmry_sent_lines//$'\r'/}"
        printf 'Read means it has been shown to that member: printed into their session, or attached to\n'
        printf 'one of their tool responses. Not read yet means they have not been shown it.\n'
    fi
fi

# THE RECIPIENT IS SPELLED DIFFERENTLY ON EACH HOST, AND THIS LINE USED TO GET IT WRONG
# (#31245, 2026-09-21).
#
# "--to <id>" is a CLAUDE CODE convention: the user types /mmry:formation say "..." --to 12 and
# commands/formation.md translates it into a positional argument before the script ever sees it.
# The script itself only ever took the id positionally.
#
# Codex has no commands, so the model runs the script directly, and this footer was handing it a
# flag the script refuses outright: "A recipient is a roster entry id, a positive whole number...
# Nothing was sent". Reproduced while testing delivery: the first send failed exactly this way.
#
# So the example matches the thing the reader will actually run.
if [[ "$(mmry_host)" == "codex" ]]; then
    _mmry_say_example='"..." <id>'
else
    _mmry_say_example='"..." --to <id>'
fi
printf '\nDirect a message at one of them with %s. Leave the id off\n' "$(mmry_host_formation_ref say "$_mmry_say_example")"
printf 'and the message goes to the whole formation.\n'
# #31046. The state in brackets is the last thing that member reported, and "not started" means
# nothing has been reported against work that WAS handed out, which is the thing worth noticing on
# this list. The full account, one section per member, is /mmry:formation report.
#
# THE LINE BREAKS ARE PART OF THE CLAUDE OUTPUT, NOT A DETAIL OF IT (#31245 QA round 6).
#
# The first cut of this derivation printed the same 199 bytes with the WRAP MOVED: it ended
# "...Abandoned>,\nand read the whole account with /mmry:formation report." where this footer has
# always read "...Abandoned>, and read the whole account\nwith /mmry:formation report." That is a
# change in what an existing Claude Code customer sees, which requirement 4 forbids - and the
# substring assertions meant to protect it could not see it, because every substring was still
# present in a different arrangement.
#
# The format strings below put the breaks back exactly where they were, and the Claude control in
# codex-formation-instructions.bats now compares the WHOLE footer byte for byte rather than
# hunting for three fragments inside it.
#
# #34466 (DD-205): under a roster that carries progressShown the bracket is no longer only what the
# member reported, so that sentence is replaced by cmo-mmry's approved footer (wording-34466-cmo.md item
# 2), with the line breaks as approved and the same two references per host. An older service keeps
# today's footer byte for byte, the same pattern as the availability footer below.
if [[ "$(printf '%s' "$_mmry_roster_response" | "$MMRY_JQ" -r '[(.members // [])[] | select((.progressShown | type) == "string")] | length > 0' 2>/dev/null | tr -d '\r')" == "true" ]]; then
    printf 'In brackets, working means MMRY AI has recorded activity from the member since its work was given,\n'
    printf 'and not started means it has recorded none. Blocked, Done and Abandoned are what the member\n'
    printf 'reported, and they always show. Messages count as activity, not as progress. Report your own with\n'
else
    printf 'The state in brackets is the last thing that member reported. Report your own with\n'
fi
printf '%s, and read the whole account\n' "$(mmry_host_formation_ref progress '<Accepted|Done|Blocked|Abandoned|Free>')"
printf 'with %s.\n' "$(mmry_host_formation_ref report)"
# #33847: what availability rests on, said once, and only under a roster that carries it.
if [[ "$(printf '%s' "$_mmry_roster_response" | "$MMRY_JQ" -r "${MMRY_JQ_AVAILABILITY_DEFS}"' mmry_roster_has_availability' 2>/dev/null | tr -d '\r')" == "true" ]]; then
    printf '%s\n' "$MMRY_FORMATION_AVAILABILITY_FOOTER"
fi
exit 0
