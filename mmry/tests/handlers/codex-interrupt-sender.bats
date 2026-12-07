#!/usr/bin/env bats
# codex-interrupt-sender.bats - #35032, IB28 to IB42: the clear's own sender (its curl, the key kept off every
# argument list and environment, the config reader that refuses what it cannot read exactly), the early clear
# inside the interrupt's first seconds, and the payload head read by codex-hook.sh and formation-check.sh.
# Split from codex-interrupt-budget.bats (IB1 to IB27), whose header states the gap and the fix, when that file
# passed the 64,000-byte limit; both load the same setup and helpers from helpers/codex-interrupt-budget.bash.

load '../helpers/test-helper'
load '../helpers/codex-interrupt-budget'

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
    mmry_test_epoch_v now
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
