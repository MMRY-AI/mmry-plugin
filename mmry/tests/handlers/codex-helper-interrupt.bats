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
# #35033 (the branches 34678's review found unwatched; each seen red under a one-line break of its branch):
#   IH0  now proves the route by behaviour: the registered entry hands a spawn to formation-helper.sh tool
#   IH10 a clear refused (400): one PUT, clear:pending, the next Stop clears
#   IH11 a clear answered 409: retried only when both calls fit (26 s no, 27 s yes), pending either way
#   IH12 a clear answered 5xx; IH13 a clear with no answer at all: pending, the next Stop clears
#   IH14 the time boundary: 5 s left starts nothing in the hook and hands the clear to the detached sender (#35032);
#        6 s left is a 3 s read and a 3 s clear
#   IH15 a spawn with no answer is linked by the name asked for; an answer with no task name links nothing
#   IH16 a stopped helper's names are forgotten (interrupt, SubagentStop, a start that never met its spawn)
#   IH17 Claude Code's own PostToolUse entry with the same tool names changes nothing (the MMRY_HOST guard)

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
# The body: from a file (@path), or given as the argument itself (#35032: the early clear passes its body that
# way, it holds no secret).
body=""
if [[ "$data" == @* && -f "${data#@}" ]]; then body="$(tr -d '\r\n' < "${data#@}")"; elif [[ -n "$data" ]]; then body="$data"; fi
if [[ -n "${FAKE_BODY_LOG:-}" && -n "$body" ]]; then printf '%s\n' "$body" >> "$FAKE_BODY_LOG"; fi
resp='{}'
case "$method $url" in
    "GET "*/transmissions/sent*) resp='{"formationId":45,"member":true,"messages":[]}' ;;
    "GET "*/transmissions*) resp='[]' ;;
    "GET "*/api/formations/45\?*) resp="${FAKE_ROSTER:-}"; [[ -n "$resp" ]] || resp='{}' ;;
    "PUT "*/helper) resp='{"memberId":505,"changed":1}' ;;
esac
code=200
[[ "$method $url" == "PUT "*/helper && -n "${FAKE_PUT_CODE:-}" ]] && code="$FAKE_PUT_CODE"
# #35033: "fail" is a request that never got an answer (curl exits non-zero, as on a timeout); nothing changes.
[[ "$code" == "fail" ]] && exit 28
# The mark changes only when the service accepted the call (2xx); a refused or busy call changes nothing.
if [[ -n "${FAKE_STATE:-}" && "$method $url" == "PUT "*/helper && "$code" == 2?? && -n "$body" ]]; then
    if [[ "$body" == *'"running":true'* ]]; then : > "$FAKE_STATE/mark"; fi
    if [[ "$body" == *'"running":false'* ]]; then rm -f "$FAKE_STATE/mark"; fi
fi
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
    NAMES="${TMPDIR:-/tmp}/.mmry-helpernames-${SID}"
    unset FAKE_PUT_CODE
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
# A clear that does not go through leaves the mark, so wait for the clear's request itself (up to 40 s), then
# for the lock to be free.
_settle_put() { local i; for (( i = 0; i < 40; i++ )); do (( $(_n_puts) >= 1 )) && break; sleep 1; done; _settle_lock; }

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
    # #35033 Requirement 3: the route is proven by what the registered entry DOES, not by text in a file. The
    # spawn's main-thread PostToolUse, run through the one registered PostToolUse command, must reach
    # formation-helper.sh tool, which records the spawn's task name; nothing else writes that file.
    _codex_event PostToolUse "$(_fixture spawn-post)"
    grep -qx 'spawn:tick_loop' <(tr -d '\r' 2>/dev/null < "$NAMES") || {
        echo "the registered PostToolUse entry did not hand the spawn to formation-helper.sh tool: names [$(cat "$NAMES" 2>/dev/null)]"; return 1; }
    [ "$(_n_puts)" -eq 0 ] || { echo "a spawn alone sent a helper PUT: $(_puts)"; return 1; }
    rm -f "$NAMES"; _reset_log
    # An ordinary main-thread tool call: the after-tool message check runs, and nothing about helpers.
    _codex_event PostToolUse "$(_main_bash)"
    tr -d '\r' < "$URLS" | grep -qE '^GET [^ ]*/api/formations/45/transmissions\?' || { echo "no message check: $(cat "$URLS")"; return 1; }
    [ "$(_n_puts)" -eq 0 ] || { echo "a helper call on a Bash tool call: $(_puts)"; return 1; }
    [[ ! -e "$HELPERS" ]] || { echo "a helpers file on a Bash tool call: [$(_file)]"; return 1; }
    [[ ! -e "$NAMES" ]] || { echo "a names file on a Bash tool call: [$(cat "$NAMES")]"; return 1; }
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
    _drop_mid; _codex_event PostToolUse "$(_fixture interrupt-post)"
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

# ---- #35033: the branches 34678's tests left unwatched ------------------------------------------------
# Each case below was seen red under a one-line break of the branch it names (the break and the failure line
# are recorded in the 35033 handback), then green on the unchanged handler.

# A helper named NAME with agent AGENT, spawned and started through the registered Codex hooks. Unlike
# _spawned_and_started it does not reset the logs and works for a second or third helper.
_spawn_and_start() { # $1 name, $2 agent id
    _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c --arg n "$1" '.tool_input.task_name = $n | .tool_response = ("{\"task_name\":\"/root/" + $n + "\"}")')"
    _codex_event SubagentStart "$(_fixture subagent-start | "$JQ" -c --arg a "$2" '.agent_id = $a')"
}
# formation-helper.sh tool run on its own with a chosen budget (MMRY_FH_BUDGET_SECS, the seconds formation-check.sh
# hands it), so the handler's own edges are pinned apart from how the check computes the budget.
_helper_tool() { # $1 budget seconds, $2 payload
    _drop_mid   # the hook's own route: without the member-id cache (#35032 (a))
    # MMRY_FH_DEADLINE_SOD (#35032, Seat A) unset: the budget is taken exactly as given.
    printf '%s' "$2" | env -u MMRY_FH_DEADLINE_SOD CODEX_HOME="$CODEX_DIR" MMRY_HOST=codex MMRY_FH_BUDGET_SECS="$1" bash "$HH/formation-helper.sh" tool >/dev/null 2>&1 || true
}
# #35032 (a), lead 439: with the member-id cache the interrupt's clear goes to the detached sender (IB17 to IB19,
# IB23). IH9 to IH14 pin the hook's own route, the one a session without the cache (or with one for another
# Formation) still takes, so they drop the cache before the interrupt.
_drop_mid() { rm -f "${TMPDIR:-/tmp}/.mmry-helpermid-${SID}"; }
_names() { [[ -f "$NAMES" ]] || return 0; tr -d '\r' < "$NAMES"; }
_max_times() { # the --max-time of each GET roster read and each helper PUT, in order
    tr -d '\r' < "$URLS" | grep -E '^(GET [^ ]*/api/formations/45\?|PUT [^ ]*/helper )' | sed -n 's/^\([A-Z]*\) .*--max-time \([0-9]*\)$/\1 \2/p' | tr '\n' ' '
}
# After a clear that did not go through: the helper is gone from the list, kept as notkept, clear:pending is
# left, and the service still holds the mark. Then the member's next Stop sends running false and clears it.
_pending_then_stop_clears() { # $1 what to report, $2 the interrupted agent (default AGENT_A)
    local ag="${2:-$AGENT_A}"
    [[ -z "$(_running)" ]] || { echo "$1: the interrupted helper is still listed: [$(_file)]"; return 1; }
    grep -qx "notkept:${ag}" <(_file) || { echo "$1: the interrupted helper is not kept as tried: [$(_file)]"; return 1; }
    grep -qx 'clear:pending' <(_file) || { echo "$1: no clear:pending left: [$(_file)]"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "$1: the service lost the mark although the clear did not go through"; return 1; }
    unset FAKE_PUT_CODE
    _reset_log
    _codex_event Stop "$(_fixture main-stop)"
    [ "$(_n_puts)" -eq 1 ] || { echo "$1: the next Stop did not send the clear: $(cat "$URLS")"; return 1; }
    grep -q '"running":false' "$BODIES" || { echo "$1: the Stop's clear was not running false: $(cat "$BODIES")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "$1: the service still holds the mark after the Stop"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "$1: clear:pending outlived the Stop's clear: [$(_file)]"; return 1; }
}

@test "IH10: the interrupt's clear refused by the service (400): one PUT, no retry, clear:pending left, and the next Stop clears" {
    # Red if: a refused clear is taken as done (no clear:pending, so the mark would outlive the helper), or is
    # sent again.
    _spawned_and_started
    _drop_mid; FAKE_PUT_CODE=400 _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle_put
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs on a refused clear: $(_puts)"; return 1; }
    grep -q '"running":false' "$BODIES" || { echo "no running false: $(cat "$BODIES")"; return 1; }
    _pending_then_stop_clears "400"
    _no_retry_with_time 400
}

# #35033 QA F1 (Seat D): inside the 15-second registration the retry is off anyway, so the "retry only a 409"
# check is reached only with time for two clears. At 27 s (where IH11 sees a 409 sent twice) a clear that
# failed any other way must still be sent once.
_no_retry_with_time() { # $1 the clear's answer (a code, or fail)
    local ag="01a23406-a0b1-7c22-8d33-3467800f1$1"
    ag="${ag:0:36}"
    _spawn_and_start "f1_$1" "$ag"
    [[ -f "$SVC/mark" ]] || { echo "$1 at 27 s: setup: no mark"; return 1; }
    _reset_log
    FAKE_PUT_CODE="$1" _helper_tool 27 "$(_fixture interrupt-post | "$JQ" -c --arg t "f1_$1" '.tool_input.target = $t')"
    [ "$(_n_puts)" -eq 1 ] || { echo "$1 with 27 s left: expected one clear, not a retry: $(_puts)"; return 1; }
    _pending_then_stop_clears "$1 at 27 s" "$ag"
}

@test "IH11: the interrupt's clear answered 409 (the Formation is busy): retried once only when both calls fit the time left, and left pending either way" {
    # Red if: a 409 clear is not retried when there is time for it, is retried when there is not, or is not
    # left pending when it never went through.
    # 1. Inside the 15-second registration (at most 11 s left): no time for a second clear, so one PUT.
    _spawned_and_started
    _drop_mid; FAKE_PUT_CODE=409 _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle_put
    # #35032: on a loaded host the hook may hand the clear to the detached sender, which is not bound by the
    # registration and so may send the 409 once more. The hook itself never retries: one PUT, or two only when
    # both carry the sender's own 12-second limit (the hook's clear is at most 11 - 3 = 8).
    local np; np="$(_n_puts)"
    if [ "$np" -eq 2 ]; then
        [[ "$(_max_times)" == *"PUT 12 PUT 12 " ]] || { echo "409 with the registration's time: the hook retried: [$(_max_times)] $(_puts)"; return 1; }
    else
        [ "$np" -eq 1 ] || { echo "409 with the registration's time: helper PUTs: $(_puts)"; return 1; }
    fi
    _pending_then_stop_clears "409, no time to retry"
    # 2. The retry boundary, on the handler itself: 26 s is one second short of a 3-second read and two
    #    12-second clears (27), so one PUT; 27 s fits both, so the 409 is sent once more.
    # (Fresh agent ids: an agent already tried is not marked again, by design.)
    local ag26="01a23406-a0b1-7c22-8d33-346780000026" ag27="01a23406-a0b1-7c22-8d33-346780000027"
    _spawn_and_start other_a "$ag26"
    [[ -f "$SVC/mark" ]] || { echo "setup 26: no mark"; return 1; }
    _reset_log
    FAKE_PUT_CODE=409 _helper_tool 26 "$(_fixture interrupt-post | "$JQ" -c '.tool_input.target = "other_a"')"
    [ "$(_n_puts)" -eq 1 ] || { echo "409 with 26 s left: helper PUTs: $(_puts)"; return 1; }
    _pending_then_stop_clears "409 with 26 s" "$ag26"
    _spawn_and_start other_b "$ag27"
    [[ -f "$SVC/mark" ]] || { echo "setup 27: no mark"; return 1; }
    _reset_log
    FAKE_PUT_CODE=409 _helper_tool 27 "$(_fixture interrupt-post | "$JQ" -c '.tool_input.target = "other_b"')"
    [ "$(_n_puts)" -eq 2 ] || { echo "409 with 27 s left: expected the clear sent twice: $(_puts)"; return 1; }
    [ "$(_max_times)" = "GET 3 PUT 12 PUT 12 " ] || { echo "409 with 27 s left: limits [$(_max_times)]"; return 1; }
    _pending_then_stop_clears "409 with 27 s" "$ag27"
}

@test "IH12: the interrupt's clear answered 5xx: one PUT, clear:pending left, and the next Stop clears" {
    _spawned_and_started
    _drop_mid; FAKE_PUT_CODE=503 _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle_put
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs on a 503 clear: $(_puts)"; return 1; }
    _pending_then_stop_clears "503"
    _no_retry_with_time 503
}

@test "IH13: the interrupt's clear with no answer at all (the request failed): clear:pending left, and the next Stop clears" {
    # Red if: a clear whose answer never came is taken as done. It may or may not have reached the service, so
    # only a later running false makes sure.
    _spawned_and_started
    _drop_mid; FAKE_PUT_CODE=fail _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle_put
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs on a failed clear: $(_puts)"; return 1; }
    _pending_then_stop_clears "no answer"
    _no_retry_with_time fail
}

@test "IH14: the time boundary on both sides: 5 s left starts nothing in the hook and the detached sender clears (#35032); 6 s left starts a 3-second read and a 3-second clear" {
    # Red if: the clear is started with less than a 3-second read and 3 seconds for the clear, or is refused
    # when exactly that is left, or the clear's limit is not what is left after the read.
    _spawned_and_started
    _helper_tool 5 "$(_fixture interrupt-post)"
    [[ -z "$(_running)" ]] || { echo "5 s left: the interrupted helper is still listed: [$(_file)]"; return 1; }
    # #35032: nothing is started with 5 s; the detached sender, outside the hook's clock, sends the clear once.
    _settle
    [ "$(_n_puts)" -eq 1 ] || { echo "5 s left: the sender did not clear exactly once: $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "5 s left: the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "5 s left: clear:pending was not dropped: [$(_file)]"; return 1; }
    # The other side, on a fresh helper.
    _spawn_and_start other_a "$AGENT_B"
    _reset_log
    _helper_tool 6 "$(_fixture interrupt-post | "$JQ" -c '.tool_input.target = "other_a"')"
    [ "$(_max_times)" = "GET 3 PUT 3 " ] || { echo "6 s left: expected a 3 s read and a 3 s clear: [$(_max_times)] $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "6 s left: the clear did not clear the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "6 s left: clear:pending outlived a clear that went through: [$(_file)]"; return 1; }
}

@test "IH15: a spawn with no answer is linked by the name it asked for; a spawn whose answer names no task links nothing" {
    # Red if: a spawn with no tool_response is not linked (its interrupt would then leave the mark set), or a
    # spawn whose answer carries no task name is linked anyway (an interrupt could then clear a helper that
    # never started under that name).
    # 1. No answer (tool_response null): linked by tool_input.task_name; the interrupt clears.
    _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c '.tool_response = null')"
    grep -qx 'spawn:tick_loop' <(_names) || { echo "no answer: the spawn was not recorded by its asked name: [$(_names)]"; return 1; }
    _codex_event SubagentStart "$(_fixture subagent-start)"
    grep -qx "task:${AGENT_A}:tick_loop" <(_names) || { echo "no answer: no link after the start: [$(_names)]"; return 1; }
    _reset_log
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle
    [ "$(_n_puts)" -eq 1 ] || { echo "no answer: the interrupt did not clear: $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "no answer: the service still holds the mark"; return 1; }
    # 2. An answer without a task name (object or plain text): nothing is recorded, the start waits alone,
    #    and an interrupt naming the asked-for task changes nothing.
    local resp
    for resp in '{"status":"queued"}' 'spawn failed'; do
        rm -f "$NAMES" "$HELPERS" "$SVC/mark"; _reset_log
        _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c --arg r "$resp" '.tool_response = $r')"
        ! grep -q '^spawn:' <(_names) || { echo "answer [${resp}]: a spawn was recorded: [$(_names)]"; return 1; }
        _codex_event SubagentStart "$(_fixture subagent-start)"
        [ "$(_names)" = "await:${AGENT_A}" ] || { echo "answer [${resp}]: expected the start alone: [$(_names)]"; return 1; }
        [[ -f "$SVC/mark" ]] || { echo "answer [${resp}]: setup: the start did not set the mark"; return 1; }
        _reset_log
        _codex_event PostToolUse "$(_fixture interrupt-post)"
        _settle_lock
        [ "$(_n_puts)" -eq 0 ] || { echo "answer [${resp}]: the interrupt cleared a helper it cannot name: $(_puts)"; return 1; }
        [[ "$(_running)" == "$AGENT_A" ]] || { echo "answer [${resp}]: the helper left the list: [$(_file)]"; return 1; }
    done
}

@test "IH16: a helper's names are forgotten when it stops: after the interrupt, after SubagentStop, and a start that never met its spawn" {
    # Red if: a stopped helper's link stays in the names file, where a later helper spawned under the same
    # task name would be matched to the old agent.
    # 1. The interrupt forgets the link.
    _spawned_and_started
    grep -qx "task:${AGENT_A}:tick_loop" <(_names) || { echo "setup: no link: [$(_names)]"; return 1; }
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    _settle
    ! grep -q "${AGENT_A}" <(_names) || { echo "after the interrupt the link stayed: [$(_names)]"; return 1; }
    # 2. SubagentStop forgets the link.
    rm -f "$HELPERS" "$NAMES"
    _spawned_and_started
    _codex_event SubagentStop "$(_fixture subagent-stop)"
    ! grep -q "${AGENT_A}" <(_names) || { echo "after SubagentStop the link stayed: [$(_names)]"; return 1; }
    # 3. A start whose spawn never came (await:) is forgotten at its SubagentStop too.
    rm -f "$HELPERS" "$NAMES"
    _codex_event SubagentStart "$(_fixture subagent-start)"
    [ "$(_names)" = "await:${AGENT_A}" ] || { echo "setup: expected the start alone: [$(_names)]"; return 1; }
    _codex_event SubagentStop "$(_fixture subagent-stop)"
    ! grep -q "${AGENT_A}" <(_names) || { echo "after SubagentStop the await stayed: [$(_names)]"; return 1; }
    # The file is removed once empty.
    [[ ! -e "$NAMES" ]] || { echo "an empty names file was left: [$(_names)]"; return 1; }
}

@test "IH17: Claude Code: the same spawn and interrupt tool names, run through Claude Code's own PostToolUse entry, change nothing and send nothing" {
    # #35033 Requirement 2. The guard is formation-check.sh's MMRY_HOST == codex clause before the helper route.
    # Red if: that clause is removed, so a Claude Code session reaching a tool with the same name would drop a
    # helper and clear a mark Claude Code's own SubagentStop owns.
    _spawned_and_started
    local before_h before_n cch cmd p
    before_h="$(_file)"; before_n="$(_names)"
    # Claude Code runs ~/.claude/mmry/hooks-handlers/hook-guard.sh from its own copy of the handlers.
    cch="$TEST_TMPDIR/cc-home"
    mkdir -p "$cch/.claude/mmry"
    cp -R "$HH" "$cch/.claude/mmry/hooks-handlers"
    cmd="$("$JQ" -r '[.hooks.PostToolUse[] | select(.matcher == null) | .hooks[]?.command | select(type == "string" and contains("formation-check"))][0] // ""' "$PLUGIN_ROOT/hooks/hooks.json" | tr -d '\r')"
    [[ -n "$cmd" ]] || { echo "no Claude Code PostToolUse formation-check entry"; return 1; }
    for p in "$(_fixture interrupt-post)" "$(_fixture spawn-post | "$JQ" -c '.tool_input.task_name = "cc_task" | .tool_response = "{\"task_name\":\"/root/cc_task\"}"')"; do
        _reset_log
        printf '%s' "$p" | env -u MMRY_HOST -u CODEX_HOME -u CODEX_SESSION_ID -u CODEX_THREAD_ID \
            HOME="$cch" CLAUDE_CODE_SESSION_ID="$SID" sh -c "$cmd" >/dev/null 2>&1 || true
        tr -d '\r' < "$URLS" | grep -qE '^GET [^ ]*/api/formations/45/transmissions' || {
            echo "Claude Code's check did not run its message check (the case proves nothing): $(cat "$URLS")"; return 1; }
        [ "$(_file)" = "$before_h" ] || { echo "Claude Code changed the helpers file: [${before_h}] -> [$(_file)]"; return 1; }
        [ "$(_names)" = "$before_n" ] || { echo "Claude Code changed the names file: [${before_n}] -> [$(_names)]"; return 1; }
        [ "$(_n_puts)" -eq 0 ] || { echo "Claude Code sent a helper PUT: $(_puts)"; return 1; }
        [[ -f "$SVC/mark" ]] || { echo "Claude Code cleared the mark"; return 1; }
    done
}
