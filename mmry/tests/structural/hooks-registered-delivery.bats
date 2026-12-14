#!/usr/bin/env bats
# hooks-registered-delivery.bats - the save reminders reach the assistant AS REGISTERED (#34973).
#
# (#35312: stop-check.sh now delivers as Stop additionalContext on stdout with exit 0; TC1 below pins
# that the registration carries it through. plan-accepted-check.sh still uses exit 2.)
#
# WHY THIS FILE EXISTS. stop-check.sh and plan-accepted-check.sh deliver to the model by writing their
# directive to stderr and exiting 2: on exit 2 Claude Code hands a Stop or PostToolUse hook's stderr to
# the model, and on exit 0 it only records it in the session log. Their tests ran the HANDLERS directly
# and saw exit 2, while hooks.json wrapped each one in
#     bash -c "[ -f ~/.claude/mmry/hooks-handlers/hook-guard.sh ] && bash ... stop-check || true"
# and `|| true` turned the 2 into 0. Every reminder since #30642 was logged and none reached the model
# (1,169 on one machine, R:\Intranet\ClaudeAI\plans\MMRY\v1.39\evidence\stop-hook-diagnosis-A.md).
#
# So these tests never type a command. They read each registration's command string out of hooks.json
# and run it the way Claude Code does, `bash -c "<command>"`, with HOME pointing at a private home whose
# ~/.claude/mmry/hooks-handlers holds this branch's handlers, a private TMPDIR, and the event's payload
# on stdin. A registration that swallows the exit code fails here whatever its handler does.
#
# PRECOMPACT IS DELIBERATELY NOT A DELIVERY HOOK. Claude Code's hook reference (code.claude.com/docs/en/
# hooks, PreCompact): "Exit with code 2 to block compaction. For a manual /compact, the stderr message is
# shown to the user", and when compaction is recovering from a context-limit error "the underlying error
# surfaces and the current request fails". Exit 2 there gives the model nothing and can fail a request,
# so precompact-check keeps its swallowing registration and this file pins that it stays non-blocking.

load '../helpers/test-helper'

HOOKS_FILE=""

setup() {
    HOOKS_FILE="$PLUGIN_ROOT/hooks/hooks.json"
    REG_HOME="$TEST_TMPDIR/reg-home"
    REG_TMP="$TEST_TMPDIR/reg-tmp"
    mkdir -p "$REG_HOME/.claude/mmry/hooks-handlers" "$REG_TMP"
    cp "$PLUGIN_ROOT"/hooks-handlers/*.sh "$REG_HOME/.claude/mmry/hooks-handlers/"
    # #35389 R3: the registrations run the plugin's own guard and handlers from ${CLAUDE_PLUGIN_ROOT}.
    # A private copy of the plugin's handlers stands in for it, so a test can replace a handler or
    # remove the guard without touching the checkout.
    REG_ROOT="$TEST_TMPDIR/reg-plugin"
    mkdir -p "$REG_ROOT/hooks-handlers"
    cp "$PLUGIN_ROOT"/hooks-handlers/*.sh "$REG_ROOT/hooks-handlers/"
    export CLAUDE_PLUGIN_ROOT="$REG_ROOT"
    unset CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID CODEX_SESSION_ID MMRY_HOST MMRY_HOOK_LAUNCH_SECS
}

# The one registration whose command runs hook-guard.sh for handler $2, in event $1. Fails unless there
# is exactly one, so a renamed or duplicated registration cannot pass by testing nothing.
_registered_cmd() {
    local n
    n="$(jq -r --arg ev "$1" --arg h "hook-guard.sh $2" \
        '[.hooks[$ev][]?.hooks[]? | select(.command | contains($h))] | length' "$HOOKS_FILE")"
    [[ "$n" == "1" ]] || { echo "expected 1 $1 registration running $2, found $n" >&2; return 1; }
    jq -r --arg ev "$1" --arg h "hook-guard.sh $2" \
        '.hooks[$ev][]?.hooks[]? | select(.command | contains($h)) | .command' "$HOOKS_FILE"
}

# Claude Code's payloads, the fields that matter.
_payload() {
    case "$1" in
        Stop)        printf '{"session_id":"bats-34973","hook_event_name":"Stop","stop_hook_active":false}' ;;
        PreCompact)  printf '{"session_id":"bats-34973","hook_event_name":"PreCompact","trigger":"manual"}' ;;
        PostToolUse) printf '{"session_id":"bats-34973","hook_event_name":"PostToolUse","tool_name":"ExitPlanMode","tool_input":{}}' ;;
    esac
}

# Runs the registered command for event $1 / handler $2 as Claude Code would. Sets RC, OUT, ERR.
_fire() {
    local cmd
    cmd="$(_registered_cmd "$1" "$2")" || return 1
    _payload "$1" > "$TEST_TMPDIR/payload.json"
    RC=0
    HOME="$REG_HOME" TMPDIR="$REG_TMP" bash -c "$cmd" < "$TEST_TMPDIR/payload.json" \
        > "$TEST_TMPDIR/out" 2> "$TEST_TMPDIR/err" || RC=$?
    OUT="$(cat "$TEST_TMPDIR/out")"
    ERR="$(cat "$TEST_TMPDIR/err")"
}

# ---- the reminders reach the model --------------------------------------------------------------

@test "34973 TC1: the Stop registration, run as registered, delivers the save directive (#35312: Stop additionalContext on stdout, exit 0)" {
    # #35312 moved the Stop reminder off exit 2, which Claude Code records as a hook error ("stop hook
    # problem"), onto Stop hookSpecificOutput.additionalContext with exit 0, which reaches the model and
    # raises nothing (measured on 2.1.337, plans/MMRY/v1.40/35312/measurement-35312-N.md). The point of
    # this file stands: the registered command, not only the handler, must carry it through.
    _fire Stop stop-check || return 1
    [[ "$RC" -eq 0 ]] || { echo "registered Stop command exited $RC, not 0. stdout: $OUT stderr: $ERR"; return 1; }
    [[ -z "$ERR" ]] || { echo "stderr is not empty: $ERR"; return 1; }
    jq -e '.hookSpecificOutput.hookEventName == "Stop"
           and (.hookSpecificOutput.additionalContext | startswith("Save what is new since the last memory"))' \
        <<<"$OUT" >/dev/null 2>&1 || { echo "the registered command's stdout is not the directive as Stop additionalContext: $OUT"; return 1; }
}

@test "34973 TC2: the ExitPlanMode registration, run as registered, exits 2 with the plan directive on stderr" {
    _fire PostToolUse plan-accepted-check || return 1
    [[ "$RC" -eq 2 ]] || { echo "registered PostToolUse command exited $RC, not 2. stderr: $ERR"; return 1; }
    [[ "$ERR" == *'You just accepted an implementation plan'* ]] || { echo "no directive on stderr: $ERR"; return 1; }
    [[ -z "$OUT" ]] || { echo "stdout is not empty: $OUT"; return 1; }
}

@test "34973: the PreCompact registration stays non-blocking (exit 2 there blocks compaction and reaches no model)" {
    # The handler alone exits 2; the registration must not, or every compaction is blocked once.
    _payload PreCompact > "$TEST_TMPDIR/pc.json"
    local hrc=0
    mkdir -p "$REG_TMP/direct"
    HOME="$REG_HOME" TMPDIR="$REG_TMP/direct" bash "$REG_HOME/.claude/mmry/hooks-handlers/precompact-check.sh" \
        < "$TEST_TMPDIR/pc.json" >/dev/null 2>&1 || hrc=$?
    [[ "$hrc" -eq 2 ]] || { echo "premise: precompact-check alone exited $hrc, not 2"; return 1; }
    _fire PreCompact precompact-check || return 1
    [[ "$RC" -eq 0 ]] || { echo "the PreCompact registration exited $RC: it would block compaction"; return 1; }
}

# ---- the guard file is missing: quiet, as before -------------------------------------------------

@test "34973 TC4: with hook-guard.sh absent from the plugin, each registered command exits 0 with no output" {
    # #35389 R3 (lead ruling 2026-12-13): the registrations run the PLUGIN's own guard and handlers, so
    # the guard is removed from the plugin copy the registrations run, not from ~/.claude/mmry.
    mv "$REG_ROOT/hooks-handlers/hook-guard.sh" "$REG_ROOT/hooks-handlers/hook-guard.sh.gone"
    local ev h
    for pair in Stop:stop-check PostToolUse:plan-accepted-check PreCompact:precompact-check; do
        ev="${pair%%:*}"; h="${pair#*:}"
        _fire "$ev" "$h" || return 1
        [[ "$RC" -eq 0 ]] || { echo "$ev exited $RC with no guard"; return 1; }
        [[ -z "$OUT" && -z "$ERR" ]] || { echo "$ev said something with no guard: [$OUT] [$ERR]"; return 1; }
    done
}

# ---- an unexpected failure is never turned into a block ------------------------------------------

@test "34973: a delivery handler that fails (exit 1, exit 127, exit 3) does not make its registration exit 2" {
    local hdir="$REG_ROOT/hooks-handlers" ev h code
    for pair in Stop:stop-check PostToolUse:plan-accepted-check; do
        ev="${pair%%:*}"; h="${pair#*:}"
        for code in 1 127 3; do
            printf '#!/usr/bin/env bash\necho "handler broke" >&2\nexit %s\n' "$code" > "$hdir/$h.sh"
            _fire "$ev" "$h" || return 1
            [[ "$RC" -ne 2 ]] || { echo "$ev: a handler exit $code became a block"; return 1; }
            [[ "$RC" -eq 0 ]] || { echo "$ev: a handler exit $code came out as $RC, expected 0"; return 1; }
        done
        # The handler is missing entirely: the guard finds nothing and the hook is quiet.
        mv "$hdir/$h.sh" "$hdir/$h.sh.gone"
        _fire "$ev" "$h" || return 1
        [[ "$RC" -eq 0 && -z "$ERR" ]] || { echo "$ev with no handler: $RC [$ERR]"; return 1; }
    done
}

# ---- no registration swallows a delivering handler's exit code -------------------------------------

@test "34973: no hook-guard registration ends in '|| true' except the non-delivering PreCompact one" {
    local bad
    bad="$(jq -r '.hooks[][]?.hooks[]?.command | select(contains("hook-guard.sh") and contains("|| true"))
                  | select(contains("hook-guard.sh precompact-check") | not)' "$HOOKS_FILE")"
    [[ -z "$bad" ]] || { echo "a registration swallows its handler's exit code: $bad"; return 1; }
}
