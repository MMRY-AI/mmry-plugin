#!/usr/bin/env bash
# waiting-gate.sh - the Formation waiting gate, for Claude Code's SubagentStop hook (#35389).
#
# Registered in hooks/hooks.json, with no arguments:
#     SubagentStop    bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/waiting-gate.sh"
#
# WHY IT IS A FILE (#35389). Until 2.23.0 this was an inline `sh -c '...' mmry-waiting-gate
# "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-waiting.sh"` program in hooks.json, which the
# Claude plugin directory blocks. This file is the same program.
#
# WHAT IT DOES (#33900). A member waiting on a permission prompt has a .mmry-waiting-<sid> file in
# the temp folder. The gate looks for it (by CLAUDE_CODE_SESSION_ID, or any when there is no usable
# id) and exits 0 with no output when there is none. Only when it is there does it start
# formation-waiting.sh --answer-hook, the plugin's own file beside this one, which clears the
# waiting state once the prompt has been answered.
#
# set -euo pipefail, as every handler here carries (file-integrity.bats). It changes nothing: each
# test sits in an `if` or before `&&`, where a false result never ends the script, every variable
# read has a default, and every path that finds nothing ends in `exit 0`, as the inline program did.
set -euo pipefail

d="${TMPDIR:-/tmp}"
s="${CLAUDE_CODE_SESSION_ID:-}"
case "$s" in *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) s="" ;; esac
m=""
if [ -n "$s" ]; then
    if [ -f "$d/.mmry-waiting-$s" ]; then m=1; fi
else
    for f in "$d"/.mmry-waiting-*; do
        if [ -f "$f" ]; then m=1; break; fi
    done
fi
if [ -n "$m" ]; then
    h="${BASH_SOURCE[0]%/*}"
    [ "$h" = "${BASH_SOURCE[0]}" ] && h="."
    exec bash "$h/formation-waiting.sh" --answer-hook
fi
exit 0
