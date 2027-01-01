# codex-interrupt-budget.bash - setup, teardown and helpers shared by codex-interrupt-budget.bats (IB1 to IB27)
# and codex-interrupt-sender.bats (IB28 to IB42), #35032. Split out when the one file passed the 64,000-byte limit
# (structural/test-file-size.bats); the bodies are unchanged. Loaded after test-helper.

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

# A live holder of the session's helpers lock (a detached sender mid-clear, or a hook mid-change).
_hold_lock() { mkdir "${HELPERS}.lock"; date +%s > "${HELPERS}.lock/at"; }
_release_lock() { rm -f "${HELPERS}.lock/at"; rmdir "${HELPERS}.lock" 2>/dev/null || true; }
# Is the lock folder $1 still the one the test made, carrying the stamp $2 it wrote? Says what it found when not
# (#31538, lead ruling R121): asked before a test releases a lock, so that a lock taken from it is never missed.
_lock_still_mine() {
    local at=""
    [[ -d "$1" ]] || { echo "the lock was taken while the test still held it: its folder is gone ($1)"; return 1; }
    [[ ! -f "$1/at" ]] || read -r at < "$1/at" 2>/dev/null || true
    [[ "$at" == "$2" ]] || { echo "the lock was taken while the test still held it: its stamp is [$at], not the test's [$2] ($1)"; return 1; }
}
_names_file() { tr -d '\r' < "${TMPDIR:-/tmp}/.mmry-helpernames-${SID}" 2>/dev/null || true; }

# IB16's case (#31538, lead ruling R93), run in the current shell against $PLUGIN_ROOT. Returns 0 when it passes,
# 3 when the deferred clear never arrived, and 1 on any other failure. Each step checks its own result, because a
# function called in a || list runs with errexit off.
_ib16_case() {
    local t0 took n
    _spawned_and_started || return 1
    _hold_lock || { echo "could not plant the held helpers lock"; return 1; }
    t0=$(date +%s)
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    took=$(( $(date +%s) - t0 ))
    (( took < 15 )) || { _release_lock; echo "the interrupt's hook took ${took}s with the lock held"; return 1; }
    [[ -f "$SVC/mark" ]] || { _release_lock; echo "the mark was cleared while another held the lock"; return 1; }
    _release_lock
    n="$(_await_clears 60 1)"
    (( n >= 1 )) || { echo "the deferred interrupt never cleared: $(cat "$URLS")"; return 3; }
    (( n == 1 )) || { echo "the deferred interrupt sent ${n} clears, not 1: $(cat "$URLS")"; return 1; }
    _await_unlocked 30 || true
    [[ -z "$(_running)" ]] || { echo "the interrupted helper is still listed: [$(_file)]"; return 1; }
    [[ ! -f "$SVC/mark" ]] || { echo "the service still holds the mark"; return 1; }
    return 0
}

# The repair proven 3 of 3 (31538/ib16-cause.md, case D), applied to a COPY's formation-state.sh ($1): each
# truncating write of the Formation state file in mmry_formation_state_seen (a brace group ending
# `} > "$MMRY_FS_PATH" 2>/dev/null || true`) writes a temp file beside it and renames it over, so a reader sees the
# old lines or the new, never an empty file. The temp name starts .mmry-fstmp-, outside the .mmry-formation-*
# pattern the hook gates and the membership sweep match. REFUSES (returns 1, saying why) unless it replaced exactly
# the three writes that function has (R121): a re-run against a copy repaired only in part would prove nothing.
_ib16_write_then_rename() {
    local f="$1" out="$1.ib16" line n=0
    local old='} > "$MMRY_FS_PATH" 2>/dev/null || true'
    local tmp='"${MMRY_FS_PATH%/*}/.mmry-fstmp-${MMRY_FS_SAFE}.${BASHPID:-$$}"'
    local new="} > ${tmp} 2>/dev/null && mv -f ${tmp} \"\$MMRY_FS_PATH\" 2>/dev/null || rm -f ${tmp} 2>/dev/null || true"
    [[ -f "$f" ]] || { echo "R93 guard: no state writer to replace at $f"; return 1; }
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == *"$old" ]]; then printf '%s%s\n' "${line%"$old"}" "$new"; n=$(( n + 1 ))
        else printf '%s\n' "$line"; fi
    done < "$f" > "$out" || { echo "R93 guard: could not write $out"; return 1; }
    (( n == 3 )) || { echo "R93 guard: the state writer was NOT replaced (found ${n} truncating writes in the known form, not 3, in $f)"; return 1; }
    ! cmp -s "$f" "$out" || { echo "R93 guard: the state writer was NOT replaced (the copy is unchanged)"; return 1; }
    ! grep -qF "$old" "$out" || { echo "R93 guard: a truncating write of the state file is left in the copy"; return 1; }
    [[ "$(grep -c 'mv -f .*"\$MMRY_FS_PATH"' "$out")" -eq "$n" ]] || { echo "R93 guard: the rename is not in every replaced write"; return 1; }
    bash -n "$out" || { echo "R93 guard: the replaced writer does not parse"; return 1; }
    mv -f "$out" "$f" || { echo "R93 guard: could not put the replaced writer in place"; return 1; }
    return 0
}

# IB16's case once more against a scratch copy of the plugin (every file but tests/, under this test's own folder)
# whose state writer writes then renames. Runs in a subshell with the copy as PLUGIN_ROOT and its own temp folder.
# Returns 0 when the case passes there, 2 when the writer could not be replaced, and 1 otherwise.
_ib16_repaired_rerun() {
    local C="$TEST_TMPDIR/ib16-repaired" d
    mkdir -p "$C/plugin" "$C/tmp" || { echo "could not make the scratch copy's folders"; return 1; }
    for d in "$PLUGIN_ROOT"/* "$PLUGIN_ROOT"/.[!.]*; do
        [[ -e "$d" && "${d##*/}" != tests ]] || continue
        cp -R "$d" "$C/plugin/" || { echo "could not copy ${d##*/} into the scratch copy"; return 1; }
    done
    _ib16_write_then_rename "$C/plugin/hooks-handlers/formation-state.sh" || return 2
    (
        export PLUGIN_ROOT="$C/plugin" CLAUDE_PLUGIN_ROOT="$C/plugin"
        export TEST_TMPDIR="$C/tmp" TMPDIR="$C/tmp" MMRY_TMPDIR="$C/tmp"
        setup || { echo "the scratch copy's setup failed"; exit 1; }
        rc=0; _ib16_case || rc=$?
        bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
        exit "$rc"
    )
}

# A second helper (task "build_docs", agent AGENT_B), its start, and its interrupt.
_spawn_and_start_b() {
    _codex_event PostToolUse "$(_fixture spawn-post | "$JQ" -c '.tool_input.task_name = "build_docs" | .tool_response = "{\"task_name\":\"/root/build_docs\"}"')"
    _codex_event SubagentStart "$(_fixture subagent-start | "$JQ" -c --arg a "$AGENT_B" '.agent_id = $a')"
    _await_unlocked 20 || true
}
_interrupt_hook_b() { _codex_event PostToolUse "$(_fixture interrupt-post | MSYS_NO_PATHCONV=1 "$JQ" -c '.tool_input.target = "build_docs"')" "$@"; HOOK_END=$(date +%s); }

# A lock folder with no stamp and an old modification time: its holder was cut off between mkdir and the stamp
# (or between removing the stamp and the folder). touch -t with a fixed date works on GNU and BSD alike.
_stampless_lock() { mkdir "$1"; touch -t 200001010000 "$1"; }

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

# The hook command from codex-hooks.json, run on a payload fed by $1 (a function writing it to stdin), VAR=value...
_hook_cmd() { "$JQ" -r '.hooks.PostToolUse[]?.hooks[]?.command | select(type == "string")' "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r' | head -1; }
