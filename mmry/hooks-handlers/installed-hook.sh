#!/usr/bin/env bash
# installed-hook.sh - runs a save-reminder handler through its guard, for Claude Code's hooks
# (#35389). Both the guard and the handler are the plugin's own, in this folder (#35389 R3); the
# file keeps its name so the registrations, and every test that finds them, are unchanged.
#
# Registered in hooks/hooks.json as:
#     Stop                       bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/installed-hook.sh" hook-guard.sh stop-check
#     PreCompact                 bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/installed-hook.sh" hook-guard.sh precompact-check
#     PostToolUse ExitPlanMode   bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/installed-hook.sh" hook-guard.sh plan-accepted-check
# The first argument names the guard and is the only one accepted (hook-guard.sh); the second is
# the handler the guard runs.
#
# WHY IT IS A FILE (#35389). Until 2.23.0 these were inline programs in hooks.json:
#     bash -c "[ -f ~/.claude/mmry/hooks-handlers/hook-guard.sh ] || exit 0; bash ~/.claude/mmry/hooks-handlers/hook-guard.sh stop-check; [ \$? -eq 2 ] && exit 2; exit 0"
#     bash -c "[ -f ~/.claude/mmry/hooks-handlers/hook-guard.sh ] && bash ~/.claude/mmry/hooks-handlers/hook-guard.sh precompact-check || true"
# The Claude plugin directory blocks a hook command holding an inline program or a path outside the
# plugin folder. The command now names only this file, inside the plugin, with plain arguments, and
# this file does what those programs did:
#
#   - The guard and the handlers are the PLUGIN's own, beside this file (#35389 R3: every background
#     step uses only files inside the plugin). Until the R3 correction they were the installed copy
#     that session-init.sh makes in ~/.claude/mmry from this folder at every session start, normally
#     the same release; self-update.sh refreshes this folder too. When the guard is missing here the
#     hook is quiet and exits 0. hooks-registered-delivery.bats TC4 pins this.
#   - stop-check and plan-accepted-check: exit 2 passes through, so a handler that delivers by exit 2
#     still reaches the model (#34973); any other result, including a broken handler, is exit 0 and
#     never becomes a block.
#   - precompact-check: always exit 0. Exit 2 at PreCompact blocks compaction and reaches no model,
#     so this registration never blocks (#34973).
#
# set -euo pipefail, as every handler here carries (file-integrity.bats). The handler's exit status is
# read with `|| rc=$?`, so a failing handler never ends this script early; it is mapped below.
set -euo pipefail

guard="${1:-}"
handler="${2:-}"
[ "$guard" = "hook-guard.sh" ] || exit 0
case "$handler" in
    stop-check|plan-accepted-check|precompact-check) ;;
    *) exit 0 ;;
esac

h="${BASH_SOURCE[0]%/*}"
[ "$h" = "${BASH_SOURCE[0]}" ] && h="."
g="$h/hook-guard.sh"
[ -f "$g" ] || exit 0
rc=0
bash "$g" "$handler" beside || rc=$?
[ "$handler" = "precompact-check" ] && exit 0
[ "$rc" -eq 2 ] && exit 2
exit 0
