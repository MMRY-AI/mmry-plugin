#!/usr/bin/env bash
# formation-gate.sh - the Formation membership gate, for Claude Code's hooks (#35389).
#
# Registered in hooks/hooks.json on SessionStart (startup|resume|clear|fork, and compact),
# UserPromptSubmit, PostToolUse and Stop, naming the handler it guards:
#     bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-gate.sh" formation-check
# The argument keeps every registration findable by the handler's name, as the inline gate was.
# Any other argument does nothing and exits 0.
#
# WHY IT IS A FILE (#35389). Until 2.23.0 this program was written inline in hooks.json as
# `sh -c '...'`. The Claude plugin directory blocks a hook command that holds an inline program,
# a variable other than ${CLAUDE_PLUGIN_ROOT}, a wildcard, or a path outside the plugin folder,
# and the inline gate had all four. This file is that program, line for line, so the behaviour
# is the same; only where it is written has changed.
#
# WHAT IT DOES (#31746, #31844). Nearly every session is in no Formation, so the first thing the
# check does is look for this session's membership file, .mmry-formation-<session id>, in the temp
# folder, and exit 0 with no output when there is none: before any library is sourced, before the
# payload is read, before any further program starts. Claude Code gives every hook the session id
# in CLAUDE_CODE_SESSION_ID; with no usable id it falls back to scanning for any membership file,
# skipping the lock and marker files that share the prefix. The scan and the id test are the ones
# formation-state.sh writes against.
#
# WHAT IT RUNS WHEN THE SESSION IS IN A FORMATION: the installed copy's hook-guard.sh, exactly as
# the inline gate did. ~/.claude/mmry is the copy session-init.sh makes of this plugin's own
# scripts at every session start (and self-update.sh refreshes). hook-guard.sh there runs
# formation-check.sh in its own shell, which only works when the guard sits beside the handler
# (#31976), and is quiet when the copy is missing, as after an uninstall. Running it from here
# keeps all of that unchanged. The path is the installed copy's, not this folder's, on purpose:
# see the #35389 handback for why the purpose of the installed copy was kept.
#
# set -euo pipefail, as every handler here carries (file-integrity.bats). It changes nothing: each
# test sits in an `if` or before `&&`, where a false result never ends the script, every variable
# read has a default, and every path that finds nothing ends in `exit 0`, as the inline program did.
set -euo pipefail

[ "${1:-}" = "formation-check" ] || exit 0

d="${TMPDIR:-/tmp}"
s="${CLAUDE_CODE_SESSION_ID:-}"
case "$s" in *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) s="" ;; esac
m=""
if [ -n "$s" ]; then
    if [ -f "$d/.mmry-formation-$s" ]; then m=1; fi
else
    for f in "$d"/.mmry-formation-*; do
        case "${f##*/}" in
            .mmry-formation-cs-*) continue ;;
            .mmry-formation-poll-*) continue ;;
            .mmry-formation-handover-*) continue ;;
            .mmry-formation-renewed-*) continue ;;
        esac
        if [ -f "$f" ]; then m=1; break; fi
    done
fi
if [ -n "$m" ]; then
    if [ -f "${HOME:-}/.claude/mmry/hooks-handlers/hook-guard.sh" ]; then
        exec bash "${HOME:-}/.claude/mmry/hooks-handlers/hook-guard.sh" formation-check
    fi
fi
exit 0
