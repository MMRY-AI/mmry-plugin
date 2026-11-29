#!/usr/bin/env bats
# codex-idle-signal-34678.bats - #34678 (DD-209 in MMRY-AI/mmry): Codex's own-session-idle signal.
#
# Lead 439's ruling (2026-11-29, 6:07 AM PT): a member whose work runs in its helper is offered, and may
# take, one more queued piece only while its OWN session is idle. Claude Code says so with idle=1 from its
# idle watch (an asyncRewake Stop hook). Codex has no asyncRewake, so until this change no Codex check ever
# said idle and a helper-marked Codex member was never offered anything.
#
# THE CHANGE PROVED HERE: Codex's main-thread Stop runs the message check ONCE, synchronously, with idle=1.
# It shows nothing and marks nothing (codex-hook.sh discards a handler's exit code, and Codex reports a
# Stop hook's exit 2 as Failed and delivers nothing: measured, see codex-hook.sh and codex-manifest.bats),
# so whatever the check finds, the offer included, is shown by the member's next prompt or tool check.
#
# HELD: this branch is used only if the 1.39 Codex session's STEP B9b passes (I1 to I3: a main-thread
# Stop fires at the end of every Codex turn, with the session's id, after a UserPromptSubmit).
#
# THE PAYLOADS are tests/fixtures/codex-stop-34678/*.json, PROVISIONAL: built from codex-rs
# hooks/src/schema.rs at rust-v0.171.0, not captured. Swapping each file for the B9b capture is the only
# change needed: lines starting with # are dropped and the session id is read from the payload.
#
# Every case runs the command hooks/codex-hooks.json registers, as Codex runs it (sh, payload on stdin),
# unless it says otherwise, against a fake curl that logs "METHOD URL --max-time N" per request.
#   CI1  a main-thread Stop in a Formation: exactly one message check, with idle=1, nothing shown or marked;
#        the next prompt check shows the line
#   CI2  a sub-agent's SubagentStop (agent_id), and a Stop carrying agent_id: no idle=1
#   CI3  the Codex prompt check and after-tool check never send idle=1, before or after a Stop
#   CI4  a Stop with stop_hook_active true sends no check (no loop)
#   CI5  not in a Formation: nothing is sent
#   CI6  control: Claude Code's idle watch still sends idle=1 (QH17 and QH18 stay as they are)
#   CI7  the Stop check is held inside the registered Codex Stop budget
#   CI8  pin: a Codex Stop that meets the Formation upgrade refusal keeps the membership, so the member's
#        next prompt check says the sentence (the Stop has no channel to say it)

load '../helpers/test-helper'

FIX="${BATS_TEST_DIRNAME}/../fixtures/codex-stop-34678"

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    URLS="$TEST_TMPDIR/urls"
    mkdir -p "$BIN"
    : > "$URLS"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI: logs "METHOD URL --max-time N", answers FAKE_BODY for the message check.
out=""; method="GET"; url=""; prev=""; maxt=""
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -X) method="$arg" ;;
        --max-time) maxt="$arg" ;;
    esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s %s --max-time %s\n' "$method" "$url" "$maxt" >> "$FAKE_URL_LOG"
resp='{}'
case "$method $url" in
    "GET "*/transmissions/sent*) resp='{"formationId":45,"member":true,"messages":[]}' ;;
    "GET "*/transmissions*) resp="${FAKE_BODY:-[]}" ;;
esac
code=200
if [[ -n "${FAKE_REFUSE:-}" && "$url" == */api/formations/* ]]; then
    code=403
    resp='{"error":"Formation is an upgrade this account does not have yet, and an account administrator can add it on the account page at mmryai.com/account.","detail":null,"code":"formation_upgrade_required"}'
fi
[[ -n "$out" ]] && printf '%s' "$resp" > "$out"
printf '%s' "$code"
exit 0
FAKECURL
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH"
    export FAKE_URL_LOG="$URLS"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    # Should any case reach Claude Code's idle watch, it is held to one window of two seconds.
    export MMRY_IDLE_POLL_SECONDS=2 MMRY_IDLE_POLL_INTERVAL=1 MMRY_FORMATION_LISTEN_MINUTES=1
    unset MMRY_HOST CODEX_HOME CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID \
        MMRY_FORMATION_MODE MMRY_CONFIG_FILE
    export CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg"
    CODEX_DIR="$TEST_TMPDIR/codex-home"
    mkdir -p "$CLAUDE_CONFIG_DIR" "$CODEX_DIR"
    HH="$PLUGIN_ROOT/hooks-handlers"
    JQ="$(command -v jq)"
    # The session the fixtures name, read from the main-thread Stop so a captured file brings its own.
    SID="$(_fixture main-stop | "$JQ" -r '.session_id' | tr -d '\r')"
}

teardown() {
    bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    mmry_teardown_tmp "$TEST_TMPDIR"
}

# ---- the payloads -----------------------------------------------------------------------------------
_fixture() { grep -v '^#' "$FIX/$1.json" | tr -d '\r'; }
# Codex's UserPromptSubmit and PostToolUse, from the same schema.rs (UserPromptSubmitCommandInput,
# PostToolUseCommandInput), for the same session.
_codex_prompt() {
    printf '{"session_id":"%s","turn_id":"turn-p","transcript_path":null,"cwd":"/work/p34678","hook_event_name":"UserPromptSubmit","model":"gpt-5","permission_mode":"default","prompt":"carry on"}' "$SID"
}
_codex_post() {
    printf '{"session_id":"%s","turn_id":"turn-p","transcript_path":null,"cwd":"/work/p34678","hook_event_name":"PostToolUse","model":"gpt-5","permission_mode":"default","tool_name":"Bash","tool_input":{"command":"date"},"tool_response":"ok","tool_use_id":"call_1"}' "$SID"
}
# A directed line waiting for this member, as the service sends it.
_directed() {
    printf '[{"transmissionID":951,"senderRole":null,"senderSessionID":null,"senderUserID":null,"recipientMemberID":505,"content":"QUEUED WORK FOR YOU. CI-LINE-34678","sentDate":"2026-11-29T09:05:00"}]'
}

# ---- the routes -------------------------------------------------------------------------------------
# The command hooks/codex-hooks.json registers on EVENT for HANDLER. Empty when nothing is registered.
_registered() { # $1 event, $2 handler
    "$JQ" -r --arg e "$1" --arg h "codex-hook.sh\" $2" \
        '[.hooks[$e][]?.hooks[]?.command | select(type == "string" and contains($h))][0] // ""' \
        "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r'
}
# Runs it as Codex does: through sh, with the payload on stdin. Sets status and output (stdout and stderr).
_codex_hook() { # $1 event, $2 handler, $3 payload
    local cmd
    cmd="$(_registered "$1" "$2")"
    if [[ -z "$cmd" ]]; then status=0; output="(nothing registered on Codex $1 for $2)"; return 0; fi
    run bash -c 'printf "%s" "$1" | env CODEX_HOME="$2" sh -c "$3" 2>&1' _ "$3" "$CODEX_DIR" "$cmd"
}
# formation-check.sh itself on Codex, for a payload no registration would hand it.
_codex_direct() { # $1 payload
    run bash -c 'printf "%s" "$1" | env MMRY_HOST=codex CODEX_SESSION_ID="$2" bash "$3" 2>&1' _ "$1" "$SID" "$HH/formation-check.sh"
}

# ---- what the service saw ---------------------------------------------------------------------------
_checks() { tr -d '\r' < "$URLS" | grep -E '^GET [^ ]*/api/formations/45/transmissions\?' || true; }
_n_checks() { _checks | grep -c . || true; }
_idle_checks() { _checks | grep -c '&idle=1' || true; }
_member() { bash "$HH/formation-state.sh" set 45 "$SID" >/dev/null; }
_last_seen() { bash "$HH/formation-state.sh" get "$SID" | tr -d '\r'; }

# -----------------------------------------------------------------------------------------------------

@test "CI1: a Codex main-thread Stop in a Formation sends exactly one message check, with idle=1; it shows and marks nothing, and the next prompt shows the line" {
    # Red if: the Stop registration is removed from codex-hooks.json, the Codex Stop check stops sending
    # idle=1, or it shows and marks the batch on the Stop (exit 2 on stderr, which Codex never delivers).
    _member
    local seen_before; seen_before="$(_last_seen)"
    FAKE_BODY="$(_directed)" _codex_hook Stop formation-check "$(_fixture main-stop)"
    [ "$(_n_checks)" -eq 1 ] || { echo "message checks: $(_n_checks)"; cat "$URLS"; return 1; }
    [ "$(_idle_checks)" -eq 1 ] || { echo "the Stop check did not say idle: $(_checks)"; return 1; }
    [[ "$(_checks)" != *"tool=1"* ]] || { echo "the Stop check sent the tool marker: $(_checks)"; return 1; }
    [ "$status" -eq 0 ] || { echo "status ${status}"; return 1; }
    [[ "$output" != *CI-LINE-34678* ]] || { echo "the Stop showed the line, which Codex does not deliver: ${output}"; return 1; }
    [ "$(_last_seen)" = "$seen_before" ] || { echo "the Stop marked the batch seen: [$(_last_seen)]"; return 1; }
    # The member's next turn: its prompt check shows the line, and does not say idle.
    : > "$URLS"
    FAKE_BODY="$(_directed)" _codex_hook UserPromptSubmit formation-check "$(_codex_prompt)"
    [[ "$output" == *CI-LINE-34678* ]] || { echo "the next prompt did not show the line: ${output}"; return 1; }
    [ "$(_idle_checks)" -eq 0 ] || { echo "the prompt check said idle: $(_checks)"; return 1; }
}

@test "CI2: a Codex sub-agent's SubagentStop (agent_id), and a Stop carrying agent_id, send no idle=1" {
    # Red if: the agent_id test in formation-check.sh is removed, SubagentStop is counted as the member's
    # own turn ending, or formation-check is registered on Codex's SubagentStop with the agent test gone.
    _member
    local payload; payload="$(_fixture subagent-stop)"
    [[ "$(printf '%s' "$payload" | "$JQ" -r '.agent_id // ""')" != "" ]] || { echo "the fixture has no agent_id"; return 1; }
    _codex_hook SubagentStop formation-check "$payload"
    [ "$(_idle_checks)" -eq 0 ] || { echo "registered SubagentStop said idle: $(_checks)"; return 1; }
    # The handler itself, handed the SubagentStop directly.
    _codex_direct "$payload"
    [ "$(_idle_checks)" -eq 0 ] || { echo "SubagentStop said idle: $(_checks)"; return 1; }
    # A Stop that names an agent is a sub-agent's, whatever its event name says.
    _codex_hook Stop formation-check "$(_fixture main-stop | "$JQ" -c '. + {agent_id:"019a0001-helper-34678",agent_type:"worker"}')"
    [ "$(_idle_checks)" -eq 0 ] || { echo "a Stop with agent_id said idle: $(_checks)"; return 1; }
    [ "$(_n_checks)" -eq 0 ] || { echo "a sub-agent's event polled: $(_checks)"; return 1; }
}

@test "CI3: the Codex prompt check and after-tool check never send idle=1, before or after the member's Stop" {
    # Red if: either check passes the idle marker, or the Stop leaves the session marked idle for the
    # next turn's checks.
    _member
    _codex_hook UserPromptSubmit formation-check "$(_codex_prompt)"
    _codex_hook PostToolUse formation-check "$(_codex_post)"
    [ "$(_n_checks)" -eq 2 ] || { echo "expected the two checks: $(_checks)"; return 1; }
    [ "$(_idle_checks)" -eq 0 ] || { echo "a mid-turn check said idle: $(_checks)"; return 1; }
    _codex_hook Stop formation-check "$(_fixture main-stop)"
    : > "$URLS"
    _codex_hook UserPromptSubmit formation-check "$(_codex_prompt)"
    _codex_hook PostToolUse formation-check "$(_codex_post)"
    [ "$(_n_checks)" -eq 2 ] || { echo "expected the two checks after the Stop: $(_checks)"; return 1; }
    [ "$(_idle_checks)" -eq 0 ] || { echo "a check after the Stop said idle: $(_checks)"; return 1; }
}

@test "CI4: a Codex Stop with stop_hook_active true sends no second check" {
    # Red if: the stop_hook_active guard is removed, so a turn a Stop hook continued checks again.
    _member
    local payload; payload="$(_fixture stop-hook-active)"
    [ "$(printf '%s' "$payload" | "$JQ" -r '.stop_hook_active')" = "true" ] || { echo "the fixture is not stop_hook_active"; return 1; }
    _codex_hook Stop formation-check "$(_fixture main-stop)"
    [ "$(_n_checks)" -eq 1 ] || { echo "the first Stop: $(_checks)"; return 1; }
    : > "$URLS"
    _codex_hook Stop formation-check "$payload"
    [ "$(_n_checks)" -eq 0 ] || { echo "the continued turn's Stop checked again: $(_checks)"; return 1; }
    [ "$status" -eq 0 ] || { echo "status ${status}"; return 1; }
}

@test "CI5: a Codex Stop outside a Formation sends nothing" {
    # Red if: formation-check.sh asks the service without a membership record for the session.
    bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    _codex_hook Stop formation-check "$(_fixture main-stop)"
    [ "$status" -eq 0 ] || { echo "status ${status}"; return 1; }
    [ -z "$(tr -d '\r' < "$URLS")" ] || { echo "something was sent: $(cat "$URLS")"; return 1; }
    _codex_direct "$(_fixture main-stop)"
    [ -z "$(tr -d '\r' < "$URLS")" ] || { echo "the handler sent something: $(cat "$URLS")"; return 1; }
}

@test "CI6 control: Claude Code's idle watch still sends idle=1 at the member's own Stop" {
    # Red if: the Codex change reaches the Claude Code Stop path and drops or gates its idle=1.
    _member
    local payload
    payload="$(printf '{"session_id":"%s","hook_event_name":"Stop","stop_hook_active":false}' "$SID")"
    FAKE_BODY="$(_directed)" run bash -c 'printf "%s" "$1" | env -u MMRY_HOST CLAUDE_CODE_SESSION_ID="$2" bash "$3" 2>&1' _ "$payload" "$SID" "$HH/formation-check.sh"
    [ "$(_idle_checks)" -ge 1 ] || { echo "Claude Code's idle watch said no idle: $(_checks)"; return 1; }
    [[ "$output" == *CI-LINE-34678* ]] || { echo "Claude Code's idle watch did not wake with the line: ${output}"; return 1; }
}

@test "CI7: the Codex Stop check is held inside the registered Codex Stop budget" {
    # Red if: the Codex Stop check asks with the client's default 25-second limit, past the registration.
    _member
    local budget
    budget="$("$JQ" -r '[.hooks.Stop[]?.hooks[]? | select(.command | contains("codex-hook.sh\" formation-check")) | .timeout][0] // ""' \
        "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r')"
    [[ "$budget" =~ ^[0-9]+$ ]] || { echo "no Codex Stop registration for formation-check: [${budget}]"; return 1; }
    (( budget <= 15 )) || { echo "the Stop registration's timeout ${budget} is above the per-message 15"; return 1; }
    _codex_hook Stop formation-check "$(_fixture main-stop)"
    local maxt
    maxt="$(_checks | sed -n 's/.*--max-time \([0-9]*\)$/\1/p' | head -1)"
    [[ "$maxt" =~ ^[0-9]+$ ]] || { echo "no request limit seen: $(_checks)"; return 1; }
    (( maxt + 4 < budget )) || { echo "request limit ${maxt}s leaves no room in the ${budget}s registration"; return 1; }
}

@test "CI8 pin: a Codex Stop that meets the upgrade refusal keeps the membership, and the next prompt says the sentence" {
    # Green on arrival (no Stop check before the change). Red if: the Codex Stop check clears the local
    # membership on the refusal (the client's clear, or formation-check's own), so nobody is ever told.
    _member
    FAKE_REFUSE=1 _codex_hook Stop formation-check "$(_fixture main-stop)"
    [ "$status" -eq 0 ] || { echo "status ${status}"; return 1; }
    [[ "$output" != *"Formation is an upgrade"* ]] || { echo "the Stop printed the sentence, which Codex does not deliver: ${output}"; return 1; }
    [[ "$(_last_seen)" == "45 "* ]] || { echo "the Stop cleared the membership: [$(_last_seen)]"; return 1; }
    FAKE_REFUSE=1 _codex_hook UserPromptSubmit formation-check "$(_codex_prompt)"
    [[ "$output" == *"Formation is an upgrade this account does not have yet"* ]] || { echo "the next prompt did not say it: ${output}"; return 1; }
}
