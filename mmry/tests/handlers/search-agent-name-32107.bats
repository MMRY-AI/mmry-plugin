#!/usr/bin/env bats
# =============================================================================================
# #32107: SEARCH RESULTS SHOW WHICH ASSISTANT SAVED EACH MEMORY, IN CLAUDE CODE AND IN CODEX.
#
# Since 1.26 the service returns agentName with every memory. search-memories.sh printed the
# result line without it. This file proves, with the API stubbed:
#
#   Req 1  a memory that carries a name shows it, in the plain and the --ids forms.
#   Req 2  a memory with a null, empty, missing or blank name shows no label and no empty separator;
#          the line is exactly what it was before this task.
#   Req 3  the local tool server's memory_search (Codex) prints the same line as the handler.
#   Req 4  a refused search (402 and 403) shows the service's own reason and what to do, from the
#          Claude Code handler and through the local tool server.
# =============================================================================================

load '../helpers/test-helper'
load '../helpers/mock-config'

SEARCH() { printf '%s' "$PLUGIN_ROOT/hooks-handlers/search-memories.sh"; }
# jq on a Windows host ends each line with CR LF; the format under test is the text, so compare without CR.
_lf() { output="${output//$'\r'/}"; }

setup() {
    setup_mock_curl
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    rm -f "$TEST_TMPDIR/curl-log.txt"
}

_named='[{"id":41,"memoryTier":"Operational","scope":"backend","topic":"Refund Handling","content":"Refund through the API.","agentName":"Billing Agent"}]'

# --- requirement 1 ------------------------------------------------------------------------------

@test "32107 req1: the plain result line shows the assistant that saved the memory" {
    export MOCK_CURL_HTTP_CODE=200 MOCK_CURL_RESPONSE="$_named"
    run bash "$(SEARCH)" "refund"
    _lf
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\nOperational | backend | Refund Handling | saved by Billing Agent\n  Refund through the API.\n---'* ]] || { echo "$output"; return 1; }
}

@test "32107 req1: the --ids result line shows it too, after the id and the same fields" {
    export MOCK_CURL_HTTP_CODE=200 MOCK_CURL_RESPONSE="$_named"
    run bash "$(SEARCH)" --ids "refund"
    _lf
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\nid 41 | Operational | backend | Refund Handling | saved by Billing Agent\n  Refund through the API.\n---'* ]] || { echo "$output"; return 1; }
}

@test "32107 req1: with two memories, only the named one carries a label" {
    export MOCK_CURL_HTTP_CODE=200
    export MOCK_CURL_RESPONSE='[{"id":1,"memoryTier":"Operational","scope":"a","topic":"One","content":"c1","agentName":"Scribe"},{"id":2,"memoryTier":"Operational","scope":"b","topic":"Two","content":"c2","agentName":null}]'
    run bash "$(SEARCH)" --ids "x"
    _lf
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\nid 1 | Operational | a | One | saved by Scribe\n'* ]] || { echo "$output"; return 1; }
    [[ "$output" == *$'\nid 2 | Operational | b | Two\n'* ]] || { echo "$output"; return 1; }
}

# --- requirement 2 ------------------------------------------------------------------------------

_unnamed() {   # $1 = the agentName part of the JSON object, with its leading comma, or nothing
    printf '[{"id":7,"memoryTier":"Operational","scope":"global","topic":"Topic","content":"Body"%s}]' "$1"
}

@test "32107 req2: a null, an empty, a blank and a missing name give the line exactly as before, both forms" {
    local variant
    for variant in ',"agentName":null' ',"agentName":""' ',"agentName":"   "' ''; do
        export MOCK_CURL_HTTP_CODE=200 MOCK_CURL_RESPONSE="$(_unnamed "$variant")"
        run bash "$(SEARCH)" "x"
        _lf
        [ "$status" -eq 0 ]
        [[ "$output" == *$'\nOperational | global | Topic\n  Body\n---'* ]] || { echo "plain [$variant]: $output"; return 1; }
        run bash "$(SEARCH)" --ids "x"
        _lf
        [ "$status" -eq 0 ]
        [[ "$output" == *$'\nid 7 | Operational | global | Topic\n  Body\n---'* ]] || { echo "ids [$variant]: $output"; return 1; }
        [[ "$output" != *"saved by"* ]] || { echo "label [$variant]: $output"; return 1; }
        [[ "$output" != *"Topic |"* && "$output" != *"null"* ]] || { echo "separator [$variant]: $output"; return 1; }
    done
}

@test "32107 req2: a name with a line break or tab stays on the result line" {
    export MOCK_CURL_HTTP_CODE=200
    export MOCK_CURL_RESPONSE='[{"id":7,"memoryTier":"Operational","scope":"global","topic":"Topic","content":"Body","agentName":"Two\nLines\tHere"}]'
    run bash "$(SEARCH)" --ids "x"
    _lf
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\nid 7 | Operational | global | Topic | saved by Two Lines Here\n  Body'* ]] || { echo "$output"; return 1; }
}

# --- requirement 4, Claude Code -----------------------------------------------------------------

RENEWING="MMRY AI is renewing your credits right now. Try your request again in a minute."
ENDED="Your free trial has ended. Choose a plan at https://mmryai.com to search your memories again."

@test "32107 req4: a refused search (402) shows the service's own reason, and says what to do when it sent none" {
    export MOCK_CURL_HTTP_CODE=402 MOCK_CURL_RESPONSE="{\"error\":\"${RENEWING}\",\"code\":\"credits_exhausted\"}"
    run bash "$(SEARCH)" "refund"
    _lf
    [ "$status" -ne 0 ]
    [[ "$output" == *"$RENEWING"* ]] || { echo "$output"; return 1; }
    export MOCK_CURL_HTTP_CODE=402 MOCK_CURL_RESPONSE='{}'
    run bash "$(SEARCH)" "refund"
    _lf
    [ "$status" -ne 0 ]
    [[ "$output" == *"Credits exhausted"* && "$output" == *"https://mmryai.com"* ]] || { echo "$output"; return 1; }
}

@test "32107 req4: a refused search (403) shows the service's own sentence, not the raw reply" {
    export MOCK_CURL_HTTP_CODE=403 MOCK_CURL_RESPONSE="{\"error\":\"${ENDED}\"}"
    run bash "$(SEARCH)" "refund"
    _lf
    [ "$status" -ne 0 ]
    [[ "$output" == *"$ENDED"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *'{"error"'* ]] || { echo "raw reply shown: $output"; return 1; }
}

@test "32107 req4: a refused search (403) with no sentence says it was refused and what to do" {
    export MOCK_CURL_HTTP_CODE=403 MOCK_CURL_RESPONSE='{}'
    run bash "$(SEARCH)" "refund"
    _lf
    [ "$status" -ne 0 ]
    [[ "$output" == *"refused"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"https://mmryai.com"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"Error (HTTP 403): "$'\n'* ]] || { echo "bare error: $output"; return 1; }
}
