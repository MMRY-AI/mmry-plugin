#!/usr/bin/env bash
# lib-wording-32010.sh - every new customer sentence of #32010 (DD-235 in MMRY-AI/mmry), held once.
#
# APPROVED BY cmo-mmry, 2026-12-16, word for word: plans/MMRY/v1.42/32010/wording-32010-cmo.md. The row
# numbers below are that file's. A changed sentence is changed here and nowhere else, because the
# handlers and the tests all read these names.
#
# The service's own sentences are printed as the service sends them and have no copy here.
#
# %s marks what is filled in. Every template is printed with printf by the script that uses it, and
# every filled value is a number, a command as this host spells it, or text already cleaned.
# Every sentence ties a seat to a Team or a Coordination Formation, because a customer who pays by the
# user seat could otherwise read it as one on the bill.

# The repository convention (structural/file-integrity.bats); every file that sources this one runs it.
set -euo pipefail

# ---- Delivery (formation-check.sh), rows 1 to 6 ----
# Row 1 begins with the words DIRECTED TO YOU. Anything that looks for the Team's own marker must look
# for it with its colon, or it matches this one too.
MMRY_CF_DIRECTED='DIRECTED TO YOUR TEAM: '
MMRY_CF_PEERS='A line marked [Coordination] came from the Coordination Formation where your Team holds a seat. The leads who speak there are your peers, not your lead. A line marked DIRECTED TO YOUR TEAM went only to your Team'"'"'s leads.'
MMRY_CF_PEERS_CLAUDE='To answer there, add --coordination to the command. Without it, your message goes to your own Team.'
MMRY_CF_PEERS_CODEX='To answer there, set coordination to true on the tool you call. Without it, your message goes to your own Team.'
MMRY_CF_MORE_ONE='1 more message from the Coordination Formation is waiting. It arrives on its own as you keep working.'
MMRY_CF_MORE='%s more messages from the Coordination Formation are waiting. They arrive on their own, oldest first, as you keep working.'

# ---- Finding the Coordination Formation (lib-formation-table.sh), rows 7 to 9 ----
# The three ways a command that names the Coordination Formation stops. Nothing is sent in any.
MMRY_CF_NO_SEAT='Your Team does not hold a seat in a Coordination Formation, so nothing was sent. A lead of your Team can take a seat for it with %s, or start a Coordination Formation with %s.'
MMRY_CF_NOT_LEAD='Only a lead of your Team can take a seat for it in a Coordination Formation or take part there. Nothing was sent. Ask your lead to do it.'
MMRY_CF_UNREAD='MMRY AI could not check which Coordination Formation your Team holds a seat in (HTTP %s), so nothing was sent. Try again shortly.'

# ---- Commands that do not work there, rows 10 to 14 ----
# Row 10: remove, queue, hold, resume, stop-agents, wait, idle-limit, progress-limit, and --work.
MMRY_CF_TEAM_ONLY='That is not available in a Coordination Formation, and nothing was changed. It works only in your own Team.'
# leave has its own (the file's note 1): an assistant asked to leave the Coordination Formation must not
# be sent to the command that would take the session out of its Team.
MMRY_CF_LEAVE='A Team does not leave a Coordination Formation. It gives up its seat with %s. Nothing was changed.'
MMRY_CF_ASSIGN_WORK_ONLY='In a Coordination Formation you can give a Team its work, but not a role or a name. Nothing was sent.'
MMRY_CF_NO_FREE='Free is not used in a Coordination Formation, because there is no queued work there to offer. Nothing was sent. If your Team'"'"'s work is finished, report Done.'
MMRY_CF_SEAT_ID='Give the Team'"'"'s seat id, a positive whole number shown by %s. Nothing was sent.'
MMRY_CF_ID_OR_FLAG='Give a Formation id or --coordination, not both.'
MMRY_CF_ID_OR_FLAG_CODEX='Give a Formation id or set coordination to true, not both.'

# ---- No answer, or an answer with no sentence of its own, rows 15 and 16 ----
MMRY_CF_NOT_CONFIRMED='MMRY AI did not confirm this (HTTP %s), so do not count it as done. Check before you try again.'
MMRY_CF_REFUSED='MMRY AI refused this (HTTP %s), and nothing was changed.'

# ---- start --coordination, rows 17 to 23 ----
MMRY_CF_STARTED='Started Coordination Formation %s: %s'
MMRY_CF_STARTED_SEAT='Your Team, Formation %s, holds seat %s in it.'
# Row 19 is withdrawn: starting is always two steps (Eric, 2026-12-16), so MMRY AI never makes a Team here.
# Row 52, "Added after Eric's design approval": a session in no Formation, refused before anything is sent,
# and the words for the service's start_your_formation_first. %s is the command that starts a Team.
MMRY_CF_START_NO_TEAM='This session is not in a Formation. Only a Team can start a Coordination Formation, so start a Team first with %s, then start the Coordination Formation from it. Nothing was created.'
MMRY_CF_STARTED_INVITE='To bring in another Team, its lead runs %s.'
MMRY_CF_STARTED_USE='Messages from the Coordination Formation arrive here beside your Team'"'"'s own. A command acts on your Team unless you add --coordination.'
MMRY_CF_STARTED_USE_CODEX='Messages from the Coordination Formation arrive here beside your Team'"'"'s own. A tool acts on your Team unless you set coordination to true.'
MMRY_CF_STARTED_OLDER='No Coordination Formation was started, because the MMRY AI service does not offer them yet. An ordinary Formation, %s, was started instead, with this session as its lead.'
MMRY_CF_STARTED_UNREAD='The Coordination Formation may have been started, but the answer could not be read. Run %s to check before you start another.'

# ---- seat and unseat, rows 24 to 28 ----
MMRY_CF_SEAT_USAGE='Which Coordination Formation? Usage: %s. Run %s to see what is active.'
MMRY_CF_SEAT_NO_TEAM='This session is not in a Formation. Only a Team can take a seat in a Coordination Formation, so start a Team first with %s.'
MMRY_CF_SEATED='Your Team, Formation %s, now holds seat %s in Coordination Formation %s%s.'
MMRY_CF_SEATED_HISTORY='Any messages already sent there to every Team arrive here next, oldest first.'
MMRY_CF_UNSEATED='Your Team gave up seat %s in Coordination Formation %s%s. Messages from there no longer arrive here. Your Team itself is unchanged.'

# ---- say, rows 29 and 30 ----
MMRY_CF_SAID_ALL='Sent to Coordination Formation %s. The leads of the Teams there see it after their next tool call.'
MMRY_CF_SAID_SEAT='Sent to seat %s in Coordination Formation %s, and to no other Team. The leads of that Team see it after their next tool call.'

# ---- assign and progress, rows 31 to 33 ----
# Row 32 only when the work CHANGED (the file's note 4): the service tells the seat nothing otherwise.
MMRY_CF_ASSIGNED='Seat %s%s in Coordination Formation %s now has this work: %s.'
MMRY_CF_ASSIGNED_TOLD='The leads of that Team see it after their next tool call. No other Team was told.'
MMRY_CF_PROGRESS='Seat %s%s in Coordination Formation %s is now recorded as %s. The leads of the Teams there are told.'

# ---- claim, rows 34 to 41 ----
MMRY_CF_CLAIMED='Declared %s :: %s for your Team in Coordination Formation %s.'
MMRY_CF_CLAIMED_ALREADY='Already declared: %s :: %s for your Team in Coordination Formation %s. Nobody was told, because nothing changed.'
MMRY_CF_CLAIM_CLEAR='No other Team there has declared an overlapping area.'
MMRY_CF_CLAIM_OVERLAP='Nothing is blocked, but agree with these Teams who takes it. Each has declared an area that overlaps yours:'
MMRY_CF_CLAIMS_NONE='No declared areas came back for Coordination Formation %s.'
MMRY_CF_CLAIMS_HEAD='Declared areas in Coordination Formation %s:'
MMRY_CF_CLAIM_RELEASED='Released area %s in Coordination Formation %s.'
MMRY_CF_CLAIM_ID='Which area? A claim id is a positive whole number from %s. Nothing was released.'

# ---- roster, status, list and debrief, rows 42 to 49 ----
MMRY_CF_ROSTER_HEAD='Coordination Formation %s: %s'
MMRY_CF_ROSTER_SEATS='Teams with a seat:'
MMRY_CF_ROSTER_LEFT='Teams whose seat has ended:'
# Rows 50 and 51, "Added after the privacy ruling": the roster prints no email for anybody. A lead with no
# display name is named by its Team; the creator, when the service names one, by display name or row 51b.
MMRY_CF_LEAD_OF='Lead of %s'
MMRY_CF_ROSTER_CREATOR='Started by %s, who can see this roster and close out the Coordination Formation even when their Team has no seat in it.'
MMRY_CF_ROSTER_CREATOR_NAMELESS='Started by a person with no display name, who can see this roster and close out the Coordination Formation even when their Team has no seat in it.'
MMRY_CF_ROSTER_SAY='To send a message to one Team, run %s. Leave out the seat id to send it to every Team there.'
MMRY_CF_STATUS='Your Team, Formation %s, holds seat %s in Coordination Formation %s: %s'
MMRY_CF_LIST_NOTE='Sessions do not join a Coordination Formation. A Team takes a seat in it: its lead runs %s.'
MMRY_CF_DEBRIEFED='Coordination Formation %s is closed out, and its summary is saved. Your Team carries on as before.'
MMRY_CF_DEBRIEF_CLOSED='Coordination Formation %s is not active, so there is nothing to close out.'
# Contract 1.7 section 9 (the closer's summary is saved as typed): 32005 wording R2-5, cmo-mmry, word for
# word. Printed before the summary is sent, and only for a Coordination Formation's debrief.
MMRY_CF_DEBRIEF_SAVED_AS_TYPED='The summary you write is saved, exactly as you type it, in the close-out record, and everyone who can read that record will see it. Leave out anything private, such as email addresses.'
