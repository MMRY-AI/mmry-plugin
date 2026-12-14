#!/usr/bin/env bash
# helper-gate.sh - the Formation helper-agent gate, for Claude Code's hooks (#35389).
#
# Registered in hooks/hooks.json with one plain argument, the formation-helper.sh action it opens:
#     SubagentStart   bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/helper-gate.sh" start
#     SubagentStop    bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/helper-gate.sh" stop
#     Stop            bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/helper-gate.sh" reconcile
#
# WHY IT IS A FILE (#35389). Until 2.23.0 these were three inline `sh -c '...' mmry-helper-gate
# "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-helper.sh" <action>` programs in hooks.json,
# which the Claude plugin directory blocks. This file is the same program.
#
# WHAT IT DOES (#34678). Helper agents are tracked only for a Formation member, so the gate first
# looks for a marker file in the temp folder (by CLAUDE_CODE_SESSION_ID, or any when there is no
# usable id) and exits 0 with no output when there is none:
#     start               the membership file .mmry-formation-<sid> (a helper starting is how the
#                         helpers file comes to exist, so start cannot wait for it). The scan skips
#                         the lock and marker files that share the prefix, as formation-gate.sh does.
#     stop, reconcile     the helpers file .mmry-helpers-<sid>
# Any other argument does nothing and exits 0. Only when the marker is there does it start
# formation-helper.sh, the plugin's own file beside this one, with the same action.
#
# set -euo pipefail, as every handler here carries (file-integrity.bats). It changes nothing: each
# test sits in an `if` or before `&&`, where a false result never ends the script, every variable
# read has a default, and every path that finds nothing ends in `exit 0`, as the inline program did.
set -euo pipefail

action="${1:-}"
case "$action" in
    start) kind="formation" ;;
    stop|reconcile) kind="helpers" ;;
    *) exit 0 ;;
esac

d="${TMPDIR:-/tmp}"
s="${CLAUDE_CODE_SESSION_ID:-}"
case "$s" in *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) s="" ;; esac
m=""
if [ -n "$s" ]; then
    if [ -f "$d/.mmry-$kind-$s" ]; then m=1; fi
else
    for f in "$d"/.mmry-"$kind"-*; do
        if [ "$kind" = "formation" ]; then
            case "${f##*/}" in
                .mmry-formation-cs-*) continue ;;
                .mmry-formation-poll-*) continue ;;
                .mmry-formation-handover-*) continue ;;
                .mmry-formation-renewed-*) continue ;;
            esac
        fi
        if [ -f "$f" ]; then m=1; break; fi
    done
fi
if [ -n "$m" ]; then
    h="${BASH_SOURCE[0]%/*}"
    [ "$h" = "${BASH_SOURCE[0]}" ] && h="."
    exec bash "$h/formation-helper.sh" "$action"
fi
exit 0
