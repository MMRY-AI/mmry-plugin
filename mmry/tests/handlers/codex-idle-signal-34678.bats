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
#
# ROUND 2 (lead 439, about 7:20 AM PT): "since Codex runs Stop hooks in parallel, do not rely on ordering
# between hooks. On the side branch, call the idle check and then the helper reconcile from one Codex Stop
# handler, in that order, with a bats test that proves the offer survives a same-turn clear."
# Codex runs every Stop hook of a turn at once (codex-rs hooks/src/engine/dispatcher.rs, FuturesUnordered at
# rust-v0.171.0), so the helper reconcile's clear could reach the service before the idle=1 check, which
# then found no helper mark and offered nothing.
#   CI9  a helper-marked member's Codex Stop: the service sees the idle=1 check BEFORE the reconcile's
#        clear, whichever order Codex starts the Stop registrations in
#   CI10 the offer survives a same-turn clear: the check's offered piece is kept, nothing marks it seen at
#        the Stop, the clear arrives after, and the member's next message shows the offer
#   CI11 exactly ONE Codex Stop registration runs both steps; no other Stop entry runs the reconcile
#   CI12 the reconcile inside it stays inside what is left of the registration: too little left for a
#        roster read and a clear starts none on the hook's clock: the detached subshell (#35032) sends it after
#        the idle check, at its own 12 s limit; no time for the 409 retry skips it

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
# A request body (the helper clear's), on one line beside the request log.
if [[ -n "${FAKE_BODY_LOG:-}" && "$data" == @* && -f "${data#@}" ]]; then
    { tr -d '\r\n' < "${data#@}"; printf '\n'; } >> "$FAKE_BODY_LOG"
fi
resp='{}'
case "$method $url" in
    "GET "*/transmissions/sent*) resp='{"formationId":45,"member":true,"messages":[]}' ;;
    "GET "*/transmissions*) resp="${FAKE_BODY:-[]}" ;;
    # The roster read (formation-helper.sh reconcile, round 2): FAKE_ROSTER when a case sets it.
    "GET "*/api/formations/45\?*) resp="${FAKE_ROSTER:-}"; [[ -n "$resp" ]] || resp='{}' ;;
    # The helper mark's clear (PUT .../members/505/helper, running false), round 2.
    "PUT "*/helper) resp='{"memberId":505,"changed":1}' ;;
esac
# THE SERVICE'S HELPER MARK AND OFFER (round 2), when a case sets FAKE_STATE: the mark is the file
# FAKE_STATE/mark; a clear (running false) removes it; an idle=1 check made WHILE the mark is held stores
# FAKE_OFFER as the offer, and every later check answers the stored offer, as the service keeps it.
if [[ -n "${FAKE_STATE:-}" ]]; then
    case "$method $url" in
        "PUT "*/helper)
            if [[ "$data" == @* && -f "${data#@}" ]] && grep -q '"running":false' "${data#@}"; then
                rm -f "$FAKE_STATE/mark"
            fi ;;
        "GET "*/transmissions/sent*) ;;
        "GET "*/transmissions\?*)
            if [[ "$url" == *"&idle=1"* && -f "$FAKE_STATE/mark" ]]; then
                printf '%s' "${FAKE_OFFER:-[]}" > "$FAKE_STATE/offer"
            fi
            resp='[]'
            [[ -f "$FAKE_STATE/offer" ]] && resp="$(cat "$FAKE_STATE/offer")" ;;
    esac
fi
code=200
[[ "$method $url" == "PUT "*/helper && -n "${FAKE_PUT_CODE:-}" ]] && code="$FAKE_PUT_CODE"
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
    # Red if: the Codex Stop check asks with the client's default 25-second limit, past its deadline,
    # or the one Stop registration is given more than the 35 seconds a Codex turn end already waited.
    _member
    local budget
    budget="$("$JQ" -r '[.hooks.Stop[]?.hooks[]? | select(.command | contains("codex-hook.sh\" formation-check")) | .timeout][0] // ""' \
        "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r')"
    [[ "$budget" =~ ^[0-9]+$ ]] || { echo "no Codex Stop registration for formation-check: [${budget}]"; return 1; }
    # Round 2: the one Stop handler also runs the helper reconcile, so the registration is the reconcile's
    # own former Codex Stop budget, 35 s: a Codex turn end waits no longer than it did. The idle check
    # inside it asks by 27 seconds from the launch (#34906) with its 3-second request.
    (( budget <= 35 )) || { echo "the Stop registration's timeout ${budget} is above the Codex Stop 35"; return 1; }
    _codex_hook Stop formation-check "$(_fixture main-stop)"
    local maxt
    maxt="$(_checks | sed -n 's/.*--max-time \([0-9]*\)$/\1/p' | head -1)"
    [[ "$maxt" =~ ^[0-9]+$ ]] || { echo "no request limit seen: $(_checks)"; return 1; }
    (( maxt + 4 < 15 )) || { echo "request limit ${maxt}s leaves no room in the idle check's 15s share"; return 1; }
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

# ---- round 2: one Codex Stop handler, the idle check then the helper reconcile -----------------------
# Codex starts every Stop registration of a turn at once and in no fixed order (dispatcher.rs,
# FuturesUnordered), so these cases run every Codex Stop registration in file order AND in reverse order:
# the order Codex happens to finish them in must not decide what the service sees.

# Every Codex Stop registration's command, in file order, one per line.
_stop_commands() {
    "$JQ" -r '.hooks.Stop[]?.hooks[]?.command | select(type == "string")' "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r'
}
# One registered command, run as Codex does (sh, payload on stdin). Appends to stop_output.
_run_registered() { # $1 command, $2 payload
    local out
    out="$(printf '%s' "$2" | env CODEX_HOME="$CODEX_DIR" sh -c "$1" 2>&1)" || true
    stop_output+="$out"
}
# Every Codex Stop registration, $1 forward or reverse, for payload $2. Sets stop_output.
_codex_stop_all() {
    local cmds=() line i
    while IFS= read -r line; do [[ -n "$line" ]] && cmds+=("$line"); done < <(_stop_commands)
    stop_output=""
    if [[ "$1" == reverse ]]; then
        for (( i = ${#cmds[@]} - 1; i >= 0; i-- )); do _run_registered "${cmds[$i]}" "$2"; done
    else
        for (( i = 0; i < ${#cmds[@]}; i++ )); do _run_registered "${cmds[$i]}" "$2"; done
    fi
}
# This member (505, a Wingman) as the service's roster shows it to its own session.
_own_roster() {
    printf '{"formation":{"id":45,"status":"Active"},"members":[{"id":11,"sessionId":null,"role":"Lead","leftDate":null},{"id":505,"sessionId":"%s","role":"Wingman","leftDate":null}]}' "$SID"
}
# The service holds the helper mark and the member's own Stop is to clear it: the helper has ended but its
# stop could not be recorded, so the helpers file holds clear:pending (as formation-helper.sh leaves it).
# #34906 (QA round 1, finding 1): while the file still LISTS a running helper, the Codex Stop keeps the mark
# and sends no clear (codex-formation-lead.bats 34906 R1), so CI9, CI10 and CI12, which are about the clear's
# order and budget, start from the state in which the Stop must clear.
_helper_marked() {
    printf '%s\n' "clear:pending" > "${TMPDIR:-/tmp}/.mmry-helpers-${SID}"
    mkdir -p "$TEST_TMPDIR/svc"; : > "$TEST_TMPDIR/svc/mark"; rm -f "$TEST_TMPDIR/svc/offer"
}
# Line numbers in the request log of the first idle=1 check and the first helper clear (PUT).
_line_of_idle() { tr -d '\r' < "$URLS" | grep -n -E '^GET [^ ]*/api/formations/45/transmissions\?[^ ]*&idle=1' | head -1 | cut -d: -f1; }
_line_of_clear() { tr -d '\r' < "$URLS" | grep -n -E '^PUT [^ ]*/api/formations/45/members/505/helper ' | head -1 | cut -d: -f1; }

@test "CI9: a helper-marked member's Codex Stop: the service sees the idle=1 check BEFORE the helper reconcile's clear, in either start order" {
    # Red if: the reconcile is its own Codex Stop registration again (started first, its clear lands
    # before the idle check), or the single Stop handler runs the reconcile before the check.
    local order idle clear
    for order in forward reverse; do
        _member; _helper_marked; : > "$URLS"
        FAKE_ROSTER="$(_own_roster)" FAKE_BODY='[]' _codex_stop_all "$order" "$(_fixture main-stop)"
        idle="$(_line_of_idle)"; clear="$(_line_of_clear)"
        [[ -n "$idle" ]] || { echo "${order}: no idle=1 check"; cat "$URLS"; return 1; }
        [[ -n "$clear" ]] || { echo "${order}: no helper clear"; cat "$URLS"; return 1; }
        (( idle < clear )) || { echo "${order}: the clear (line ${clear}) came before the idle check (line ${idle})"; cat "$URLS"; return 1; }
        [ "$(_idle_checks)" -eq 1 ] || { echo "${order}: idle checks $(_idle_checks)"; cat "$URLS"; return 1; }
    done
}

@test "CI10: the offer survives a same-turn clear: kept at the Stop, the clear arrives after, and the member's next message shows it" {
    # Red if: the clear can reach the service before the idle check (the service then holds no mark and
    # makes no offer), or the Stop marks the offered piece seen (the next message then shows nothing).
    local order seen_before bodies="$TEST_TMPDIR/bodies"
    for order in forward reverse; do
        _member; _helper_marked; : > "$URLS"; : > "$bodies"
        seen_before="$(_last_seen)"
        FAKE_STATE="$TEST_TMPDIR/svc" FAKE_OFFER="$(_directed)" FAKE_ROSTER="$(_own_roster)" FAKE_BODY_LOG="$bodies" \
            _codex_stop_all "$order" "$(_fixture main-stop)"
        # The service offered (it saw idle=1 while the mark was held), then received the clear.
        [[ -f "$TEST_TMPDIR/svc/offer" ]] || { echo "${order}: the service made no offer"; cat "$URLS"; return 1; }
        [[ ! -f "$TEST_TMPDIR/svc/mark" ]] || { echo "${order}: the clear never arrived"; cat "$URLS"; return 1; }
        grep -q '"running":false' "$bodies" || { echo "${order}: no running false clear: $(cat "$bodies")"; return 1; }
        # Nothing shown or marked seen at the Stop.
        [[ "$stop_output" != *CI-LINE-34678* ]] || { echo "${order}: the Stop showed the offer: ${stop_output}"; return 1; }
        [ "$(_last_seen)" = "$seen_before" ] || { echo "${order}: the Stop marked the offer seen: [$(_last_seen)]"; return 1; }
        # The member's next message shows it.
        FAKE_STATE="$TEST_TMPDIR/svc" FAKE_ROSTER="$(_own_roster)" _codex_hook UserPromptSubmit formation-check "$(_codex_prompt)"
        [[ "$output" == *CI-LINE-34678* ]] || { echo "${order}: the next message did not show the offer: ${output}"; cat "$URLS"; return 1; }
        bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    done
}

@test "CI11: exactly ONE Codex Stop registration runs both the idle check and the helper reconcile; no other Stop entry runs the reconcile" {
    # Red if: the reconcile is registered on Codex Stop on its own again, or the combined entry loses
    # either step (in its sh command or its Windows command).
    local hooks="$PLUGIN_ROOT/hooks/codex-hooks.json"
    local n_rec n_both
    n_rec="$("$JQ" -r '[.hooks.Stop[]?.hooks[]? | select(((.command // "") + " " + (.commandWindows // "")) | test("formation-helper|helper-reconcile"))] | length' "$hooks" | tr -d '\r')"
    [ "$n_rec" = "1" ] || { echo "Codex Stop entries running the reconcile: ${n_rec}"; return 1; }
    n_both="$("$JQ" -r '[.hooks.Stop[]?.hooks[]? | select(((.command // "") | test("formation-check") and test("helper-reconcile"))
        and ((.commandWindows // "") | test("formation-check") and test("helper-reconcile")))] | length' "$hooks" | tr -d '\r')"
    [ "$n_both" = "1" ] || { echo "Codex Stop entries running both steps: ${n_both}"; return 1; }
    # None runs formation-helper on its own on Stop.
    run "$JQ" -r '.hooks.Stop[]?.hooks[]? | (.command // ""), (.commandWindows // "")' "$hooks"
    [[ "$output" != *"formation-helper reconcile"* ]] || { echo "a separate reconcile is still registered: ${output}"; return 1; }
    # Claude Code's own Stop keeps its separate reconcile, unchanged in what it runs. Since #35389 the
    # helpers gate is in hooks-handlers/helper-gate.sh, named by the registration.
    run "$JQ" -r '.hooks.Stop[]?.hooks[]?.command' "$PLUGIN_ROOT/hooks/hooks.json"
    [[ "$output" == *'bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/helper-gate.sh" reconcile'* ]] || { echo "Claude Code Stop: ${output}"; return 1; }
    grep -qxF '    stop|reconcile) kind="helpers" ;;' "$PLUGIN_ROOT/hooks-handlers/helper-gate.sh" || { echo "the Claude Code reconcile is not behind the helpers gate"; return 1; }
    grep -qxF '    exec bash "$h/formation-helper.sh" "$action"' "$PLUGIN_ROOT/hooks-handlers/helper-gate.sh" || { echo "helper-gate.sh does not hand over to formation-helper.sh"; return 1; }
}

@test "CI12: the reconcile in the one Stop handler stays inside what is left of the registration (a simulated clock)" {
    # Red if: the combined handler hands the reconcile no budget, or the reconcile ignores it (it then
    # starts a roster read and a 12-second clear, or the 409 retry, with less time left than they take).
    local cmd helpers="${TMPDIR:-/tmp}/.mmry-helpers-${SID}"
    cmd="$(_registered Stop formation-check)"
    [[ "$cmd" == *helper-reconcile* ]] || { echo "the Codex Stop handler does not run the reconcile: ${cmd}"; return 1; }
    # 1. A registration with 12 seconds (MMRY_CODEX_STOP_SECS, the test's clock): after the idle check
    #    and the 4-second reserve, under the 17 a roster read (5) and a clear (12) need. The hook starts no
    #    clear on its own clock; #35032 (lead 439, option B): the detached subshell sends it after the idle
    #    check, at its own full limit (12 s), so it lands at this turn end and clear:pending is dropped.
    _member; _helper_marked; : > "$URLS"
    MMRY_CODEX_STOP_SECS=12 FAKE_ROSTER="$(_own_roster)" FAKE_BODY='[]' _codex_hook Stop formation-check "$(_fixture main-stop)"
    [ "$(_idle_checks)" -eq 1 ] || { echo "the idle check did not run: $(cat "$URLS")"; return 1; }
    local i
    for (( i = 0; i < 40; i++ )); do [[ -n "$(_line_of_clear)" ]] && break; sleep 1; done
    for (( i = 0; i < 20; i++ )); do [[ -d "${helpers}.lock" ]] || break; sleep 1; done
    [[ -n "$(_line_of_clear)" ]] || { echo "the detached subshell never sent the clear: $(cat "$URLS")"; return 1; }
    local idle_line; idle_line="$(tr -d '\r' < "$URLS" | grep -n -E '^GET [^ ]*/transmissions\?[^ ]*idle=1' | head -1 | cut -d: -f1)"
    (( $(_line_of_clear) > idle_line )) || { echo "the clear came before the idle check: $(cat "$URLS")"; return 1; }
    tr -d '\r' < "$URLS" | grep -E '^PUT [^ ]*/members/505/helper ' | head -1 | grep -q -- '--max-time 12' \
        || { echo "the clear was not the detached subshell's (12 s limit): $(cat "$URLS")"; return 1; }
    ! grep -qx 'clear:pending' "$helpers" 2>/dev/null || { echo "clear:pending outlived the clear: $(cat "$helpers")"; return 1; }
    # 2. Time for one clear but not its 409 retry (the reconcile itself handed 20 seconds): one PUT.
    _helper_marked; : > "$URLS"
    MMRY_FH_BUDGET_SECS=20 FAKE_PUT_CODE=409 FAKE_ROSTER="$(_own_roster)" \
        run bash -c 'printf "%s" "$1" | env MMRY_HOST=codex CODEX_SESSION_ID="$2" bash "$3" reconcile 2>&1' _ "$(_fixture main-stop)" "$SID" "$HH/formation-helper.sh"
    [ "$(tr -d '\r' < "$URLS" | grep -c '^PUT ')" -eq 1 ] || { echo "expected one clear, no retry: $(cat "$URLS")"; return 1; }
    grep -qx 'clear:pending' "$helpers" || { echo "no clear:pending after the busy clear: $(cat "$helpers" 2>/dev/null)"; return 1; }
    # 3. Control: with the whole reconcile budget (29 s) a 409 is retried once, as before.
    _helper_marked; : > "$URLS"
    MMRY_FH_BUDGET_SECS=31 FAKE_PUT_CODE=409 FAKE_ROSTER="$(_own_roster)" \
        run bash -c 'printf "%s" "$1" | env MMRY_HOST=codex CODEX_SESSION_ID="$2" bash "$3" reconcile 2>&1' _ "$(_fixture main-stop)" "$SID" "$HH/formation-helper.sh"
    [ "$(tr -d '\r' < "$URLS" | grep -c '^PUT ')" -eq 2 ] || { echo "expected the clear and its retry: $(cat "$URLS")"; return 1; }
}
