#!/usr/bin/env bats
# codex-interrupt-budget.bats - #35032: on Codex, the clear after a member interrupts its own helper reaches the
# service within seconds of the interrupt, even when the hook starts late on a busy Windows machine, and never by
# a request that runs past the hook's own 15-second PostToolUse registration.
#
# THE GAP (Seat D's QA of #34678, qa-34678-interrupt-D.md, proof 6; the live run and the timing round,
# v1.39.1/r1-35032-windows-A.md and r1-35032-diag-A.md). On a loaded Windows host the hook itself started 8 to
# 20 s after Codex launched it, so nothing inside the hook could fit a roster read and a clear into 15 s. The
# clear was left as clear:pending for the member's Stop, and the Stop's reconcile, which ran after the idle check
# with what was left of 35 s, was handed 0 to 6 s and sent nothing: the mark stayed up to 28 minutes.
#
# THE FIX (lead 439, 2026-12-02).
#   - The hook never starts a request it cannot finish: formation-check.sh hands the helper the deadline itself
#     (MMRY_FH_DEADLINE_SOD), and the helper reads it before the roster read and again before the clear.
#   - A clear that does not fit is handed to a DETACHED sender (formation-helper.sh send), started with every
#     descriptor redirected so it outlives the hook and holds nothing Codex waits on. It takes the session's
#     helpers lock, re-reads the helpers file, and sends running false only when no helper is listed and
#     clear:pending is still set; on success it drops clear:pending.
#   - Every read, change and call on the helpers file is under that per-session lock (a mkdir directory, as old
#     as 90 s counts as stale), so a helper that starts between the queue and the send is seen by the sender.
#   - The member's Stop starts the same sender BEFORE its idle check, so a pending clear no longer waits on what
#     the idle check leaves.
#
# Every case runs the commands hooks/codex-hooks.json registers, as Codex runs them (sh, payload on stdin), against
# a fake MMRY AI that keeps the helper mark and logs, for each request, the epoch second it started and its
# --max-time. A slow-start shim named bash, first on PATH, sleeps before running formation-helper.sh tool only.
#   IB1  the hook's helper starts 9 s late: nothing the hook starts can run past the registration, and the clear
#        still reaches the service after the hook, from the detached sender; clear:pending is then gone
#   IB2  the same with a launch stamp (codex-hook.cmd's %TIME%) 2 s old and a 5 s late start
#   IB3  after that, the member's next Stop sends nothing more (a double send is harmless)
#   IB4  a 3 s late start: whatever the hook starts ends inside the registration, and the mark is cleared either
#        way (inside the hook or by the sender)
#   IB5  no late start: unchanged, one roster read and one clear, inside the registration
#   IB6  the roster read itself is slow (9 s): the hook starts no clear after it, and the sender clears
#   IB7  formation-helper.sh tool called with a fixed deadline 11 s away and a 6 s roster read: the clear's
#        --max-time is cut to what is left of the deadline, and a 409 is not retried
#   IB8  a 6-second registration (MMRY_CODEX_TOOL_SECS, no printf clock needed, so bash 3.2 too): the hook
#        returns first and the sender, still running after it, sends the clear
#   IB9  two senders at once (the interrupt's and the Stop's): exactly one clear
#   IB10 a helper that starts after the sender is queued and before it sends: no clear, the mark stays
#   IB11 a Stop whose reconcile gets no time (MMRY_CODEX_STOP_SECS=5) still clears a pending mark, by the
#        detached subshell, after its idle check (lead 439, option B: #34906's order)
#   IB12 a detached send that fails (500) leaves clear:pending; the next Stop sends it after its idle check,
#        exactly once
#   IB14 a live holder of the helpers lock: the spawn's hook takes no lock, returns inside its registration, and
#        records the name link (Seat D's F3: 21 s measured with the lock held)
#   IB15 the same for SubagentStart: the hook returns at once and a deferred copy sets the mark once the lock is free
#   IB16 the same for the interrupt: the hook returns at once and a deferred copy clears once the lock is free
#   IB17 the clear the hook cannot finish is sent from the helper already running (a forked subshell with the
#        member id it holds), never by a new bash process
#   IB18 the member-id cache: another Formation's entry leads to a roster read; a stale id refused (403) stays
#        pending, and the next Stop clears this member and rewrites the cache
#   IB19 no member-id cache: the subshell reads the roster, clears this member and writes the cache
#   IB20 the spawn and interrupt hooks run the helper logic in the hook's own shell (a forked subshell that
#        sources formation-helper.sh), never by starting a new bash for formation-helper.sh tool
#   IB21 the spawn's name link waits for the names-file lock (no read-modify-write while another holds it)
#   IB22 a spawn and its SubagentStart fired at once always link (six pairs)
#   IB23 with the member-id cache the interrupt decides from one payload jq and hands the clear to the detached
#        sender (no roster read, no config load before the fork)
#   IB24 a stamp-less lock (its holder cut off before the stamp) is taken over by the folder's age, on both locks
#   IB25 the cached route: 400, 503 and no answer send once and keep clear:pending; 409 is asked once more
#   IB26 a stale lock that cannot be taken over never hangs a hook: it waits its limit and returns
#   IB27 eight processes on one stale names lock, 20 rounds, stamp-less and stamped: never two holders at once
#        (seat I's race, tests/helpers/lock-race-35032.sh)
#   IB13 a live holder of the helpers lock: nothing in the Stop waits on it ahead of the idle check, and the
#        idle check still starts within 30 s of the Stop (waiting on the lock would take up to 60)
#
# codex-helper-interrupt.bats IH9 states the same contract for the plain 6-second registration.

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
# #35032 (the clear's own sender): the argument list as curl received it (IB28 to IB30 look for the key there),
# and what a "-K -" config on stdin carried (the header the sender must pass that way, not as an argument).
[[ -n "${FAKE_ARGV_LOG:-}" ]] && printf '%s %s\n' "$method" "$*" >> "$FAKE_ARGV_LOG"
case " $* " in
    *" -K - "*) if [[ -n "${FAKE_STDIN_LOG:-}" ]]; then cat >> "$FAKE_STDIN_LOG"; else cat > /dev/null; fi ;;
esac
printf '%s %s --max-time %s at %s\n' "$method" "$url" "$maxt" "$(date +%s)" >> "$FAKE_URL_LOG"
# A slow roster read (IB6, IB7): the answer takes FAKE_GET_DELAY seconds, as a loaded host's read and parse can.
if [[ "$method $url" == "GET "*/api/formations/45\?* && -n "${FAKE_GET_DELAY:-}" ]]; then sleep "$FAKE_GET_DELAY"; fi
# A slow clear (IB8): the helper call takes FAKE_PUT_DELAY seconds to answer.
if [[ "$method $url" == "PUT "*/helper && -n "${FAKE_PUT_DELAY:-}" ]]; then sleep "$FAKE_PUT_DELAY"; fi
# The body: from a file (@path), or given as the argument itself (the early clear, #35032, passes its body
# that way: it holds no secret).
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
# FAKE_PUT_CODES (#35032, IB35): one answer per helper call in turn ("500 200": the first call 500, then 200,
# and the last one for any later call), counted in a file beside the state.
if [[ "$method $url" == "PUT "*/helper && -n "${FAKE_PUT_CODES:-}" && -n "${FAKE_STATE:-}" ]]; then
    n=0; [[ -f "$FAKE_STATE/put-count" ]] && read -r n < "$FAKE_STATE/put-count"; n=$(( n + 1 )); printf '%s\n' "$n" > "$FAKE_STATE/put-count"
    set -- $FAKE_PUT_CODES; while (( n > 1 && $# > 1 )); do shift; n=$(( n - 1 )); done; code="$1"
fi
# #35032 (D's F6): FAKE_PUT_CODE=fail is a curl that got no answer at all; and only a 2xx answer changes the
# service's mark, as the server's own refusals change nothing.
[[ "$code" == fail ]] && exit 7
if [[ "$code" == 2* && -n "${FAKE_STATE:-}" && "$method $url" == "PUT "*/helper && -n "$body" ]]; then
    if [[ "$body" == *'"running":true'* ]]; then : > "$FAKE_STATE/mark"; fi
    if [[ "$body" == *'"running":false'* ]]; then rm -f "$FAKE_STATE/mark"; fi
fi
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
    *formation-check.sh) [ -n "\${FAKE_CHECK_START_DELAY:-}" ] && sleep "\$FAKE_CHECK_START_DELAY" ;;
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
        MMRY_CODEX_STOP_SECS MMRY_CODEX_HOOK_STARTED FAKE_HELPER_START_DELAY FAKE_GET_DELAY FAKE_PUT_DELAY FAKE_PUT_CODE \
        FAKE_PUT_CODES FAKE_CHECK_START_DELAY
    export CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg"
    CODEX_DIR="$TEST_TMPDIR/codex-home"
    mkdir -p "$CLAUDE_CONFIG_DIR" "$CODEX_DIR"
    HH="$PLUGIN_ROOT/hooks-handlers"
    JQ="$(command -v jq)"
    SID="$(_fixture spawn-post | "$JQ" -r '.session_id' | tr -d '\r')"
    AGENT_A="$(_fixture subagent-start | "$JQ" -r '.agent_id' | tr -d '\r')"
    AGENT_B="01a23406-a0b1-7c22-8d33-35032000000b"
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

# The PUTs with running false (the clears), counted from the body log.
_n_clears() { tr -d '\r' < "$BODIES" 2>/dev/null | grep -c '"running":false' || true; }
# Waits up to $1 seconds for at least $2 clears; prints how many arrived.
_await_clears() {
    local i n
    for (( i = 0; i < $1; i++ )); do n="$(_n_clears)"; (( n >= $2 )) && break; sleep 1; done
    _n_clears
}
# Waits until no sender holds the session's helpers lock (up to $1 seconds).
_await_unlocked() { local i; for (( i = 0; i < $1; i++ )); do [[ -d "${HELPERS}.lock" ]] || return 0; sleep 1; done; return 1; }
# The interrupt, run as Codex runs it, recording when the hook itself returned (HOOK_END, epoch second).
_interrupt_hook() { _codex_event PostToolUse "$(_fixture interrupt-post)" "$@"; HOOK_END=$(date +%s); }
# Requests the HOOK started (before it returned) must end by LAUNCH + 15; the sender's, started after, are its own.
_hook_inside_registration() { # $1 launch epoch second, $2 hook end epoch second
    local line start maxt bad=""
    while IFS= read -r line; do
        [[ "$line" =~ --max-time\ ([0-9]+)\ at\ ([0-9]+)$ ]] || continue
        maxt="${BASH_REMATCH[1]}"; start="${BASH_REMATCH[2]}"
        (( start <= $2 )) || continue
        # The detached subshell's requests (a roster read at 5 s, a clear at 12 s) can start before the hook has
        # returned; they are not on the hook's clock. The hook's own are a 3 s read and a clear of at most 8 s.
        [[ "$line" == PUT* && "$maxt" == 12 ]] && continue
        [[ "$line" == GET* && "$maxt" == 5 ]] && continue
        (( start + maxt <= $1 + 15 + 1 )) || bad+="  ${line} (may end $(( start + maxt - $1 ))s after launch)"$'\n'
    done < <(tr -d '\r' < "$URLS" | grep -E '^(GET [^ ]*/api/formations/45\?|PUT [^ ]*/helper )')
    [[ -z "$bad" ]] || { printf 'requests the hook started that can run past the 15-second registration:\n%s' "$bad"; return 1; }
}
# A helpers file holding only clear:pending, and the service holding the mark: the state a clear that did not fit
# leaves behind.
_pending_only() { printf 'clear:pending\n' > "$HELPERS"; : > "$SVC/mark"; _reset_log; }
# The sender, started directly as the hook starts it.
_send() { printf '{"session_id":"%s"}' "$SID" | env CODEX_HOME="$CODEX_DIR" MMRY_HOST=codex bash "$HH/formation-helper.sh" send >/dev/null 2>&1; }

# -----------------------------------------------------------------------------------------------------

@test "IB1: the helper starts 9 s late: the hook starts nothing past the registration, and the sender clears after it" {
    # Red if: a late hook either sends a clear that can run past 15 s, or leaves the clear for a later Stop.
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(date +%s)
    _interrupt_hook PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=9
    _hook_inside_registration "$launch" "$HOOK_END"
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service after the hook: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || { echo "the sender still holds the lock"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB2: a launch stamp 2 s old and a 5 s late start: the same, counted from codex-hook.cmd's launch" {
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(( $(date +%s) - 2 ))
    _interrupt_hook PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=5 MMRY_CODEX_HOOK_STARTED="$(_cmd_time "$launch")"
    _hook_inside_registration "$launch" "$HOOK_END"
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || { echo "the sender still holds the lock"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IB3: after the sender's clear, the member's next Stop sends nothing more" {
    _needs_printf_clock
    _spawned_and_started
    _interrupt_hook PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=9
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || { echo "the sender still holds the lock"; return 1; }
    _reset_log
    _codex_event Stop "$(_fixture main-stop)"
    _await_unlocked 20 || true
    sleep 3
    [ "$(_n_clears)" -eq 0 ] || { echo "the Stop sent another clear: $(cat "$URLS")"; return 1; }
}

@test "IB4: a 3 s late start: whatever the hook starts ends inside the registration, and the mark is cleared" {
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(date +%s)
    _interrupt_hook PATH="$SLOWBIN:$PATH" FAKE_HELPER_START_DELAY=3
    _hook_inside_registration "$launch" "$HOOK_END"
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "the mark was never cleared: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IB5: no late start: one roster read and one clear, inside the registration, as before" {
    _spawned_and_started
    local launch; launch=$(date +%s)
    _interrupt_hook
    _hook_inside_registration "$launch" "$HOOK_END"
    _await_unlocked 20 || true
    [ "$(_n_puts)" -eq 1 ] || { echo "helper PUTs: $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the mark was not cleared"; return 1; }
}

@test "IB6: a 9 s roster read: the hook starts no clear after it, and the sender clears" {
    # Red if: the deadline is read only before the roster read, so the hook's clear starts after the slow read
    # with the limit computed before it (Seat D's F1).
    _needs_printf_clock
    _spawned_and_started
    local launch; launch=$(date +%s)
    _interrupt_hook FAKE_GET_DELAY=9
    local gets
    gets="$(tr -d '\r' < "$URLS" | grep -cE '^GET [^ ]*/api/formations/45\?' || true)"
    (( gets >= 1 )) || skip "setup: the roster read was not reached (budget under 6 s before it on this host): $(cat "$URLS")"
    _hook_inside_registration "$launch" "$HOOK_END"
    [ "$(_await_clears 60 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 30 || true
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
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

@test "IB8: a 6-second registration: the hook returns first, and the sender, still running, sends the clear" {
    # No printf clock needed (MMRY_CODEX_TOOL_SECS is the tests' clock), so this runs on stock macOS bash 3.2 too.
    # Red if: the clear is left for a later Stop, or the hook waits for the sender instead of returning.
    _spawned_and_started
    local t0; t0=$(date +%s)
    _interrupt_hook MMRY_CODEX_TOOL_SECS=6 FAKE_PUT_DELAY=4
    local hook_secs=$(( HOOK_END - t0 ))
    (( hook_secs < 10 )) || { echo "the hook took ${hook_secs}s: it waited for the sender"; return 1; }
    [ "$(_n_clears)" -eq 0 ] || { echo "the clear arrived inside the hook, with too little time: $(cat "$URLS")"; return 1; }
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "the sender did not outlive the hook: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || { echo "the sender still holds the lock"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB9: two senders that overlap (the interrupt's and the Stop's): exactly one clear" {
    # Red if: the lock does not serialise the senders (Seat D's F4: without the lock this must send twice). The
    # first sender's clear takes 20 s to answer (longer than a second sender's own start on a loaded host); the
    # second starts while the first is inside it.
    _spawned_and_started
    _pending_only
    ( printf '{"session_id":"%s"}' "$SID" | env CODEX_HOME="$CODEX_DIR" MMRY_HOST=codex FAKE_PUT_DELAY=20 \
        bash "$HH/formation-helper.sh" send >/dev/null 2>&1 ) & local p1=$!
    local i
    # The request line is logged as the clear starts (its body only once it is answered, 20 s later).
    for (( i = 0; i < 60; i++ )); do (( $(_n_puts) >= 1 )) && break; sleep 1; done
    (( $(_n_puts) >= 1 )) || { echo "setup: the first sender never sent: $(cat "$URLS")"; return 1; }
    _send & local p2=$!
    wait "$p1" "$p2" || true
    [ "$(_n_clears)" -eq 1 ] || { echo "clears sent: $(_n_clears): $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
    [[ ! -d "${HELPERS}.lock" ]] || { echo "the lock was left behind"; return 1; }
}

@test "IB10: a helper that starts after the sender is queued and before it sends: no clear, the mark stays" {
    _spawned_and_started
    _pending_only
    # The lock held as a concurrent hook would hold it; the sender queues behind it.
    mkdir "${HELPERS}.lock"; date +%s > "${HELPERS}.lock/at"
    _send & local p=$!
    sleep 2
    # A new helper starts while the sender waits: it is listed and its own start set the mark.
    printf '%s\nclear:pending\n' "$AGENT_B" > "$HELPERS"
    rm -f "${HELPERS}.lock/at"; rmdir "${HELPERS}.lock"
    wait "$p" || true
    [ "$(_n_clears)" -eq 0 ] || { echo "the sender cleared the mark of a running helper: $(cat "$URLS")"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "the mark is gone"; return 1; }
    grep -qx "$AGENT_B" <(_file) || { echo "the new helper is no longer listed: [$(_file)]"; return 1; }
}

@test "IB11: a Stop whose reconcile gets no time still clears a pending mark, after its idle check, by the detached subshell" {
    # Red if: the pending clear waits on what the idle check leaves (the 28-minute stale mark, r1-35032-windows-A.md).
    _spawned_and_started
    _pending_only
    _codex_event Stop "$(_fixture main-stop)" MMRY_CODEX_STOP_SECS=5
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "the Stop left the mark: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB12: a detached send that fails leaves the clear pending; the next Stop sends it after its idle check, once" {
    # Red if: the Stop sends the pending clear before its idle check (#34906 needs the mark for the offer), or not
    # at all, or more than once.
    _spawned_and_started
    _pending_only
    printf '{"session_id":"%s"}' "$SID" | env CODEX_HOME="$CODEX_DIR" MMRY_HOST=codex FAKE_PUT_CODE=500 \
        bash "$HH/formation-helper.sh" send >/dev/null 2>&1
    grep -qx 'clear:pending' <(_file) || { echo "a failed send dropped clear:pending: [$(_file)]"; return 1; }
    : > "$SVC/mark"   # the fake drops the mark on any running false; a failed clear left it on the server
    _reset_log
    _codex_event Stop "$(_fixture main-stop)"
    _await_unlocked 20 || true
    [ "$(_n_clears)" -eq 1 ] || { echo "the Stop sent $(_n_clears) clears: $(cat "$URLS")"; return 1; }
    local put_line idle_line
    put_line="$(tr -d '\r' < "$URLS" | grep -nE '^PUT [^ ]*/helper ' | head -1 | cut -d: -f1)"
    idle_line="$(tr -d '\r' < "$URLS" | grep -nE '^GET [^ ]*/transmissions\?[^ ]*idle=1' | head -1 | cut -d: -f1)"
    [[ -n "$put_line" ]] || { echo "no clear: $(cat "$URLS")"; return 1; }
    [[ -n "$idle_line" ]] || { echo "no idle check: $(cat "$URLS")"; return 1; }
    (( put_line > idle_line )) || { echo "the pending clear came before the idle check: $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB13: a live holder of the helpers lock does not hold up the Stop's idle check, and nothing is cleared ahead of it" {
    # Red if: anything in the Stop waits on the lock (up to 60 s) ahead of the idle check, which then starts late
    # or not at all (Seat D's pre-read of the rework, lead 439).
    _spawned_and_started
    _pending_only
    mkdir "${HELPERS}.lock"; date +%s > "${HELPERS}.lock/at"   # a live holder: a sender or a hook mid-change
    local t0; t0=$(date +%s)
    _codex_event Stop "$(_fixture main-stop)" MMRY_CODEX_STOP_SECS=5
    local idle_at
    idle_at="$(tr -d '\r' < "$URLS" | grep -E '^GET [^ ]*/transmissions\?[^ ]*idle=1' | head -1 | sed -n 's/.* at \([0-9]*\)$/\1/p')"
    rm -f "${HELPERS}.lock/at"; rmdir "${HELPERS}.lock" 2>/dev/null || true
    [[ -n "$idle_at" ]] || { echo "the idle check never ran: $(cat "$URLS")"; return 1; }
    (( idle_at - t0 <= 30 )) || { echo "the idle check started $(( idle_at - t0 ))s after the Stop: it waited on the lock (up to 60 s): $(cat "$URLS")"; return 1; }
    local put_line idle_line
    put_line="$(tr -d '\r' < "$URLS" | grep -nE '^PUT [^ ]*/helper ' | head -1 | cut -d: -f1)"
    idle_line="$(tr -d '\r' < "$URLS" | grep -nE '^GET [^ ]*/transmissions\?[^ ]*idle=1' | head -1 | cut -d: -f1)"
    [[ -z "$put_line" ]] || (( put_line > idle_line )) || { echo "a clear went ahead of the idle check while another held the lock: $(cat "$URLS")"; return 1; }
}

# A live holder of the session's helpers lock (a detached sender mid-clear, or a hook mid-change).
_hold_lock() { mkdir "${HELPERS}.lock"; date +%s > "${HELPERS}.lock/at"; }
_release_lock() { rm -f "${HELPERS}.lock/at"; rmdir "${HELPERS}.lock" 2>/dev/null || true; }
_names_file() { tr -d '\r' < "${TMPDIR:-/tmp}/.mmry-helpernames-${SID}" 2>/dev/null || true; }

@test "IB14: with the helpers lock held, the spawn's hook returns inside its registration and records the name link" {
    # Red if: the spawn waits on the lock (Seat D's F3: 21 s, past the 15-second PostToolUse registration).
    printf 'clear:pending\n' > "$HELPERS"
    _hold_lock
    local t0; t0=$(date +%s)
    _codex_event PostToolUse "$(_fixture spawn-post)"
    local took=$(( $(date +%s) - t0 ))
    _release_lock
    (( took < 15 )) || { echo "the spawn's hook took ${took}s with the lock held"; return 1; }
    grep -qx 'spawn:tick_loop' <(_names_file) || { echo "no name link recorded: [$(_names_file)]"; return 1; }
}

@test "IB15: with the helpers lock held, SubagentStart returns at once and a deferred copy sets the mark when the lock frees" {
    _codex_event PostToolUse "$(_fixture spawn-post)"
    printf 'clear:pending\n' > "$HELPERS"
    _hold_lock
    local t0; t0=$(date +%s)
    _codex_event SubagentStart "$(_fixture subagent-start)"
    local took=$(( $(date +%s) - t0 ))
    (( took < 15 )) || { _release_lock; echo "the start's hook took ${took}s with the lock held"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { _release_lock; echo "the mark was set while another held the lock"; return 1; }
    _release_lock
    local i
    for (( i = 0; i < 60; i++ )); do [[ -f "$SVC/mark" ]] && break; sleep 1; done
    _await_unlocked 30 || true
    [[ -f "$SVC/mark" ]] || { echo "the deferred start never set the mark: $(cat "$URLS")"; return 1; }
    [[ "$(_running)" == "$AGENT_A" ]] || { echo "the helper is not listed: [$(_file)]"; return 1; }
}

@test "IB16: with the helpers lock held, the interrupt's hook returns at once and a deferred copy clears when the lock frees" {
    _spawned_and_started
    _hold_lock
    local t0; t0=$(date +%s)
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    local took=$(( $(date +%s) - t0 ))
    (( took < 15 )) || { _release_lock; echo "the interrupt's hook took ${took}s with the lock held"; return 1; }
    [[ -f "$SVC/mark" ]] || { _release_lock; echo "the mark was cleared while another held the lock"; return 1; }
    _release_lock
    [ "$(_await_clears 60 1)" -eq 1 ] || { echo "the deferred interrupt never cleared: $(cat "$URLS")"; return 1; }
    _await_unlocked 30 || true
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IB17: the clear the hook cannot finish is sent from the helper already running: no new bash, still after the hook" {
    # Red if: the send path starts a new bash process (formation-helper.sh send), whose start and library load
    # cost 8 to 14 s on a loaded Windows host (r1-35032-windows-A-r2.md). Lead 439: send from the helper that
    # is already running, detached, with the member id it already holds.
    local LOGBIN="$TEST_TMPDIR/log-bin" real_bash
    mkdir -p "$LOGBIN"; real_bash="$(command -v bash)"
    cat > "$LOGBIN/bash" <<SHIM
#!/bin/sh
printf '%s\n' "\$*" >> "$TEST_TMPDIR/bash-starts"
exec "$real_bash" "\$@"
SHIM
    chmod +x "$LOGBIN/bash"
    _spawned_and_started
    : > "$TEST_TMPDIR/bash-starts"
    _interrupt_hook PATH="$LOGBIN:$PATH" MMRY_CODEX_TOOL_SECS=6
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    ! grep -q 'formation-helper.sh send' "$TEST_TMPDIR/bash-starts" || { echo "the send path started a new bash: $(grep 'formation-helper.sh' "$TEST_TMPDIR/bash-starts")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB18: the member-id cache: another Formation's entry leads to a roster read; a stale id answered 403 stays pending and the next Stop clears and rewrites the cache" {
    # Red if: the subshell sends to a member id cached for another Formation without reading the roster, or a
    # clear refused for a stale id is taken as done, or the next Stop does not clear and correct the cache.
    local MIDF="${TMPDIR:-/tmp}/.mmry-helpermid-${SID}"
    # 1. A cache naming another Formation: the roster is read, the clear goes to this member (505), and the
    #    cache is rewritten.
    _spawned_and_started
    printf '99 777\n' > "$MIDF"
    _interrupt_hook MMRY_CODEX_TOOL_SECS=6
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "1: no clear: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    tr -d '\r' < "$URLS" | grep -qE '^GET [^ ]*/api/formations/45\?' || { echo "1: no roster read for a cache of another Formation: $(cat "$URLS")"; return 1; }
    ! tr -d '\r' < "$URLS" | grep -q '/members/777/' || { echo "1: sent to the other Formation's member: $(cat "$URLS")"; return 1; }
    [[ "$(tr -d '\r' < "$MIDF")" == "45 505" ]] || { echo "1: cache not rewritten: [$(cat "$MIDF")]"; return 1; }
    # 2. A stale id for this Formation (999), refused 403: clear:pending stays; nothing is taken as done.
    _spawn_and_start_b
    printf '45 999\n' > "$MIDF"
    _reset_log
    _interrupt_hook_b MMRY_CODEX_TOOL_SECS=6 FAKE_PUT_CODE=403
    local i
    for (( i = 0; i < 40; i++ )); do tr -d '\r' < "$URLS" | grep -q '^PUT [^ ]*/members/999/helper' && break; sleep 1; done
    _await_unlocked 20 || true
    tr -d '\r' < "$URLS" | grep -q '^PUT [^ ]*/members/999/helper' || { echo "2: the cached id was not used: $(cat "$URLS")"; return 1; }
    grep -qx 'clear:pending' <(_file) || { echo "2: a refused clear dropped clear:pending: [$(_file)]"; return 1; }
    # 3. The next Stop sends the pending clear to this member and rewrites the cache.
    _reset_log
    : > "$SVC/mark"
    _codex_event Stop "$(_fixture main-stop)"
    _await_unlocked 20 || true
    tr -d '\r' < "$URLS" | grep -q '^PUT [^ ]*/members/505/helper' || { echo "3: the Stop did not clear for 505: $(cat "$URLS")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "3: the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "3: clear:pending outlived the Stop: [$(_file)]"; return 1; }
    [[ "$(tr -d '\r' < "$MIDF")" == "45 505" ]] || { echo "3: the Stop did not rewrite the cache: [$(cat "$MIDF")]"; return 1; }
}

# A second helper (task "build_docs", agent AGENT_B), its start, and its interrupt.
_spawn_and_start_b() {
    _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c '.tool_input.task_name = "build_docs" | .tool_response = "{\"task_name\":\"/root/build_docs\"}"')"
    _codex_event SubagentStart "$(_fixture subagent-start | "$JQ" -c --arg a "$AGENT_B" '.agent_id = $a')"
    _await_unlocked 20 || true
}
_interrupt_hook_b() { _codex_event PostToolUse "$(_fixture interrupt-post | MSYS_NO_PATHCONV=1 "$JQ" -c '.tool_input.target = "build_docs"')" "$@"; HOOK_END=$(date +%s); }

@test "IB19: the member-id cache missing: the subshell reads the roster, clears this member and writes the cache" {
    local MIDF="${TMPDIR:-/tmp}/.mmry-helpermid-${SID}"
    _spawned_and_started
    rm -f "$MIDF"
    _reset_log
    _interrupt_hook MMRY_CODEX_TOOL_SECS=6
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    tr -d '\r' < "$URLS" | grep -qE '^GET [^ ]*/api/formations/45\?' || { echo "no roster read with no cache: $(cat "$URLS")"; return 1; }
    tr -d '\r' < "$URLS" | grep -q '^PUT [^ ]*/members/505/helper' || { echo "not cleared for 505: $(cat "$URLS")"; return 1; }
    [[ "$(tr -d '\r' < "$MIDF" 2>/dev/null)" == "45 505" ]] || { echo "cache not written: [$(cat "$MIDF" 2>/dev/null)]"; return 1; }
}

@test "IB20: the spawn and interrupt hooks decide and send in the hook's own shell: no new bash for formation-helper.sh tool" {
    # Red if: formation-check.sh starts a new bash for formation-helper.sh tool on the spawn or the interrupt.
    # On a loaded Windows host that start took 2.4 to 6.1 s and the helper's own start 3.5 to 9.6 s, which kept
    # the interrupt's clear past 10 s of the hook's first line in 4 of 9 rounds (r1-35032-windows-A-r3.md).
    # Lead 439: decide and send from formation-check.sh, which already runs with the client library loaded.
    local LOGBIN="$TEST_TMPDIR/log-bin" real_bash
    mkdir -p "$LOGBIN"; real_bash="$(command -v bash)"
    cat > "$LOGBIN/bash" <<SHIM
#!/bin/sh
printf '%s\n' "\$*" >> "$TEST_TMPDIR/bash-starts"
exec "$real_bash" "\$@"
SHIM
    chmod +x "$LOGBIN/bash"
    : > "$TEST_TMPDIR/bash-starts"
    _codex_event PostToolUse "$(_fixture spawn-post)" PATH="$LOGBIN:$PATH"
    _codex_event SubagentStart "$(_fixture subagent-start)"
    [[ "$(_running)" == "$AGENT_A" ]] || { echo "the spawn did not link the helper: [$(_file)]"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "the start did not set the mark: $(cat "$URLS")"; return 1; }
    ! grep -q 'formation-helper.sh tool' "$TEST_TMPDIR/bash-starts" || { echo "the spawn started a new bash: $(grep 'formation-helper.sh' "$TEST_TMPDIR/bash-starts")"; return 1; }
    _reset_log
    : > "$TEST_TMPDIR/bash-starts"
    local launch; launch=$(date +%s)
    _interrupt_hook PATH="$LOGBIN:$PATH"
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    ! grep -q 'formation-helper.sh' "$TEST_TMPDIR/bash-starts" || { echo "the interrupt started a new bash: $(grep 'formation-helper.sh' "$TEST_TMPDIR/bash-starts")"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
    _hook_inside_registration "$launch" "$HOOK_END"
}

@test "IB21: the spawn's name link waits for the names-file lock, then is written: no read-modify-write while another holds it" {
    # Red if: the spawn writes the names file while another hook holds its lock. R1 run 4 round 7 (9aac7fc): the
    # spawn's PostToolUse and the SubagentStart fired together, their read-modify-writes raced, the link for
    # busy_w9_7 was lost, and the interrupt then named no helper (r1-35032-windows-A-r4.md). Lead 439: in 35032.
    local NL="${TMPDIR:-/tmp}/.mmry-helpernames-${SID}.lock"
    mkdir "$NL"; date +%s > "$NL/at"
    ( _codex_event PostToolUse "$(_fixture spawn-post)" ) &
    local bg=$!
    sleep 2
    ! grep -q 'tick_loop' <(_names_file) || { rm -f "$NL/at"; rmdir "$NL"; wait "$bg"; echo "the spawn wrote while the lock was held: [$(_names_file)]"; return 1; }
    rm -f "$NL/at"; rmdir "$NL"
    wait "$bg"
    grep -qx 'spawn:tick_loop' <(_names_file) || { echo "no name link once the lock was free: [$(_names_file)]"; return 1; }
    [[ ! -d "$NL" ]] || { echo "the names-file lock was left behind"; return 1; }
}

@test "IB22: a spawn and its SubagentStart fired at the same moment always link: six pairs, six task links, nothing left waiting" {
    # Red if: a link is lost when the two hooks run at once (the race IB21 pins down deterministically).
    local i a
    for i in 1 2 3 4 5 6; do
        a="01a23406-a0b1-7c22-8d33-3503220000$(printf %02d "$i")"
        _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c --arg n "race_$i" '.tool_input.task_name = $n | .tool_response = ("{\"task_name\":\"/root/" + $n + "\"}")')" &
        _codex_event SubagentStart "$(_fixture subagent-start | "$JQ" -c --arg a "$a" '.agent_id = $a')" &
        wait
        _await_unlocked 20 || true
        grep -qx "task:${a}:race_$i" <(_names_file) || { echo "pair $i lost its link: [$(_names_file)]"; return 1; }
    done
    ! grep -qE '^(spawn|await):' <(_names_file) || { echo "entries left waiting: [$(_names_file)]"; return 1; }
}

@test "IB23: with the member-id cache, the interrupt decides from one payload jq and hands the clear to the detached sender: no roster read, no config load before the fork" {
    # Red if: the interrupt parses its payload with more than one jq, reads the roster, or clears inside the
    # hook after a config load. R1 run 4 (9aac7fc): that preamble cost 4.4 to 6.1 s before the send on a loaded
    # Windows host (r1-35032-windows-A-r4.md). Lead 439, (a): one jq plus the member-id cache.
    local LOGBIN="$TEST_TMPDIR/jq-bin" real_jq MIDF="${TMPDIR:-/tmp}/.mmry-helpermid-${SID}"
    mkdir -p "$LOGBIN"; real_jq="$(command -v jq)"
    cat > "$LOGBIN/jq" <<SHIM
#!/bin/sh
printf '%s\n' "\$*" | tr '\n' ' ' >> "$TEST_TMPDIR/jq-starts"; printf '\n' >> "$TEST_TMPDIR/jq-starts"
exec "$real_jq" "\$@"
SHIM
    chmod +x "$LOGBIN/jq"
    _spawned_and_started
    grep -q '^45 505$' "$MIDF" || { echo "setup: no member-id cache: [$(cat "$MIDF" 2>/dev/null)]"; return 1; }
    : > "$TEST_TMPDIR/jq-starts"
    _interrupt_hook PATH="$LOGBIN:$PATH"
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    local payload_jqs; payload_jqs=$(grep -c 'background_tasks\|\.target //' "$TEST_TMPDIR/jq-starts" || true)
    [ "$payload_jqs" -eq 1 ] || { echo "the helper parsed the payload with $payload_jqs jq calls"; return 1; }
    ! tr -d '\r' < "$URLS" | grep -qE '^GET [^ ]*/api/formations/45\?' || { echo "the interrupt read the roster with the cache present: $(cat "$URLS")"; return 1; }
    _puts | grep -q -- '--max-time 12 ' || { echo "the clear was not sent by the detached sender: $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

# A lock folder with no stamp and an old modification time: its holder was cut off between mkdir and the stamp
# (or between removing the stamp and the folder). touch -t with a fixed date works on GNU and BSD alike.
_stampless_lock() { mkdir "$1"; touch -t 200001010000 "$1"; }

@test "IB24: a stamp-less lock left by a dead holder is taken over by its age, on both locks: the name link, the interrupt's clear and the Stop's clear all land" {
    # Red if: a lock folder with no readable 'at' is never stale (D's F5, I's probe, lead 439): every names
    # change waits 5 s, and every deferred copy and detached sender waits 60 s and gives up, so marks stop for
    # the session.
    local NL="${TMPDIR:-/tmp}/.mmry-helpernames-${SID}.lock" HL="${TMPDIR:-/tmp}/.mmry-helpers-${SID}.lock" t0 base took
    # 1. The names lock: the spawn takes it over at once, links, and leaves no lock behind. Its time is compared
    #    with a control spawn just before it, with no lock, under the same load: waiting on the lock would add
    #    the 5-second wait (an absolute bound failed 2 of 5 runs on a busy PC with the lock correctly taken over).
    t0=$SECONDS
    _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c '.tool_input.task_name = "control" | .tool_response = "{\"task_name\":\"/root/control\"}"')"
    base=$(( SECONDS - t0 ))
    grep -qx 'spawn:control' <(_names_file) || { echo "setup: the control spawn linked nothing: [$(_names_file)]"; return 1; }
    rm -f "${TMPDIR:-/tmp}/.mmry-helpernames-${SID}"
    _stampless_lock "$NL"
    t0=$SECONDS
    _codex_event PostToolUse "$(_fixture spawn-post)"
    took=$(( SECONDS - t0 ))
    grep -qx 'spawn:tick_loop' <(_names_file) || { echo "no name link: [$(_names_file)]"; return 1; }
    [[ ! -d "$NL" ]] || { echo "the stamp-less names lock was left in place (waited, then wrote without it)"; return 1; }
    # What proves no wait is the folder check above: a spawn that waited the 5 s and went on without the lock
    # leaves the dead folder in place (the M2 break fails there). The takeover itself starts a few processes, which
    # cost 4 s more than the control under the regression's load, so the time is only a guard against a hang.
    (( took <= base + 8 )) || { echo "the spawn took ${took} s on a dead names lock against ${base} s with none: it hung"; return 1; }
    _codex_event SubagentStart "$(_fixture subagent-start)"
    [[ -f "$SVC/mark" ]] || { echo "setup: the start did not set the mark: $(cat "$URLS")"; return 1; }
    # 2. The helpers lock, at the interrupt: the clear lands.
    _reset_log
    _stampless_lock "$HL"
    _interrupt_hook
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear with a stamp-less helpers lock: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    # 3. The helpers lock, at the Stop: a clear left pending (the service answered 500) is sent by the Stop.
    _spawn_and_start_b
    [[ -f "$SVC/mark" ]] || { echo "setup: no mark for the second helper: $(cat "$URLS")"; return 1; }
    _reset_log
    _interrupt_hook_b FAKE_PUT_CODE=500
    # The early clear and the normal path's one (IB35), both refused.
    [ "$(_await_clears 40 2)" -eq 2 ] || { echo "setup: the refused clears were not sent: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    grep -qx 'clear:pending' <(_file) || { echo "setup: no clear:pending after a 500: [$(_file)]"; return 1; }
    _reset_log
    _stampless_lock "$HL"
    _codex_event Stop "$(_fixture main-stop)"
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "the Stop sent no clear with a stamp-less helpers lock: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark after the Stop"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending outlived the Stop's clear: [$(_file)]"; return 1; }
    # 4. Two (here four) waiters on one stale lock (I's R2): only one takes it over at a time. Each sender that
    #    holds the lock with clear:pending sends; with one holder at a time the first sends and drops the
    #    pending entry, and the rest find nothing to send. Two holders at once would both send. Five trials,
    #    with a stamped stale lock and a stamp-less one.
    local trial w
    for trial in 1 2 3 4 5; do
        _pending_only
        if (( trial % 2 )); then mkdir "$HL"; printf '1\n' > "$HL/at"; else _stampless_lock "$HL"; fi
        # MMRY_FH_TEST_TAKEOVER_DELAY (test only), staggered: waiter 1 takes the stale lock over at once and holds
        # it for its 2-second clear; waiters 2 to 4 found it stale too, and resume their takeover 1 second later,
        # while waiter 1 holds a live lock. A takeover that does not re-check the stamp under a guard removes that
        # live lock, and two senders clear at once. (A pause shared by all four hid this: they all removed the
        # stale lock before any of them made a new one.)
        for w in 1 2 3 4; do FAKE_PUT_DELAY=2 MMRY_FH_TEST_TAKEOVER_DELAY=$(( w > 1 ? 1 : 0 )) _send & done
        wait
        [ "$(_n_puts)" -eq 1 ] || { echo "trial $trial: $(_n_puts) clears from four waiters on one stale lock: $(_puts)"; return 1; }
        [[ ! -d "$HL" ]] || { echo "trial $trial: the lock was left behind"; return 1; }
        ! ls -d "$HL".stale.* >/dev/null 2>&1 || { echo "trial $trial: a renamed stale lock was left behind"; return 1; }
    done
}

@test "IB25: the cached route answers like the hook's own: 400, 503 and no answer send once and keep clear:pending for the next Stop; 409 is asked once more" {
    # Red if: the detached sender (_fh_send_now, the route every member takes once its member id is cached)
    # retries anything but a 409, takes a refusal or a failure as done, or never retries a 409 (D's F6).
    local MIDF="${TMPDIR:-/tmp}/.mmry-helpermid-${SID}" code n i=0 ag nm
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv"
    _spawned_and_started
    _interrupt_hook
    _await_clears 40 1 >/dev/null; _await_unlocked 20 || true
    for code in 400 503 fail 409; do
        i=$(( i + 1 )); nm="ib25_$i"; ag="01a23406-a0b1-7c22-8d33-3503225000$(printf %02d "$i")"
        _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c --arg n "$nm" '.tool_input.task_name = $n | .tool_response = ("{\"task_name\":\"/root/" + $n + "\"}")')"
        _codex_event SubagentStart "$(_fixture subagent-start | "$JQ" -c --arg a "$ag" '.agent_id = $a')"
        _await_unlocked 20 || true
        [[ -f "$SVC/mark" ]] || { echo "$code: setup: no mark: $(cat "$URLS")"; return 1; }
        [[ "$code" == 409 ]] && break
        grep -q '^45 505$' "$MIDF" || { echo "$code: setup: no member-id cache"; return 1; }
        _reset_log; : > "$FAKE_ARGV_LOG"
        _codex_event PostToolUse "$(_fixture interrupt-post | MSYS_NO_PATHCONV=1 "$JQ" -c --arg t "$nm" '.tool_input.target = $t')" FAKE_PUT_CODE="$code"
        # The early clear (codex-hook.sh) gets the same answer first; the cached route then sends once (IB35).
        _await_clears 40 2 >/dev/null
        _await_unlocked 20 || true
        n="$(_n_puts)"
        [ "$n" -eq 2 ] || { echo "$code: expected the early clear and the cached route's one, got $n: $(_puts)"; return 1; }
        # Which sent what (F's Round 6): the early clear passes its body as an argument, the detached sender as a file.
        [ "$(_clear_argv | grep -c -- ' --data-binary {')" -eq 1 ] || { echo "$code: expected one early clear: $(_clear_argv)"; return 1; }
        [ "$(_clear_argv | grep -c -- ' --data-binary @')" -eq 1 ] || { echo "$code: expected one clear from the detached sender: $(_clear_argv)"; return 1; }
        _puts | grep -q -- '--max-time 12 ' || { echo "$code: not the detached sender's clear: $(_puts)"; return 1; }
        grep -qx 'clear:pending' <(_file) || { echo "$code: no clear:pending left: [$(_file)]"; return 1; }
        [[ -f "$SVC/mark" ]] || { echo "$code: the service lost the mark although the clear did not go through"; return 1; }
        _reset_log
        _codex_event Stop "$(_fixture main-stop)"
        [ "$(_await_clears 40 1)" -eq 1 ] || { echo "$code: the next Stop sent no clear: $(cat "$URLS")"; return 1; }
        _await_unlocked 20 || true
        [[ ! -f "$SVC/mark" ]] || { echo "$code: the service still holds the mark after the Stop"; return 1; }
        ! grep -qx 'clear:pending' <(_file) || { echo "$code: clear:pending outlived the Stop: [$(_file)]"; return 1; }
    done
    # 409: the Formation is busy; the early clear gets it once (no retry), then the detached sender asks once
    # more, and no more.
    _reset_log; : > "$FAKE_ARGV_LOG"
    _codex_event PostToolUse "$(_fixture interrupt-post | MSYS_NO_PATHCONV=1 "$JQ" -c --arg t "$nm" '.tool_input.target = $t')" FAKE_PUT_CODE=409
    _await_clears 40 3 >/dev/null
    _await_unlocked 20 || true
    n="$(_n_puts)"
    [ "$n" -eq 3 ] || { echo "409: expected the early clear, the clear and one retry, got $n: $(_puts)"; return 1; }
    [ "$(_clear_argv | grep -c -- ' --data-binary {')" -eq 1 ] || { echo "409: expected one early clear: $(_clear_argv)"; return 1; }
    [ "$(_clear_argv | grep -c -- ' --data-binary @')" -eq 2 ] || { echo "409: expected the detached sender's clear and its retry: $(_clear_argv)"; return 1; }
    grep -qx 'clear:pending' <(_file) || { echo "409: a clear still busy after the retry must stay pending: [$(_file)]"; return 1; }
}

@test "IB26: a stale lock that cannot be taken over (the folder cannot be renamed or removed) never hangs a hook: it waits its limit and returns" {
    # Red if: a failed takeover is taken as done, so the lock loop goes straight back to mkdir with no sleep and
    # no limit, and the hook spins until Codex kills it (D's F7, lead 439). Here mv of a *.stale.* name and
    # rmdir of the lock folder fail, as a Windows folder held open or a permission refusal would.
    local SHIM="$TEST_TMPDIR/stuck-bin" real_mv real_rmdir HL="${TMPDIR:-/tmp}/.mmry-helpers-${SID}.lock" cmd rc t0
    mkdir -p "$SHIM"; real_mv="$(command -v mv)"; real_rmdir="$(command -v rmdir)"
    cat > "$SHIM/mv" <<EOF
#!/bin/sh
for a in "\$@"; do case "\$a" in *.stale.*) exit 1 ;; esac; done
exec "$real_mv" "\$@"
EOF
    cat > "$SHIM/rmdir" <<EOF
#!/bin/sh
for a in "\$@"; do case "\$a" in *.lock) exit 1 ;; esac; done
exec "$real_rmdir" "\$@"
EOF
    chmod +x "$SHIM/mv" "$SHIM/rmdir"
    _spawned_and_started
    _stampless_lock "$HL"
    cmd="$("$JQ" -r '.hooks.PostToolUse[]?.hooks[]?.command | select(type == "string")' "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r' | head -1)"
    t0=$SECONDS
    rc=0
    _fixture interrupt-post | timeout 40 env CODEX_HOME="$CODEX_DIR" PATH="$SHIM:$PATH" sh -c "$cmd" >/dev/null 2>&1 || rc=$?
    (( rc != 124 )) || { echo "the hook was still running after 40 s (killed by timeout): the takeover spins"; return 1; }
    (( SECONDS - t0 <= 15 )) || { echo "the hook took $(( SECONDS - t0 )) s, past its 15-second registration"; return 1; }
    rm -f "$HL/at"; "$real_rmdir" "$HL" 2>/dev/null || true
    _await_unlocked 70 || true
}

@test "IB27: eight processes on one stale names lock, 20 rounds, stamp-less and stamped: never two holders at once, nothing left behind" {
    # Red if: two waiters can both take over one stale lock, or a late one removes the winner's live lock (I's
    # R2: two or three holders in 13 of 20 rounds on the Mac at 3b6f11d; 1 of 20 on the Windows PC). Seat I's
    # race script, run against this tree's helper: it cuts the lock functions out verbatim, starts eight bash
    # processes on one stale names lock, releases them together, and fails a round when two holders overlap or
    # a takeover leaves a folder behind.
    local out kind
    for kind in noat stamped; do
        out="$(bash "$BATS_TEST_DIRNAME/../helpers/lock-race-35032.sh" "$HH/formation-helper.sh" 8 20 "$kind" 2>&1)" \
            || { echo "$kind: $(printf '%s\n' "$out" | grep -E 'max-concurrent-holders=[2-9]|stale-leftovers=[1-9]|SUMMARY')"; return 1; }
    done
}

# The clear's own sender (#35032, lead 439, Seat D's Round 4 checklist): a config file for this Codex home, and
# a jq first on PATH that logs each call's arguments.
_config() { printf '%s\n' "$1" > "$CODEX_DIR/mmry-config.json"; }
_jq_logger() {
    local LOGBIN="$TEST_TMPDIR/jq-bin" real_jq; mkdir -p "$LOGBIN"; real_jq="$(command -v jq)"
    cat > "$LOGBIN/jq" <<SHIM
#!/bin/sh
printf '%s\n' "\$*" | tr '\n' ' ' >> "$TEST_TMPDIR/jq-starts"; printf '\n' >> "$TEST_TMPDIR/jq-starts"
exec "$real_jq" "\$@"
SHIM
    chmod +x "$LOGBIN/jq"; : > "$TEST_TMPDIR/jq-starts"
    JQBIN="$LOGBIN"
}
# The clear's PUT lines as curl received them.
_clear_argv() { tr -d '\r' < "$TEST_TMPDIR/argv" 2>/dev/null | grep -E '^PUT .*/members/505/helper' || true; }

@test "IB28: the cached clear is sent by the helper's own curl: no client library, no jq, the key on curl's stdin and never in its arguments" {
    # Red if: the detached child loads mmry-client.sh (whose load parses the config with jq) or any jq before its
    # clear, or the clear goes out through the client's request, which puts the key in curl's arguments. R1 run
    # 5 (7ee92ed): that load put 6 to 11 s between the helper's start and its send (r1-35032-windows-A-r5.md).
    _config '{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake-key"}'
    _spawned_and_started
    _jq_logger
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv" FAKE_STDIN_LOG="$TEST_TMPDIR/stdin"
    : > "$FAKE_ARGV_LOG"; : > "$FAKE_STDIN_LOG"
    _interrupt_hook PATH="$JQBIN:$PATH" MMRY_CODEX_TOOL_SECS=6
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    local argv; argv="$(_clear_argv)"
    [[ "$argv" == *" -K - "* ]] || { echo "the clear did not take its header on stdin: [$argv]"; return 1; }
    [[ "$argv" != *fake-key* && "$argv" != *X-Api-Key* ]] || { echo "the key or its header is in curl's arguments: [$argv]"; return 1; }
    grep -qx 'header = "X-Api-Key: fake-key"' <(tr -d '\r' < "$FAKE_STDIN_LOG") || { echo "the key header did not reach curl on stdin"; return 1; }
    ! tr -d '\r' < "$URLS" | grep -qE '^GET [^ ]*/api/formations/45\?' || { echo "a roster read with the cache present: $(cat "$URLS")"; return 1; }
    local cfg_jqs; cfg_jqs=$(grep -c 'apiKey' "$TEST_TMPDIR/jq-starts" || true)
    echo "config parses during the interrupt: $cfg_jqs" >&3
    [ "$cfg_jqs" -le 1 ] || { echo "the config was parsed $cfg_jqs times: the child loaded the client library"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB29: an odd config is refused by the helper's own reader and the clear goes the client's way, never a guess" {
    # Red if: the bash reader takes a key it cannot read exactly (an escaped quote or backslash, a JSON escape, two
    # apiKey fields, another auth method, no key), or an address it cannot use exactly (a trailing slash, none at
    # all, where the client would take its default, two apiUrl fields, a space), instead of leaving the clear to
    # the client's jq reader (Seat D's checklist items 4 and 5). A refused config never loses the clear: the
    # client sends it when it can, and otherwise it stays pending.
    local i=0 ag nm cfg want
    _spawned_and_started
    _interrupt_hook; _await_clears 40 1 >/dev/null; _await_unlocked 20 || true
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv"
    while IFS='|' read -r want cfg; do
        i=$(( i + 1 )); nm="odd_$i"; ag="01a23406-a0b1-7c22-8d33-3503229000$(printf %02d "$i")"
        _config '{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake-key"}'
        _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c --arg n "$nm" '.tool_input.task_name = $n | .tool_response = ("{\"task_name\":\"/root/" + $n + "\"}")')"
        _codex_event SubagentStart "$(_fixture subagent-start | "$JQ" -c --arg a "$ag" '.agent_id = $a')"
        _await_unlocked 20 || true
        [[ -f "$SVC/mark" ]] || { echo "case $i: setup: no mark: $(cat "$URLS")"; return 1; }
        _config "$cfg"
        _reset_log; : > "$FAKE_ARGV_LOG"
        ( unset MMRY_API_KEY MMRY_AUTH_METHOD MMRY_API_URL
          _codex_event PostToolUse "$(_fixture interrupt-post | MSYS_NO_PATHCONV=1 "$JQ" -c --arg t "$nm" '.tool_input.target = $t')" )
        _await_clears 20 1 >/dev/null; _await_unlocked 20 || true
        ! _clear_argv | grep -q -- ' -K - ' || { echo "case $i ($cfg): the helper's own reader took this config"; return 1; }
        case "$want" in
            client) [[ ! -f "$SVC/mark" ]] || { echo "case $i ($cfg): the client did not send the clear: $(cat "$URLS")"; return 1; } ;;
            pending) grep -qx 'clear:pending' <(_file) || { echo "case $i ($cfg): the clear was lost: [$(_file)]"; return 1; }
                     [[ -f "$SVC/mark" ]] || { echo "case $i ($cfg): cleared with no usable key"; return 1; }
                     _config '{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake-key"}'
                     _codex_event Stop "$(_fixture main-stop)"; _await_clears 40 1 >/dev/null; _await_unlocked 20 || true ;;
        esac
    done <<'CASES'
client|{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake\"key"}
client|{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake\\key"}
client|{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake\u002dkey"}
client|{"apiUrl":"http://fake.invalid","apiKey":"other-key","authMethod":"apikey","apiKey":"fake-key"}
pending|{"apiUrl":"http://fake.invalid","authMethod":"bearer","apiKey":"fake-key"}
pending|{"apiUrl":"http://fake.invalid","authMethod":"apikey"}
client|{"apiUrl":"http://fake.invalid/","authMethod":"apikey","apiKey":"fake-key"}
client|{"authMethod":"apikey","apiKey":"fake-key"}
client|{"apiUrl":"http://other.invalid","apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake-key"}
client|{"apiUrl":"http://fake.invalid x","authMethod":"apikey","apiKey":"fake-key"}
CASES
}

@test "IB30: the key is in no process's arguments or environment while the helper's own clear is on the wire" {
    # Red if: the key reaches any command line (curl's, or another program's) or a child's environment while the
    # clear runs (Seat D's checklist item 2), seen in a slowed answer. The key comes from the config file here,
    # not the environment. The hook's own other requests (its message check, through the client) still pass the
    # key as a curl argument, the pre-existing issue Seat D noted in Round 3; so the processes are scanned only
    # after the hook has returned, while the detached clear alone is on the wire, and only the clear's own curl
    # arguments are checked.
    local KEY="k-secret-35032-$$" seen="" f PAT="$TEST_TMPDIR/keypat" i scans=0
    # The key is matched from a file, so no grep carries it in its own arguments.
    printf '%s\n' "$KEY" > "$PAT"
    _config "{\"apiUrl\":\"http://fake.invalid\",\"authMethod\":\"apikey\",\"apiKey\":\"$KEY\"}"
    _spawned_and_started
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv"; : > "$FAKE_ARGV_LOG"
    ( unset MMRY_API_KEY MMRY_AUTH_METHOD MMRY_API_URL
      _codex_event PostToolUse "$(_fixture interrupt-post)" FAKE_PUT_DELAY=6 )
    for (( i = 0; i < 60; i++ )); do
        [[ -f "$SVC/mark" ]] || break
        if _clear_argv | grep -q .; then
            scans=$(( scans + 1 ))
            if [[ -d /proc/self ]]; then
                # One grep over every process's arguments and environment (a grep per file took longer than the
                # clear itself); the list is expanded before that grep starts, so it is not in it.
                f="$(grep -laF -f "$PAT" /proc/[0-9]*/cmdline /proc/[0-9]*/environ 2>/dev/null | tr '\n' ' ')"
                seen+="$f"
            else
                ps -axww -o command 2>/dev/null | grep -qF -f "$PAT" && seen+="ps "
            fi
        fi
        sleep 0.25
    done
    _await_clears 40 1 >/dev/null; _await_unlocked 20 || true
    _clear_argv | grep -q -- ' -K - ' || { echo "the clear was not sent by the helper's own curl: $(_clear_argv)"; return 1; }
    ! _clear_argv | grep -qF -f "$PAT" || { echo "the key is in the clear's curl arguments"; return 1; }
    (( scans >= 2 )) || { echo "only $scans process scans while the clear was on the wire: the check saw too little"; return 1; }
    [[ -z "$seen" ]] || { echo "the key was seen while the clear was on the wire, in: $seen"; return 1; }
}

@test "IB31: a cache file naming another host never gets the key: the clear goes only to the configured address" {
    # Red if: the helper's own sender takes the destination host from a file in the temp folder (Seat D's F8 at
    # 3df9736: a planted .mmry-helperclear-<session> naming https://evil.invalid received the key on curl's
    # stdin). On a shared Linux /tmp another local account can write that file. The address must come from the
    # configuration (the environment, or the config's apiUrl), as the client's does.
    _config '{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"fake-key"}'
    _spawned_and_started
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv" FAKE_STDIN_LOG="$TEST_TMPDIR/stdin"
    : > "$FAKE_ARGV_LOG"; : > "$FAKE_STDIN_LOG"
    # Planted in every shape the sender has used: the clear cache with a foreign address, and the member-id
    # cache left as it is (this Formation, this member).
    printf '45\nhttps://evil.invalid/api/formations/45/members/505/helper\n{"sessionId":"%s","running":false}\n' "$SID" \
        > "${TMPDIR:-/tmp}/.mmry-helperclear-${SID}"
    _reset_log
    _interrupt_hook MMRY_CODEX_TOOL_SECS=6
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the configured service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    ! grep -q 'evil.invalid' "$FAKE_ARGV_LOG" || { echo "a request went to the planted host: $(grep 'evil.invalid' "$FAKE_ARGV_LOG")"; return 1; }
    ! grep -q 'evil.invalid' "$URLS" || { echo "a request went to the planted host: $(cat "$URLS")"; return 1; }
    _clear_argv | grep -q 'http://fake.invalid/api/formations/45/members/505/helper' || { echo "the clear did not go to the configured address: $(_clear_argv)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

# THE EARLY CLEAR (#35032, lead 439's ruling after evidence/diag-35032-r1-r6.md): codex-hook.sh sends the interrupt's
# clear itself, with bash only, before it starts formation-check.sh (a new bash, 1.3 s, and its preamble, 1.3 s
# more, on a loaded Windows host), when every condition holds; otherwise nothing changes.
EARLY_SECS=2
_early_file() { printf '%s' "${TMPDIR:-/tmp}/.mmry-helperearly-${SID}"; }
# Seconds from $1 (epoch) to the first helper PUT the service saw, or 99 when there was none.
_first_put_after() {
    local line at=""
    line="$(_puts | head -1)"
    [[ "$line" =~ at\ ([0-9]+)$ ]] && at="${BASH_REMATCH[1]}"
    [[ -n "$at" ]] && echo $(( at - $1 )) || echo 99
}
# The interrupt with formation-check.sh slowed by FAKE_CHECK_START_DELAY seconds, as a loaded host starts it.
# The start before an interrupt must be finished: its lock released and its intent gone. A start still running is
# a doubt the early path rightly refuses; under load its process can outlive its hook (IB35 in r12b).
_await_start_done() {
    local i
    for (( i = 0; i < 30; i++ )); do
        [[ ! -d "${HELPERS}.lock" && ! -e "${TMPDIR:-/tmp}/.mmry-helperstarting-${SID}" ]] && return 0
        sleep 1
    done
    return 1
}
# --now first: no wait. A test that plants a held lock or a start intent itself (IB33, IB38) waits for the start
# with _await_start_done BEFORE it plants them, so the wait cannot sit on what the test planted (F's Round 11) and
# the start's own exit cannot remove a planted intent.
_slow_check_interrupt() { # [--now] $1 the delay, then VAR=value ...
    local wait=1 d
    if [[ "${1:-}" == --now ]]; then wait=""; shift; fi
    d="$1"; shift
    [[ -z "$wait" ]] || _await_start_done || true
    T0=$(date +%s)
    _codex_event PostToolUse "$(_fixture interrupt-post)" PATH="$SLOWBIN:$PATH" FAKE_CHECK_START_DELAY="$d" "$@"
}

@test "IB32: the interrupt's clear starts within 2 s of the hook's start, before formation-check.sh is even running" {
    # Red if: the clear waits for formation-check.sh (here slowed by 6 s) and the helper's own steps. R1 run 6
    # (0063273): the curl started 9.3 to 13.3 s after the hook's first line (r1-35032-windows-A-r6.md).
    _spawned_and_started
    _slow_check_interrupt 6
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 20 || true
    local after; after="$(_first_put_after "$T0")"
    (( after <= EARLY_SECS )) || { echo "the clear started ${after} s after the hook (formation-check.sh took 6 to start): $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB33: any doubt and there is no early clear: a second helper, a start in flight, a held lock, no cache or another Formation" {
    # Red if: codex-hook.sh sends early when it cannot be sure this interrupt stops the last helper of this
    # session in this Formation (lead 439: any doubt falls through to today's path, with no early send).
    local why
    for why in second-helper spawn-in-flight await-in-flight lock-held no-cache other-formation; do
        _spawned_and_started
        _await_start_done || { echo "$why: setup: the start did not finish"; return 1; }
        case "$why" in
            second-helper) printf '%s\n' "$AGENT_B" >> "$HELPERS" ;;
            spawn-in-flight) printf 'spawn:later_one\n' >> "${TMPDIR:-/tmp}/.mmry-helpernames-${SID}" ;;
            await-in-flight) printf 'await:%s\n' "$AGENT_B" >> "${TMPDIR:-/tmp}/.mmry-helpernames-${SID}" ;;
            lock-held) _hold_lock ;;
            no-cache) rm -f "${TMPDIR:-/tmp}/.mmry-helpermid-${SID}" ;;
            other-formation) printf '46 505\n' > "${TMPDIR:-/tmp}/.mmry-helpermid-${SID}" ;;
        esac
        rm -f "$(_early_file)" "$(_early_file).code"
        _reset_log
        _slow_check_interrupt --now 4
        [[ ! -f "$(_early_file)" ]] || { echo "$why: an early clear was recorded"; return 1; }
        local after; after="$(_first_put_after "$T0")"
        (( after >= 4 )) || { echo "$why: a clear started ${after} s after the hook, before formation-check.sh ran: $(_puts)"; return 1; }
        [[ "$why" == lock-held ]] && _release_lock
        # The interrupt's own path (or its deferred copy) records the helper as notkept when it is done; wait for
        # that, so it cannot land after this case's cleanup (under the regression's load it did, and the next
        # case's start found the helper already tried).
        local j; for (( j = 0; j < 60; j++ )); do grep -qx "notkept:${AGENT_A}" <(_file) && break; sleep 1; done
        _await_unlocked 30 || true
        # Start the next case from a clean session.
        rm -f "$HELPERS" "${TMPDIR:-/tmp}/.mmry-helpernames-${SID}" "${TMPDIR:-/tmp}/.mmry-helpermid-${SID}"
        rm -f "$SVC/mark"
    done
}

@test "IB34: an early clear answered 2xx is the only clear: the normal path records it and sends nothing more" {
    # Red if: the helper's own path sends a second clear after the early one went through, or leaves
    # clear:pending behind (lead 439, condition 3).
    _spawned_and_started
    _slow_check_interrupt 4
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear reached the service: $(cat "$URLS")"; return 1; }
    _await_unlocked 30 || true
    sleep 3
    [ "$(_n_puts)" -eq 1 ] || { echo "expected one clear in all, got $(_n_puts): $(_puts)"; return 1; }
    (( $(_first_put_after "$T0") <= EARLY_SECS )) || { echo "the one clear was not the early one: $(_puts)"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
}

@test "IB35: an early clear that fails (500) is sent again by the normal path, once, and the clear is never lost" {
    # Red if: an early failure is taken as done, or the normal path sends more than once after it (lead 439,
    # condition 3).
    _spawned_and_started
    _slow_check_interrupt 4 FAKE_PUT_CODES="500 200"
    [ "$(_await_clears 40 2)" -eq 2 ] || { echo "expected the early clear and one more: $(cat "$URLS")"; return 1; }
    _await_unlocked 30 || true
    sleep 3
    [ "$(_n_puts)" -eq 2 ] || { echo "expected two clears in all, got $(_n_puts): $(_puts)"; return 1; }
    (( $(_first_put_after "$T0") <= EARLY_SECS )) || { echo "the first clear was not the early one: $(_puts)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark after the second clear"; return 1; }
    ! grep -qx 'clear:pending' <(_file) || { echo "clear:pending was not dropped: [$(_file)]"; return 1; }
}

@test "IB36: a helper started while an early clear is still on the wire keeps its mark: its start waits for that answer" {
    # Red if: the new helper's running true can reach the service before the earlier running false, which then
    # clears the new helper's mark (IB10's race, on the early path; lead 439, condition 2). The early clear's
    # answer is slowed by 5 s; the next helper is spawned and started at once.
    _spawned_and_started
    _slow_check_interrupt 4 FAKE_PUT_DELAY=5 &
    local bg=$!
    local i; for (( i = 0; i < 20; i++ )); do [[ -f "$(_early_file)" ]] && break; sleep 0.25; done
    _spawn_and_start_b
    wait "$bg"
    _await_unlocked 40 || true
    local j; for (( j = 0; j < 30; j++ )); do [[ -f "$SVC/mark" ]] && grep -q '"running":true' <(tail -1 "$BODIES") && break; sleep 1; done
    [[ -f "$SVC/mark" ]] || { echo "the new helper's mark was cleared by the earlier interrupt's clear: $(cat "$BODIES")"; return 1; }
    grep -qx "$AGENT_B" <(_file) || { echo "the new helper is not listed: [$(_file)]"; return 1; }
}

@test "IB37: the early clear's key is in no argument list and no process while it is on the wire" {
    # Red if: codex-hook.sh's early curl carries the key or its header as an argument, or the key shows in any
    # process's command line or environment while that curl runs (F's Round 5 point 2; Seat D's checklist item 2).
    # The key comes from the config file, not the environment. The hook's own other requests still pass the key
    # as a client argument (pre-existing, Seat D Round 3), so processes are scanned after the hook has returned,
    # while the slowed early clear alone is on the wire.
    local KEY="k-early-35032-$$" PAT="$TEST_TMPDIR/keypat" seen="" f i scans=0
    printf '%s\n' "$KEY" > "$PAT"
    _config "{\"apiUrl\":\"http://fake.invalid\",\"authMethod\":\"apikey\",\"apiKey\":\"$KEY\"}"
    _spawned_and_started
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv"; : > "$FAKE_ARGV_LOG"
    ( unset MMRY_API_KEY MMRY_AUTH_METHOD MMRY_API_URL
      _codex_event PostToolUse "$(_fixture interrupt-post)" FAKE_PUT_DELAY=15 )
    for (( i = 0; i < 120; i++ )); do
        [[ -f "$SVC/mark" ]] || break
        if _clear_argv | grep -q -- ' --data-binary {'; then
            scans=$(( scans + 1 ))
            if [[ -d /proc/self ]]; then
                f="$(grep -laF -f "$PAT" /proc/[0-9]*/cmdline /proc/[0-9]*/environ 2>/dev/null | tr '\n' ' ')"
                seen+="$f"
            else
                ps -axww -o command 2>/dev/null | grep -qF -f "$PAT" && seen+="ps "
            fi
        fi
        sleep 0.25
    done
    _await_clears 40 1 >/dev/null; _await_unlocked 30 || true
    local early; early="$(_clear_argv | grep -- ' --data-binary {' || true)"
    [[ -n "$early" ]] || { echo "no early clear was sent: $(_clear_argv)"; return 1; }
    [[ "$early" == *" -K - "* ]] || { echo "the early clear did not take its header on stdin: [$early]"; return 1; }
    ! grep -qF -f "$PAT" <<< "$early" || { echo "the key is in the early clear's curl arguments"; return 1; }
    [[ "$early" != *X-Api-Key* ]] || { echo "the key header is in the early clear's curl arguments"; return 1; }
    (( scans >= 2 )) || { echo "only $scans process scans while the early clear was on the wire"; return 1; }
    [[ -z "$seen" ]] || { echo "the key was seen while the early clear was on the wire, in: $seen"; return 1; }
}

@test "IB38: a helper's start under way stops the early clear: the record is written, then the start's intent is seen" {
    # Red if: the early clear goes out while a helper's start is under way (F's Round 5 point 1: the window from
    # the early path's checks to its record). A start writes its intent (.mmry-helperstarting-<session>) before it
    # looks for an early record, and the early path looks for an intent after writing its record, so one of the
    # two always sees the other. Here the intent is planted as a start would leave it mid-way; the early clear must
    # not go out and the normal path must send. A stale intent (over 30 s) does not block it.
    local SF="${TMPDIR:-/tmp}/.mmry-helperstarting-${SID}" now
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv"
    _spawned_and_started
    _await_start_done || { echo "setup: the start did not finish"; return 1; }
    printf -v now '%(%s)T' -1
    printf '%s\n' "$now" > "$SF"
    : > "$FAKE_ARGV_LOG"; _reset_log
    _slow_check_interrupt --now 3
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "the normal path did not send: $(cat "$URLS")"; return 1; }
    _await_unlocked 30 || true
    ! _clear_argv | grep -q -- ' --data-binary {' || { echo "an early clear went out during a start: $(_clear_argv)"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    # A stale intent (a start that died 100 s ago) does not hold the early clear back.
    rm -f "$HELPERS" "${TMPDIR:-/tmp}/.mmry-helpernames-${SID}"
    _spawned_and_started
    _await_start_done || { echo "setup: the second start did not finish"; return 1; }
    printf '%s\n' "$(( now - 100 ))" > "$SF"
    : > "$FAKE_ARGV_LOG"; _reset_log
    _slow_check_interrupt --now 3
    [ "$(_await_clears 40 1)" -eq 1 ] || { echo "no clear with a stale intent: $(cat "$URLS")"; return 1; }
    _await_unlocked 30 || true
    _clear_argv | grep -q -- ' --data-binary {' || { echo "a stale intent held the early clear back: $(_clear_argv)"; return 1; }
}

@test "IB39: codex-hook.sh reads only the payload's head (4 KB), and formation-check.sh still gets the whole payload, once" {
    # Red if: a session with helpers pays for reading every Codex tool payload twice (F's Round 5 point 3: bash's
    # read goes byte by byte, measured 2.7 s for a 500 KB payload on the Windows PC, evidence/35032-n1-double-read-A.txt),
    # or the head and the rest are not put back together exactly, or the head is left in the environment for a child.
    # 1. The shared reader puts MMRY_HOOK_PAYLOAD_HEAD before the rest of stdin, exactly, and removes it.
    local out
    out="$(printf 'rest-of-it' | MMRY_HOOK_PAYLOAD_HEAD='{"head":"' bash -c 'source "$1/lib-hookread.sh"; mmry_read_hook_payload 2; printf "%s|%s|%s" "$MMRY_HOOK_PAYLOAD" "$MMRY_HOOK_READ_STATUS" "${MMRY_HOOK_PAYLOAD_HEAD-unset}"' _ "$HH")"
    [[ "$out" == '{"head":"rest-of-it|ok|unset' ]] || { echo "head and rest: [$out]"; return 1; }
    out="$(printf '' | MMRY_HOOK_PAYLOAD_HEAD='{"whole":1}' bash -c 'source "$1/lib-hookread.sh"; mmry_read_hook_payload 2; printf "%s|%s" "$MMRY_HOOK_PAYLOAD" "$MMRY_HOOK_READ_STATUS"' _ "$HH")"
    [[ "$out" == '{"whole":1}|ok' ]] || { echo "a payload that was all head: [$out]"; return 1; }
    # 2. A 50 KB spawn payload (well past the 4 KB head) in a session with helpers on record reaches the helper
    #    whole. formation-check.sh's own read is given 10 s here: its 2 s default (unchanged, pre-existing) does not
    #    read 50 KB byte by byte on a busy Windows host, with or without this change.
    _spawned_and_started
    _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c '.tool_input.task_name = "big_one" | .tool_response = "{\"task_name\":\"/root/big_one\"}" | .padding = ("a" * 50000)')" MMRY_HOOK_READ_TIMEOUT=10
    grep -qx 'spawn:big_one' <(_names_file) || { echo "the large spawn payload did not reach the helper whole: [$(_names_file)]"; return 1; }
}

# The hook command from codex-hooks.json, run on a payload fed by $1 (a function writing it to stdin), VAR=value...
_hook_cmd() { "$JQ" -r '.hooks.PostToolUse[]?.hooks[]?.command | select(type == "string")' "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r' | head -1; }

@test "IB40: a head cut short by the read's timeout is never taken as the whole payload: no early clear" {
    # Red if: codex-hook.sh sends early from a head its read stopped by the 5 s timeout, not at the payload's end
    # (F's Round 8 point 1). The interrupt payload arrives in two parts 7 s apart; the first part alone holds the
    # session, the tool and the target, so a cut head looks complete.
    _spawned_and_started
    local p cmd cut
    p="$(_fixture interrupt-post | tr -d '\r')"
    cut="${p%%\"tool_response\"*}"
    [[ "$cut" != "$p" ]] || { echo "setup: no tool_response in the fixture"; return 1; }
    cmd="$(_hook_cmd)"
    export FAKE_ARGV_LOG="$TEST_TMPDIR/argv"; : > "$FAKE_ARGV_LOG"; _reset_log
    { printf '%s' "$cut"; sleep 7; printf '%s' "${p#"$cut"}"; } | env CODEX_HOME="$CODEX_DIR" sh -c "$cmd" >/dev/null 2>&1 || true
    _await_unlocked 30 || true
    ! _clear_argv | grep -q -- ' --data-binary {' || { echo "an early clear went out from a head cut by the timeout: $(_clear_argv)"; return 1; }
    [[ ! -f "$(_early_file)" ]] || ! IFS= read -r _x < "$(_early_file).code" || [[ "$_x" == 000 ]] || { echo "an early record was sent from a cut head"; return 1; }
}

@test "IB41: a payload with a multibyte character across the 4 KB head boundary reaches the helper byte for byte, under the C locale" {
    # Red if: the head and the rest, joined, are not the payload's exact bytes when a UTF-8 character is split at
    # byte 4096 (LC_ALL=C makes read count bytes, F's Round 8 point 2), so the helper cannot parse it. Two payloads
    # one byte apart, padded with 3-byte characters, so one of them splits a character at the boundary.
    _spawned_and_started
    local shift name
    for shift in "" "x"; do
        name="mb_${#shift}"
        _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c --arg n "$name" --arg s "$shift" '.tool_input.task_name = $n | .tool_response = ("{\"task_name\":\"/root/" + $n + "\"}") | .pad0 = $s | .padding = ("€" * 3000)')" LC_ALL=C MMRY_HOOK_READ_TIMEOUT=10
        grep -qx "spawn:${name}" <(_names_file) || { echo "the payload split at a multibyte character did not reach the helper whole (${name}): [$(_names_file)]"; return 1; }
    done
}

@test "IB42: the head is in no child's environment: formation-check.sh takes it before it starts anything" {
    # Red if: any process formation-check.sh starts (jq first of all) inherits the head, or the variable that
    # names it, and could take it for its own payload (F's Round 8 point 3). A jq first on PATH records what it
    # inherited.
    local LOGBIN="$TEST_TMPDIR/envjq-bin" real_jq
    mkdir -p "$LOGBIN"; real_jq="$(command -v jq)"
    cat > "$LOGBIN/jq" <<SHIM
#!/bin/sh
printf '%s|%s\n' "\${MMRY_HOOK_PAYLOAD_HEAD-unset}" "\${MMRY_HOOK_PAYLOAD_HEAD_FD-unset}" | cut -c1-40 >> "$TEST_TMPDIR/jq-env"
exec "$real_jq" "\$@"
SHIM
    chmod +x "$LOGBIN/jq"
    _spawned_and_started
    : > "$TEST_TMPDIR/jq-env"
    _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c '.tool_input.task_name = "env_check" | .tool_response = "{\"task_name\":\"/root/env_check\"}"')" PATH="$LOGBIN:$PATH"
    [ -s "$TEST_TMPDIR/jq-env" ] || { echo "setup: no jq ran in the hook"; return 1; }
    ! grep -qv '^unset|unset$' "$TEST_TMPDIR/jq-env" || { echo "a jq the hook started inherited the head or its variable: $(sort -u "$TEST_TMPDIR/jq-env")"; return 1; }
    grep -qx 'spawn:env_check' <(_names_file) || { echo "setup: the spawn did not link: [$(_names_file)]"; return 1; }
}
