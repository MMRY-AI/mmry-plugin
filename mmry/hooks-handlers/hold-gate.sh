#!/usr/bin/env bash
# hold-gate.sh - the Formation hold gate, for Claude Code's hooks (#35389).
#
# Registered in hooks/hooks.json with one plain argument, the formation-hold.sh mode it opens:
#     SessionStart startup|resume|clear   bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/hold-gate.sh" --session-start
#     Stop                                bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/hold-gate.sh" --stop-report
#     PreToolUse                          bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/hold-gate.sh" --gate
#
# WHY IT IS A FILE (#35389). Until 2.23.0 these were three inline `sh -c '...' mmry-hold-gate
# "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-hold.sh"` programs in hooks.json, which the
# Claude plugin directory blocks (inline program, other variables, wildcards). This file is the
# same program; each mode looks for exactly the marker files its inline version looked for.
#
# WHAT IT DOES (#34465). A session is held only after a Formation lead holds it, so the gate first
# looks for this session's hold markers in the temp folder (by CLAUDE_CODE_SESSION_ID, or any when
# there is no usable id) and exits 0 with no output when there are none. Only a held session starts
# formation-hold.sh, the plugin's own file beside this one:
#     --session-start   .mmry-hold-<sid> or .mmry-holdstop-<sid>
#     --stop-report     .mmry-holdstop-<sid>
#     --gate            .mmry-hold-<sid>
# Any other argument does nothing and exits 0.
#
# set -euo pipefail, as every handler here carries (file-integrity.bats). It changes nothing: each
# test sits in an `if` or before `&&`, where a false result never ends the script, every variable
# read has a default, and every path that finds nothing ends in `exit 0`, as the inline program did.
set -euo pipefail

mode="${1:-}"
case "$mode" in
    --session-start) kinds="hold holdstop" ;;
    --stop-report) kinds="holdstop" ;;
    --gate) kinds="hold" ;;
    *) exit 0 ;;
esac

d="${TMPDIR:-/tmp}"
s="${CLAUDE_CODE_SESSION_ID:-}"
case "$s" in *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) s="" ;; esac
m=""
for k in $kinds; do
    if [ -n "$s" ]; then
        if [ -f "$d/.mmry-$k-$s" ]; then m=1; fi
    else
        for f in "$d"/.mmry-"$k"-*; do
            if [ -f "$f" ]; then m=1; break; fi
        done
    fi
    if [ -n "$m" ]; then break; fi
done
if [ -n "$m" ]; then
    h="${BASH_SOURCE[0]%/*}"
    [ "$h" = "${BASH_SOURCE[0]}" ] && h="."
    exec bash "$h/formation-hold.sh" "$mode"
fi
exit 0
