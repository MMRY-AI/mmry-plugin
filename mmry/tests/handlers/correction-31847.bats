#!/usr/bin/env bats
# =============================================================================================
# #31847: A SAVED CORRECTION REPLACES THE MEMORY IT CORRECTS, IN CLAUDE CODE AND IN CODEX.
#
# save-memory.sh carries the replacement (#31740, ported here). This file proves the parts the
# #31740 suite does not:
#
#   Codex     the Codex install runs the same handler from ${CODEX_HOME}/mmry, with the Codex
#             credential file; the replacement must reach the API from there too (req 2).
#   Guidance  the assistant is told to use the replacement when correcting, on both hosts, and
#             told where the old memory's id comes from (req 1, req 2).
#   Id source the memories loaded at session start are the Foundation set, which a save cannot
#             replace, and plain search output carries no ids. search-memories.sh --ids is where
#             the assistant finds the id; plain search output stays exactly as it was.
#   Audience  a replacement never sends a visibility or group the caller did not give, so the
#             server's rule "a replacement keeps the old memory's audience" decides (req 3).
# =============================================================================================

load '../helpers/test-helper'
load '../helpers/mock-config'

REPLACED='{"message":"Stored 1 memory under Operational tier. It replaces memory 42, which is no longer active.","stored":1,"supersede":{"memoryId":42,"applied":true,"reason":"replaced"}}'

setup() {
    setup_mock_curl
    rm -f "$TEST_TMPDIR/curl-log.txt"
}

_process_lines() { grep 'memories/process' "$TEST_TMPDIR/curl-log.txt" 2>/dev/null || true; }

# A Codex install laid out the way session-init.sh lays it out: handlers copied under
# ${CODEX_HOME}/mmry, credentials in ${CODEX_HOME}/mmry-config.json.
_codex_install() {
    export CODEX_HOME="$TEST_TMPDIR/codexhome"
    mkdir -p "$CODEX_HOME/mmry/hooks-handlers" "$CODEX_HOME/mmry/setup"
    cp "$PLUGIN_ROOT"/hooks-handlers/* "$CODEX_HOME/mmry/hooks-handlers/"
    cp "$PLUGIN_ROOT"/setup/*.sh "$CODEX_HOME/mmry/setup/" 2>/dev/null || true
    MMRY_CONFIG_FILE="$CODEX_HOME/mmry-config.json" create_test_config \
        "http://localhost:5399" "codex-api-key" "apikey" >/dev/null
}

# --- requirement 2: Codex ---------------------------------------------------------------------

@test "31847 req2: a correction saved from the Codex install sends the replacement and succeeds" {
    _codex_install
    export MOCK_CURL_HTTP_CODE="202" MOCK_CURL_RESPONSE="$REPLACED"
    run env -u MMRY_CONFIG_FILE MMRY_HOST=codex CODEX_HOME="$CODEX_HOME" \
        bash "$CODEX_HOME/mmry/hooks-handlers/save-memory.sh" \
        --context "The office moved to the fourth floor." --supersedes 42 --source codex --working-dir "$PWD"
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [[ "$(_process_lines)" == *'"supersedesId":42'* ]] || { echo "not sent: $(_process_lines)"; return 1; }
    [[ "$output" == *"replaces memory 42"* ]]
}

@test "31847 req2: and it used the Codex install's own config, not a Claude Code one" {
    _codex_install
    export MOCK_CURL_HTTP_CODE="202" MOCK_CURL_RESPONSE="$REPLACED"
    run env -u MMRY_CONFIG_FILE MMRY_HOST=codex CODEX_HOME="$CODEX_HOME" \
        bash "$CODEX_HOME/mmry/hooks-handlers/save-memory.sh" --context "x" --supersedes 42
    [ "$status" -eq 0 ]
    grep -q 'localhost:5399/api/memories/process' "$TEST_TMPDIR/curl-log.txt" || { cat "$TEST_TMPDIR/curl-log.txt"; return 1; }
}

@test "31847 req2: a Codex replacement that leaves the old memory active is exit 3, never success" {
    _codex_install
    export MOCK_CURL_HTTP_CODE="202"
    export MOCK_CURL_RESPONSE='{"message":"Stored 1 memory. Memory 42 could not be replaced and is still active.","stored":1,"supersede":{"memoryId":42,"applied":false,"reason":"still-active"}}'
    run env -u MMRY_CONFIG_FILE MMRY_HOST=codex CODEX_HOME="$CODEX_HOME" \
        bash "$CODEX_HOME/mmry/hooks-handlers/save-memory.sh" --context "x" --supersedes 42
    [ "$status" -eq 3 ]
    [[ "$output" == *"NOT replaced"* ]]
}

# --- requirement 3: the audience is the server's to keep ---------------------------------------

@test "31847 req3: a replacement with no visibility or group given sends neither" {
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    export MOCK_CURL_HTTP_CODE="202" MOCK_CURL_RESPONSE="$REPLACED"
    run bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" --context "x" --supersedes 42
    [ "$status" -eq 0 ]
    local body; body="$(_process_lines)"
    [[ "$body" != *'"visibility"'* ]] || { echo "sent a visibility: $body"; return 1; }
    [[ "$body" != *'"permissionGroupID"'* ]] || { echo "sent a group: $body"; return 1; }
}

# --- the id the guidance points at is really there ---------------------------------------------

ONE_HIT='[{"id":42,"memoryTier":"Operational","scope":"global","topic":"Office","content":"Third floor."}]'

@test "31847: search --ids prints each match's id before its tier, scope and topic" {
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    export MOCK_CURL_HTTP_CODE="200" MOCK_CURL_RESPONSE="$ONE_HIT"
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" --ids "office"
    [ "$status" -eq 0 ]
    [[ "$output" == *"id 42 | Operational | global | Office"* ]] || { echo "$output"; return 1; }
    grep -q 'search?q=office' "$TEST_TMPDIR/curl-log.txt" || { echo "--ids was sent as the keywords"; cat "$TEST_TMPDIR/curl-log.txt"; return 1; }
}

@test "31847: search without --ids prints exactly what it always did, no id" {
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    export MOCK_CURL_HTTP_CODE="200" MOCK_CURL_RESPONSE="$ONE_HIT"
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "office"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Operational | global | Office"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"id 42"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"42"* ]]
}

@test "31847: search --ids with no keywords is refused like a search with none" {
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" --ids
    [ "$status" -ne 0 ]
    [[ "$output" == *"Keywords required"* ]]
}

# --- requirements 1 and 2: the assistant is told to replace, on both hosts ---------------------

@test "31847 req1: the Claude Code skill tells the assistant to correct with --supersedes" {
    local f="$PLUGIN_ROOT/skills/memory-system/SKILL.md"
    grep -q -- '--supersedes <id of the wrong one>' "$f"
    grep -q 'Where the id comes from' "$f"
    grep -q 'search-memories.sh" --ids' "$f"
    grep -q 'visibility, group, scope and topic' "$f"
}

@test "31847 req1: /mmry:save corrects with --supersedes, not a follow-up beside the old memory" {
    local f="$PLUGIN_ROOT/commands/save.md"
    grep -q -- '--supersedes <id of the wrong memory>' "$f"
    ! grep -q 'save a follow-up memory with the correction' "$f"
}

@test "31847 req2: the Codex skill tells the assistant to correct with supersedes and read the result" {
    # #31743: on Codex the correction is MMRY's memory_save tool with supersedes, and the id comes
    # from the memory_search tool. The script forms are gone from the Codex skill on purpose: the
    # script runs in the sandbox and needs Internet access approval, the tool does not.
    local f="$PLUGIN_ROOT/skills-codex/memory-system/SKILL.md"
    grep -q '^## Correcting a memory' "$f"
    grep -q 'call `memory_save`' "$f"
    grep -q 'supersedes 42' "$f"
    grep -q 'Saved, but memory 42 may still be active' "$f"
    grep -q 'Where the id comes from' "$f"
    grep -q 'Call `memory_search` for the memory being corrected' "$f"
    grep -q 'visibility, group, scope and topic' "$f"
}

@test "31847 req2: and that rule matches the tool server's own 'may still be active' note" {
    # The skill tells the assistant what exit 3 looks like through the tool. That wording is the
    # server's, so the two cannot drift apart unnoticed.
    local f="$PLUGIN_ROOT/skills-codex/memory-system/SKILL.md"
    grep -qF 'Saved, but the memory it was meant to replace may still be active' "$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
    grep -qF 'Saved, but the memory it was meant to replace may still be active' "$f"
    awk '/^## Correcting a memory/{on=1; next} on && /^## /{exit} on' "$f" > "$BATS_TEST_TMPDIR/sec"
    ! grep -q 'save-memory.sh' "$BATS_TEST_TMPDIR/sec"
}
