#!/usr/bin/env bats
# #35419: while a new account's setup is still being finished, the service answers 402 with one
# approved sentence. A save and a search in Claude Code must show that sentence as it is, and a save
# must never read as done. The same two through the tools Codex calls are in mcp-server-setup-35419.bats.

load '../helpers/test-helper'
load '../helpers/mock-config'

SETTING_UP="We're still setting up your MMRY AI account, so we couldn't complete this request yet. Try it again shortly. If you keep seeing this message, email info@mmryai.com."

setup() {
    setup_mock_curl
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    export MOCK_CURL_HTTP_CODE=402 MOCK_CURL_RESPONSE="{\"error\":\"${SETTING_UP}\",\"code\":\"account_setup_unfinished\"}"
}

@test "35419: a save refused while the account is being set up shows the approved sentence and is not reported as done" {
    run bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" --context "We chose UPC as the key."
    [ "$status" -ne 0 ]
    [[ "$output" == *"$SETTING_UP"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"Memory sent to MMRY AI"* && "$output" != *"Stored"* && "$output" != *"Credits exhausted"* ]] || { echo "$output"; return 1; }
}

@test "35419: a search refused while the account is being set up shows the approved sentence" {
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "refund"
    [ "$status" -ne 0 ]
    [[ "$output" == *"$SETTING_UP"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"Credits exhausted"* && "$output" != *'{"error"'* ]] || { echo "$output"; return 1; }
}
