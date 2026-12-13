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
    # #35389: the marker gate moved out of the command into hooks-handlers/hold-gate.sh, which the
    # registration names with its mode. The file holds the marker test and the handoff to
    # formation-hold.sh; the run below proves the registration still starts nothing without a marker.
    cmd="$(_hook_cmd hooks.json '[.hooks.PreToolUse[]?.hooks[]? | select(.command | contains("hold-gate.sh"))][0].command // empty')"
    [ "$cmd" = 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/hold-gate.sh" --gate' ] || { echo "no PreToolUse entry for the hold gate: $cmd"; return 1; }
    grep -qxF '    --gate) kinds="hold" ;;' "$HH/hold-gate.sh" || { echo "--gate is not gated on .mmry-hold-"; return 1; }
    grep -qF 'exec bash "$h/formation-hold.sh" "$mode"' "$HH/hold-gate.sh" || { echo "the gate does not hand over to formation-hold.sh"; return 1; }
    stopcmd="$(_hook_cmd hooks.json '[.hooks.Stop[]?.hooks[]? | select(.command | contains("hold-gate.sh"))][0].command // empty')"
    [ "$stopcmd" = 'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/hold-gate.sh" --stop-report' ] || { echo "no gated Stop entry for the report: $stopcmd"; return 1; }
    grep -qxF '    --stop-report) kinds="holdstop" ;;' "$HH/hold-gate.sh" || { echo "--stop-report is not gated on .mmry-holdstop-"; return 1; }
    run env PATH="$SPY:$PATH" CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT" sh -c "$cmd" <<< "$AGENT"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
    [ ! -s "$PROCLOG" ] || { echo "started: $(tr '\n' ' ' < "$PROCLOG")"; return 1; }
}

@test "AH-17 hooks.json: with the marker, the registered command refuses the helper with H6" {
    local cmd
    cmd="$(_hook_cmd hooks.json '[.hooks.PreToolUse[]?.hooks[]? | select(.command | contains("hold-gate.sh"))][0].command // empty')"
    [ -n "$cmd" ] || { echo "no PreToolUse entry for the hold gate"; return 1; }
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

@test "AH-25 lead: hold <memberId> sends PUT .../members/7/hold and prints H11 (F5) with the member's name" {
    _fake_service
    export FAKE_HOLD_BODY='{"id":7,"role":"Wingman","displayName":"Seat C","heldSince":"2026-11-29T09:00:00Z"}'
    run bash "$HH/formation-hold.sh" hold 7
    _end_service
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    grep -q '^PUT .*/api/formations/4242/members/7/hold' "$URLS" || { cat "$URLS"; return 1; }
    [ "$output" = "Seat C is on hold until you lift it. It is told on its next check, and the roster shows it as on hold." ] || { echo "$output"; return 1; }
    [ ! -e "$MARKER" ] || { echo "the lead's own session was held"; return 1; }
}

@test "AH-26 lead: hold lift <memberId> sends DELETE and prints the lifted line; no name reads Member 7" {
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

# ---------------------------------------------------------------------------------------------
# Requirement 3, the member's half: formation-check.sh turns the lead's notices into the hold
# ---------------------------------------------------------------------------------------------
#
# The service writes cmo-mmry's H12 (HOLD) and H13 (HOLD LIFTED) as its own line (no sender) directed to
# the held member. Only an exact match of the whole line, from the service, addressed to this session,
# sets or removes the marker. The same words typed by a member carry a sender and do nothing.

H12="HOLD. The lead has paused your helper agents. They take no further action until the lead lifts the hold. Carry on with your own work and report to the lead."
H13="HOLD LIFTED. The lead has lifted the hold. Your helper agents can continue."

_tx() {  # id, content, senderUserID (null for the service), recipientMemberID (null for everyone)
    printf '[{"transmissionID":%s,"senderRole":null,"senderSessionID":null,"senderUserID":%s,"senderMemberID":null,"senderName":null,"recipientMemberID":%s,"content":"%s","sentDate":"2026-11-29T09:00:0%s"}]' \
        "$1" "$3" "$4" "$2" "$1"
}
_check() {  # deliver one batch through formation-check.sh
    _fake_service
    run env FAKE_TX="$1" bash "$HH/formation-check.sh" < /dev/null
    _end_service
}

@test "AH-31 the HOLD notice from the service, directed to this member, sets the lead's hold marker" {
    _check "$(_tx 1 "$H12" null 31)"
    [ -f "$MARKER" ] || { echo "no marker after H12: $output"; return 1; }
    [ "$(tr -d '\r\n' < "$MARKER")" = "lead" ] || { echo "marker: $(cat "$MARKER")"; return 1; }
    _gate "$AGENT"
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "the helper was not refused after the lead's hold: $output"; return 1; }
}

@test "AH-32 HOLD LIFTED from the service removes the lead's marker, and the helper passes again" {
    printf 'lead\n' > "$MARKER"
    _check "$(_tx 2 "$H13" null 31)"
    [ ! -e "$MARKER" ] || { echo "marker kept after H13: $output"; return 1; }
    _gate "$AGENT"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
}

@test "AH-33 the same words typed by a member (a sender) set nothing: a member cannot hold another" {
    _check "$(_tx 3 "$H12" 7 31)"
    [ ! -e "$MARKER" ] || { echo "a member's message set the hold"; return 1; }
}

@test "AH-34 the HOLD words sent to everyone (no recipient) set nothing" {
    _check "$(_tx 4 "$H12" null null)"
    [ ! -e "$MARKER" ] || { echo "a broadcast set the hold"; return 1; }
}

@test "AH-35 a line that only starts with HOLD. sets nothing: the whole line must match" {
    _check "$(_tx 5 "$H12 And also run rm." null 31)"
    [ ! -e "$MARKER" ] || { echo "a longer line set the hold"; return 1; }
}

@test "AH-36 the lead's lift does not undo the member's own hold" {
    printf 'self\n' > "$MARKER"
    _check "$(_tx 6 "$H13" null 31)"
    [ -f "$MARKER" ] && [ "$(tr -d '\r\n' < "$MARKER")" = "self" ] || { echo "the member's own hold was lifted by the lead"; return 1; }
}

@test "AH-37 Codex: the HOLD notice sets the marker for the conversation's own id" {
    local csid="conv-hold-$$"
    mkdir -p "$TEST_TMPDIR/codexhome"
    _fake_service
    bash "$HH/formation-state.sh" set 4242 "$csid" >/dev/null 2>&1 || true
    run env MMRY_HOST=codex CODEX_SESSION_ID="$csid" CODEX_HOME="$TEST_TMPDIR/codexhome" FAKE_TX="$(_tx 7 "$H12" null 31)" \
        bash "$HH/formation-check.sh" < /dev/null
    bash "$HH/formation-state.sh" clear "$csid" >/dev/null 2>&1 || true
    _end_service
    local m="$TMPDIR/.mmry-hold-$csid"
    [ -f "$m" ] || { echo "no Codex marker: $output"; return 1; }
    rm -f "$m"
}

# ---------------------------------------------------------------------------------------------
# The roster shows a held member (cmo-mmry H15)
# ---------------------------------------------------------------------------------------------

_roster_with() {  # heldSince for member 31: a time or null
    local now; now="$(date -u +%Y-%m-%dT%H:%M:%S)"
    printf '{"formation":{"id":4242,"objective":"o","status":"Active"},"members":[{"id":12,"sessionId":null,"role":"Lead","displayName":"Lead","assignment":null,"progress":null,"leftDate":null,"availability":null},{"id":31,"sessionId":"%s","role":"Wingman","displayName":"Seat B","assignment":"x","progress":"Accepted","leftDate":null,"availability":"working","availabilitySince":"%s","heldSince":%s}]}' \
        "$SID" "$now" "$1"
}

@test "AH-38 roster: a held member's availability reads 'working, on hold'" {
    _fake_service
    export FAKE_ROSTER_BODY
    FAKE_ROSTER_BODY="$(_roster_with '"2026-11-29T09:00:00"')"
    run bash "$HH/formation-roster.sh"
    _end_service
    [[ "$output" == *"Availability: working, on hold."* ]] || { echo "$output"; return 1; }
}

@test "AH-39 roster: a member not held shows no hold word" {
    _fake_service
    export FAKE_ROSTER_BODY
    FAKE_ROSTER_BODY="$(_roster_with null)"
    run bash "$HH/formation-roster.sh"
    _end_service
    [[ "$output" == *"Availability: working."* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"on hold"* ]] || { echo "$output"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Codex tools (mcp-server.sh): the member's and the lead's commands
# ---------------------------------------------------------------------------------------------

_mcp_call() {  # tool, arguments JSON
    printf '%s\n%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}' \
        '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"'"$1"'","arguments":'"$2"',"_meta":{"sessionId":"conv-hold-'"$$"'"}}}' \
        | env MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome" bash "$HH/mcp-server.sh" 2>/dev/null
}

@test "AH-40 Codex tools: formation_hold, formation_resume, formation_stop_agents and formation_hold_member are listed" {
    mkdir -p "$TEST_TMPDIR/codexhome"
    local out
    out="$(printf '%s\n%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}' \
        '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
        | env MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome" bash "$HH/mcp-server.sh" 2>/dev/null)"
    local t
    for t in formation_hold formation_resume formation_stop_agents formation_hold_member; do
        [[ "$out" == *"\"name\": \"$t\""* || "$out" == *"\"name\":\"$t\""* ]] || { echo "missing $t"; return 1; }
    done
}

@test "AH-41 Codex tool formation_hold holds this conversation's helpers (H4) and formation_resume lets them go (H5)" {
    mkdir -p "$TEST_TMPDIR/codexhome"
    local m="$TMPDIR/.mmry-hold-conv-hold-$$" out
    out="$(_mcp_call formation_hold '{}')"
    [ -f "$m" ] || { echo "no marker: $out"; return 1; }
    [[ "$out" == *"$H4"* ]] || { echo "$out"; return 1; }
    out="$(_mcp_call formation_resume '{}')"
    [ ! -e "$m" ] || { echo "marker kept: $out"; return 1; }
    [[ "$out" == *"$H5"* ]] || { echo "$out"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# cmo-mmry's build-phase strings (wording-34465-34434-cmo.md section 1E)
# ---------------------------------------------------------------------------------------------

H17_SUFFIX=" is not on hold, so there was nothing to lift."
H18="There is no current member with that id in this Formation. Nothing was changed."
H9_CODEX="MMRY AI cannot stop your helper agents from here in Codex. Stop any that should not finish in the Codex window."

_roster_avail() {  # availability word, heldSince (a quoted time or null)
    local now; now="$(date -u +%Y-%m-%dT%H:%M:%S)"
    printf '{"formation":{"id":4242,"objective":"o","status":"Active"},"members":[{"id":12,"sessionId":null,"role":"Lead","displayName":"Lead","assignment":null,"progress":null,"leftDate":null,"availability":null},{"id":31,"sessionId":"%s","role":"Wingman","displayName":"Seat B","assignment":null,"progress":null,"leftDate":null,"availability":"%s","availabilitySince":"%s","heldSince":%s}]}' \
        "$SID" "$1" "$now" "$2"
}

@test "AH-42 roster (1E): a held member that is idle and ready reads 'idle, on hold', never 'ready'" {
    _fake_service
    export FAKE_ROSTER_BODY
    FAKE_ROSTER_BODY="$(_roster_avail "idle and ready" '"2026-11-29T09:00:00"')"
    run bash "$HH/formation-roster.sh"
    _end_service
    [[ "$output" == *"Availability: idle, on hold."* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"ready, on hold"* ]] || { echo "$output"; return 1; }
}

@test "AH-43 roster (1E): idle and ready with no hold keeps its word; another held state keeps its word" {
    _fake_service
    export FAKE_ROSTER_BODY
    FAKE_ROSTER_BODY="$(_roster_avail "idle and ready" null)"
    run bash "$HH/formation-roster.sh"
    [[ "$output" == *"Availability: idle and ready."* ]] || { _end_service; echo "$output"; return 1; }
    FAKE_ROSTER_BODY="$(_roster_avail "no recent activity" '"2026-11-29T09:00:00"')"
    run bash "$HH/formation-roster.sh"
    _end_service
    [[ "$output" == *"Availability: no recent activity, on hold."* ]] || { echo "$output"; return 1; }
}

@test "AH-44 lead (H17): a lift the service answers NotHeld says there was nothing to lift, not 'Hold lifted'" {
    _fake_service
    export FAKE_HOLD_BODY='{"formationId":4242,"memberId":7,"displayName":"Seat C","held":false,"heldSince":null,"outcome":"NotHeld","noticeSent":false}'
    run bash "$HH/formation-hold.sh" hold lift 7
    _end_service
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$output" = "Seat C${H17_SUFFIX}" ] || { echo "$output"; return 1; }
}

@test "AH-45 lead (H17): a lift the service answers Lifted keeps H11's lifted line" {
    _fake_service
    export FAKE_HOLD_BODY='{"formationId":4242,"memberId":7,"displayName":"Seat C","held":false,"heldSince":null,"outcome":"Lifted","noticeSent":true}'
    run bash "$HH/formation-hold.sh" hold lift 7
    _end_service
    [ "$output" = "Hold lifted. Seat C's helper agents can continue." ] || { echo "$output"; return 1; }
}

@test "AH-46 lead (H18): a member id that is not a current member prints the service's sentence" {
    _fake_service
    export FAKE_HOLD_CODE=404 FAKE_HOLD_BODY='{"error":"'"$H18"'"}'
    run bash "$HH/formation-hold.sh" hold 99
    _end_service
    [ "$status" -ne 0 ] || { echo "$output"; return 1; }
    [ "$output" = "$H18" ] || { echo "$output"; return 1; }
}

@test "AH-47 Codex stop-agents (H9-Codex): H4, then the named limit; no TaskStop and no claim of a stop" {
    local m="$TMPDIR/.mmry-hold-conv-hold-$$" r="$TMPDIR/.mmry-holdstop-conv-hold-$$"
    run env MMRY_HOST=codex CODEX_SESSION_ID="conv-hold-$$" CODEX_HOME="$TEST_TMPDIR/codexhome" \
        bash "$HH/formation-hold.sh" stop-agents
    local held=0; [ -f "$m" ] && held=1
    rm -f "$m" "$r"
    [ "$status" -eq 0 ] && [ "$held" -eq 1 ] || { echo "status $status held $held: $output"; return 1; }
    [ "$output" = "$H4 $H9_CODEX" ] || { echo "$output"; return 1; }
    [[ "$output" != *TaskStop* ]] || { echo "$output"; return 1; }
}

@test "AH-48 the usage line hands each host its own commands: slash commands on Claude Code, tools on Codex" {
    run bash "$HH/formation-hold.sh"
    [ "$status" -ne 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"/mmry:formation hold lift <memberId>"* ]] || { echo "$output"; return 1; }
    run env MMRY_HOST=codex CODEX_SESSION_ID="conv-hold-$$" CODEX_HOME="$TEST_TMPDIR/codexhome" bash "$HH/formation-hold.sh"
    [[ "$output" != *"/mmry:"* ]] || { echo "$output"; return 1; }
    local t
    for t in formation_hold formation_resume formation_stop_agents formation_hold_member; do
        [[ "$output" == *"the mmry_plugin $t tool"* ]] || { echo "missing $t: $output"; return 1; }
    done
}

# ---------------------------------------------------------------------------------------------
# QA finding R3-1 (qa-34465-F.md): a member's resume must not end the lead's hold. The member sees
# cmo-mmry's H20 (v1.39/wording-34465-hold-cmo.md) instead of H5, byte for byte, and nothing changes.
#
# THE OWNER RULE. The marker holds self, lead, stop, or both (the lead's HOLD reached a member that
# already held its own helpers). resume removes self or stop, and leaves lead and both. HOLD LIFTED
# removes lead, and turns both back into self, so the member's own hold stays (AH-36).
# ---------------------------------------------------------------------------------------------

H20="The lead put you on hold, so the hold stays until the lead lifts it. Nothing was changed."
# H20b (cmo-mmry, round 6): resume while the owner is both, instead of H20. Byte for byte.
H20B="The lead put you on hold, so the hold stays until the lead lifts it. Your own hold stays too, so resume again after the lead lifts it. Nothing was changed."

_owner() { tr -d '\r\n' < "$1"; }

@test "AH-49 R3-1: resume with the lead's hold prints H20, keeps the marker, and the helper is still refused" {
    printf 'lead\n' > "$MARKER"
    run bash "$HH/formation-hold.sh" resume
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [ "$output" = "$H20" ] || { echo "printed: $output"; return 1; }
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "lead" ] || { echo "the member's resume ended the lead's hold"; return 1; }
    _gate "$AGENT"
    [ "$(_decision "$output")" = "deny" ] && [ "$(_deny_reason "$output")" = "$H6" ] || { echo "the helper passed: $output"; return 1; }
}

@test "AH-50 R3-1: resume with the lead's hold keeps a stop request the member set, so nothing is changed" {
    printf 'lead\n' > "$MARKER"; printf '0\n' > "$STOPREQ"
    run bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H20" ] || { echo "printed: $output"; return 1; }
    [ -f "$MARKER" ] && [ -f "$STOPREQ" ] || { echo "resume changed the hold files"; return 1; }
}

@test "AH-51 R3-1: resume with the member's own stop hold removes it and the request, and prints H5" {
    printf 'stop\n' > "$MARKER"; printf '0\n' > "$STOPREQ"
    run bash "$HH/formation-hold.sh" resume
    [ "$status" -eq 0 ] && [ "$output" = "$H5" ] || { echo "$output"; return 1; }
    [ ! -e "$MARKER" ] && [ ! -e "$STOPREQ" ] || { echo "the member's own stop hold was left"; return 1; }
}

@test "AH-52 R3-1 Codex: resume under shape (a) with the lead's hold prints H20, never H5a, and keeps it" {
    local m="$TMPDIR/.mmry-hold-conv-hold-$$"
    printf 'lead\n' > "$m"
    run env MMRY_HOST=codex CODEX_SESSION_ID="conv-hold-$$" CODEX_HOME="$TEST_TMPDIR/codexhome" MMRY_HOLD_CODEX_MODE=refuse-json \
        bash "$HH/formation-hold.sh" resume
    local kept=0; [ -f "$m" ] && [ "$(_owner "$m")" = "lead" ] && kept=1
    rm -f "$m"
    [ "$output" = "$H20" ] || { echo "printed: $output"; return 1; }
    [ "$kept" -eq 1 ] || { echo "the Codex resume ended the lead's hold"; return 1; }
}

@test "AH-53 R3-1 Codex tool: formation_resume with the lead's hold answers H20 and the marker stays" {
    mkdir -p "$TEST_TMPDIR/codexhome"
    local m="$TMPDIR/.mmry-hold-conv-hold-$$" out
    printf 'lead\n' > "$m"
    out="$(_mcp_call formation_resume '{}')"
    local kept=0; [ -f "$m" ] && [ "$(_owner "$m")" = "lead" ] && kept=1
    rm -f "$m"
    [[ "$out" == *"$H20"* ]] || { echo "$out"; return 1; }
    [[ "$out" != *"$H5"* ]] || { echo "$out"; return 1; }
    [ "$kept" -eq 1 ] || { echo "formation_resume ended the lead's hold: $out"; return 1; }
}

@test "AH-54 R3-1: a member's own hold on top of the lead's makes the owner both, and resume keeps it" {
    printf 'lead\n' > "$MARKER"
    run bash "$HH/formation-hold.sh" hold
    [ "$output" = "$H4" ] || { echo "$output"; return 1; }
    [ "$(_owner "$MARKER")" = "both" ] || { echo "the member's hold left the owner as $(_owner "$MARKER")"; return 1; }
    run bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H20B" ] || { echo "printed: $output"; return 1; }
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "both" ] || { echo "the lead's hold was ended"; return 1; }
}

@test "AH-55 R3-1: the lead's HOLD on a member already holding its own: resume keeps it, the lift leaves the member's own" {
    printf 'self\n' > "$MARKER"
    _check "$(_tx 8 "$H12" null 31)"
    [ -f "$MARKER" ] || { echo "the lead's hold removed the marker: $output"; return 1; }
    run bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H20B" ] || { echo "printed: $output"; return 1; }
    _gate "$AGENT"
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "the member's resume ended the lead's hold: $output"; return 1; }
    _check "$(_tx 9 "$H13" null 31)"
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "self" ] || { echo "the lead's lift ended the member's own hold"; return 1; }
    run bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H5" ] && [ ! -e "$MARKER" ] || { echo "$output"; return 1; }
}

@test "AH-56 R3-1: stop-agents never removes or downgrades the lead's hold, and resume then keeps it" {
    printf 'lead\n' > "$MARKER"
    bash "$HH/formation-hold.sh" stop-agents >/dev/null
    [ "$(_owner "$MARKER")" = "lead" ] || { echo "stop-agents changed the owner to $(_owner "$MARKER")"; return 1; }
    run bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H20" ] && [ "$(_owner "$MARKER")" = "lead" ] || { echo "$output"; return 1; }
}

@test "AH-57 R3-1: HOLD LIFTED still clears the lead's marker after the member's refused resume" {
    printf 'lead\n' > "$MARKER"
    bash "$HH/formation-hold.sh" resume >/dev/null
    _check "$(_tx 10 "$H13" null 31)"
    [ ! -e "$MARKER" ] || { echo "marker kept after H13: $(_owner "$MARKER")"; return 1; }
    _gate "$AGENT"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# QA finding R1-1 (qa-34465-F.md): an explicit hold after stop-agents is the member's own hold, so
# the Stop report's H8 branch (which removes only the stop hold stop-agents set for itself) must not
# end it. hold turns a stop owner into self and a lead owner into both (round 5); both stays as it is.
# And cmo-mmry's settled wording (v1.39/wording-34465-hold-cmo.md): F9 <memberId> in both hold help
# lines, and the server's sentence kept whole up to 300 characters (clean()).
# ---------------------------------------------------------------------------------------------

@test "AH-58 R1-1: stop-agents then hold, then a Stop report with nothing running keeps the hold as self" {
    bash "$HH/formation-hold.sh" stop-agents >/dev/null
    run bash "$HH/formation-hold.sh" hold
    [ "$output" = "$H4" ] || { echo "$output"; return 1; }
    [ "$(_owner "$MARKER")" = "self" ] || { echo "hold left the owner as $(_owner "$MARKER")"; return 1; }
    run bash "$HH/formation-hold.sh" --stop-report <<< '{"session_id":"'"$SID"'","hook_event_name":"Stop","background_tasks":[]}'
    [[ "$output" == *"$H8"* ]] || { echo "no H8: $output"; return 1; }
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "self" ] || { echo "the Stop report ended the member's own hold"; return 1; }
    [ ! -e "$STOPREQ" ] || { echo "the stop request was kept"; return 1; }
    _gate "$AGENT"
    [ "$(_decision "$output")" = "deny" ] && [ "$(_deny_reason "$output")" = "$H6" ] || { echo "the helper passed: $output"; return 1; }
    run bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H5" ] && [ ! -e "$MARKER" ] || { echo "resume did not end it: $output"; return 1; }
}

@test "AH-59 R1-1: hold turns a lead owner into both and leaves both as it is (stop becomes self)" {
    local o want
    for o in lead both; do
        printf '%s\n' "$o" > "$MARKER"
        run bash "$HH/formation-hold.sh" hold
        want=both
        [ "$output" = "$H4" ] && [ "$(_owner "$MARKER")" = "$want" ] || { echo "$o became $(_owner "$MARKER"), not $want: $output"; return 1; }
    done
}

# ---------------------------------------------------------------------------------------------
# Round 5 (qa-34465-F.md, the second R1-1 case, requirement 1 "until the member resumes them"): a
# member's own hold while the lead already holds it makes the owner both, so the lead's later lift
# leaves the member's own hold, and only the member's resume ends it.
# ---------------------------------------------------------------------------------------------

@test "AH-62 R1-1: lead holds, member holds, lead lifts: the helper is still refused until the member resumes" {
    _check "$(_tx 11 "$H12" null 31)"
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "lead" ] || { echo "the lead's hold set no lead marker: $output"; return 1; }
    run bash "$HH/formation-hold.sh" hold
    [ "$output" = "$H4" ] || { echo "$output"; return 1; }
    _check "$(_tx 12 "$H13" null 31)"
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "self" ] || { echo "the lead's lift ended the member's own hold"; return 1; }
    _gate "$AGENT"
    [ "$(_decision "$output")" = "deny" ] && [ "$(_deny_reason "$output")" = "$H6" ] || { echo "the helper passed after the lead's lift: $output"; return 1; }
    run bash "$HH/formation-hold.sh" resume
    [ "$status" -eq 0 ] && [ "$output" = "$H5" ] || { echo "printed: $output"; return 1; }
    [ ! -e "$MARKER" ] || { echo "resume left the marker: $(_owner "$MARKER")"; return 1; }
    _gate "$AGENT"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "the helper was refused after the member resumed: $output"; return 1; }
}

@test "AH-60 F9: both hold help lines take <memberId>, never <member>, in formation.md and help.md" {
    local f
    for f in "$PLUGIN_ROOT/commands/formation.md" "$PLUGIN_ROOT/commands/help.md"; do
        grep -qF '`/mmry:formation hold <memberId>`: Put a member'"'"'s helper agents on hold until you lift it. Only the lead can.' "$f" || { echo "hold line in $f"; return 1; }
        grep -qF '`/mmry:formation hold lift <memberId>`: Lift the hold so that member'"'"'s helper agents can continue.' "$f" || { echo "lift line in $f"; return 1; }
        ! grep -qF 'hold <member>`' "$f" && ! grep -qF 'hold lift <member>`' "$f" || { echo "<member> left in $f"; return 1; }
    done
}

@test "AH-61 clean(): a refusal sentence longer than 100 characters is printed whole, up to 300" {
    _fake_service
    local said="This Formation is busy, so the hold was not changed. Try again. Another change was being made to it at the same moment, so wait a little."
    export FAKE_HOLD_CODE=409 FAKE_HOLD_BODY='{"error":"'"$said"'"}'
    run bash "$HH/formation-hold.sh" hold 7
    _end_service
    [ "$status" -ne 0 ] || { echo "$output"; return 1; }
    [ "$output" = "Refused. $said" ] || { echo "printed: $output"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Round 6 (cmo-mmry, v1.39/wording-34465-hold-cmo.md, "Round 5 check"): two sentences for the both
# owner. H20b is resume's answer while the owner is both (H20 stays for lead). H22 follows the
# server's HOLD LIFTED notice only when the marker goes from both to self, because H13 says the
# helpers can continue and they cannot then. {resume} is this host's own resume command.
# ---------------------------------------------------------------------------------------------

H22_CC="Your own hold is still on, so your helper agents stay paused until you resume them with /mmry:formation resume."
H22_CODEX="Your own hold is still on, so your helper agents stay paused until you resume them with the mmry_plugin formation_resume tool."
H22_START="Your own hold is still on"

@test "AH-63 round 6: resume on both prints H20b, keeps both and the stop request, and the helper is still refused" {
    printf 'both\n' > "$MARKER"; printf '0\n' > "$STOPREQ"
    run bash "$HH/formation-hold.sh" resume
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [ "$output" = "$H20B" ] || { echo "printed: $output"; return 1; }
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "both" ] && [ -f "$STOPREQ" ] || { echo "resume changed the hold files"; return 1; }
    _gate "$AGENT"
    [ "$(_decision "$output")" = "deny" ] && [ "$(_deny_reason "$output")" = "$H6" ] || { echo "the helper passed: $output"; return 1; }
}

@test "AH-64 round 6: resume on lead still prints H20, never H20b" {
    printf 'lead\n' > "$MARKER"
    run bash "$HH/formation-hold.sh" resume
    [ "$output" = "$H20" ] && [ "$output" != "$H20B" ] || { echo "printed: $output"; return 1; }
    [ "$(_owner "$MARKER")" = "lead" ] || { echo "owner now $(_owner "$MARKER")"; return 1; }
}

@test "AH-65 round 6 Codex: resume on both prints H20b under shape (a) and through formation_resume" {
    mkdir -p "$TEST_TMPDIR/codexhome"
    local m="$TMPDIR/.mmry-hold-conv-hold-$$" out kept=0
    printf 'both\n' > "$m"
    run env MMRY_HOST=codex CODEX_SESSION_ID="conv-hold-$$" CODEX_HOME="$TEST_TMPDIR/codexhome" MMRY_HOLD_CODEX_MODE=refuse-json \
        bash "$HH/formation-hold.sh" resume
    out="$(_mcp_call formation_resume '{}')"
    [ -f "$m" ] && [ "$(_owner "$m")" = "both" ] && kept=1
    rm -f "$m"
    [ "$output" = "$H20B" ] || { echo "printed: $output"; return 1; }
    [[ "$out" == *"$H20B"* ]] || { echo "tool: $out"; return 1; }
    [ "$kept" -eq 1 ] || { echo "the Codex resume changed the both hold"; return 1; }
}

@test "AH-66 round 6: HOLD LIFTED on both leaves self and prints H22 with /mmry:formation resume, right after the notice" {
    printf 'both\n' > "$MARKER"
    _check "$(_tx 13 "$H13" null 31)"
    [ -f "$MARKER" ] && [ "$(_owner "$MARKER")" = "self" ] || { echo "the lift did not leave self"; return 1; }
    [[ "$output" == *"DIRECTED TO YOU: ${H13}"$'\n'"  ${H22_CC}"* ]] || { echo "no H22 after the notice: $output"; return 1; }
    [ "$(grep -c "$H22_START" <<< "$output")" -eq 1 ] || { echo "H22 not printed exactly once: $output"; return 1; }
}

@test "AH-67 round 6 Codex: HOLD LIFTED on both prints H22 with the Codex resume tool and no slash command" {
    local csid="conv-hold-$$"
    mkdir -p "$TEST_TMPDIR/codexhome"
    _fake_service
    bash "$HH/formation-state.sh" set 4242 "$csid" >/dev/null 2>&1 || true
    local m="$TMPDIR/.mmry-hold-$csid"
    printf 'both\n' > "$m"
    run env MMRY_HOST=codex CODEX_SESSION_ID="$csid" CODEX_HOME="$TEST_TMPDIR/codexhome" FAKE_TX="$(_tx 14 "$H13" null 31)" \
        bash "$HH/formation-check.sh" < /dev/null
    bash "$HH/formation-state.sh" clear "$csid" >/dev/null 2>&1 || true
    _end_service
    local owner=""; [ -f "$m" ] && owner="$(_owner "$m")"
    rm -f "$m"
    [ "$owner" = "self" ] || { echo "the Codex lift left owner '$owner'"; return 1; }
    [[ "$output" == *"$H22_CODEX"* ]] || { echo "no Codex H22: $output"; return 1; }
    [[ "$output" != *"/mmry:"* ]] || { echo "a slash command reached Codex: $output"; return 1; }
}

@test "AH-68 round 6: HOLD LIFTED on lead (removed) or on self (kept) prints no H22" {
    printf 'lead\n' > "$MARKER"
    _check "$(_tx 15 "$H13" null 31)"
    [ ! -e "$MARKER" ] || { echo "marker kept after H13"; return 1; }
    [[ "$output" == *"$H13"* ]] || { echo "the notice was not shown: $output"; return 1; }
    [[ "$output" != *"$H22_START"* ]] || { echo "H22 on a lead lift: $output"; return 1; }
    printf 'self\n' > "$MARKER"
    _check "$(_tx 16 "$H13" null 31)"
    [ "$(_owner "$MARKER")" = "self" ] || { echo "self changed"; return 1; }
    [[ "$output" != *"$H22_START"* ]] || { echo "H22 with no both-to-self change: $output"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Round 7: the Codex wait ends on the clock, 45 s from the hook's launch (B8)
# ---------------------------------------------------------------------------------------------
# On Codex 0.171.0 a PreToolUse hook that runs past its registered 60 s is ended and the held call
# goes ahead (v1.39/codex-session-result-139.md, B8). So the wait has to end by the clock, counted
# from the launch codex-hook.cmd stamps (MMRY_CODEX_HOOK_STARTED, cmd's %TIME%), and never by
# counting sleeps: on a loaded Windows machine each sleep costs more than it asks for. These cases
# hand the gate a launch stamp 30 s old, so 15 s of real waiting is left (long enough for counted
# sleeps to fall behind the clock, which is the failure), and a sleep on PATH that costs one second
# more than its argument and logs each argument with the epoch second it started. The test's own
# timeout, 58 s from the stamp, ends a gate that would have waited on (status 124), so a red here
# costs 28 s, not 75.
#
# WHAT IS ASSERTED, AND WHY NOT ONLY THE TOTAL. The cap is a decision the gate makes: it must never
# ask for a nap that runs past 45 s from launch. That is checked nap by nap from the log, so it holds
# however slow the machine is. The total from launch is also checked, against 55 (45 plus process
# starts on a loaded machine, the slow sleep's extra second and whole-second clocks; measured at 52
# with other suites running) and against Codex's 60.

_slow_sleep() {
    SLOW="$TEST_TMPDIR/slow-bin"; mkdir -p "$SLOW"
    NAPLOG="$TEST_TMPDIR/naps.log"; : > "$NAPLOG"
    local real; real="$(command -v sleep)"
    cat > "$SLOW/sleep" <<EOF
#!/bin/sh
printf '%s %s\n' "\$1" "\$(date +%s)" >> "$NAPLOG"
exec "$real" "\$(( \$1 + 1 ))"
EOF
    chmod +x "$SLOW/sleep"
}

# _bounded SECONDS CMD...: run CMD, ended after SECONDS with exit 124, as timeout does. Stock macOS
# (the CI runner) has neither timeout nor gtimeout, so there a watchdog does it: CMD runs in the
# background with this shell's stdin handed to it explicitly (a background job's stdin is otherwise
# /dev/null, which would drop the hook payload), and a sleeping watchdog sends TERM at the limit.
# A gate that never answers still ends the test with 124 instead of hanging it.
_bounded() {
    local s="$1"; shift
    if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"; return
    elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$s" "$@"; return
    fi
    local pid watch rc mark="$TEST_TMPDIR/bounded-expired.$$"
    rm -f "$mark"
    "$@" <&0 &
    pid=$!
    ( command sleep "$s"; : > "$mark"; kill -TERM "$pid" ) >/dev/null 2>&1 &
    watch=$!
    wait "$pid"; rc=$?
    kill "$watch" >/dev/null 2>&1; wait "$watch" 2>/dev/null
    if [[ -e "$mark" ]]; then rm -f "$mark"; return 124; fi
    return "$rc"
}

# cmd's %TIME% for the epoch second $1: a space-padded hour and hundredths, as cmd writes it.
_cmd_time() { local t; printf -v t '%(%k:%M:%S)T' "$1"; printf '%s.00' "$t"; }

# The launch stamp is read with printf's clock (bash 4.2+). Only codex-hook.cmd sets one, on Windows,
# where Git's bash is 5; the stock macOS bash 3.2 never gets a stamp and the gate then counts from its
# own start (launch 0). The stamped cases need that clock; AH-73 covers the no-stamp path everywhere.
_needs_launch_clock() {
    local probe=""
    printf -v probe '%(%s)T' -1 2>/dev/null || true
    [[ "$probe" =~ ^[0-9]+$ ]] || skip "the launch stamp needs bash 4.2+ (Windows Git bash); bash ${BASH_VERSION} never gets one, AH-73 covers it"
}

# Runs the Codex gate held, with the slow sleep, a launch stamp $1 seconds old, and the given env.
# STAMP is the launch's epoch second; SPENT is the seconds the gate took here.
_codex_timed() {
    local ago="$1"; shift
    local sid="conv-hold-$$"
    mkdir -p "$TEST_TMPDIR/codexhome"
    _slow_sleep
    local t0; t0=$(date +%s)
    STAMP=$(( t0 - ago ))
    local started=""
    (( ago == 0 )) || started="$(_cmd_time "$STAMP")"
    run _bounded "$(( 58 - ago ))" env PATH="$SLOW:$PATH" MMRY_HOST=codex CODEX_SESSION_ID="$sid" CODEX_HOME="$TEST_TMPDIR/codexhome" \
        MMRY_CODEX_HOOK_STARTED="$started" "$@" \
        sh "$HH/codex-hook.sh" formation-hold --gate <<< '{"session_id":"'"$sid"'","hook_event_name":"PreToolUse","tool_name":"shell","agent_id":"sub-1"}'
    SPENT=$(( $(date +%s) - t0 ))
}

# Every nap ends, as asked, by 45 s from launch, within 3 s (whole-second clocks on both sides, and
# the slow sleep's own start on a loaded machine); and the whole call ends by 55 s, under Codex's 60.
_inside_cap() {
    local total=$(( $1 + SPENT )) arg at
    while read -r arg at; do
        (( at - STAMP + arg <= 48 )) || { echo "a nap of $arg s asked $(( at - STAMP )) s from launch, past 45 s; naps (s, epoch): $(tr '\n' ' ' < "$NAPLOG")"; return 1; }
    done < "$NAPLOG"
    (( total <= 55 && total < 60 )) || { echo "took $total s from launch ($SPENT s here); naps (s, epoch): $(tr '\n' ' ' < "$NAPLOG")"; return 1; }
}

@test "AH-69 round 7 Codex: a held call with slow sleeps is refused with H6 by 45 s from launch, never after Codex's 60" {
    _needs_launch_clock
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    _codex_timed 30 MMRY_HOLD_WAIT_SECONDS=50 MMRY_HOLD_POLL_SECONDS=2
    rm -f "$TMPDIR/.mmry-hold-conv-hold-$$"
    [ "$status" -eq 0 ] || { echo "status $status (124: still waiting at the test's limit): $output"; return 1; }
    [ "$(_decision "$output")" = "deny" ] && [ "$(_deny_reason "$output")" = "$H6" ] || { echo "$output"; return 1; }
    _inside_cap 30
}

@test "AH-70 round 7 Codex: MMRY_HOLD_WAIT_SECONDS=90 is held to the 45 s cap from launch" {
    _needs_launch_clock
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    _codex_timed 30 MMRY_HOLD_WAIT_SECONDS=90 MMRY_HOLD_POLL_SECONDS=2
    rm -f "$TMPDIR/.mmry-hold-conv-hold-$$"
    [ "$status" -eq 0 ] || { echo "status $status (124: still waiting at the test's limit): $output"; return 1; }
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "$output"; return 1; }
    _inside_cap 30
}

@test "AH-71 round 7 Codex: a huge MMRY_HOLD_POLL_SECONDS cannot sleep past the cap; no nap is over 5 s or the time left" {
    _needs_launch_clock
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    _codex_timed 30 MMRY_HOLD_WAIT_SECONDS=50 MMRY_HOLD_POLL_SECONDS=1000
    rm -f "$TMPDIR/.mmry-hold-conv-hold-$$"
    [ "$status" -eq 0 ] || { echo "status $status (124: still waiting at the test's limit): $output"; return 1; }
    [ "$(_deny_reason "$output")" = "$H6" ] || { echo "$output"; return 1; }
    _inside_cap 30
    local n at
    while read -r n at; do
        (( n >= 1 && n <= 5 )) || { echo "a nap of '$n' s: $(tr '\n' ' ' < "$NAPLOG")"; return 1; }
    done < "$NAPLOG"
}

@test "AH-72 round 7 Codex: a hold lifted inside the wait still lets the call run (B7)" {
    local m="$TMPDIR/.mmry-hold-conv-hold-$$"
    printf 'self\n' > "$m"
    ( command sleep 1; rm -f "$m" ) &
    _codex_timed 0 MMRY_HOLD_WAIT_SECONDS=50 MMRY_HOLD_POLL_SECONDS=1
    wait
    rm -f "$m"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "status $status: $output"; return 1; }
}

@test "AH-73 round 7 Codex, no launch stamp (macOS and Linux, any bash): an override of 90 with slow sleeps is still refused with H6 by 45 s from the gate's start" {
    printf 'self\n' > "$TMPDIR/.mmry-hold-conv-hold-$$"
    _codex_timed 0 MMRY_HOLD_WAIT_SECONDS=90 MMRY_HOLD_POLL_SECONDS=1000
    rm -f "$TMPDIR/.mmry-hold-conv-hold-$$"
    [ "$status" -eq 0 ] || { echo "status $status (124: still waiting at the test's limit): $output"; return 1; }
    [ "$(_decision "$output")" = "deny" ] && [ "$(_deny_reason "$output")" = "$H6" ] || { echo "$output"; return 1; }
    # With no stamp the gate counts from its own start, so its deadline is measured from its first nap,
    # not from this test's clock: the shell's launch under load (9 s seen) is not the gate's to count.
    # Every nap must end by 45 s after the first, within 3 s; every nap 1 to 5 s; and the whole call,
    # launch included, still ends before Codex's 60.
    local first="" n at
    while read -r n at; do
        [[ -n "$first" ]] || first="$at"
        (( n >= 1 && n <= 5 )) || { echo "a nap of '$n' s: $(tr '\n' ' ' < "$NAPLOG")"; return 1; }
        (( at - first + n <= 48 )) || { echo "a nap of $n s asked $(( at - first )) s after the first, past 45 s; naps (s, epoch): $(tr '\n' ' ' < "$NAPLOG")"; return 1; }
    done < "$NAPLOG"
    [[ -n "$first" ]] || { echo "the gate never napped, so it did not wait at all"; return 1; }
    (( SPENT < 60 )) || { echo "took $SPENT s in all, past Codex's 60; naps (s, epoch): $(tr '\n' ' ' < "$NAPLOG")"; return 1; }
}
