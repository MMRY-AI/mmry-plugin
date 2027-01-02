#!/usr/bin/env bats
# session-start.bats — Test SessionStart hook handler.

load '../helpers/test-helper'
load '../helpers/mock-config'
load '../helpers/foundation-set'

setup() {
    setup_mock_curl
    create_test_config "http://localhost:5291" "test-api-key" "apikey"
    export CLAUDE_SESSION_ID="test-session-123"
    # Prevent session-start from copying files to ~/.claude/mmry
    export HOME="$TEST_TMPDIR/fakehome"
    mkdir -p "$HOME/.claude/mmry/hooks-handlers"
    mkdir -p "$HOME/.claude/mmry/setup"
}

@test "session-start: outputs hookSpecificOutput JSON on success" {
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *'"hookSpecificOutput"'* ]] || return 1
    [[ "$output" == *'"hookEventName":"SessionStart"'* ]]
}

@test "session-start: includes memory count in output" {
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    # Mock returns 1 memory, so count should be 1
    [[ "$output" == *'1 memories'* ]] || [[ "$output" == *'1 memor'* ]]
}

@test "session-start: creates temp markdown file with memory content" {
    bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh" > /dev/null 2>&1
    # Named by the account and server and session since #32915; the helper computes the name the
    # handler uses for this test's config and session id.
    local mem_file; mem_file="$(fnd_memories_file test-session-123)"
    [[ -f "$mem_file" ]]
}

@test "session-start: handles zero memories with onboarding message" {
    # Override mock to return empty array
    export MOCK_CURL_RESPONSE='[]'
    export MOCK_CURL_HTTP_CODE="200"
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *'MMRY AI loaded no memories at the start of this conversation.'* ]]
}

@test "session-start: handles API error gracefully (exits 0)" {
    export MOCK_CURL_HTTP_CODE="500"
    export MOCK_CURL_RESPONSE='{"error":"server down"}'
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *'"error"'* ]] || [[ "$output" == *'session-start failed'* ]]
}

@test "session-start: handles 403 trial expired" {
    export MOCK_CURL_HTTP_CODE="403"
    export MOCK_CURL_RESPONSE='{"error":"trial expired"}'
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *'trial'* ]]
}

@test "session-start: a 403 offers the expired trial as a likely cause, not as a fact (#31195)" {
    # From the #31195 census of status-to-message mappings. A 403 on the startup read says access
    # was refused; it does not say which of the several things gating access is the one that fired.
    # Telling a subscriber whose payment lapsed that "their free trial has ended" points them at a
    # trial they finished months ago, and it is the same defect as the formation 502: a status
    # mapped to its most likely cause, then stated as though it were the known one.
    export MOCK_CURL_HTTP_CODE="403"
    export MOCK_CURL_RESPONSE='{"error":"forbidden"}'
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    # The trial stays named. It IS the most common cause and the message is more useful for saying
    # so. What changes is that it is no longer the only explanation on offer.
    [[ "$output" == *'trial'* ]] || return 1
    [[ "$output" == *'subscription'* ]] || return 1
    [[ "$output" != *'their free trial has ended'* ]]
}

@test "session-start: shows setup guidance when no API key configured" {
    # Create config with empty API key
    create_test_config "http://localhost:5291" "" "apikey"
    # Also clear the env var
    export MMRY_API_KEY=""
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *'hookSpecificOutput'* ]] || return 1
    [[ "$output" == *'setup'* ]] || [[ "$output" == *'Setup'* ]] || [[ "$output" == *'MMRY AI'* ]]
}

@test "session-start: 402 credits-exhausted message is unchanged" {
    export MOCK_CURL_HTTP_CODE="402"
    export MOCK_CURL_RESPONSE='{"error":"no credits"}'
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *'credits'* ]] || [[ "$output" == *'Credits'* ]] || return 1
    [[ "$output" != *'/mmry:setup'* ]]
}

@test "33716 session-start: a 402 carrying the renewal sentence hands it to the assistant word for word" {
    local said="MMRY AI is renewing your credits right now. Try your request again in a minute."
    export MOCK_CURL_HTTP_CODE="402"
    export MOCK_CURL_RESPONSE="{\"error\":\"${said}\",\"code\":\"credits_exhausted\"}"
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *"\\\"${said}\\\""* ]] || { echo "$output"; return 1; }
    [[ "$output" == *'word for word'* ]] || { echo "$output"; return 1; }
    [[ "$output" != *'credits exhausted. Inform'* ]] || { echo "$output"; return 1; }
    # Still one valid JSON document.
    printf '%s' "$output" | "${MMRY_JQ:-jq}" -e '.hookSpecificOutput.additionalContext' >/dev/null || { echo "not JSON: $output"; return 1; }
}

# ---- #32093: a failed renewal's own reason at session start (journey: learn why MMRY stopped answering, Claude Code) ----
load '../helpers/renewal-reasons-32093'

@test "32093 session-start: a 402 carrying a failed renewal's reason hands it to the assistant whole, word for word, for every reason" {
    export MOCK_CURL_HTTP_CODE="402"
    local reason
    for reason in "${RENEWAL_REASONS_32093[@]}"; do
        export MOCK_CURL_RESPONSE="$(renewal_402_body_32093 "$reason")"
        run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
        [[ "$status" -eq 0 ]] || return 1
        [[ "$output" == *"\\\"${reason}\\\""* ]] || { echo "expected: $reason"; echo "$output"; return 1; }
        [[ "$output" == *'word for word'* ]] || { echo "$output"; return 1; }
        [[ "$output" != *'credits exhausted. Inform'* ]] || { echo "$output"; return 1; }
        printf '%s' "$output" | "${MMRY_JQ:-jq}" -e '.hookSpecificOutput.additionalContext' >/dev/null || { echo "not JSON: $output"; return 1; }
    done
}

# ---- #36577: a canceled trial out of credits, at session start, on Claude Code and on Codex ----
# Session start neither saves nor searches: the one thing it can have refused is its read of the
# startup memories. So these show that refused read, and that no save or search was sent. A refused
# save and a refused search are in unit/print-error.bats (Claude Code) and mcp-server.bats (Codex).
load '../helpers/canceled-trial-36577'

# $1 the sentence; the rest, the environment the host gives the handler. The whole context is compared.
_start_refused_with_36577() {
    local said="$1" ctx; shift
    export MOCK_CURL_HTTP_CODE="402" MOCK_CURL_RESPONSE="$(canceled_trial_402_body_36577 "$said")"
    run env "$@" bash -c 'printf "{\"session_id\":\"test-session-123\"}" | bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"'
    [[ "$status" -eq 0 ]] || { echo "status $status: $output"; return 1; }
    ctx="$(printf '%s' "$output" | "${MMRY_JQ:-jq}" -r '.hookSpecificOutput.additionalContext' | tr -d '\r')" || { echo "not JSON: $output"; return 1; }
    [[ "$ctx" == "MMRY AI did not load memories for this session (HTTP 402). Tell the user this sentence from MMRY AI, word for word: \"${said}\"" ]] || { echo "expected: $said"; echo "got:      $ctx"; return 1; }
    grep -q '^GET .*/api/memories/startup' "$TEST_TMPDIR/curl-log.txt" || { echo "no startup read"; cat "$TEST_TMPDIR/curl-log.txt"; return 1; }
    ! grep -qE '/api/memories/(process|search)' "$TEST_TMPDIR/curl-log.txt" || { cat "$TEST_TMPDIR/curl-log.txt"; return 1; }
}

@test "36577 session-start: Claude Code, a canceled trial's refused read hands over an administrator's CT1, word for word" {
    _start_refused_with_36577 "$CT1_36577" -u MMRY_HOST
}

@test "36577 session-start: Claude Code, a canceled trial's refused read hands over a member's CT2, word for word" {
    _start_refused_with_36577 "$CT2_36577" -u MMRY_HOST
}

@test "36577 session-start: Codex, a canceled trial's refused read hands over an administrator's CT1, word for word" {
    _start_refused_with_36577 "$CT1_36577" MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome"
}

@test "36577 session-start: Codex, a canceled trial's refused read hands over a member's CT2, word for word" {
    _start_refused_with_36577 "$CT2_36577" MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome"
}

@test "33716 session-start: a 402 with an empty or non-JSON body keeps today's fixed text" {
    local body
    for body in '' 'Payment Required' '{"code":"credits_exhausted"}'; do
        export MOCK_CURL_HTTP_CODE="402"
        export MOCK_CURL_RESPONSE="$body"
        [[ -n "$body" ]] || export MOCK_CURL_RESPONSE=' '
        run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
        [[ "$status" -eq 0 ]] || return 1
        [[ "$output" == '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI credits exhausted. Inform the user their API credits have run out. Visit https://mmryai.com to add more credits or upgrade their plan."}}' ]] || { echo "body [$body] got: $output"; return 1; }
    done
}

@test "33716 session-start: control characters and length in a 402 error are cleaned and capped" {
    local long; long="$(printf 'B%.0s' $(seq 1 2000))"
    export MOCK_CURL_HTTP_CODE="402"
    export MOCK_CURL_RESPONSE="{\"error\":\"Renewing \\u001b[31mnow\\u0007\\u009b. ${long}\"}"
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    local ctx; ctx="$(printf '%s' "$output" | "${MMRY_JQ:-jq}" -r '.hookSpecificOutput.additionalContext')" || { echo "not JSON: $output"; return 1; }
    [[ "$ctx" != *$'\033'* && "$ctx" != *$'\a'* && "$ctx" != *$'\xc2\x9b'* ]] || { echo "a control character survived"; return 1; }
    [[ "$output" != *'\u001b'* && "$output" != *'\u0007'* && "$output" != *'\u009b'* ]] || { echo "a control character survived escaped: $output"; return 1; }
    local want="Renewing [31mnow. $(printf 'B%.0s' $(seq 1 282))..."
    [[ "$ctx" == *"\"${want}\""* ]] || { echo "got: $ctx"; return 1; }
}

@test "session-start: 401 invalid credential warns and directs to setup (#30321)" {
    export MOCK_CURL_HTTP_CODE="401"
    export MOCK_CURL_RESPONSE='{"error":"unauthorized"}'
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *'hookSpecificOutput'* ]] || return 1
    [[ "$output" == *'invalid or expired'* ]] || return 1
    [[ "$output" == *'may not be saved or loaded'* ]] || return 1
    [[ "$output" == *'/mmry:setup'* ]] || return 1
    [[ "$output" != *'session-start failed'* ]]
}

# ============================================================================
# #31411 QA: A WRITER FAILURE MUST NOT KILL THE HOOK, AND MUST NOT BE SILENT.
#
# session-start.sh runs under `set -euo pipefail` with no trap and no set +e. Its call to
# mmry_write_foundation_cache was unguarded, and the comment above it still said
# "Best-effort", which was true on master: that function ended in `|| true` and had no
# return-1 path. #31583 gave it six. So under errexit any one of them terminated the hook at
# that line, BEFORE it printed its JSON, and the session ran with no Foundation directives
# and nobody was told.
#
# These assert on STDOUT ONLY. The writer's failure also produces a shell redirection error on
# stderr, which `2>/dev/null` inside the function cannot suppress because the shell emits it.
# Claude Code reads stdout, so merging the two here would fail the test for something the
# product does not do.
# ============================================================================

@test "session-start: #31411 a Foundation cache write failure does not kill the hook" {
    # Deterministic failure: a copy of the plugin whose writer returns failure and writes nothing
    # (see _plugin_with_failing_writer below), so session-start's handling of it is what is tested.
    _plugin_with_failing_writer

    run bash -c "bash '$FAILING_ROOT/hooks-handlers/session-start.sh' 2>/dev/null"
    [ "$status" -eq 0 ]
    [[ "$output" == *'"hookEventName":"SessionStart"'* ]] || return 1
    [[ "$output" == *'memor'* ]]
}

@test "session-start: #31411 that failure is REPORTED, not swallowed" {
    _plugin_with_failing_writer

    run bash -c "bash '$FAILING_ROOT/hooks-handlers/session-start.sh' 2>/dev/null"
    [ "$status" -eq 0 ]
    [[ "$output" == *'Foundation directives could not be stored'* ]] || return 1
    [[ "$output" == *'NOT be applied'* ]] || return 1
    [[ "$output" == *'mmry:load-memories'* ]]
}

@test "session-start: #31411 the JSON on stdout is still valid when the writer fails" {
    _plugin_with_failing_writer

    run bash -c "bash '$FAILING_ROOT/hooks-handlers/session-start.sh' 2>/dev/null"
    [ "$status" -eq 0 ]
    if command -v jq >/dev/null; then
        printf '%s' "$output" | jq -e '.hookSpecificOutput.additionalContext' >/dev/null
    else
        printf '%s' "$output" | python3 -c 'import sys,json; json.load(sys.stdin)'
    fi
}

@test "session-start: #31411 control - a healthy write says nothing about a failure" {
    run bash -c "bash '$PLUGIN_ROOT/hooks-handlers/session-start.sh' 2>/dev/null"
    [ "$status" -eq 0 ]
    [[ "$output" != *'could not be stored'* ]]
}

# A copy of the plugin whose cache writer always fails, so the #31411 tests above exercise
# session-start's HANDLING of that failure rather than a filesystem trick.
#
# The first version put a directory where the manifest file had to go. That worked until the
# writer began landing both files by atomic rename (#31583 QA): `mv file dir` moves the file
# INTO the directory and succeeds, so the injected failure silently stopped happening and
# those tests went red in the full suite. A test whose failure injection depends on the
# internals of the thing it tests will keep doing that.
#
# Defined at the end of the file on purpose: bats sources the whole file before running any
# test, so position does not matter and appending avoids disturbing the block above.
_plugin_with_failing_writer() {
    FAILING_ROOT="$TEST_TMPDIR/plugin"
    mmry_copy_plugin "$FAILING_ROOT"
    local client="$FAILING_ROOT/hooks-handlers/mmry-client.sh"
    # Force the documented failure contract: return non-zero, write nothing.
    awk '{ print } /^mmry_write_foundation_cache\(\) \{$/ { print "    return 1" }' "$client" > "$client.tmp"
    mv "$client.tmp" "$client"
    # ANCHORED TO POSITION, not to the text (#31583 QA round 2). The first guard here was
    # grep -q '^    return 1$', which mmry-client.sh already satisfies twice at lines 416 and
    # 430 before any mutation, so it passed on an untouched copy. If the awk pattern ever
    # stopped matching, nothing would be injected, the writer would succeed, and the three
    # tests that prove the session-start guard works would go green while exercising the
    # healthy path. That is the fifth assertion on this branch whose premise was satisfied by
    # something other than the thing under test.
    #
    # This asserts the line IMMEDIATELY AFTER the function header is the injected return, so
    # it cannot be satisfied by a return 1 anywhere else in the file.
    local after
    after="$(awk '/^mmry_write_foundation_cache\(\) \{$/ { getline; print; exit }' "$client")"
    [ "$after" = "    return 1" ] || {
        echo "injection did not land: line after the header was [$after]"
        return 1
    }
}
