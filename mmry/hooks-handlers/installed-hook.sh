#!/usr/bin/env bash
# installed-hook.sh - runs a handler from the installed copy through its guard, for Claude Code's
# save-reminder hooks (#35389).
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
#   - The guard and the handlers are the INSTALLED copy in ~/.claude/mmry, which session-init.sh
#     copies from this plugin at every session start and self-update.sh refreshes. When that copy is
#     missing (before the first session start, or after the uninstall script removed it) the hook is
#     quiet and exits 0, as before. hooks-registered-delivery.bats TC4 pins this.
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

g="${HOME:-}/.claude/mmry/hooks-handlers/hook-guard.sh"
[ -f "$g" ] || exit 0
rc=0
bash "$g" "$handler" || rc=$?
[ "$handler" = "precompact-check" ] && exit 0
[ "$rc" -eq 2 ] && exit 2
exit 0
