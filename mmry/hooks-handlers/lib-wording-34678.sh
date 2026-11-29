#!/usr/bin/env bash
# lib-wording-34678.sh - the new customer sentences of #34678 (DD-209 in MMRY-AI/mmry), each held once.
#
# TODO-CMO. Every value below is a DRAFT awaiting cmo-mmry (plans/MMRY/v1.39/wording-34678-for-cmo.md,
# items named beside each). The approved text replaces the value here, in one place, before the build
# ships; the command page, the Codex skill and the tests all read these names.
#
# The take confirmation itself is the server's (FormationHelperWork.TakeConfirmation in MMRY-AI/mmry): the
# plugin prints it verbatim from the take answer, so it has no copy here.

# W4 (TODO-CMO): the help line, on the command page (Claude Code) and in the Codex skill.
MMRY_QUEUE_HELPER_HELP='While your own work runs in a helper you started (a dispatched agent), you may take one more queued piece; you then hold two, and you report each to the lead when it finishes. A background shell command is not a helper.'

# W5 (TODO-CMO): the one line the hook prints when the server refuses the helper state, so a member is
# never left believing its helper was recorded. Printed on stderr; the hook still exits 0.
MMRY_QUEUE_HELPER_NOT_RECORDED='MMRY AI could not record that your helper is running, so queued work will not be offered to you until it is.'
