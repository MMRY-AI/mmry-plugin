#!/usr/bin/env bash
# lib-wording-32010.sh - every new customer sentence of #32010 (DD-235 in MMRY-AI/mmry), held once.
#
# DRAFT WORDING. NOT YET CLEARED BY cmo-mmry. The list for clearing is
# plans/MMRY/v1.42/32010/wording-list-32010.md, numbered C1 onward as below; a cleared sentence
# replaces the draft here and nowhere else, because the handlers and the tests all read these names.
#
# The service's own sentences are printed as the service sends them and have no copy here.
#
# %s marks what is filled in. Every template is printed with printf by the script that uses it, and
# every filled value is a number, a command as this host spells it, or text already cleaned.

# The repository convention (structural/file-integrity.bats); every file that sources this one runs it.
set -euo pipefail

# ---- Delivery (formation-check.sh) ----
# C1, C2: the marker in front of a line addressed to the Team's seat, and the note under a delivery that
# holds a line from a Coordination Formation. The last part differs by host, because each is told what
# it can do.
MMRY_CF_DIRECTED='DIRECTED TO YOUR TEAM: '
MMRY_CF_PEERS='A line marked [Coordination] came from the Coordination Formation where your Team holds a seat. Whoever speaks there leads another Team: a peer, not your lead. A line marked DIRECTED TO YOUR TEAM was sent to your Team alone.'
MMRY_CF_PEERS_CLAUDE='To answer there, add --coordination to the command. Without it, your message goes to your own Team.'
MMRY_CF_PEERS_CODEX='To answer there, set coordination to true on the tool you call. Without it, your message goes to your own Team.'
# C3, C4: a long backlog arrives in parts.
MMRY_CF_MORE_ONE='1 more message from the Coordination Formation is waiting. It arrives at your next check.'
MMRY_CF_MORE='%s more messages from the Coordination Formation are waiting. They arrive in order, at your next checks.'

# ---- Finding the Coordination Formation (lib-formation-table.sh) ----
# C5 to C7: the three ways a command that names the Coordination Formation stops. Nothing is sent in any.
MMRY_CF_NO_SEAT='Your Team does not hold a seat in a Coordination Formation, so nothing was sent. To take a seat, run %s. To start a Coordination Formation, run %s.'
MMRY_CF_NOT_LEAD='Only a lead of your Team can take a seat in a Coordination Formation or speak there. Nothing was sent. Ask your lead.'
MMRY_CF_UNREAD='MMRY AI could not find out which Coordination Formation your Team sits in (HTTP %s), so nothing was sent. Try again shortly.'

# ---- Commands that do not work there ----
# C8: leave, remove, queue, hold, wait, idle-limit, progress-limit, and --work on a progress report.
MMRY_CF_TEAM_ONLY='That is not available in a Coordination Formation. Use it in your own Team. Nothing was changed.'
# C9, C10
MMRY_CF_ASSIGN_WORK_ONLY='In a Coordination Formation you can give a Team its work, but not a role or a name. Nothing was sent.'
MMRY_CF_NO_FREE='Free is not used in a Coordination Formation, because it has no queued work to offer. Report Done instead. Nothing was sent.'
# C11, C12
MMRY_CF_SEAT_ID='A seat id is a positive whole number, shown by %s. Nothing was sent.'
MMRY_CF_ID_OR_FLAG='Give a Formation id or --coordination, not both.'

# ---- No answer, or an answer with no sentence of its own ----
# C13, C14
MMRY_CF_NOT_CONFIRMED='MMRY AI did not confirm this (HTTP %s), so treat it as not done. Try again shortly.'
MMRY_CF_REFUSED='MMRY AI refused this (HTTP %s), and nothing was changed.'

# ---- start --coordination ----
# C15 to C20
MMRY_CF_STARTED='Started Coordination Formation %s: %s'
MMRY_CF_STARTED_SEAT='Your Team, Formation %s, holds seat %s in it.'
MMRY_CF_STARTED_TEAM='This session was not in a Formation, so MMRY AI also started a Team for it: Formation %s. You are its lead. Your other sessions join it with %s.'
MMRY_CF_STARTED_INVITE='To bring in another Team, its lead runs %s.'
MMRY_CF_STARTED_USE='Messages from the Coordination Formation arrive here beside your Team'"'"'s own. A command acts on your Team unless you add --coordination.'
MMRY_CF_STARTED_OLDER='No Coordination Formation was started, because the MMRY AI service does not offer them yet. It started an ordinary Formation instead, %s, with you as its lead.'
MMRY_CF_STARTED_UNREAD='The Coordination Formation may have been started, but the answer could not be read. Run %s to see it.'

# ---- seat and unseat ----
# C21 to C25
MMRY_CF_SEAT_USAGE='Which Coordination Formation? Usage: %s. Run %s to see what is active.'
MMRY_CF_SEAT_NO_TEAM='This session is not in a Formation. A Team takes the seat, so start a Team first with %s.'
MMRY_CF_SEATED='Your Team, Formation %s, now holds seat %s in Coordination Formation %s%s.'
MMRY_CF_SEATED_HISTORY='What was already said there to everyone arrives here next, oldest first.'
MMRY_CF_UNSEATED='Your Team gave up seat %s in Coordination Formation %s%s. Its messages no longer arrive here. Your Team itself is unchanged.'

# ---- say ----
# C26, C27
MMRY_CF_SAID_ALL='Sent to Coordination Formation %s. The leads of the Teams there see it after their next tool call.'
MMRY_CF_SAID_SEAT='Sent to seat %s in Coordination Formation %s, and to no other Team. The leads of that Team see it after their next tool call.'

# ---- assign and progress ----
# C28 to C30
MMRY_CF_ASSIGNED='Seat %s%s in Coordination Formation %s is now working on: %s.'
MMRY_CF_ASSIGNED_TOLD='The leads of that Team see it after their next tool call. No other Team was told.'
MMRY_CF_PROGRESS='Seat %s%s in Coordination Formation %s is now recorded as %s. The Teams there are told.'

# ---- claim ----
# C31 to C35
MMRY_CF_CLAIMED='Declared %s :: %s for your Team in Coordination Formation %s.'
MMRY_CF_CLAIMED_ALREADY='Already declared: %s :: %s for your Team in Coordination Formation %s. Nobody was told, because nothing changed.'
MMRY_CF_CLAIM_CLEAR='No other Team has declared an overlapping area.'
MMRY_CF_CLAIM_OVERLAP='This overlaps what these Teams have declared. Nothing is blocked; agree who takes it:'
MMRY_CF_CLAIMS_NONE='No declared areas came back for Coordination Formation %s.'
MMRY_CF_CLAIMS_HEAD='Declared areas in Coordination Formation %s:'
MMRY_CF_CLAIM_RELEASED='Released area %s in Coordination Formation %s.'
MMRY_CF_CLAIM_ID='Which area? A claim id is a positive whole number from %s. Nothing was released.'

# ---- roster, status, list and debrief ----
# C36 to C42
MMRY_CF_ROSTER_HEAD='Coordination Formation %s: %s'
MMRY_CF_ROSTER_SEATS='Teams with a seat:'
MMRY_CF_ROSTER_LEFT='Teams that gave up their seat:'
MMRY_CF_ROSTER_SAY='Send a message to one Team with %s. Leave the seat id off and every Team there gets it.'
MMRY_CF_STATUS='Your Team, Formation %s, holds seat %s in Coordination Formation %s: %s'
MMRY_CF_LIST_NOTE='A Coordination Formation is not joined. A Team takes a seat in it: its lead runs %s.'
MMRY_CF_DEBRIEFED='Coordination Formation %s is closed out, and its summary is saved. Your Team carries on as before.'
MMRY_CF_DEBRIEF_CLOSED='Coordination Formation %s is not active, so there is nothing to close out.'
