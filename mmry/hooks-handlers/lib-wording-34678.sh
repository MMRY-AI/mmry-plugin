#!/usr/bin/env bash
# lib-wording-34678.sh - the new customer sentences of #34678 (DD-209 in MMRY-AI/mmry), each held once.
#
# APPROVED BY cmo-mmry (plans/MMRY/v1.39/wording-34678-approved.md), byte for byte. The command page, the
# Codex skill, the handlers and the tests all read these names.
#
# The take confirmation itself is the server's (Q3, FormationHelperWork in MMRY-AI/mmry): the plugin
# prints it verbatim from the take answer, so it has no copy here. The busy sentences (W8) are the
# server's too; the copy below is only the fallback when a busy answer carries no readable sentence.

# The repository convention (structural/file-integrity.bats); every file that sources this one runs it.
set -euo pipefail

# The help line (the CMO's help-page sentence for formation-queue), on the command page (Claude Code)
# and in the Codex skill. TODO: Codex SubagentStart probe (booked with Eric) decides whether 'and Codex'
# joins this line (the CMO's {CODEX: and Codex} placeholder, left out until then).
MMRY_QUEUE_HELPER_HELP='A member whose work is running in a helper agent can also be offered one more piece on its next check. It then holds two: one in its helper and one of its own. Work started as a background command, rather than a helper agent, does not count. This works in Claude Code and Codex. In Codex, the offer reaches the member with its next message after its own turn ends, and if its helper is partway through a long command at that moment, the piece can be taken once the helper moves on to its next step. In a connected assistant, a member whose work runs in a helper is not offered another piece yet.'

# W5: the one line the hook prints when the server refuses the helper state, so a member is never left
# believing its helper was recorded. Printed on stderr; the hook still exits 0.
MMRY_QUEUE_HELPER_NOT_KEPT='MMRY AI could not record that your helper is running. Until it can, you are offered queued work only after you finish your current work.'

# W8 (report): printed when a progress report is still refused as busy after one retry, so a Done is
# never lost silently. The server's own sentence is printed when it sends one.
MMRY_PROGRESS_BUSY='This Formation is busy, so the report was not recorded. Try again.'

# G's design point 4: a Free report while the member's only open work runs in its helper. Nothing is
# sent. A member with no work at all keeps MMRY_FORMATION_FREE_NONE.
MMRY_FORMATION_FREE_HELPER='Your work is running in your helper, so you are already free for another piece. Nothing was changed.'
