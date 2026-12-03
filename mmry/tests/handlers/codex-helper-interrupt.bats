#!/usr/bin/env bats
# codex-helper-interrupt.bats - #34678: on Codex, the member interrupting its own helper ends that helper's mark.
#
# THE DEFECT (measured live 2026-12-01, Integration a6460e59, Codex 0.172.0; codex-session-result-139.md, "(b2)
# MEASURED"). A Codex member started a helper, and SubagentStart set the helper mark. The model then stopped
# the helper with Codex's own interrupt tool. Codex fired the main thread's PreToolUse and PostToolUse around
# that call, then Stop, and NO SubagentStop. The helpers file kept the agent id, the server kept the mark for
# 6+ minutes, and with no helper running the member's take of a queued piece went through. 34678 Requirement
# 4 says it must be refused ("You already hold work. ...").
#
# THE PAYLOADS are tests/fixtures/codex-interrupt-34678/*.json, captured live by member 588 (Codex CLI 0.172.0;
# R:/Intranet/ClaudeAI/plans/MMRY/v1.39/codex-interrupt-payload-C.md). What they establish:
#   - the main-thread spawn's PostToolUse (tool "collaborationspawn_agent") names the helper by task name
#     ("tick_loop", and "/root/tick_loop" in its response) and carries no agent id;
#   - the SubagentStart that follows carries the agent id and no task name;
#   - the interrupt's main-thread PostToolUse (tool "collaborationinterrupt_agent") names the helper by TASK
#     NAME, {"target":"tick_loop"}, never by agent id;
#   - main-thread payloads carry no agent_id.
# So the plugin links the two itself, and treats the interrupt as that helper's stop, through the same path as
# SubagentStop (formation-helper.sh): the agent leaves the helpers file, and when none is left the mark is
# cleared (PUT .../helper, running false) with the existing retry, budget and clear:pending rules.
#
# Every case runs the commands hooks/codex-hooks.json registers, as Codex runs them (sh, payload on stdin),
# against a fake MMRY AI that keeps the helper mark (running true sets it, running false clears it).
#   IH0  wiring: the one Codex PostToolUse entry (formation-check, 15 s, sh and Windows) hands the collaboration
#        tools to formation-helper.sh tool, and an ordinary tool call still runs only the message check
#   IH1  spawn "tick_loop", SubagentStart, then the interrupt with target "tick_loop": the agent leaves the
#        helpers file and exactly one PUT .../helper with running false; the mark is cleared
#   IH1b the same with target "/root/tick_loop"; IH1c with the bare agent id
#   IH2  two helpers running, interrupt one: only that one leaves the file, no PUT, the mark is kept
#   IH3  an interrupt payload carrying agent_id (a sub-agent's own call): nothing changes
#   IH4  an interrupt naming no helper this session knows: nothing changes
#   IH5  a non-interrupt main-thread PostToolUse (collaborationfollowup_task, Bash): exactly as today
#   IH6  a helpers-file line without a task name (the older form) still parses and still clears on SubagentStop
#   IH7  the interrupted helper resumed by a followup is not marked again, and its later SubagentStop sends nothing
#   IH8  SubagentStart before the spawn's PostToolUse (the two hooks race): the interrupt still finds the helper
#   IH9  the interrupt's clear stays inside what is left of the 15-second PostToolUse registration (a simulated
#        clock): too little left hands the clear to the detached sender (#35032), which sends it once

load '../helpers/test-helper'

FIX="${BATS_TEST_DIRNAME}/../fixtures/codex-interrupt-34678"

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    URLS="$TEST_TMPDIR/urls"
    BODIES="$TEST_TMPDIR/bodies"
    SVC="$TEST_TMPDIR/svc"
    mkdir -p "$BIN" "$SVC"
    : > "$URLS"; : > "$BODIES"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI: logs "METHOD URL --max-time N" and each request body; keeps the helper mark in FAKE_STATE/mark.
out=""; method="GET"; url=""; prev=""; maxt=""; data=""
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -X) method="$arg" ;;
        --max-time) maxt="$arg" ;;
        --data-binary) data="$arg" ;;
    esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s %s --max-time %s\n' "$method" "$url" "$maxt" >> "$FAKE_URL_LOG"
if [[ -n "${FAKE_BODY_LOG:-}" && "$data" == @* && -f "${data#@}" ]]; then
    { tr -d '\r\n' < "${data#@}"; printf '\n'; } >> "$FAKE_BODY_LOG"
fi
resp='{}'
case "$method $url" in
    "GET "*/transmissions/sent*) resp='{"formationId":45,"member":true,"messages":[]}' ;;
    "GET "*/transmissions*) resp='[]' ;;
    "GET "*/api/formations/45\?*) resp="${FAKE_ROSTER:-}"; [[ -n "$resp" ]] || resp='{}' ;;
    "PUT "*/helper) resp='{"memberId":505,"changed":1}' ;;
esac
if [[ -n "${FAKE_STATE:-}" && "$method $url" == "PUT "*/helper && "$data" == @* && -f "${data#@}" ]]; then
    if grep -q '"running":true' "${data#@}"; then : > "$FAKE_STATE/mark"; fi
    if grep -q '"running":false' "${data#@}"; then rm -f "$FAKE_STATE/mark"; fi
fi
code=200
[[ "$method $url" == "PUT "*/helper && -n "${FAKE_PUT_CODE:-}" ]] && code="$FAKE_PUT_CODE"
[[ -n "$out" ]] && printf '%s' "$resp" > "$out"
printf '%s' "$code"
exit 0
FAKECURL
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH"
    export FAKE_URL_LOG="$URLS" FAKE_BODY_LOG="$BODIES" FAKE_STATE="$SVC"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    export MMRY_IDLE_POLL_SECONDS=2 MMRY_IDLE_POLL_INTERVAL=1 MMRY_FORMATION_LISTEN_MINUTES=1
    unset MMRY_HOST CODEX_HOME CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID \
        MMRY_FORMATION_MODE MMRY_CONFIG_FILE MMRY_FH_BUDGET_SECS MMRY_CODEX_TOOL_SECS MMRY_CODEX_STOP_SECS
    export CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg"
    CODEX_DIR="$TEST_TMPDIR/codex-home"
    mkdir -p "$CLAUDE_CONFIG_DIR" "$CODEX_DIR"
    HH="$PLUGIN_ROOT/hooks-handlers"
    JQ="$(command -v jq)"
    SID="$(_fixture spawn-post | "$JQ" -r '.session_id' | tr -d '\r')"
    AGENT_A="$(_fixture subagent-start | "$JQ" -r '.agent_id' | tr -d '\r')"
    AGENT_B="01a23406-a0b1-7c22-8d33-34678000000b"
    HELPERS="${TMPDIR:-/tmp}/.mmry-helpers-${SID}"
    export FAKE_ROSTER
    FAKE_ROSTER="$(printf '{"formation":{"id":45,"status":"Active"},"members":[{"id":11,"sessionId":null,"role":"Lead","leftDate":null},{"id":505,"sessionId":"%s","role":"Wingman","leftDate":null}]}' "$SID")"
    bash "$HH/formation-state.sh" set 45 "$SID" >/dev/null
}

teardown() {
    bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    mmry_teardown_tmp "$TEST_TMPDIR"
}

# ---- the payloads -----------------------------------------------------------------------------------
_fixture() { grep -v '^#' "$FIX/$1.json" | tr -d '\r'; }
# A second helper: its spawn (task "build_docs") and its SubagentStart (AGENT_B).
_spawn_b() { _fixture spawn-post | "$JQ" -c '.tool_input.task_name = "build_docs" | .tool_response = "{\"task_name\":\"/root/build_docs\"}"'; }
_start_b() { _fixture subagent-start | "$JQ" -c --arg a "$AGENT_B" '.agent_id = $a'; }
# MSYS_NO_PATHCONV: on Git Bash an argument such as "/root/tick_loop" is otherwise rewritten into a Windows path
# before jq.exe sees it. (Codex hands the payload on stdin, where nothing is rewritten.)
_interrupt() { _fixture interrupt-post | MSYS_NO_PATHCONV=1 "$JQ" -c --arg t "$1" '.tool_input.target = $t'; }
_main_bash() { _fixture followup-post | "$JQ" -c '.tool_name = "Bash" | .tool_input = {"command":"date"} | .tool_response = "ok"'; }

# ---- the routes -------------------------------------------------------------------------------------
# The command hooks/codex-hooks.json registers on EVENT whose command names HANDLER. Empty when none.
_registered() { # $1 event, $2 handler
    "$JQ" -r --arg e "$1" --arg h "codex-hook.sh\" $2" \
        '[.hooks[$e][]?.hooks[]?.command | select(type == "string" and contains($h))][0] // ""' \
        "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r'
}
# Every command registered on EVENT, run in file order as Codex runs each (sh, payload on stdin).
_codex_event() { # $1 event, $2 payload
    local cmds=() line i out
    while IFS= read -r line; do [[ -n "$line" ]] && cmds+=("$line"); done < <(
        "$JQ" -r --arg e "$1" '.hooks[$e][]?.hooks[]?.command | select(type == "string")' "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r')
    event_output=""
    for (( i = 0; i < ${#cmds[@]}; i++ )); do
        out="$(printf '%s' "$2" | env CODEX_HOME="$CODEX_DIR" sh -c "${cmds[$i]}" 2>&1)" || true
        event_output+="$out"
    done
}

# ---- what the service saw, and what the session keeps -----------------------------------------------
_puts() { tr -d '\r' < "$URLS" | grep -E '^PUT [^ ]*/api/formations/45/members/505/helper ' || true; }
_n_puts() { _puts | grep -c . || true; }
_running() { tr -d '\r' < "$HELPERS" 2>/dev/null | grep -E '^[A-Za-z0-9._-]{1,128}$' || true; }
_file() { tr -d '\r' < "$HELPERS" 2>/dev/null || true; }
_reset_log() { : > "$URLS"; : > "$BODIES"; }
# #35032: on a loaded host the interrupt's hook can hand its clear to the detached sender, which lands just after
# the hook returns. Poll with a deadline (never a fixed sleep) until the mark is gone and no sender holds the
# session's helpers lock; _settle_lock waits only for the lock (cases where the mark must stay).
_settle() { local i; for (( i = 0; i < 40; i++ )); do [[ -f "$SVC/mark" || -d "${HELPERS}.lock" ]] || return 0; sleep 1; done; return 0; }
_settle_lock() { local i; for (( i = 0; i < 40; i++ )); do [[ -d "${HELPERS}.lock" ]] || return 0; sleep 1; done; return 0; }

# The member spawns "tick_loop" and Codex starts it: the mark is set and the helpers file lists AGENT_A.
_spawned_and_started() {
    _codex_event PostToolUse "$(_fixture spawn-post)"
    _codex_event SubagentStart "$(_fixture subagent-start)"
    [[ "$(_running)" == "$AGENT_A" ]] || { echo "setup: the helper is not listed: [$(_file)]"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "setup: the start did not set the mark: $(cat "$URLS")"; return 1; }
    _reset_log
}

# -----------------------------------------------------------------------------------------------------

@test "IH0: the collaboration tools reach the helper through the existing Codex PostToolUse check (one 15-second entry, sh and Windows); a Bash call does not" {
    # Red if: formation-check.sh stops handing the spawn and interrupt tools to formation-helper.sh, a second
    # PostToolUse entry is added (a process per tool call on Windows), or the entry's 15 seconds change.
    local hooks="$PLUGIN_ROOT/hooks/codex-hooks.json" n
    n="$("$JQ" -r '[.hooks.PostToolUse[]?.hooks[]?] | length' "$hooks" | tr -d '\r')"
    [ "$n" = "1" ] || { echo "Codex PostToolUse entries: ${n}"; return 1; }
    n="$("$JQ" -r '[.hooks.PostToolUse[]?.hooks[]? | select(((.command // "") | test("codex-hook.sh\" formation-check"))
        and ((.commandWindows // "") | test("formation-check"))) | .timeout][0] // ""' "$hooks" | tr -d '\r')"
    [ "$n" = "15" ] || { echo "PostToolUse formation-check timeout: ${n}"; return 1; }
    grep -q 'formation-helper.sh" tool' "$HH/formation-check.sh" || { echo "formation-check.sh does not route to formation-helper.sh tool"; return 1; }
    # An ordinary main-thread tool call: the after-tool message check runs, and nothing about helpers.
    _codex_event PostToolUse "$(_main_bash)"
    tr -d '\r' < "$URLS" | grep -qE '^GET [^ ]*/api/formations/45/transmissions\?' || { echo "no message check: $(cat "$URLS")"; return 1; }
    [ "$(_n_puts)" -eq 0 ] || { echo "a helper call on a Bash tool call: $(_puts)"; return 1; }
    [[ ! -e "$HELPERS" ]] || { echo "a helpers file on a Bash tool call: [$(_file)]"; return 1; }
}

@test "IH1: spawn tick_loop, SubagentStart, then the interrupt with target tick_loop: the helper leaves the file and exactly one PUT with running false" {
    # Red on develop (measured live): the interrupt is not a stop, so the helpers file keeps the agent and
    # the mark stays set, and a take that must be refused goes through.
    _spawned_and_started
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(_n_puts): $(cat "$URLS")"; return 1; }
    grep -q '"running":false' "$BODIES" || { echo "no running false: $(cat "$BODIES")"; return 1; }
    ! grep -q '"running":true' "$BODIES" || { echo "a running true was sent: $(cat "$BODIES")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "a clear that went through left clear:pending: [$(_file)]"; return 1; }
}

@test "IH1b: the interrupt naming the helper as /root/tick_loop clears it the same way" {
    _spawned_and_started
    _codex_event PostToolUse "$(_interrupt /root/tick_loop)"
    _settle
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(_n_puts): $(cat "$URLS")"; return 1; }
    grep -q '"running":false' "$BODIES" || { echo "no running false: $(cat "$BODIES")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IH1c: the interrupt naming the helper by its bare agent id clears it the same way" {
    _spawned_and_started
    _codex_event PostToolUse "$(_interrupt "$AGENT_A")"
    _settle
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(_n_puts): $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IH2: two helpers running, interrupt one: only that one leaves the file, no PUT, and the mark is kept" {
    # Red if: the interrupt clears every helper, or clears the mark while another helper still runs.
    _codex_event PostToolUse "$(_fixture spawn-post)"
    _codex_event SubagentStart "$(_fixture subagent-start)"
    _codex_event PostToolUse "$(_spawn_b)"
    _codex_event SubagentStart "$(_start_b)"
    [ "$(_running | grep -c .)" -eq 2 ] || { echo "setup: two helpers not listed: [$(_file)]"; return 1; }
    _reset_log
    _codex_event PostToolUse "$(_interrupt tick_loop)"
    _settle_lock
    [[ "$(_running)" == "$AGENT_B" ]] || { echo "expected only build_docs's agent left: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 0 ] || { echo "a PUT while a helper still runs: $(_puts)"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "the mark was cleared while build_docs runs"; return 1; }
    # Then build_docs is interrupted too: now the mark is cleared.
    _codex_event PostToolUse "$(_interrupt build_docs)"
    _settle
    [[ -z "$(_running)" ]] || { echo "build_docs still listed: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs after the last interrupt: $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IH3: an interrupt payload carrying agent_id (a sub-agent's own call) changes nothing" {
    _spawned_and_started
    local before; before="$(_file)"
    _codex_event PostToolUse "$(_fixture interrupt-post | "$JQ" -c --arg a "$AGENT_A" '. + {agent_id:$a,agent_type:"default"}')"
    [ "$(_file)" = "$before" ] || { echo "the helpers file changed: [${before}] -> [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 0 ] || { echo "a helper PUT: $(_puts)"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "the mark was cleared"; return 1; }
}

@test "IH4: an interrupt naming no helper this session knows changes nothing" {
    _spawned_and_started
    local before; before="$(_file)"
    local t
    for t in other_task /root/other_task 01a23406-ffff-7fff-8fff-34678000ffff ""; do
        _codex_event PostToolUse "$(_interrupt "$t")"
        [ "$(_file)" = "$before" ] || { echo "target [${t}]: the helpers file changed: [${before}] -> [$(_file)]"; return 1; }
        [ "$(_n_puts)" -eq 0 ] || { echo "target [${t}]: a helper PUT: $(_puts)"; return 1; }
    done
    # And an interrupt with no target at all.
    _codex_event PostToolUse "$(_fixture interrupt-post | "$JQ" -c '.tool_input = {}')"
    [ "$(_file)" = "$before" ] || { echo "no target: the helpers file changed: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 0 ] || { echo "no target: a helper PUT: $(_puts)"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "the mark was cleared"; return 1; }
}

@test "IH5: a non-interrupt main-thread PostToolUse (followup_task, Bash) behaves exactly as today" {
    _spawned_and_started
    local before; before="$(_file)"
    _codex_event PostToolUse "$(_fixture followup-post)"
    local followup_reqs; followup_reqs="$(tr -d '\r' < "$URLS" | sed 's/[?].*//' | sort)"
    [ "$(_file)" = "$before" ] || { echo "followup changed the helpers file: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 0 ] || { echo "followup sent a helper PUT: $(_puts)"; return 1; }
    _reset_log
    _codex_event PostToolUse "$(_main_bash)"
    [ "$(_file)" = "$before" ] || { echo "Bash changed the helpers file: [$(_file)]"; return 1; }
    [ "$(tr -d '\r' < "$URLS" | sed 's/[?].*//' | sort)" = "$followup_reqs" ] || {
        echo "followup and Bash differ: [${followup_reqs}] vs [$(cat "$URLS")]"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "the mark was cleared"; return 1; }
}

@test "IH6: a helpers-file line without a task name (the older form) still parses and still clears on SubagentStop" {
    # The file as the plugin before this change leaves it: a bare agent id, no name anywhere.
    printf '%s\n' "$AGENT_A" > "$HELPERS"
    : > "$SVC/mark"
    _codex_event SubagentStop "$(_fixture subagent-stop)"
    [[ -z "$(_running)" ]] || { echo "still listed after SubagentStop: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(_puts)"; return 1; }
    grep -q '"running":false' "$BODIES" || { echo "no running false: $(cat "$BODIES")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    # And with the new link alongside, a SubagentStop still clears exactly as before.
    _reset_log
    _spawned_and_started
    _codex_event SubagentStop "$(_fixture subagent-stop)"
    [[ -z "$(_running)" ]] || { echo "still listed after SubagentStop: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IH7: the interrupted helper resumed by a followup is not marked again, and its later SubagentStop sends nothing" {
    # As measured: interrupt, followup_task, the helper's own Bash PostToolUse, its SubagentStop, a second
    # interrupt. Clearing at the interrupt errs toward refusal (Requirement 4); a resumed helper is not re-marked.
    _spawned_and_started
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle
    [[ ! -f "$SVC/mark" ]] || { echo "the interrupt did not clear the mark"; return 1; }
    _reset_log
    _codex_event PostToolUse "$(_fixture followup-post)"
    _codex_event PostToolUse "$(_fixture helper-bash-post)"
    ! grep -q '"running":true' "$BODIES" || { echo "the resumed helper was marked again: $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the mark is set again"; return 1; }
    [ "$(tr -d '\r' < "$URLS" | grep -cE '^GET [^ ]*/api/formations/45\?' || true)" -eq 0 ] || {
        echo "the resumed helper's tool call read the roster: $(cat "$URLS")"; return 1; }
    _codex_event SubagentStop "$(_fixture subagent-stop)"
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle_lock
    [ "$(_n_puts)" -eq 0 ] || { echo "a PUT after the helper was already cleared: $(_puts)"; return 1; }
    [[ -z "$(_running)" ]] || { echo "listed again: [$(_file)]"; return 1; }
}

@test "IH8: SubagentStart before the spawn's PostToolUse (the two hooks race): the interrupt still finds the helper" {
    _codex_event SubagentStart "$(_fixture subagent-start)"
    _codex_event PostToolUse "$(_fixture spawn-post)"
    [[ "$(_running)" == "$AGENT_A" && -f "$SVC/mark" ]] || { echo "setup: [$(_file)]"; return 1; }
    _reset_log
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IH9: the interrupt's clear stays inside the 15-second PostToolUse registration (a simulated clock); too little left hands it to the detached sender, which clears once (#35032)" {
    # Red if: the interrupt is handed no budget, or ignores it, and starts a roster read and a 12-second
    # clear the registration cannot hold; or a clear it could not start is lost instead of left pending.
    # 1. With the registration's 15 seconds, the roster read and the clear the interrupt starts are limited
    #    to what is left after the 4-second reserve (15 - 4 = 11 at most, less what the check before took).
    _spawned_and_started
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    local total
    total="$(tr -d '\r' < "$URLS" | grep -E '^(GET [^ ]*/api/formations/45\?|PUT [^ ]*/helper )' \
        | sed -n 's/.*--max-time \([0-9]*\)$/\1/p' | awk '{s+=$1} END {print s+0}')"
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(cat "$URLS")"; return 1; }
    (( total + 4 <= 15 )) || { echo "the roster read and the clear may take ${total}s of the 15: $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the mark was not cleared"; return 1; }
    # 2. A registration with 6 seconds (MMRY_CODEX_TOOL_SECS, the test's clock): the hook starts no clear of its
    #    own, the helper leaves the file, and the detached sender (#35032) sends the clear once after the hook.
    _reset_log
    _codex_event PostToolUse "$(_fixture spawn-post)"
    _codex_event SubagentStart "$(_fixture subagent-start | "$JQ" -c --arg a "$AGENT_B" '.agent_id = $a')"
    [[ -f "$SVC/mark" ]] || { echo "setup: no mark"; return 1; }
    _reset_log
    MMRY_CODEX_TOOL_SECS=6 _codex_event PostToolUse "$(_fixture interrupt-post)"
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    local i
    for (( i = 0; i < 40; i++ )); do [[ -f "$SVC/mark" ]] || break; sleep 1; done
    for (( i = 0; i < 20; i++ )); do [[ -d "${HELPERS}.lock" ]] || break; sleep 1; done
    [ "$(_n_puts)" -eq 1 ] || { echo "the sender did not clear exactly once: $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
    # 3. The member's next Stop sends nothing more: the clear already went.
    _reset_log
    _codex_event Stop "$(_fixture main-stop)"
    [ "$(_n_puts)" -eq 0 ] || { echo "the Stop sent a second clear: $(cat "$URLS")"; return 1; }
}
