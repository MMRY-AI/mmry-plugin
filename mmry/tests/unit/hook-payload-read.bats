#!/usr/bin/env bats
# lib-hookread.sh - reading the Claude Code hook payload without GNU coreutils (#31385).
#
# WHAT THESE TESTS CAN AND CANNOT PROVE, STATED UP FRONT
# ------------------------------------------------------
# The defect is "a command absent from macOS", so absence is made the CONDITION UNDER TEST rather
# than a property of the host:
#
#   PATH="" is the strongest available form of "the binary is not there". With an empty PATH the
#   shell can execute NO external command whatsoever - not timeout, not gtimeout, not cat. Anything
#   that still works under it is provably built out of shell builtins and nothing else, which is the
#   exact property the fix claims and the exact property the old `timeout 2 cat` did not have.
#
# This file also RUNS ON A MAC. It used to say "there is no Mac in this test environment", and that
# was never true - the repository has had a macos-latest leg since the workflow was written, and the
# triggers simply never named a branch anybody works on. The first run reported bash 3.2.57 on
# arm64-apple-darwin25 with both `timeout` and `gtimeout` ABSENT, and every test here green. So
# "bash 3.2 behaves the way this assumes" is an executed result, not an assumption. One assertion
# below tests bash 3.2's return-code behaviour explicitly, because it differs from bash 4+ and the
# reader got it wrong at first.
#
# What is still NOT established, recorded rather than glossed: that Claude Code's hook runtime on
# Darwin pipes stdin the way these fixtures do. That needs BETA on a real Mac session, not CI.

setup() {
    HANDLERS="${BATS_TEST_DIRNAME}/../../hooks-handlers"
    LIB="${HANDLERS}/lib-hookread.sh"
    export TMPDIR="${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}"
    PROBE="${BATS_TEST_TMPDIR}/probe.sh"
    _write_probe
}

# One call of the reader in a clean shell, printing a machine-readable result. The shell is started
# with `set -euo pipefail` because every handler that calls this runs under those options, and a
# reader that only survived without them would be a reader that kills its callers.
#
# PATH is whatever the caller sets: the point of most tests below is to set it to nothing.
# The PATH is emptied INSIDE the probe, not around it. The first attempt at this file wrapped the
# probe in `env PATH='' bash ...`, which cannot work: with no PATH the shell cannot find `bash`
# itself, so every one of those runs exited 127 having never executed the code under test. They
# failed loudly, which is the only reason it was caught, and the lesson is kept here because a
# harness that cannot start its own subject is the exact shape of a test that proves nothing.
#
# Emptying it after the source is just as strict for this purpose: `source` needs no PATH, and the
# reader has not run yet. Every probe run therefore reports PATHCONTROL, and every test below
# asserts it, so no assertion can pass on a run where absence was never actually simulated.
_write_probe() {
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'PATH=""; export PATH'
        echo 'if command -v timeout >/dev/null 2>&1; then'
        echo '    printf "PATHCONTROL=timeout-STILL-REACHABLE\n"'
        echo 'else'
        echo '    printf "PATHCONTROL=clean\n"'
        echo 'fi'
        echo 'rc=0'
        echo 'mmry_read_hook_payload "${1:-2}" || rc=$?'
        echo 'printf "rc=%s\n" "$rc"'
        echo 'printf "status=%s\n" "$MMRY_HOOK_READ_STATUS"'
        echo 'printf "len=%s\n" "${#MMRY_HOOK_PAYLOAD}"'
        echo 'printf "payload=[%s]\n" "$MMRY_HOOK_PAYLOAD"'
        echo 'printf "elapsed=%s\n" "$SECONDS"'
    } > "$PROBE"
}

# Every probe run must confirm it really had no PATH. Asserted by every test that uses the probe.
_assert_path_was_empty() {
    [[ "$1" == *"PATHCONTROL=clean"* ]] || {
        echo "the probe ran with timeout still reachable, so this assertion proves nothing: $1"
        return 1
    }
}

# ---------------------------------------------------------------------------------------------
# The headline: it works where no external command exists at all.
# ---------------------------------------------------------------------------------------------

@test "no-coreutils: a payload is read in full with an EMPTY PATH, where no external command exists" {
    # THE CENTRAL ASSERTION OF #31385. The shipped code read the payload with `timeout 2 cat`, two
    # external binaries, one of which is simply not present on a stock macOS. Under PATH="" neither
    # is reachable and neither is anything else, so passing this is proof by construction that the
    # read is built from builtins.
    local json='{"session_id":"abc-123","hook_event_name":"Stop"}'

    # Control for the harness itself: under an empty PATH an external command really is unreachable,
    # or this test is measuring nothing. Asked of the shell directly - `env PATH="" bash -c ...`
    # would answer 127 because it could not find BASH, which looks identical and proves the wrong
    # thing.
    run bash -c 'PATH=""; export PATH; command -v timeout'
    [ "$status" -ne 0 ] || {
        echo "timeout is still resolvable with an empty PATH (${output}), so absence was never simulated"
        return 1
    }
    [ -z "$output" ]
    # ... and the same question asked WITH a PATH must answer yes for SOMETHING, or the check above
    # is vacuous - "not found" would just be how this host answers everything.
    #
    # It used to ask specifically about `timeout`, which fails on the macOS runner because macOS has
    # no timeout. That is the premise of the whole ticket holding, not a broken host, and a suite
    # that goes red when its premise comes true is a suite that gets ignored on the one platform it
    # was written for. So the question is asked about a command that exists everywhere, and the
    # property under test - PATH="" makes external commands unreachable, a full PATH does not - is
    # unchanged.
    run bash -c 'command -v ls'
    [ "$status" -eq 0 ] || {
        echo "no external command at all resolves on this host with a full PATH, so the stripped-vs-full comparison is meaningless"
        return 1
    }
    run bash -c 'PATH=""; export PATH; command -v ls'
    [ "$status" -ne 0 ] || {
        echo "ls still resolves with an empty PATH (${output}), so emptying PATH is not what removes reachability here"
        return 1
    }

    run bash -c "printf '%s' '${json}' | bash '${PROBE}' 2"
    [ "$status" -eq 0 ]
    _assert_path_was_empty "$output"
    [[ "$output" == *"rc=0"* ]]
    [[ "$output" == *"status=ok"* ]]
    [[ "$output" == *"len=${#json}"* ]] || {
        echo "expected the whole ${#json}-byte payload, got: ${output}"
        return 1
    }
    [[ "$output" == *"payload=[${json}]"* ]]
}

@test "control: the same payload under an empty PATH is lost by the shipped timeout-based read" {
    # POSITIVE CONTROL for the test above. It asserts the payload survives; this shows the identical
    # scenario destroys the payload for the code that was actually shipped, so the assertion is
    # discriminating rather than vacuously true of any implementation.
    local old="${BATS_TEST_TMPDIR}/old-read.sh"
    {
        echo 'set -euo pipefail'
        echo 'PATH=""; export PATH'
        echo 'payload="$(timeout 2 cat 2>/dev/null || true)"'
        echo 'printf "len=%s\n" "${#payload}"'
    } > "$old"

    local json='{"session_id":"abc-123","hook_event_name":"Stop"}'
    run bash -c "printf '%s' '${json}' | bash '${old}'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"len=0"* ]] || {
        echo "the shipped read did NOT lose the payload here, so the test above proves nothing: ${output}"
        return 1
    }
}

@test "no-coreutils: a payload with NO trailing newline is not truncated" {
    # The hook payload frequently arrives without one. `read` reports failure on a partial final
    # line while still filling the variable, so an implementation that inspects the return code
    # before the variable silently drops the entire payload.
    run bash -c "printf '%s' '{\"a\":1}' | bash '${PROBE}' 2"
    _assert_path_was_empty "$output"
    [[ "$output" == *"status=ok"* ]]
    [[ "$output" == *'payload=[{"a":1}]'* ]] || {
        echo "a payload with no trailing newline was mangled: ${output}"
        return 1
    }
}

@test "no-coreutils: a multi-line payload is read in full, not just its first line" {
    local f="${BATS_TEST_TMPDIR}/multi.json"
    printf '{\n  "session_id": "s1",\n  "hook_event_name": "SessionStart"\n}\n' > "$f"
    run bash -c "bash '${PROBE}' 2 < '${f}'"
    _assert_path_was_empty "$output"
    [[ "$output" == *"status=ok"* ]]
    [[ "$output" == *'"session_id": "s1"'* ]]
    [[ "$output" == *'"hook_event_name": "SessionStart"'* ]] || {
        echo "only the first line survived: ${output}"
        return 1
    }
}

@test "no-coreutils: what was read is still valid JSON to the project's own jq" {
    # Reading the bytes is necessary and not sufficient - they have to survive in a shape the parser
    # downstream accepts. A reader that dropped or reordered newlines would pass every length
    # assertion above and still break both call sites.
    local f="${BATS_TEST_TMPDIR}/multi2.json"
    printf '{\n  "session_id": "s9",\n  "hook_event_name": "Stop"\n}\n' > "$f"

    # THIS HARNESS BUILDS ITS OWN SHELL rather than using $PROBE, so it does not inherit the probe's
    # PATHCONTROL line - and for a while nothing here checked that the PATH had actually been
    # emptied. QA neutralised the `PATH=""` and this test carried on passing, which means it was
    # asserting "the payload parses" and NOT "the payload parses with no external command
    # reachable". A control that cannot fail is the entire defect class this file exists to avoid,
    # so the emptied PATH is now witnessed to a side channel: stdout belongs to jq and cannot carry
    # it.
    local pathmark="${BATS_TEST_TMPDIR}/rebuilt-pathcontrol"
    rm -f "$pathmark"
    local rebuilt="${BATS_TEST_TMPDIR}/rebuilt.sh"
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'PATH=""; export PATH'
        echo "if command -v timeout >/dev/null 2>&1; then printf 'timeout-STILL-REACHABLE' > '${pathmark}'; else printf 'clean' > '${pathmark}'; fi"
        echo 'mmry_read_hook_payload 2 || true'
        echo 'printf "%s" "$MMRY_HOOK_PAYLOAD"'
    } > "$rebuilt"

    # shellcheck source=/dev/null
    source "${HANDLERS}/lib-jq.sh"
    mmry_resolve_jq

    run bash -c "bash '${rebuilt}' < '${f}' | '${MMRY_JQ}' -r '.hook_event_name'"
    [ "$status" -eq 0 ]

    [ -f "$pathmark" ] || {
        echo "the harness never reported on its own PATH, so absence was never witnessed here"
        return 1
    }
    [ "$(cat "$pathmark")" = "clean" ] || {
        echo "the harness ran with timeout still reachable ($(cat "$pathmark")), so this assertion proves nothing"
        return 1
    }

    [ "$output" = "Stop" ] || {
        echo "the reconstructed payload did not parse back to its event name: ${output}"
        return 1
    }
}

# ---------------------------------------------------------------------------------------------
# An empty read must SAY SO. This is the second half of the defect and the harder half: the missing
# binary was survivable; being unable to tell a total failure from a quiet hook was not.
# ---------------------------------------------------------------------------------------------

@test "empty read: zero bytes from a live pipe is its own status, not an ordinary quiet payload" {
    run bash -c "printf '' | bash '${PROBE}' 2"
    [ "$status" -eq 0 ]
    _assert_path_was_empty "$output"
    [[ "$output" == *"rc=2"* ]] || { echo "expected rc=2 for an empty read: ${output}"; return 1; }
    [[ "$output" == *"status=empty"* ]]
    [[ "$output" == *"len=0"* ]]
}

@test "empty read: 'empty' and 'ok' are distinguishable, which is the whole point" {
    # Stated as one test on purpose. The defect was not that the payload was empty; it was that
    # empty and present produced the SAME observable. If these two ever collapse to one value the
    # fault becomes invisible again, no matter how the read itself is implemented.
    run bash -c "printf '' | bash '${PROBE}' 2"
    _assert_path_was_empty "$output"
    local empty_out="$output"
    run bash -c "printf 'x' | bash '${PROBE}' 2"
    # Both halves of the comparison need the marker. Only the first one carried it, so the `ok` run
    # could have been made with a full PATH and the pair would still have looked like a valid
    # contrast. Half a control is not a control.
    _assert_path_was_empty "$output"
    local ok_out="$output"

    [[ "$empty_out" == *"status=empty"* ]]
    [[ "$ok_out" == *"status=ok"* ]]
    [ "$empty_out" != "$ok_out" ]
}

@test "control: the shipped read cannot tell an empty pipe from a full one" {
    # POSITIVE CONTROL for the test above. `timeout 2 cat` on a machine without timeout returns the
    # same empty string as a genuinely empty pipe does on a machine with it, and both come back
    # through `|| true` as success. That indistinguishability is the defect, and here it is.
    local old="${BATS_TEST_TMPDIR}/old-read2.sh"
    {
        echo 'set -euo pipefail'
        echo '[ "${STRIP_PATH:-0}" = "1" ] && { PATH=""; export PATH; }'
        echo 'rc=0'
        echo 'payload="$(timeout 2 cat 2>/dev/null || true)" || rc=$?'
        echo 'printf "rc=%s len=%s\n" "$rc" "${#payload}"'
    } > "$old"

    # Machine WITHOUT timeout, payload present.
    run bash -c "printf '%s' '{\"a\":1}' | STRIP_PATH=1 bash '${old}'"
    local no_binary="$output"
    # Machine WITH timeout, pipe genuinely empty.
    run bash -c "printf '' | STRIP_PATH=0 bash '${old}'"
    local genuinely_empty="$output"

    [ "$no_binary" = "$genuinely_empty" ] || {
        echo "the shipped read distinguished the two cases ('${no_binary}' vs '${genuinely_empty}'), so there was nothing to fix"
        return 1
    }
}

# THE WRITER HAS WRITTEN BEFORE THE READER STARTS (#36545, plugin run 53225422434, Windows test 1534).
# A test that pipes `{ write; sleep N; }` into the probe races two programs starting at once: on a busy
# machine the writer (above all an external `cat`) could still be starting when the reader's budget
# began, so the test measured how fast the machine starts programs, not what the reader keeps. The
# budget is counted in whole seconds (lib-hookread.sh, `deadline=$(( SECONDS + budget ))`), so a budget
# of 1 can leave a later read of the same payload 0 seconds once the clock ticks. Here the writer leaves
# a mark after its last byte and the reader side waits for the mark (at most 20 s) before it starts, so
# every byte is already in the pipe when the deadline starts, and the pipe stays open for $2 seconds
# more, so the read still ends by the deadline. A real hook is the same shape: Claude Code has written
# the event before the handler's reader starts its clock.
_pipe_after_write() {
    local ready="${BATS_TEST_TMPDIR}/written.${RANDOM}${RANDOM}"
    run bash -c "{ $1; : > '${ready}'; sleep $2; } | { n=0; until [ -e '${ready}' ] || [ \$n -ge 200 ]; do sleep 0.1; n=\$(( n + 1 )); done; $3; }"
}

@test "timeout: a stream that never closes ends the read rather than hanging the session" {
    # The 2s cap in the old line was there for a reason and the replacement must keep it. The budget
    # is a whole-payload deadline, not a per-line one: a stream emitting a line just inside a
    # per-line timeout forever would otherwise never expire.
    # The WRITER needs sleep, so it runs with a normal PATH. The READER still runs with none.
    #
    # ELAPSED TIME IS REPORTED BY THE PROBE, not by a stopwatch around the pipeline. A stopwatch
    # outside also times the writer's `sleep 6`, so it reads about six seconds however quickly the
    # reader gave up - a measurement that can only ever report failure. It was watched doing exactly
    # that before this was corrected.
    _pipe_after_write "printf 'first
'" 6 "bash '${PROBE}' 1"

    [ "$status" -eq 0 ]
    _assert_path_was_empty "$output"
    [[ "$output" == *"rc=3"* ]] || { echo "expected rc=3 (timeout): ${output}"; return 1; }
    [[ "$output" == *"status=timeout"* ]]

    local elapsed
    elapsed="$(printf '%s' "$output" | sed -n 's/^elapsed=//p')"
    [ -n "$elapsed" ] || { echo "the probe reported no elapsed time: ${output}"; return 1; }
    [ "$elapsed" -lt 4 ] || {
        echo "the reader itself took ${elapsed}s against a 1s budget, so the budget was not enforced"
        return 1
    }
}

@test "timeout: the budget is a WHOLE-PAYLOAD deadline, not a fresh one for every line" {
    # A mutation run showed the test above surviving a reader whose deadline was recomputed on each
    # line - because a writer that sends one line and then stops still trips a per-line timeout at
    # the same moment. The distinction only shows against a stream that keeps DRIP-FEEDING: with a
    # per-line budget it never expires, and the hook hangs until Claude Code kills it. That is the
    # hang the original 2s cap existed to prevent, and this file claimed the whole-payload property
    # in a comment for a while before anything checked it.
    #
    # One line per second against a 3s budget. A correct reader gives up at about 3s.
    #
    # THE WRITER STOPS ITSELF AFTER 20 SECONDS, and that bound is not cosmetic. The first version of
    # this test used `while :;` - a genuinely endless stream - and against a reader with a per-line
    # budget the pipeline never terminated, so the mutation run HUNG here instead of reporting a
    # failure. A test that hangs on the defect it is named after is only marginally better than one
    # that misses it: CI reports an infrastructure timeout rather than a broken deadline, and
    # somebody reruns it. A correct reader still finishes in ~3s; a broken one finishes in ~20s and
    # the elapsed assertion below says so out loud.
    local writer="${BATS_TEST_TMPDIR}/dripfeed.sh"
    {
        echo '#!/usr/bin/env bash'
        echo 'end=$(( SECONDS + 20 ))'
        echo 'while [ "$SECONDS" -lt "$end" ]; do printf "drip
"; sleep 1; done'
    } > "$writer"
    chmod +x "$writer"

    run bash -c "bash '${writer}' 2>/dev/null | bash '${PROBE}' 3"

    [ "$status" -eq 0 ]
    _assert_path_was_empty "$output"
    [[ "$output" == *"rc=3"* ]] || {
        echo "the reader did not report a timeout against a stream that never ends: ${output}"
        return 1
    }

    local elapsed
    elapsed="$(printf '%s' "$output" | sed -n 's/^elapsed=//p')"
    [ -n "$elapsed" ]
    [ "$elapsed" -le 6 ] || {
        echo "the reader ran for ${elapsed}s against a 3s budget, so the budget is being restarted per line rather than held across the whole read"
        return 1
    }
}

# `read -t` reports a timeout with a status ABOVE 128 only from bash 4.0 onwards. bash 3.2 - the
# shell macOS ships at /bin/bash, which is the entire reason #31385 exists - returns plain 1 for a
# timeout and plain 1 for end-of-input, indistinguishably. A reader that classifies by return code
# alone therefore calls a timed-out read `empty` on exactly the platform this fix is for, which is
# the same "a total failure looks like a quiet hook" collapse the fix was written to end.
#
# Simulated by shadowing the `read` builtin with a function that clamps the status the way bash 3.2
# does. A shell function wins over a builtin, so the library under test is genuinely reading through
# it, unmodified. This is what makes the claim testable on a host with bash 5.
_write_bash32_probe() {
    local target="$1" lib="$2"
    {
        echo 'set -euo pipefail'
        echo "source \"${lib}\""
        echo 'PATH=""; export PATH'
        echo 'if command -v timeout >/dev/null 2>&1; then printf "PATHCONTROL=timeout-STILL-REACHABLE\n"; else printf "PATHCONTROL=clean\n"; fi'
        # bash 3.2 semantics: a timeout is reported as 1, not as >128.
        echo 'read() { local __rc=0; builtin read "$@" || __rc=$?; [ "$__rc" -gt 128 ] && __rc=1; return "$__rc"; }'
        echo 'printf "SHIM=%s\n" "$(type -t read)"'
        echo 'rc=0'
        echo 'mmry_read_hook_payload "${1:-2}" || rc=$?'
        echo 'printf "rc=%s\n" "$rc"'
        echo 'printf "status=%s\n" "$MMRY_HOOK_READ_STATUS"'
    } > "$target"
}

@test "bash 3.2: a timeout is still called a timeout on a shell that reports it as plain 1" {
    local probe32="${BATS_TEST_TMPDIR}/probe32.sh"
    _write_bash32_probe "$probe32" "$LIB"

    _pipe_after_write "printf 'first\n'" 6 "bash '${probe32}' 1"
    [ "$status" -eq 0 ]
    _assert_path_was_empty "$output"
    # The simulation must actually be in force, or this test is just the bash-5 case again.
    [[ "$output" == *"SHIM=function"* ]] || {
        echo "the bash 3.2 return-code simulation was not in effect, so nothing here was tested: ${output}"
        return 1
    }
    [[ "$output" == *"rc=3"* ]] || {
        echo "on bash 3.2 semantics the timed-out read was NOT classified as a timeout: ${output}"
        return 1
    }
    [[ "$output" == *"status=timeout"* ]]
}

@test "control: classifying by return code alone mislabels the bash 3.2 timeout as 'ok'" {
    # POSITIVE CONTROL for the test above. A copy of the library with the deadline check removed,
    # leaving the >128 test on its own - the shape this file shipped with, and the one QA reproduced
    # by mutation and a real bash 3.2.57 reproduced directly. It must get the answer WRONG here, or
    # the assertion above is true of any implementation and proves nothing.
    local mutlib="${BATS_TEST_TMPDIR}/lib-hookread-rc-only.sh"
    sed 's/if \[ "\$rc" -gt 128 \] || \[ "\$SECONDS" -ge "\$deadline" \]; then/if [ "$rc" -gt 128 ]; then/' \
        "$LIB" > "$mutlib"
    grep -q 'gt 128 \] || \[' "$mutlib" && {
        echo "the mutation did not apply, so this control would prove nothing"
        return 1
    }
    grep -q 'if \[ "$rc" -gt 128 \]; then' "$mutlib" || {
        echo "the mutated library no longer has the return-code test at all, so it is not the shape being controlled for"
        return 1
    }
    bash -n "$mutlib" || { echo "the mutation produced invalid bash"; return 1; }

    local probe32="${BATS_TEST_TMPDIR}/probe32-mutant.sh"
    _write_bash32_probe "$probe32" "$mutlib"

    _pipe_after_write "printf 'first\n'" 6 "bash '${probe32}' 1"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SHIM=function"* ]]
    [[ "$output" == *"status=timeout"* ]] && {
        echo "the return-code-only reader ALSO called it a timeout under bash 3.2 semantics, so there was nothing to fix: ${output}"
        return 1
    }
    [[ "$output" == *"status=ok"* ]] || {
        echo "expected the mislabelled outcome to be 'ok': ${output}"
        return 1
    }
}

@test "timeout: whatever DID arrive before the deadline is still handed back" {
    _pipe_after_write "printf 'first\n'" 6 "bash '${PROBE}' 1"
    # Carrying the same markers as every other probe test. Without them this passed on a run where
    # the PATH was never emptied and where the read had not actually timed out - "payload=[first]"
    # is also what a plain successful read of one line looks like, so on its own it does not say
    # the partial payload SURVIVED A DEADLINE. It only says a line was read.
    [ "$status" -eq 0 ]
    _assert_path_was_empty "$output"
    [[ "$output" == *"rc=3"* ]] || {
        echo "the read did not time out here, so 'the partial payload survived the timeout' is not what was measured: ${output}"
        return 1
    }
    [[ "$output" == *"status=timeout"* ]]
    [[ "$output" == *"payload=[first]"* ]] || {
        echo "the partial payload was discarded on timeout: ${output}"
        return 1
    }
}

# bash 3.2 does not only report a timeout as 1. It THROWS AWAY the partial input: on SIGALRM its read
# longjmps out and returns before assigning the variable (bash-3.2 builtins/read.def, the setjmp at
# line 324). bash 4.0 changed that (CHANGES, bash-4.0 item k). The test above cannot see it, because its
# partial ends in a newline and so is a complete line. A large hook event cut off at the time limit is
# one line with no newline, and on a Mac it came back EMPTY, so #32010's cut-off rule had nothing to read
# and the parent's own event delivered nothing (macOS CI job 154104548655, cut-off 2, 3, 5 and Codex).
# Simulated here by a `read` that drops what it read when it times out, as 3.2's does.
_write_bash32_discard_probe() {
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'read() { local __rc=0 __v="${!#}"; builtin read "$@" || __rc=$?; if [ "$__rc" -gt 128 ]; then eval "$__v=\"\""; __rc=1; fi; return "$__rc"; }'
        echo 'printf "SHIM=%s\n" "$(type -t read)"'
        echo 'rc=0'
        echo 'mmry_read_hook_payload "${1:-2}" || rc=$?'
        echo 'printf "rc=%s\n" "$rc"'
        echo 'printf "len=%s\n" "${#MMRY_HOOK_PAYLOAD}"'
        echo 'printf "head=[%s]\n" "${MMRY_HOOK_PAYLOAD:0:40}"'
    } > "$1"
}

@test "bash 3.2: a long line cut off at the deadline is still handed back, all but its unfinished end" {
    local probe32="${BATS_TEST_TMPDIR}/probe32-discard.sh" body
    _write_bash32_discard_probe "$probe32"
    body='{"session_id":"s-1","hook_event_name":"PostToolUse","tool_name":"Read","tool_input":'
    body="${body}$(printf 'r%.0s' $(seq 1 3000))"
    printf '%s' "$body" > "${BATS_TEST_TMPDIR}/cut"
    # A budget of 2, not 1 (#36545): the 3,084 characters take three reads, and with whole seconds a
    # budget of 1 can end between them. 2 leaves at least one full second; the writer holds the pipe 6.
    _pipe_after_write "cat '${BATS_TEST_TMPDIR}/cut'" 6 "bash '${probe32}' 2"
    [[ "$output" == *"SHIM=function"* ]] || { echo "the bash 3.2 simulation was not in effect: ${output}"; return 1; }
    [[ "$output" == *"rc=3"* ]] || { echo "expected a timeout: ${output}"; return 1; }
    [[ "$output" == *'head=[{"session_id":"s-1","hook_event_name":"P]'* ]] || {
        echo "the start of a line cut off at the deadline was lost on bash 3.2: ${output}"; return 1; }
    local len; len="$(printf '%s' "$output" | sed -n 's/^len=//p')"
    [ "$len" -ge 2048 ] || { echo "only ${len} characters survived of ${#body}"; return 1; }
    # And a short payload that ends in a newline, on a pipe the writer holds open, is kept whole: the
    # newline ends that read before the deadline. A reader that waited for a full piece lost it on 3.2
    # (macOS CI job 154185356491, "whatever DID arrive"), which this simulation did not cover at first.
    _pipe_after_write "printf 'first\n'" 6 "bash '${probe32}' 2"
    [[ "$output" == *"rc=3"* && "$output" == *"head=[first]"* ]] || {
        echo "a whole line before the deadline was lost on bash 3.2: ${output}"; return 1; }
}

@test "pieces: an exact multiple of the first piece, and a multi-line payload, arrive complete and still parse" {
    local probe="${BATS_TEST_TMPDIR}/probe-exact.sh"
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'mmry_read_hook_payload 2 || true'
        echo 'printf "%s" "$MMRY_HOOK_PAYLOAD"'
    } > "$probe"
    local f="${BATS_TEST_TMPDIR}/in" want
    want="$(printf 'a%.0s' $(seq 1 3072))"
    printf '%s' "$want" > "$f"
    run bash -c "cat '$f' | bash '$probe'"
    [ "$output" = "$want" ] || { echo "3072 characters came back as ${#output}"; return 1; }
    # The newline that ends each line is JSON whitespace and is not put back; nothing else changes.
    want="$(printf '{\n  "a": 1,\n\n  "b": "x y"\n}')"
    printf '%s\n' "$want" > "$f"
    run bash -c "cat '$f' | bash '$probe'"
    [ "$output" = "${want//$'\n'/}" ] || { echo "got [$output]"; return 1; }
}

@test "pieces: a long one-line payload is read in a handful of reads, not one per 1024 characters" {
    # Appending 1000 pieces of 1024 to a growing string took 31 s for 1 MB on a Mac's bash 3.2 (macOS
    # CI job 154185356491, K-08), against a 2 s read budget. The piece doubles, so 64 KB is 7 or 8
    # reads, not 64. (64 KB, not 1 MB: Git Bash on Windows reads a pipe at about 12 KB a second.)
    local probe="${BATS_TEST_TMPDIR}/probe-count.sh"
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'n=0; read() { n=$(( n + 1 )); builtin read "$@"; }'
        echo 'mmry_read_hook_payload 30 || true'
        echo 'printf "reads=%s len=%s\n" "$n" "${#MMRY_HOOK_PAYLOAD}"'
    } > "$probe"
    printf '%0*d' 65536 0 > "${BATS_TEST_TMPDIR}/big"
    run bash -c "cat '${BATS_TEST_TMPDIR}/big' | bash '$probe'"
    [[ "$output" == *"len=65536"* ]] || { echo "the payload did not arrive whole: ${output}"; return 1; }
    local reads; reads="$(printf '%s' "$output" | sed -n 's/^reads=\([0-9]*\).*/\1/p')"
    [ "$reads" -le 10 ] || { echo "${reads} reads for 64 KB"; return 1; }
}

@test "pieces: nothing quadratic runs over the whole payload: 256 KB from a file is read in seconds" {
    # `${var%<newline>}` over the whole payload, run on every read, is quadratic in a UTF-8 locale: 256 KB
    # took 25 s in Git Bash 5.3, and 1 MB made K-08 take 31 s on macOS and 20 s on ubuntu (CI run
    # 50046442312). Read from a file, not a pipe, so Windows' slow pipe reads do not hide it (1 s here).
    local probe="${BATS_TEST_TMPDIR}/probe-file.sh"
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'mmry_read_hook_payload 30 || true'
        echo 'printf "len=%s secs=%s\n" "${#MMRY_HOOK_PAYLOAD}" "$SECONDS"'
    } > "$probe"
    printf '%0*d' 262144 0 > "${BATS_TEST_TMPDIR}/big"
    run env LC_ALL=C.UTF-8 bash "$probe" < "${BATS_TEST_TMPDIR}/big"
    [[ "$output" == *"len=262144"* ]] || { echo "the payload did not arrive whole: ${output}"; return 1; }
    local secs; secs="$(printf '%s' "$output" | sed -n 's/.*secs=\([0-9]*\).*/\1/p')"
    [ "$secs" -le 8 ] || { echo "256 KB took ${secs} s"; return 1; }
}

# The piece size each read is given, recorded by a `read` that notes its -n argument and then reads.
_write_size_probe() {
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'sizes=""; read() { local a p=""; for a in "$@"; do [ "$p" = "-n" ] && sizes="${sizes}${a},"; p="$a"; done; builtin read "$@"; }'
        echo 'mmry_read_hook_payload 30 || true'
        echo 'printf "len=%s\n" "${#MMRY_HOOK_PAYLOAD}"'
        echo 'printf "sizes=%s\n" "$sizes"'
    } > "$1"
}

@test "pieces: the piece doubles only after a piece of at least a quarter of it, so short lines never grow it" {
    # The rule is `${#chunk} -ge size/4`. Doubling after EVERY piece passed every other test here (QA of
    # aeab9ad, mutant 2), yet it takes -n past 2^31 after about 21 short lines, where read refuses the
    # number and the loop ends as ok with the rest of the payload missing.
    local probe="${BATS_TEST_TMPDIR}/probe-size.sh" f="${BATS_TEST_TMPDIR}/in" sizes
    _write_size_probe "$probe"

    # 40 short lines: every read is given 1024, and all 40 arrive.
    for i in $(seq 1 40); do printf 'x\n'; done > "$f"
    run bash "$probe" < "$f"
    [[ "$output" == *"len=40"* ]] || { echo "40 short lines did not all arrive: ${output}"; return 1; }
    sizes="$(printf '%s' "$output" | sed -n 's/^sizes=//p')"
    [ -n "$sizes" ] && [ -z "$(printf '%s' "$sizes" | tr ',' '\n' | grep -v -x 1024)" ] || {
        echo "short lines changed the piece size: ${sizes}"; return 1; }

    # A line of exactly 256 characters (1024/4) is a full piece: the next read is given 2048.
    { printf 'a%.0s' $(seq 1 256); printf '\nz\n'; } > "$f"
    run bash "$probe" < "$f"
    [[ "$output" == *"len=257"* && "$output" == *"sizes=1024,2048,"* ]] || {
        echo "a 256-character piece did not double the next one: ${output}"; return 1; }

    # A line of 255 characters is not: the next read is given 1024 again.
    { printf 'a%.0s' $(seq 1 255); printf '\nz\n'; } > "$f"
    run bash "$probe" < "$f"
    [[ "$output" == *"len=256"* && "$output" == *"sizes=1024,1024,"* ]] || {
        echo "a 255-character piece doubled the next one: ${output}"; return 1; }
}

@test "head: a head that ends in newlines is joined with none of them left, and keeps the ones inside it" {
    # codex-hook.sh hands over the first 4 KB it read; when that was the whole payload it can end in
    # newlines. All of them go, as the line reader returned no trailing newline (QA of aeab9ad, mutant 5:
    # removing only one passed every test).
    local probe="${BATS_TEST_TMPDIR}/probe-head.sh"
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'mmry_read_hook_payload 2 || true'
        echo 'printf "status=%s payload=[%s]\n" "$MMRY_HOOK_READ_STATUS" "$MMRY_HOOK_PAYLOAD"'
    } > "$probe"
    run env MMRY_HOOK_PAYLOAD_HEAD=$'{\n"a":1}\n\n\n' bash -c "printf '' | bash '$probe'"
    [ "$output" = $'status=ok payload=[{\n"a":1}]' ] || { echo "got: ${output}"; return 1; }
    # And a head followed by more of the payload is joined exactly.
    run env MMRY_HOOK_PAYLOAD_HEAD='{"a":' bash -c "printf '1}\n\n' | bash '$probe'"
    [ "$output" = 'status=ok payload=[{"a":1}]' ] || { echo "got: ${output}"; return 1; }
}

@test "pieces: 1 MB from a file is read in under 20 s, with and without a head" {
    # A bound on the whole call, not only the read: the trailing-newline strip runs after the deadline.
    # aeab9ad stripped with `${var%<newline>}` over every payload, which is quadratic in a UTF-8 locale:
    # 1 MB took 67.8 s (QA of aeab9ad) and K-08 20 s on ubuntu and 187 s on macOS (CI run 50046442312).
    # The same strip over a head joined to the rest took over 120 s here. Fixed, 1 MB takes about 6 s on
    # a Windows PC; 20 s leaves room for a loaded CI runner and refuses anything quadratic.
    local probe="${BATS_TEST_TMPDIR}/probe-1m.sh" secs
    {
        echo 'set -euo pipefail'
        echo "source \"${LIB}\""
        echo 'mmry_read_hook_payload 60 || true'
        echo 'printf "len=%s secs=%s\n" "${#MMRY_HOOK_PAYLOAD}" "$SECONDS"'
    } > "$probe"
    printf '%0*d' 1048576 0 > "${BATS_TEST_TMPDIR}/big"
    run env LC_ALL=C.UTF-8 bash "$probe" < "${BATS_TEST_TMPDIR}/big"
    echo "# 1 MB, no head: ${output}" >&3
    [[ "$output" == *"len=1048576 "* ]] || { echo "the payload did not arrive whole: ${output}"; return 1; }
    secs="$(printf '%s' "$output" | sed -n 's/.*secs=\([0-9]*\).*/\1/p')"
    [ "$secs" -lt 20 ] || { echo "1 MB took ${secs} s"; return 1; }

    run env LC_ALL=C.UTF-8 MMRY_HOOK_PAYLOAD_HEAD="$(printf 'h%.0s' $(seq 1 4096))" bash "$probe" < "${BATS_TEST_TMPDIR}/big"
    echo "# 1 MB after a 4 KB head: ${output}" >&3
    [[ "$output" == *"len=1052672 "* ]] || { echo "the payload did not arrive whole: ${output}"; return 1; }
    secs="$(printf '%s' "$output" | sed -n 's/.*secs=\([0-9]*\).*/\1/p')"
    [ "$secs" -lt 20 ] || { echo "1 MB after a head took ${secs} s"; return 1; }
}

@test "caller safety: a non-zero outcome does not kill a caller running under set -e and trap ERR" {
    # Every handler that calls this runs `set -euo pipefail`, and formation-check.sh additionally
    # traps ERR and converts it to a silent exit. A reader whose ordinary end-of-input return killed
    # its caller would turn this fix into a worse defect than the one it replaces.
    local strict="${BATS_TEST_TMPDIR}/strict.sh"
    {
        echo 'set -euo pipefail'
        echo "trap 'echo TRAPPED_ERR; exit 9' ERR"
        echo "source \"${LIB}\""
        echo 'mmry_read_hook_payload 1 || true'
        echo 'printf "SURVIVED status=%s\n" "$MMRY_HOOK_READ_STATUS"'
    } > "$strict"

    run bash -c "printf '' | bash '${strict}'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SURVIVED status=empty"* ]]
    [[ "$output" != *"TRAPPED_ERR"* ]]
}

@test "budget: a nonsense budget falls back to the default rather than breaking the read" {
    # `read -t` rejects a non-numeric argument outright, which under set -e would take the caller
    # with it. Anything unparseable becomes the 2s default.
    run bash -c "printf 'x' | bash '${PROBE}' 'not-a-number'"
    [ "$status" -eq 0 ]
    _assert_path_was_empty "$output"
    [[ "$output" == *"status=ok"* ]]
}

# ---------------------------------------------------------------------------------------------
# The breadcrumb. formation-check.sh may not speak to the model, so this is how it leaves evidence.
# ---------------------------------------------------------------------------------------------

@test "breadcrumb: a recorded fault names who saw it and what happened" {
    local log="${BATS_TEST_TMPDIR}/mmry-hook-read-faults.log"
    rm -f "$log"
    run bash -c "set -euo pipefail; source '${LIB}'; TMPDIR='${BATS_TEST_TMPDIR}' mmry_note_hook_read_fault 'a-caller' 'empty'"
    [ "$status" -eq 0 ]
    [ -s "$log" ] || { echo "no breadcrumb was written to ${log}"; return 1; }
    run grep -c 'a-caller' "$log"
    [ "$output" -eq 1 ]
    run grep -c 'empty' "$log"
    [ "$output" -eq 1 ]
}

@test "breadcrumb: it never fails the caller, even when the log cannot be written" {
    run bash -c "set -euo pipefail; source '${LIB}'; TMPDIR='/nonexistent-dir-for-mmry-31385' mmry_note_hook_read_fault 'a-caller' 'empty'; echo SURVIVED"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SURVIVED"* ]]
}

# ---------------------------------------------------------------------------------------------
# The absence checks. Read from CODE ONLY: both handlers explain this defect in a comment that
# quotes the bad call by name, so a raw grep matches the explanation and reports the defect present
# forever after it was fixed - a check that can never pass, which is as useless as one that can
# never fail.
# ---------------------------------------------------------------------------------------------

_code_only() {
    grep -v '^[[:space:]]*#' "$1"
}

@test "absence: no handler reads stdin through GNU timeout any more" {
    local f code base
    for f in "${HANDLERS}"/*.sh; do
        base="$(basename "$f")"
        code="${BATS_TEST_TMPDIR}/code-${base}"
        _code_only "$f" > "$code"

        run grep -nE '(^|[^-[:alnum:]])timeout[[:space:]]+[0-9]' "$code"
        [ -z "$output" ] || {
            echo "${base} still calls GNU timeout: ${output}"
            return 1
        }
        run grep -n 'gtimeout' "$code"
        [ -z "$output" ] || {
            echo "${base} reaches for the Homebrew gtimeout, which is not a fix: ${output}"
            return 1
        }
    done
}

@test "control: the absence check catches a handler that still calls timeout, and spares curl's flags" {
    # POSITIVE CONTROL for the check above. An absence assertion that has never been watched fail
    # cannot be trusted to notice a reintroduction, and this one greps a stripped file, which is one
    # more place for it to silently match nothing.
    local dir="${BATS_TEST_TMPDIR}/reintroduced"
    mkdir -p "$dir"
    local code="${BATS_TEST_TMPDIR}/code-control.sh"

    printf '%s\n' 'payload="$(timeout 2 cat 2>/dev/null || true)"' > "${dir}/bad.sh"
    _code_only "${dir}/bad.sh" > "$code"
    run grep -nE '(^|[^-[:alnum:]])timeout[[:space:]]+[0-9]' "$code"
    [ -n "$output" ] || {
        echo "the absence check did not match a line that plainly calls timeout, so it proves nothing"
        return 1
    }

    # And it must NOT match curl's --connect-timeout / --max-time, which are legitimate and are all
    # over this codebase. A check that flagged those would be switched off within a week.
    printf '%s\n' 'curl --connect-timeout 10 --max-time 25 "$url"' > "${dir}/ok.sh"
    _code_only "${dir}/ok.sh" > "$code"
    run grep -nE '(^|[^-[:alnum:]])timeout[[:space:]]+[0-9]' "$code"
    [ -z "$output" ] || {
        echo "the absence check false-positives on curl's own timeout flags: ${output}"
        return 1
    }
}
