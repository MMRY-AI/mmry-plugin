#!/usr/bin/env bats
# directory-hook-commands-35389.bats - every Claude Code hook command is a form the Claude plugin
# directory can follow (#35389, requirement 3).
#
# The directory's pre-submission checklist (claude.com/docs/plugins/pre-submission-checklist,
# "Review what the plugin runs and connects to"): "In the command of a hook or an MCP server, write
# each path in full from ${CLAUDE_PLUGIN_ROOT}, with no other variable, command substitution,
# wildcard, or inline program". Any of those Blocks submission ("Command path can't be followed"),
# and a path outside the plugin folder Blocks too ("Command reaches above the plugin folder").
#
# So every command in hooks/hooks.json must be exactly:
#     bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/<file>.sh" [plain argument ...]
# where the file exists in the plugin and each argument is plain: letters, digits, dot, dash and
# underscore only. Nothing else: no other variable, no $( ) or backticks, no wildcard, no sh -c or
# bash -c program, no tilde, no "..".
#
# hooks/codex-hooks.json is NOT checked here: the Codex build is not listed through this directory
# and its hook file is deliberately unchanged by #35389.

load '../helpers/test-helper'

HOOKS_FILE=""

setup() {
    HOOKS_FILE="$PLUGIN_ROOT/hooks/hooks.json"
}

# The one allowed shape. Group 1 is the script's path below the plugin root.
SHAPE='^bash "\$\{CLAUDE_PLUGIN_ROOT\}/(hooks-handlers/[A-Za-z0-9_-]+\.sh)"( [A-Za-z0-9._-]+)*$'

# Checks every command in hooks file $1 against SHAPE, with $2 as the plugin root the scripts must
# exist in. Prints each offending command and returns 1 if there is one; returns 1 too if the file
# holds no command at all, so a parse that finds nothing cannot pass by checking nothing.
_check_hook_commands() {
    local file="$1" root="$2" cmd bad=0 n=0 rel
    while IFS= read -r cmd; do
        cmd="${cmd%$'\r'}"
        n=$((n + 1))
        if [[ "$cmd" =~ $SHAPE ]]; then
            rel="${BASH_REMATCH[1]}"
            if [[ ! -f "$root/$rel" ]]; then
                echo "names a script that is not in the plugin: $cmd"; bad=1
            fi
        else
            echo "not the directory's form: $cmd"; bad=1
        fi
        # Belt and braces for the forms the checklist names, in case SHAPE is ever loosened.
        local rest="${cmd#bash \"\$\{CLAUDE_PLUGIN_ROOT\}}"
        case "$rest" in
            *'$'*|*'`'*|*'*'*|*'?'*|*'['*|*'~'*|*'..'*|*' -c '*)
                echo "carries a variable, substitution, wildcard, tilde, .. or inline program: $cmd"; bad=1 ;;
        esac
    done < <(jq -r '.hooks[][]?.hooks[]? | .command' "$file")
    (( n > 0 )) || { echo "no hook commands found in $file"; return 1; }
    return "$bad"
}

@test "35389 R3: every hooks.json command is bash, a quoted \${CLAUDE_PLUGIN_ROOT} path to a plugin script, and plain arguments" {
    run _check_hook_commands "$HOOKS_FILE" "$PLUGIN_ROOT"
    [[ "$status" -eq 0 ]] || fail "$output"
}

@test "35389 R3: hooks.json has no reference to ~/.claude/mmry or any path outside the plugin" {
    run grep -nE '~/|\$HOME|\$\{HOME\}|\.claude/mmry' "$HOOKS_FILE"
    [[ "$status" -ne 0 ]] || fail "hooks.json still reaches outside the plugin: $output"
}

@test "35389 R3: hooks.json still registers on the same 10 events" {
    local events
    events="$(jq -r '.hooks | keys | sort | join(",")' "$HOOKS_FILE")"
    [[ "$events" == "Notification,PermissionRequest,PostToolUse,PreCompact,PreToolUse,SessionStart,Stop,SubagentStart,SubagentStop,UserPromptSubmit" ]] \
        || fail "events are: $events"
}

# ---- the check refuses each form the directory blocks (mutation) ---------------------------------

# Replaces the first command in a copy of hooks.json with $1 and expects the check to refuse it.
_refuses() {
    local mutated="$BATS_TEST_TMPDIR/hooks-mutated.json"
    jq --arg c "$1" '(first(.hooks[][]?.hooks[]?)).command = $c' "$HOOKS_FILE" > "$mutated"
    run _check_hook_commands "$mutated" "$PLUGIN_ROOT"
    [[ "$status" -ne 0 ]] || fail "the check accepted: $1"
    # It must refuse THIS command, not some other line of the file.
    [[ "$output" == *"$1"* ]] || fail "it refused, but not the mutated command: $output"
    local reason="${2:-}"
    [[ -n "$reason" ]] || reason="not the directory's form"
    [[ "$output" == *"$reason"* ]] || fail "it refused for another reason: $output"
}

@test "35389 R3 mutation: an inline sh -c program is refused" {
    _refuses "sh -c 'exit 0'"
}

@test "35389 R3 mutation: a bash -c program is refused" {
    _refuses 'bash -c "exit 0"'
}

@test "35389 R3 mutation: another variable is refused" {
    _refuses 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/session-init.sh" "${TMPDIR}"'
}

@test "35389 R3 mutation: a variable in front of the plugin root is refused" {
    _refuses 'bash "${HOME}/.claude/mmry/hooks-handlers/hook-guard.sh" stop-check'
}

@test "35389 R3 mutation: a tilde path is refused" {
    _refuses 'bash ~/.claude/mmry/hooks-handlers/hook-guard.sh stop-check'
}

@test "35389 R3 mutation: a .. path is refused" {
    _refuses 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/../../other/x.sh"'
}

@test "35389 R3 mutation: a wildcard is refused" {
    _refuses 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/session-init.sh" .mmry-*'
}

@test "35389 R3 mutation: a command substitution is refused" {
    _refuses 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/session-init.sh" $(id)'
}

@test "35389 R3 mutation: an unquoted plugin root is refused" {
    _refuses 'bash ${CLAUDE_PLUGIN_ROOT}/hooks-handlers/session-init.sh'
}

@test "35389 R3 mutation: a script that is not in the plugin is refused" {
    _refuses 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/no-such-handler.sh"' 'names a script that is not in the plugin'
}

@test "35389 R3 mutation: a shell operator after the script is refused" {
    _refuses 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/session-init.sh" || true'
}
