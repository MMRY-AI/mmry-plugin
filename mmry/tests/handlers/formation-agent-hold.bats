#!/usr/bin/env bats
# formation-agent-hold.bats - a member can hold, resume and stop the helper agents it started, and a
# lead's hold reaches them (#34465, DD-218 in MMRY-AI/mmry).
#
# THE GATE. formation-hold.sh --gate is the PreToolUse hook. It does nothing at all, and starts no
# process, unless this session's hold marker (.mmry-hold-<session> in ${TMPDIR:-/tmp}) exists. With
# the marker, a payload carrying agent_id (a helper agent the member dispatched) is refused with the
# approved sentence; a payload without agent_id (the member's own call, or a --agent session) passes.
#
# THE WORDS are cmo-mmry's H1 to H16 (v1.39/wording-drafts-queue-cmo.md, section 34465), byte for
# byte. Shape (b), wait-while-held, is the Claude Code behaviour; shape (a) and the Codex output form
# sit behind MMRY_HOLD_CODEX_MODE until the Codex probe (codex-probe-34465-E.md) settles them.
#
# PROCESSES ARE OBSERVED, NOT INFERRED. Fake jq, node, curl, sleep and cat on PATH append their name
# to a log; a gate that must start nothing must leave that log empty.

load '../helpers/test-helper'

H4="Held. Your helper agents take no further action until you resume them. You can keep working yourself."
H5="Resumed. Your helper agents can continue."
H5A="Resumed. Helpers still running can continue. Any that ended while held have to be started again."
H6="This step was not run because the member that started you has paused its helpers. Wait, and try again after the pause is lifted."
H6A="This step was not run because the member that started you has paused its helpers. Stop here and report what you have done so far."
H8="None of your helper agents are running."
H9="Your helper agents could not be stopped from here. Type /tasks in this window to stop them."
H14="Only the lead of this Formation, from its own session, can hold a member. Nothing was changed."

setup() {
    HH="$PLUGIN_ROOT/hooks-handlers"
    SID="aaaa4465-hold-$$"
    export CLAUDE_CODE_SESSION_ID="$SID"
    unset MMRY_HOST CODEX_HOME CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID MMRY_HOLD_CODEX_MODE
    export MMRY_HOLD_WAIT_SECONDS=0 MMRY_HOLD_POLL_SECONDS=1
    MARKER="$TMPDIR/.mmry-hold-$SID"
    STOPREQ="$TMPDIR/.mmry-holdstop-$SID"
    PROCLOG="$TEST_TMPDIR/procs.log"; : > "$PROCLOG"
    SPY="$TEST_TMPDIR/spy-bin"; mkdir -p "$SPY"
    local p
    for p in jq node curl sleep cat; do
        printf '#!/bin/sh\necho %s >> "%s"\nexit 0\n' "$p" "$PROCLOG" > "$SPY/$p"
        chmod +x "$SPY/$p"
    done
    AGENT='{"session_id":"'"$SID"'","hook_event_name":"PreToolUse","tool_name":"Bash","agent_id":"a1b2c3","agent_type":"general-purpose"}'
    MAIN='{"session_id":"'"$SID"'","hook_event_name":"PreToolUse","tool_name":"Bash"}'
    AGENTSESSION='{"session_id":"'"$SID"'","hook_event_name":"PreToolUse","tool_name":"Bash","agent_type":"dev-mnemo"}'
}

teardown() {
    rm -f "$MARKER" "$STOPREQ"
    mmry_teardown_tmp "$TEST_TMPDIR"
}

_gate() { run bash "$HH/formation-hold.sh" --gate <<< "$1"; }
_gate_spied() { run env PATH="$SPY:$PATH" bash "$HH/formation-hold.sh" --gate <<< "$1"; }
_deny_reason() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null | tr -d '\r'; }
_decision() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null | tr -d '\r'; }

# ---------------------------------------------------------------------------------------------
# Requirement 1: hold, and the member's own session is never refused
# ---------------------------------------------------------------------------------------------

@test "AH-01 no marker: a helper's call passes, nothing is printed and no process is started" {
    _gate_spied "$AGENT"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ -z "$output" ] || { echo "printed: $output"; return 1; }
    [ ! -s "$PROCLOG" ] || { echo "started: $(tr '\n' ' ' < "$PROCLOG")"; return 1; }
}

@test "AH-02 held: a helper's next call (agent_id) is refused with H6, as a PreToolUse deny" {
    printf 'self\n' > "$MARKER"
    _gate "$AGENT"
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [ "$(_decision "$output")" = "deny" ] || { echo "$output"; return 1; }
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "$output"; return 1; }
}

@test "AH-03 held: the member's own call (no agent_id) passes with nothing printed" {
    printf 'self\n' > "$MARKER"
    _gate "$MAIN"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-04 held: a --agent session's own call (agent_type, no agent_id) passes" {
    printf 'self\n' > "$MARKER"
    _gate "$AGENTSESSION"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-05 another session's hold does not hold this session" {
    printf 'self\n' > "$TMPDIR/.mmry-hold-someone-else"
    _gate "$AGENT"
    rm -f "$TMPDIR/.mmry-hold-someone-else"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-06 hold prints H4 and sets the marker; the helper is then refused" {
    run bash "$HH/formation-hold.sh" hold
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$output" = "$H4" ] || { echo "$output"; return 1; }
    [ -f "$MARKER" ] || { echo "no marker"; return 1; }
    _gate "$AGENT"
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "$output"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Requirement 2: resume and stop, with what is still running
# ---------------------------------------------------------------------------------------------

@test "AH-07 resume prints H5, removes the marker, and the helper's next call passes" {
    printf 'self\n' > "$MARKER"
    run bash "$HH/formation-hold.sh" resume
    [ "$status" -eq 0 ] && [ "$output" = "$H5" ] || { echo "$output"; return 1; }
    [ ! -e "$MARKER" ] || { echo "marker left behind"; return 1; }
    _gate "$AGENT"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
}

@test "AH-08 shape (b): a held call waits, and runs once the hold is lifted inside the wait" {
    printf 'self\n' > "$MARKER"
    ( command sleep 1; rm -f "$MARKER" ) &
    run env MMRY_HOLD_WAIT_SECONDS=8 bash "$HH/formation-hold.sh" --gate <<< "$AGENT"
    wait
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-09 stop-agents sets the hold and asks for the stop; it claims nothing has stopped" {
    run bash "$HH/formation-hold.sh" stop-agents
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ -f "$MARKER" ] && [ -f "$STOPREQ" ] || { echo "marker or stop request missing"; return 1; }
    [[ "$output" == *TaskStop* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"$H8"* ]] || { echo "claimed none running before seeing the list: $output"; return 1; }
    [[ "$output" != *"stopped."* ]] || { echo "claimed a stop: $output"; return 1; }
}

@test "AH-10 the turn's end with helpers still running reports H7 with the list, never H8" {
    bash "$HH/formation-hold.sh" stop-agents >/dev/null
    local stop='{"session_id":"'"$SID"'","hook_event_name":"Stop","background_tasks":[{"id":"t1","status":"running","description":"run the suite"},{"id":"t2","status":"completed","description":"lint"},{"id":"t3","status":"running"}]}'
    run bash "$HH/formation-hold.sh" --stop-report <<< "$stop"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"Your helper agents were asked to stop. Still running: run the suite, t3."* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"$H8"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *lint* ]] || { echo "a finished task was listed: $output"; return 1; }
}

@test "AH-11 still running at the next turn's end: H9, never a claim that they stopped" {
    bash "$HH/formation-hold.sh" stop-agents >/dev/null
    local stop='{"session_id":"'"$SID"'","hook_event_name":"Stop","background_tasks":[{"id":"t1","status":"running","description":"run the suite"}]}'
    bash "$HH/formation-hold.sh" --stop-report <<< "$stop" >/dev/null
    run bash "$HH/formation-hold.sh" --stop-report <<< "$stop"
    [[ "$output" == *"$H9"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"$H8"* ]] || { echo "$output"; return 1; }
    [ ! -e "$STOPREQ" ] || { echo "the stop request was kept after H9"; return 1; }
}

@test "AH-12 an empty running list, and only that, prints H8; the hold stop-agents set is lifted" {
    bash "$HH/formation-hold.sh" stop-agents >/dev/null
    local stop='{"session_id":"'"$SID"'","hook_event_name":"Stop","background_tasks":[{"id":"t2","status":"completed"}]}'
    run bash "$HH/formation-hold.sh" --stop-report <<< "$stop"
    [[ "$output" == *"$H8"* ]] || { echo "$output"; return 1; }
    [ ! -e "$STOPREQ" ] && [ ! -e "$MARKER" ] || { echo "stop request or hold left behind"; return 1; }
}

@test "AH-13 a payload with no background_tasks list reports nothing, so nothing is claimed" {
    bash "$HH/formation-hold.sh" stop-agents >/dev/null
    run bash "$HH/formation-hold.sh" --stop-report <<< '{"session_id":"'"$SID"'","hook_event_name":"Stop"}'
    [ -z "$output" ] || { echo "$output"; return 1; }
    [ -f "$STOPREQ" ] || { echo "the stop request was dropped unanswered"; return 1; }
}

@test "AH-14 the stop report with no stop request starts no process and prints nothing" {
    run env PATH="$SPY:$PATH" bash "$HH/formation-hold.sh" --stop-report <<< '{"background_tasks":[]}'
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
    [ ! -s "$PROCLOG" ] || { echo "started: $(tr '\n' ' ' < "$PROCLOG")"; return 1; }
}

@test "AH-15 stop-agents keeps a hold that was already set, after reporting none running" {
    printf 'lead\n' > "$MARKER"
    bash "$HH/formation-hold.sh" stop-agents >/dev/null
    bash "$HH/formation-hold.sh" --stop-report <<< '{"session_id":"'"$SID"'","hook_event_name":"Stop","background_tasks":[]}' >/dev/null
    [ -f "$MARKER" ] && [ "$(tr -d '\r\n' < "$MARKER")" = "lead" ] || { echo "the lead's hold was lifted by stop-agents"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# The registrations: both apps start nothing without a marker
# ---------------------------------------------------------------------------------------------

_hook_cmd() { jq -r "$2" "$PLUGIN_ROOT/hooks/$1" | tr -d '\r'; }

@test "AH-16 hooks.json: a PreToolUse entry runs the hold gate, and without a marker starts nothing" {
    local cmd stopcmd
    cmd="$(_hook_cmd hooks.json '[.hooks.PreToolUse[]?.hooks[]? | select(.command | contains("formation-hold.sh"))][0].command // empty')"
    [ -n "$cmd" ] || { echo "no PreToolUse entry for formation-hold.sh"; return 1; }
    [[ "$cmd" == *".mmry-hold-"* ]] || { echo "not marker-gated: $cmd"; return 1; }
    stopcmd="$(_hook_cmd hooks.json '[.hooks.Stop[]?.hooks[]? | select(.command | contains("formation-hold.sh"))][0].command // empty')"
    [[ "$stopcmd" == *".mmry-holdstop-"* ]] || { echo "no gated Stop entry for the report: $stopcmd"; return 1; }
    run env PATH="$SPY:$PATH" CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT" sh -c "$cmd" <<< "$AGENT"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
    [ ! -s "$PROCLOG" ] || { echo "started: $(tr '\n' ' ' < "$PROCLOG")"; return 1; }
}

@test "AH-17 hooks.json: with the marker, the registered command refuses the helper with H6" {
    local cmd
    cmd="$(_hook_cmd hooks.json '[.hooks.PreToolUse[]?.hooks[]? | select(.command | contains("formation-hold.sh"))][0].command // empty')"
    printf 'self\n' > "$MARKER"
    run env CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT" sh -c "$cmd" <<< "$AGENT"
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "$output"; return 1; }
}

@test "AH-18 codex-hooks.json: a PreToolUse entry routes formation-hold through codex-hook, marker-gated" {
    local cmd win
    cmd="$(_hook_cmd codex-hooks.json '[.hooks.PreToolUse[]?.hooks[]? | select(.command | contains("formation-hold"))][0].command // empty')"
    win="$(_hook_cmd codex-hooks.json '[.hooks.PreToolUse[]?.hooks[]? | select(.command | contains("formation-hold"))][0].commandWindows // empty')"
    [[ "$cmd" == *"codex-hook.sh"*"formation-hold"* && "$cmd" == *".mmry-hold-"* ]] || { echo "$cmd"; return 1; }
    [[ "$win" == *"codex-hook.cmd"*"formation-hold"* ]] || { echo "$win"; return 1; }
    run env PATH="$SPY:$PATH" PLUGIN_ROOT="$PLUGIN_ROOT" sh -c "$cmd" <<< "$AGENT"
    [ "$status" -eq 0 ] && [ -z "$output" ] && [ ! -s "$PROCLOG" ] || { echo "$output / $(tr '\n' ' ' < "$PROCLOG")"; return 1; }
}

@test "AH-19 codex-hook.cmd gates formation-hold on the marker before any program is looked for" {
    local cmdfile="$HH/codex-hook.cmd" gate_line where_line
    grep -q 'formation-hold' "$cmdfile" || { echo "codex-hook.cmd does not know formation-hold"; return 1; }
    gate_line="$(grep -n 'mmry-hold-' "$cmdfile" | head -1 | cut -d: -f1)"
    where_line="$(grep -n 'where.exe\|MMRY_GIT_BASH=' "$cmdfile" | grep -v '^[0-9]*:rem' | head -1 | cut -d: -f1)"
    [ -n "$gate_line" ] && [ -n "$where_line" ] && [ "$gate_line" -lt "$where_line" ] || { echo "gate $gate_line, first lookup $where_line"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Codex: the same cases through codex-hook.sh, and the switch
# ---------------------------------------------------------------------------------------------

_codex_gate() {
    local sid="conv-hold-$$"
    mkdir -p "$TEST_TMPDIR/codexhome"
    run env MMRY_HOST=codex CODEX_SESSION_ID="$sid" CODEX_HOME="$TEST_TMPDIR/codexhome" "$@" \
        sh "$HH/codex-hook.sh" formation-hold --gate <<< '{"session_id":"'"$sid"'","hook_event_name":"PreToolUse","tool_name":"shell","agent_id":"sub-1"}'
}

@test "AH-20 Codex: no marker, the sub-agent's call passes with nothing printed" {
    _codex_gate
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-21 Codex: held, the default switch refuses the sub-agent with H6 as a JSON deny" {
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    _codex_gate
    rm -f "$TMPDIR/.mmry-hold-conv-hold-$$"
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-22 Codex: the switch set to refuse-exit2 gives exit 2 and H6a on stderr" {
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    _codex_gate MMRY_HOLD_CODEX_MODE=refuse-exit2
    rm -f "$TMPDIR/.mmry-hold-conv-hold-$$"
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ "$output" == *"$H6A"* ]] || { echo "$output"; return 1; }
}

@test "AH-23 Codex: the switch set to off passes every call, held or not" {
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    _codex_gate MMRY_HOLD_CODEX_MODE=off
    rm -f "$TMPDIR/.mmry-hold-conv-hold-$$"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-24 Codex: resume under shape (a) prints H5a" {
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    run env MMRY_HOST=codex CODEX_SESSION_ID="conv-hold-$$" CODEX_HOME="$TEST_TMPDIR/codexhome" MMRY_HOLD_CODEX_MODE=refuse-json \
        bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H5A" ] || { echo "$output"; return 1; }
    [ ! -e "$TMPDIR/.mmry-hold-conv-hold-$$" ] || { echo "marker left"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Requirement 3, the plugin half: the lead holds and lifts a member
# ---------------------------------------------------------------------------------------------

_fake_service() {
    BIN="$TEST_TMPDIR/fake-bin"; mkdir -p "$BIN"
    URLS="$TEST_TMPDIR/urls"; : > "$URLS"
    cp "$BATS_TEST_DIRNAME/../fixtures/hold-fake-curl.sh" "$BIN/curl"
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH" FAKE_URL_LOG="$URLS"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey" MMRY_NO_SELF_UPDATE=1
    export CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg"; mkdir -p "$CLAUDE_CONFIG_DIR"
    bash "$HH/formation-state.sh" set 4242 "$SID" >/dev/null
}

_end_service() { bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true; }

@test "AH-25 lead: hold <member> sends PUT .../members/7/hold and prints H11 with the member's name" {
    _fake_service
    export FAKE_HOLD_BODY='{"id":7,"role":"Wingman","displayName":"Seat C","heldSince":"2026-11-29T09:00:00Z"}'
    run bash "$HH/formation-hold.sh" hold 7
    _end_service
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    grep -q '^PUT .*/api/formations/4242/members/7/hold' "$URLS" || { cat "$URLS"; return 1; }
    [ "$output" = "Seat C is on hold. Its helper agents take no further action until you lift the hold." ] || { echo "$output"; return 1; }
    [ ! -e "$MARKER" ] || { echo "the lead's own session was held"; return 1; }
}

@test "AH-26 lead: hold lift <member> sends DELETE and prints the lifted line; no name reads Member 7" {
    _fake_service
    export FAKE_HOLD_BODY='{"id":7,"role":"Wingman","displayName":null,"heldSince":null}'
    run bash "$HH/formation-hold.sh" hold lift 7
    _end_service
    grep -q '^DELETE .*/api/formations/4242/members/7/hold' "$URLS" || { cat "$URLS"; return 1; }
    [ "$output" = "Hold lifted. Member 7's helper agents can continue." ] || { echo "$output"; return 1; }
}

@test "AH-27 lead: a refusal prints the server's own sentence (H14) and exits non-zero" {
    _fake_service
    export FAKE_HOLD_CODE=403 FAKE_HOLD_BODY='{"error":"'"$H14"'"}'
    run bash "$HH/formation-hold.sh" hold 7
    _end_service
    [ "$status" -ne 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"$H14"* ]] || { echo "$output"; return 1; }
}

@test "AH-28 lead: a member id that is not a positive whole number is refused before any request" {
    _fake_service
    run bash "$HH/formation-hold.sh" hold lift seven
    _end_service
    [ "$status" -ne 0 ] || { echo "$output"; return 1; }
    ! grep -q 'hold' "$URLS" || { cat "$URLS"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# A stale hold is worse than none: the marker goes on session start and on leave
# ---------------------------------------------------------------------------------------------

@test "AH-29 leaving the Formation removes this session's hold marker" {
    _fake_service
    printf 'lead\n' > "$MARKER"
    run bash "$HH/formation-leave.sh"
    _end_service
    [ ! -e "$MARKER" ] || { echo "marker kept after leave: $output"; return 1; }
}

@test "AH-30 the clear-on-start entry removes this session's hold marker and the stop request" {
    printf 'lead\n' > "$MARKER"; printf '1\n' > "$STOPREQ"
    run bash "$HH/formation-hold.sh" --session-start <<< '{"session_id":"'"$SID"'","hook_event_name":"SessionStart","source":"startup"}'
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ ! -e "$MARKER" ] && [ ! -e "$STOPREQ" ] || { echo "kept across a new start"; return 1; }
}
