#!/usr/bin/env bash
# lib-formation-prompts.sh - the standing prompts a formation member is shown, held once (#32682).
#
# WHY THIS FILE EXISTS. On 2026-10-22, in the formation running the 1.30.1 release, a member
# recorded Done, sent its handover and left without saving anything to MMRY, and the person running
# the work had to ask whether its progress was saved. Only the lead's close-out saved anything, and
# that is the formation's account, not each member's own outcome.
#
# ONE TEXT, EVERY SURFACE. The prompt below is printed by formation-leave.sh on a completed leave
# and by formation-progress.sh when this session records its own Done or Abandoned, on Claude Code
# and on Codex (Codex runs the same scripts through its tool server). The connector holds the same
# literal in MMRY-AI/mmry src/Mnemo.Api/Services/FormationMemberPrompts.cs, and the command page and
# the Codex skill quote it. tests/structural/formation-save-outcome.bats pins every copy.
#
# ONLY THE SAVE ROUTE DIFFERS BY HOST, and it is derived, never spelled out here:
# mmry_host_command_ref save is /mmry:save on Claude Code and the mmry_plugin memory_save tool on
# Codex (codex-customer-strings.bats sweeps for a hand-written command).
#
# NOT A GATE AND NOT STORED (DD-156). Printing it makes no call and changes no exit code. It is
# shown every time, even to a member that has already saved: the plugin cannot see every save route
# a member has, and a prompt wrongly withheld loses the outcome, which is the defect this fixes. Its
# last sentence, which follows the save route, lets a member that has saved everything move on.
#
# ASCII, NO APOSTROPHES, as the report-to-lead rule (#31744): text that needs no escaping in any
# surface's literal is text that cannot drift by an escape.
#
# Other standing member prompts belong beside this one.
#
# set -euo pipefail is the repository convention for every script in this directory
# (file-integrity.bats); both handlers that source this already run under it.
set -euo pipefail

# The prompt is three sentences: the ask, the save route ("Use <route>."), then the skip sentence.
# The skip sentence is last, never before the route: a route that follows "skip this" reads as a
# contradiction.
MMRY_FORMATION_SAVE_OUTCOME_ASK="Save what you did before you go: tasks and their status, what shipped, handoffs, and where your notes are."
MMRY_FORMATION_SAVE_OUTCOME_SKIP="Skip this if you already saved it."

# Print the save prompt with this host's save route between the ask and the skip sentence, as one
# line. The route is derived from the host, then shortened on Codex to "the memory_save tool", the
# form Eric approved (#32682); the host reference says "the mmry_plugin memory_save tool".
mmry_formation_save_outcome_prompt() {
    local route=""
    if declare -F mmry_host_command_ref >/dev/null 2>&1; then
        route="$(mmry_host_command_ref save 2>/dev/null || true)"
    fi
    if [[ -n "$route" ]]; then
        route="${route/the mmry_plugin /the }"
        printf '%s Use %s. %s\n' "$MMRY_FORMATION_SAVE_OUTCOME_ASK" "$route" "$MMRY_FORMATION_SAVE_OUTCOME_SKIP"
    else
        printf '%s %s\n' "$MMRY_FORMATION_SAVE_OUTCOME_ASK" "$MMRY_FORMATION_SAVE_OUTCOME_SKIP"
    fi
}

# ---- Long work in the background, Claude Code members only (#34161) -------------------------------
# Held once. Printed by formation-join.sh at a Claude Code join and by formation-check.sh right after
# a delivered assignment notice. Wording approved by cmo-mmry 2026-11-23 (wording-34161-cmo.md).
MMRY_FORMATION_BACKGROUND_WORK="Run long commands and long delegated work in the background, so messages from your lead can reach you while that work runs instead of waiting until it ends."

# ---- Helper agents and the member's allowed commands, members only (#34519 R1) --------------------
# Printed by formation-join.sh after the member rule, by host. Wording approved by cmo-mmry 2026-11-23
# (wording-34519-cmo.md item 5). Claude Code takes only the first part: whether an approval given only
# for this session reaches a helper there is not yet measured (H1). Codex was measured: it does not.
MMRY_FORMATION_HELPERS_CLAUDE="Helper agents you start can run the commands you have allowed without asking."
MMRY_FORMATION_HELPERS_CODEX="Helper agents you start can run the commands you have allowed without asking, but a command you approved only for this session is not passed on, so add it to your allowed commands if your helpers need it."

# ---- Each member's availability on the roster (#33847, DD-191 in MMRY-AI/mmry) -------------------
#
# The service decides each member's state and when it began, from what MMRY AI has recorded, and
# sends the state as a plain word (availability) with its start (availabilitySince). The words are
# held once in the service (FormationAvailability); this file holds what the plugin adds around them:
# the label, the duration and the footer, each once. formation-roster.sh and formation-status.sh
# both read them from here. Cleared by cmo-mmry and approved by Eric, 2026-11-18.
#
# THE DURATION: under 60 minutes in minutes ("for 12 minutes"); from 60 minutes in hours and minutes
# ("for 1 hour", "for 2 hours 15 minutes"), singular units, no zero part (cmo-mmry follow-up,
# 2026-11-18, because the roster is often heard aloud). With no
# stored start, or under a minute, the state is shown alone ("Availability: unknown."), never
# "since unknown". A member that has left, a lead and a server that sends no availability show
# nothing, so an older server's roster reads exactly as before. A value that is not a short plain
# lowercase word is not shown at all. #34678: no punctuation is allowed, a comma included.
# cmo-mmry's Q1 word is "idle and ready with work in its helper" (no comma since 2026-11-29, because
# a state word must hold no comma), so the pattern is letters and spaces only.
#
# #34678: A MEMBER HOLDING TWO PIECES carries workLines, the service's own two lines (cmo-mmry's Q2,
# "Work: >>> ... <<<" and "In its helper: >>> ... <<<", already made line-safe there). mmry_work_lines
# prints each indented under the member, only for a live member, only for one or two strings with no
# control character; anything else, and a roster without it, reads exactly as before.
#
# NO strptime AND NO BACKSLASH. jq 1.6 on Windows has no strptime, so the start is turned into
# seconds by arithmetic; and a backslash in a jq program given on the command line is not reliable
# on Windows, where MSYS rewrites it before jq.exe sees it.
MMRY_FORMATION_AVAILABILITY_FOOTER="Availability is based on the activity MMRY AI has recorded for each member in this Formation. No recent activity means the member holds no work and has shown no activity for the quiet limit; MMRY AI cannot tell why."

MMRY_JQ_AVAILABILITY_DEFS='
def mmry_iso_epoch: tostring | .[0:19] as $s
    | if ($s | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$")) | not then null
      else ($s[0:4] | tonumber) as $y | ($s[5:7] | tonumber) as $mo | ($s[8:10] | tonumber) as $d
        | (if $mo <= 2 then $y - 1 else $y end) as $yy
        | (($yy / 400) | floor) as $era
        | ($yy - $era * 400) as $yoe
        | ((((153 * (if $mo > 2 then $mo - 3 else $mo + 9 end) + 2) / 5) | floor) + $d - 1) as $doy
        | ($yoe * 365 + (($yoe / 4) | floor) - (($yoe / 100) | floor) + $doy) as $doe
        | ($era * 146097 + $doe - 719468) * 86400
          + ($s[11:13] | tonumber) * 3600 + ($s[14:16] | tonumber) * 60 + ($s[17:19] | tonumber)
      end;
def mmry_unit($n; $one; $many): ($n | tostring) + " " + (if $n == 1 then $one else $many end);
def mmry_duration_words: ((. / 60) | floor) as $h | (. - $h * 60) as $mm
    | if $h == 0 then mmry_unit($mm; "minute"; "minutes")
      elif $mm == 0 then mmry_unit($h; "hour"; "hours")
      else mmry_unit($h; "hour"; "hours") + " " + mmry_unit($mm; "minute"; "minutes") end;
def mmry_availability_word:
    if .leftDate != null then null
    elif ((.availability // null) | type) != "string" then null
    elif (.availability | test("^[a-z][a-z ]{0,39}$")) then .availability
    else null end;
def mmry_availability_suffix:
    mmry_availability_word as $w
    | if $w == null then ""
      else ((.availabilitySince // null) | if . == null then null else mmry_iso_epoch end) as $t
        | (if $t == null then null else (((now - $t) / 60) | floor) end) as $m
        # 34465 (DD-218): cmo-mmry H15, on hold beside the word while the lead holds the helpers of the
        # member (heldSince set), as in Availability: working, on hold, for 3 minutes. The same text as
        # MMRY_HOLD_ROSTER_SUFFIX below; formation-agent-hold.bats AH-38 pins it. The 1E refinement:
        # a held member that is idle and ready reads "idle, on hold", because a held member is not
        # offered queued work, so "ready" would mislead (AH-42). Every other word keeps itself.
        | ((.heldSince // null) != null) as $held
        | "  Availability: "
          + (if $held and $w == "idle and ready" then "idle" else $w end)
          + (if $held then ", on hold" else "" end)
          + (if $m == null or $m < 1 then "" else ", for " + ($m | mmry_duration_words) end)
          + "."
      end;
def mmry_work_lines:
    if .leftDate == null and ((.workLines // null) | type) == "array"
       and ((.workLines | length) as $n | $n >= 1 and $n <= 2)
       and ([.workLines[] | type == "string" and (explode | all(.[]; . >= 32 and (. < 127 or . > 159)))] | all)
    then (.workLines[] | "    " + .)
    else empty end;
def mmry_roster_has_availability: [(.members // [])[] | mmry_availability_word | select(. != null)] | length > 0;
'

# ---- Work waiting on the person (#34433, DD-216 in MMRY-AI/mmry) ------------------------------------------
#
# The service sends the open waits on GET /api/formations/{id} as `waits`, oldest first, each with number,
# raisedByMemberId, raisedByName, need, raisedAt, waitedMinutes, waited and workId. The roster lists them
# under cmo-mmry's A5 heading as A6 lines, and the person's view (formation-status.sh) under A9, or A10 when
# none is open. The line is composed here once, so the roster and the person's view cannot differ.
#
# THE NEED IS MEMBER-TYPED TEXT. The service cleans it before it is stored; it is cleaned again here, by
# codepoint (C0, DEL, C1, U+2028 and U+2029 become a space), so a need can never add a line or move the
# cursor. By codepoint and with no backslash, for jq.exe on Windows (see the note above).
#
# The availability word for a member with an open wait is never held here: the roster prints the word
# the service sends (W-15).
MMRY_FORMATION_WAITS_HEADING="Waiting on you:"
MMRY_FORMATION_PERSON_VIEW_HEADING="Waiting on you in this Formation:"
MMRY_FORMATION_PERSON_VIEW_NONE="Nothing in this Formation is waiting on you."

MMRY_JQ_WAIT_DEFS='
def mmry_wait_clean: tostring | explode
    | map(if . < 32 or . == 127 or (. >= 128 and . <= 159) or . == 8232 or . == 8233 then 32 else . end)
    | implode | sub("^ +"; "") | sub(" +$"; "");
def mmry_wait_number: if type == "number" and . >= 1 and . == floor then tostring else null end;
def mmry_wait_line:
    (.number | mmry_wait_number) as $n
    | (.raisedByMemberId | mmry_wait_number) as $m
    | if $n == null or $m == null then empty
      else "Member " + $m
           + (((.raisedByName // "") | mmry_wait_clean) as $name | if $name != "" then " >>> " + $name + " <<<" else "" end)
           + ": needs >>> " + ((.need // "") | mmry_wait_clean) + " <<< for " + ((.waited // "") | mmry_wait_clean)
           + " (wait " + $n + ")"
      end;
def mmry_wait_lines: (.waits // []) | if type == "array" then .[] | select(type == "object") | mmry_wait_line else empty end;
def mmry_wait_need($n): [(.waits // []) | if type == "array" then .[] else empty end
    | select(type == "object" and ((.number | mmry_wait_number) == $n)) | (.need // "") | mmry_wait_clean][0] // "";
'

# ---- The lead's state and each member's time since progress (#34088, #34089, DD-203 in MMRY-AI/mmry) --
#
# The service decides both and sends them on each roster row: leadState ("quiet", "waiting" or "left",
# on the lead's own row only; null while the lead is active) with leadStateMinutes for quiet, and
# minutesSinceProgress (whole minutes, or null for a member with no assignment). The plugin shows them
# in cmo-mmry's labels (wording-34088-34089-cmo.md A4 and B4), each in brackets, on the roster line and
# the status line, before the availability:
#   quiet for {minutes}      waiting on approval      left
#   last progress {minutes} ago                      no assignment (no figure, never zero)
# A row that does not carry a field shows nothing for it, so an older server's roster and status read
# exactly as before. A value that is not one the service sends is not shown. A member that has left
# shows no progress label (the roster already says it has left).
MMRY_JQ_PROGRESS_DEFS='
def mmry_minutes_words($n): ($n | tostring) + (if $n == 1 then " minute" else " minutes" end);
def mmry_whole_minutes: type == "number" and . >= 0 and . == floor;
def mmry_lead_state_suffix:
    (.leadState // null) as $s
    | (.leadStateMinutes // null) as $m
    | if $s == "quiet" and ($m | mmry_whole_minutes) then "  (quiet for " + mmry_minutes_words($m) + ")"
      elif $s == "waiting" then "  (waiting on approval)"
      elif $s == "left" then "  (left)"
      else "" end;
# #34682: the number of the current work of the member, as the service returns it (workNo), or null when it
# returns none: an older service reads exactly as before. A positive whole number only.
def mmry_work_no: (.workNo // null) | if type == "number" and . >= 1 and . == floor then . else null end;
# cmo-mmry K6: " (work {n})" after the assignment on the roster line, for a member holding work.
def mmry_work_suffix: if mmry_work_no != null then " (work " + (mmry_work_no | tostring) + ")" else "" end;
def mmry_progress_suffix:
    if (has("minutesSinceProgress") | not) or .leftDate != null then ""
    elif .minutesSinceProgress == null then "  (no assignment)"
    elif .minutesSinceProgress == 0 then "  (last progress less than a minute ago)"
    elif (.minutesSinceProgress | mmry_whole_minutes) then "  (last progress " + mmry_minutes_words(.minutesSinceProgress) + " ago)"
    else "" end;
'

# ---- #34465 (DD-218 in MMRY-AI/mmry): HOLDING THE HELPER AGENTS A MEMBER STARTED ------------------
#
# cmo-mmry's lines H1 to H16 (v1.39/wording-drafts-queue-cmo.md, section 34465), held once, byte for
# byte. formation-hold.sh prints them, the command page and the Codex skill quote the help lines, and
# tests/handlers/formation-agent-hold.bats pins every one. H12 and H13 are FIXED NOTICE TEXT: the
# service writes them (sql/lib/Migration115.ps1 in MMRY-AI/mmry) and formation-check.sh recognises
# them only as the service's own line directed to this session, never in a member's message.
#
# Shape (b), wait-while-held, is the Claude Code behaviour: H5 and H6. Shape (a), refuse-every-call,
# uses H5a and H6a, and is chosen on Codex only, by MMRY_HOLD_CODEX_MODE in formation-hold.sh, once the
# Codex probe (v1.39/codex-probe-34465-E.md) has measured which shape Codex supports.
MMRY_HOLD_HELP_HOLD="Pause the helper agents you started. They take no further action until you resume them."
MMRY_HOLD_HELP_RESUME="Let your paused helper agents continue."
MMRY_HOLD_HELP_STOP="Stop the helper agents you started, then show what is still running."
MMRY_HOLD_HELD="Held. Your helper agents take no further action until you resume them. You can keep working yourself."
MMRY_HOLD_RESUMED="Resumed. Your helper agents can continue."
MMRY_HOLD_RESUMED_A="Resumed. Helpers still running can continue. Any that ended while held have to be started again."
# H20 (cmo-mmry, v1.39/wording-34465-hold-cmo.md, QA finding R3-1): printed by resume instead of H5 or
# H5a when the hold is the lead's (marker owner lead; both takes H20b below). The marker is left as it is.
MMRY_HOLD_RESUMED_LEAD_KEEPS="The lead put you on hold, so the hold stays until the lead lifts it. Nothing was changed."
# H20b (cmo-mmry, round 6): printed by resume instead of H20 when the owner is both (the lead holds it
# and so does the member). The marker stays as it is. Same on Claude Code and Codex.
MMRY_HOLD_RESUMED_BOTH_KEEPS="The lead put you on hold, so the hold stays until the lead lifts it. Your own hold stays too, so resume again after the lead lifts it. Nothing was changed."
# H22 (cmo-mmry, round 6): printed by formation-check.sh after the server's HOLD LIFTED notice (H13) only
# when the marker goes from both to self, because H13's "can continue" is then untrue. The resume
# command sits between prefix and suffix, from mmry_host_formation_ref resume, so each host gets its own.
MMRY_HOLD_LIFTED_OWN_PREFIX="Your own hold is still on, so your helper agents stay paused until you resume them with "
MMRY_HOLD_LIFTED_OWN_SUFFIX="."
MMRY_HOLD_REFUSAL="This step was not run because the member that started you has paused its helpers. Wait, and try again after the pause is lifted."
MMRY_HOLD_REFUSAL_A="This step was not run because the member that started you has paused its helpers. Stop here and report what you have done so far."
# H7: {list} is the running entries of the Stop payload's background_tasks, joined with ", ".
MMRY_HOLD_STILL_RUNNING_PREFIX="Your helper agents were asked to stop. Still running: "
MMRY_HOLD_NONE_RUNNING="None of your helper agents are running."
MMRY_HOLD_CANNOT_STOP="Your helper agents could not be stopped from here. Type /tasks in this window to stop them."
# H9-Codex (1E), printed after H4 by stop-agents on Codex until the probe measures how Codex stops
# sub-agents (M6). It names the limit, as Seat E's J-019@codex line requires.
MMRY_HOLD_CODEX_CANNOT_STOP="MMRY AI cannot stop your helper agents from here in Codex. Stop any that should not finish in the Codex window."
MMRY_HOLD_HELP_LEAD_HOLD="Put a member's helper agents on hold until you lift it. Only the lead can."
MMRY_HOLD_HELP_LEAD_LIFT="Lift the hold so that member's helper agents can continue."
# H11: {member} is the member's cleaned display name, or "Member <id>" when it has none. The held line is
# cmo-mmry's F5 (v1.39/wording-34465-hold-cmo.md): it says only what the lead's side knows, since the
# member's plugin applies the hold on its next check. The lifted line is unchanged.
MMRY_HOLD_LEAD_HELD_SUFFIX=" is on hold until you lift it. It is told on its next check, and the roster shows it as on hold."
MMRY_HOLD_LEAD_LIFTED_PREFIX="Hold lifted. "
MMRY_HOLD_LEAD_LIFTED_SUFFIX="'s helper agents can continue."
# H17 (1E): a lift when the member is not held (the service answers outcome NotHeld), instead of H11's
# lifted line. {member} as in H11.
MMRY_HOLD_LEAD_NOT_HELD_SUFFIX=" is not on hold, so there was nothing to lift."
MMRY_HOLD_NOTICE_HOLD="HOLD. The lead has paused your helper agents. They take no further action until the lead lifts the hold. Carry on with your own work and report to the lead."
MMRY_HOLD_NOTICE_LIFT="HOLD LIFTED. The lead has lifted the hold. Your helper agents can continue."
MMRY_HOLD_NOT_LEAD="Only the lead of this Formation, from its own session, can hold a member. Nothing was changed."
MMRY_HOLD_ROSTER_SUFFIX="on hold"

# NOT CMO COPY YET (handback-34465-A-leadhold.md lists it for cmo-mmry): the instruction stop-agents
# gives the MEMBER'S MODEL on Claude Code. It names the tool, never says anything has stopped, and
# hands over H9 for the case it cannot act on. The person sees H7, H8 or H9 when the turn ends.
MMRY_HOLD_STOP_INSTRUCTION="Your helper agents are on hold. Now stop each helper agent you started that is still running, with the TaskStop tool. If you have no TaskStop tool, do not say they stopped; tell the person: ${MMRY_HOLD_CANNOT_STOP} What is still running is shown when this turn ends."
