#!/usr/bin/env bats
# codex-interrupt-budget.bats - #35032: on Codex, the clear after a member interrupts its own helper ends inside
# Codex's 15-second PostToolUse registration, counted from the hook's launch, even when the helper handler itself
# is slow to start (a busy Windows machine: 6.5 to 9.6 seconds per process start, handback-34906-flaky-C.md).
#
# THE GAP (Seat D's QA of #34678, qa-34678-interrupt-D.md, proof 6 and recommended task 2). formation-check.sh
# computes the interrupt's budget (MMRY_FH_BUDGET_SECS: the registration, less the 4-second reserve, the launch
# and its own time) and THEN starts formation-helper.sh. The child's own start, which under load is the largest
# part, was counted by nothing: the child spent the whole budget again from its own start, so its roster read and
# clear could run past the registration, where Codex ends the hook.
#
# THE FIX. formation-check.sh also hands the child the deadline itself, as a second of the day by bash's printf
# clock (MMRY_FH_DEADLINE_SOD). The child counts what is left from that clock, so its own start is counted. A
# clear that no longer fits is not started, and the clear:pending already written leaves it for the member's next
# Stop (unchanged #34678 behaviour). A bash with no printf clock (stock macOS 3.2) hands no deadline, and the
# child takes its own SECONDS off the budget instead.
#
# Every case runs the commands hooks/codex-hooks.json registers, as Codex runs them (sh, payload on stdin), against
# a fake MMRY AI that keeps the helper mark and logs, for each request, the epoch second it started and its
# --max-time. A slow-start shim named bash, first on PATH, sleeps before running formation-helper.sh only.
#   IB1  the helper handler starts 9 s late (a 15 s registration, launch now): no roster read or clear is
#        started that could end after the registration; clear:pending is left, nothing is listed
#   IB2  the same, with a launch stamp (codex-hook.cmd's %TIME%) 2 s old and a 5 s late start: the same outcome
#   IB3  after IB1, the member's next Stop sends the clear exactly once and the mark is cleared
#   IB4  a 3 s late start: whatever is started ends inside the registration; a clear that is sent clears the
#        mark, and one that no longer fits (a loaded machine) is left pending
#   IB5  no late start: unchanged, one roster read and one clear, inside the registration
#   IB6  the roster read itself is slow (9 s): after it too little is left, so no clear is started and
#        clear:pending is left (the deadline is read again just before the clear; Seat D's QA finding F1)
#   IB7  formation-helper.sh tool called with a fixed deadline 11 s away and a 6 s roster read: the clear's
#        --max-time is cut to what is left of the deadline, and a 409 is not retried
#
# These cases do not edit codex-helper-interrupt.bats (Seat C's #35033 owns it); they read its fixtures.

load '../helpers/test-helper'

FIX="${BATS_TEST_DIRNAME}/../fixtures/codex-interrupt-34678"

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    SLOWBIN="$TEST_TMPDIR/slow-bin"
    URLS="$TEST_TMPDIR/urls"
    BODIES="$TEST_TMPDIR/bodies"
    SVC="$TEST_TMPDIR/svc"
    mkdir -p "$BIN" "$SLOWBIN" "$SVC"
    : > "$URLS"; : > "$BODIES"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI: logs "METHOD URL --max-time N at EPOCH" and each request body; keeps the helper mark.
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
printf '%s %s --max-time %s at %s\n' "$method" "$url" "$maxt" "$(date +%s)" >> "$FAKE_URL_LOG"
# A slow roster read (IB6, IB7): the answer takes FAKE_GET_DELAY seconds, as a loaded host's read and parse can.
if [[ "$method $url" == "GET "*/api/formations/45\?* && -n "${FAKE_GET_DELAY:-}" ]]; then sleep "$FAKE_GET_DELAY"; fi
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
    # The slow start: a "bash" first on PATH that sleeps FAKE_HELPER_START_DELAY seconds before running
    # formation-helper.sh, and runs everything else at once.
    local real_bash; real_bash="$(command -v bash)"
    cat > "$SLOWBIN/bash" <<EOF
#!/bin/sh
case "\$1" in
    *formation-helper.sh) [ -n "\${FAKE_HELPER_START_DELAY:-}" ] && sleep "\$FAKE_HELPER_START_DELAY" ;;
esac
exec "$real_bash" "\$@"
EOF
    chmod +x "$SLOWBIN/bash"
    export PATH="$BIN:$PATH"
    export FAKE_URL_LOG="$URLS" FAKE_BODY_LOG="$BODIES" FAKE_STATE="$SVC"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    export MMRY_IDLE_POLL_SECONDS=2 MMRY_IDLE_POLL_INTERVAL=1 MMRY_FORMATION_LISTEN_MINUTES=1
    unset MMRY_HOST CODEX_HOME CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID \
        MMRY_FORMATION_MODE MMRY_CONFIG_FILE MMRY_FH_BUDGET_SECS MMRY_FH_DEADLINE_SOD MMRY_CODEX_TOOL_SECS \
        MMRY_CODEX_STOP_SECS MMRY_CODEX_HOOK_STARTED FAKE_HELPER_START_DELAY
    export CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg"
    CODEX_DIR="$TEST_TMPDIR/codex-home"
    mkdir -p "$CLAUDE_CONFIG_DIR" "$CODEX_DIR"
    HH="$PLUGIN_ROOT/hooks-handlers"
    JQ="$(command -v jq)"
    SID="$(_fixture spawn-post | "$JQ" -r '.session_id' | tr -d '\r')"
    AGENT_A="$(_fixture subagent-start | "$JQ" -r '.agent_id' | tr -d '\r')"
    HELPERS="${TMPDIR:-/tmp}/.mmry-helpers-${SID}"
    export FAKE_ROSTER
    FAKE_ROSTER="$(printf '{"formation":{"id":45,"status":"Active"},"members":[{"id":11,"sessionId":null,"role":"Lead","leftDate":null},{"id":505,"sessionId":"%s","role":"Wingman","leftDate":null}]}' "$SID")"
    bash "$HH/formation-state.sh" set 45 "$SID" >/dev/null
}

teardown() {
    bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    mmry_teardown_tmp "$TEST_TMPDIR"
}

_fixture() { grep -v '^#' "$FIX/$1.json" | tr -d '\r'; }

# Every command registered on EVENT, run in file order as Codex runs each (sh, payload on stdin). Extra
# VAR=value arguments after the payload are set for those commands only.
_codex_event() { # $1 event, $2 payload, [VAR=value ...]
    local ev="$1" payload="$2" cmds=() line i
    shift 2
    while IFS= read -r line; do [[ -n "$line" ]] && cmds+=("$line"); done < <(
        "$JQ" -r --arg e "$ev" '.hooks[$e][]?.hooks[]?.command | select(type == "string")' "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r')
    for (( i = 0; i < ${#cmds[@]}; i++ )); do
        printf '%s' "$payload" | env CODEX_HOME="$CODEX_DIR" "$@" sh -c "${cmds[$i]}" >/dev/null 2>&1 || true
    done
}

_puts() { tr -d '\r' < "$URLS" | grep -E '^PUT [^ ]*/api/formations/45/members/505/helper ' || true; }
_n_puts() { _puts | grep -c . || true; }
_running() { tr -d '\r' < "$HELPERS" 2>/dev/null | grep -E '^[A-Za-z0-9._-]{1,128}$' || true; }
_file() { tr -d '\r' < "$HELPERS" 2>/dev/null || true; }
_reset_log() { : > "$URLS"; : > "$BODIES"; }

_spawned_and_started() {
    _codex_event PostToolUse "$(_fixture spawn-post)"
    _codex_event SubagentStart "$(_fixture subagent-start)"
    [[ "$(_running)" == "$AGENT_A" ]] || { echo "setup: the helper is not listed: [$(_file)]"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "setup: the start did not set the mark: $(cat "$URLS")"; return 1; }
    _reset_log
}

# Every roster read and helper call the interrupt started must be able to end by LAUNCH + 15 (the registration):
# its start second plus its --max-time. Whole-second clocks on both sides, so one second of slack.
_inside_registration() { # $1 launch epoch second
    local line start maxt bad=""
    while IFS= read -r line; do
        [[ "$line" =~ --max-time\ ([0-9]+)\ at\ ([0-9]+)$ ]] || continue
        maxt="${BASH_REMATCH[1]}"; start="${BASH_REMATCH[2]}"
        (( start + maxt <= $1 + 15 + 1 )) || bad+="  ${line} (may end $(( start + maxt - $1 ))s after launch)"$'\n'
    done < <(tr -d '\r' < "$URLS" | grep -E '^(GET [^ ]*/api/formations/45\?|PUT [^ ]*/helper )')
    [[ -z "$bad" ]] || { printf 'requests that can run past the 15-second registration:\n%s' "$bad"; return 1; }
}

# The launch stamp is read with printf's clock (bash 4.2+); only codex-hook.cmd sets one, on Windows.
_needs_printf_clock() {
    local probe=""
    printf -v probe '%(%s)T' -1 2>/dev/null || true
    [[ "$probe" =~ ^[0-9]+$ ]] || skip "needs bash 4.2+ printf clock; bash ${BASH_VERSION} hands no deadline (IB5 covers the plain path)"
}
# cmd's %TIME% for the epoch second $1: a space-padded hour and hundredths, as cmd writes it.
_cmd_time() { local t; printf -v t '%(%k:%M:%S)T' "$1"; printf '%s.00' "$t"; }

# -----------------------------------------------------------------------------------------------------

@test "IB1: the helper handler starts 9 s late: nothing is started that could end after the registration, clear:pending is left" {
    # Red if: the child spends formation-check's whole budget again from its own late start (today: a roster
    # read and a clear of 10 s or so starting about 10 s after launch, ending near 20 s).
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(date +%s)
    _codex_event PostToolUse "$(_fixture interrupt-post)" PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=9
    _inside_registration "$launch"
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    if [ "$(_n_puts)" -eq 0 ]; then
        grep -qx 'clear:pending' <(_file) || { echo "no clear and no clear:pending left: [$(_file)]"; return 1; }
    fi
}

@test "IB2: a launch stamp 2 s old and a 5 s late start: the same, counted from codex-hook.cmd's launch" {
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(( $(date +%s) - 2 ))
    _codex_event PostToolUse "$(_fixture interrupt-post)" PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=5 \
        MMRY_CODEX_HOOK_STARTED="$(_cmd_time "$launch")"
    _inside_registration "$launch"
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    if [ "$(_n_puts)" -eq 0 ]; then
        grep -qx 'clear:pending' <(_file) || { echo "no clear and no clear:pending left: [$(_file)]"; return 1; }
    fi
}

@test "IB3: after a clear that did not fit, the member's next Stop sends it exactly once and the mark is cleared" {
    _needs_printf_clock
    _spawned_and_started
    _codex_event PostToolUse "$(_fixture interrupt-post)" PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=9
    [ "$(_n_puts)" -eq 0 ] || { echo "a clear was started 9 s late: $(cat "$URLS")"; return 1; }
    grep -qx 'clear:pending' <(_file) || { echo "no clear:pending left: [$(_file)]"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "setup: the mark is already gone"; return 1; }
    _reset_log
    _codex_event Stop "$(_fixture main-stop)"
    [ "$(_n_puts)" -eq 1 ] || { echo "the Stop sent $(_n_puts) clears: $(cat "$URLS")"; return 1; }
    grep -q '"running":false' "$BODIES" || { echo "the Stop's call was not a clear: $(cat "$BODIES")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending is still left: [$(_file)]"; return 1; }
    # And a second Stop sends nothing more.
    _reset_log
    _codex_event Stop "$(_fixture main-stop)"
    [ "$(_n_puts)" -eq 0 ] || { echo "a second Stop sent another clear: $(cat "$URLS")"; return 1; }
}

@test "IB4: a 3 s late start: whatever is started ends inside the registration; a clear sent clears the mark, one not sent is left pending" {
    # On an idle machine the clear fits and is sent (shortened); under load it may not, and then it must be left
    # pending rather than run past the registration. Both outcomes are correct; running past it is not.
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(date +%s)
    _codex_event PostToolUse "$(_fixture interrupt-post)" PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=3
    _inside_registration "$launch"
    if [ "$(_n_puts)" -eq 1 ]; then
        [[ ! -f "$SVC/mark" ]] || { echo "the mark was not cleared"; return 1; }
    else
        [ "$(_n_puts)" -eq 0 ] || { echo "helper PUTs: $(cat "$URLS")"; return 1; }
        grep -qx 'clear:pending' <(_file) || { echo "no clear and no clear:pending left: [$(_file)]"; return 1; }
    fi
}

@test "IB5: no late start: one roster read and one clear, inside the registration, as before" {
    _spawned_and_started
    local launch; launch=$(date +%s)
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    _inside_registration "$launch"
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the mark was not cleared"; return 1; }
}

@test "IB6: a 9 s roster read leaves too little for the clear: none is started, clear:pending is left" {
    # Red if: the deadline is read only before the roster read, so the clear starts after the slow read with
    # the limit computed before it (Seat D's F1: that second check had no test that could fail).
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(date +%s)
    _codex_event PostToolUse "$(_fixture interrupt-post)" FAKE_GET_DELAY=9
    local gets
    gets="$(tr -d '\r' < "$URLS" | grep -cE '^GET [^ ]*/api/formations/45\?' || true)"
    [ "$gets" -eq 1 ] || skip "setup: the roster read was not reached (budget under 6 s before it on this host): $(cat "$URLS")"
    _inside_registration "$launch"
    [ "$(_n_puts)" -eq 0 ] || { echo "a clear was started after the slow read: $(cat "$URLS")"; return 1; }
    grep -qx 'clear:pending' <(_file) || { echo "no clear:pending left: [$(_file)]"; return 1; }
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
}

@test "IB7: a fixed deadline 11 s away and a 6 s roster read: the clear is cut to what is left, and a 409 is not retried" {
    # Red if: the clear keeps the limit computed before the read (11 - 3 = 8 s), which runs past the deadline.
    _needs_printf_clock
    _spawned_and_started
    local now t dl dl_epoch
    printf -v t '%(%H:%M:%S)T' -1
    now=$(( 10#${t:0:2} * 3600 + 10#${t:3:2} * 60 + 10#${t:6:2} ))
    dl=$(( now + 11 )); dl_epoch=$(( $(date +%s) + 11 ))
    _fixture interrupt-post | env CODEX_HOME="$CODEX_DIR" MMRY_HOST=codex MMRY_FH_BUDGET_SECS=11 MMRY_FH_DEADLINE_SOD="$dl" \
        FAKE_GET_DELAY=6 FAKE_PUT_CODE=409 bash "$HH/formation-helper.sh" tool >/dev/null 2>&1 || true
    local n line maxt start
    n="$(_n_puts)"
    if [ "$n" -eq 0 ]; then
        # A loaded host can take more than 8 s here; then nothing fits and the clear must be pending.
        grep -qx 'clear:pending' <(_file) || { echo "no clear and no clear:pending: [$(_file)] $(cat "$URLS")"; return 1; }
        return 0
    fi
    [ "$n" -eq 1 ] || { echo "a 409 was retried with no time for it: $(cat "$URLS")"; return 1; }
    line="$(_puts)"
    [[ "$line" =~ --max-time\ ([0-9]+)\ at\ ([0-9]+)$ ]] || { echo "unreadable: $line"; return 1; }
    maxt="${BASH_REMATCH[1]}"; start="${BASH_REMATCH[2]}"
    (( maxt <= 6 )) || { echo "the clear kept a ${maxt}s limit after a 6 s read: $line"; return 1; }
    (( start + maxt <= dl_epoch + 1 )) || { echo "the clear may end $(( start + maxt - dl_epoch ))s after the deadline: $line"; return 1; }
    grep -qx 'clear:pending' <(_file) || { echo "the 409 clear did not leave clear:pending: [$(_file)]"; return 1; }
}
