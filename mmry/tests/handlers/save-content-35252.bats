#!/usr/bin/env bats
# #35252, from Eric's feedback #90: save-memory.sh dropped --content and --topic whenever --context was also given,
# and still reported the save; with --topic and --content alone it sent the scaffold "Memory to save - Topic: ...
# Content: ... Suggested tier: ...", which the service stores word for word (a manual save's body is its context,
# DD-46). The lead's decision (439, 2026-12-04): never build the scaffold; the text sent is --content when given,
# and with --context too it is --content, a blank line, then --context; --context alone is unchanged; --topic cannot
# be honoured on this route without an API change, so the script says once that MMRY AI chooses the topic.
#   SC1 --context, --topic and --content: the text sent is the content, a blank line, then the context
#   SC2 --topic and --content (with tier, category and scope): the text sent is the content alone, no scaffold
#   SC3 --context alone: the text sent is exactly the context (control)
#   SC4 --topic given: the script says MMRY AI chooses the topic, on stderr, and the save still succeeds
#   SC5 control for SC4: no --topic, no topic line
#   SC6 a correction save (--supersedes) keeps the replaced memory's topic, so no topic line (CMO 446)

load '../helpers/test-helper'
load '../helpers/mock-config'

setup() {
    setup_mock_curl
    create_test_config "http://localhost:5291" "test-api-key" "apikey"
    JQ_BIN="$(command -v jq)"
}

# The context field of the last /api/memories/process request the mock curl received.
_sent_context() {
    local line
    line="$(grep -E '^POST [^ ]*/api/memories/process ' "$TEST_TMPDIR/curl-log.txt" | tail -1)"
    line="${line#POST }"; line="${line#* }"
    # jq on Windows writes a newline inside the string as CRLF; the text sent has none.
    printf '%s' "$line" | "$JQ_BIN" -r '.context' | tr -d '\r'
}

@test "SC1: --context, --topic and --content: the text sent is the content, a blank line, then the context (#35252)" {
    run bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" \
        --context "Short note about the pump." --topic "Pump maintenance" \
        --content "The pump needs a new seal every 400 hours of running."
    [ "$status" -eq 0 ]
    local sent; sent="$(_sent_context)"
    local want; want="$(printf 'The pump needs a new seal every 400 hours of running.\n\nShort note about the pump.')"
    [ "$sent" = "$want" ] || { echo "sent: [$sent]"; return 1; }
}

@test "SC2: --topic and --content: the text sent is the content alone, with no scaffold (#35252)" {
    run bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" \
        --tier Foundation --category Fact --scope global \
        --topic "Pump maintenance" --content "The pump needs a new seal every 400 hours of running."
    [ "$status" -eq 0 ]
    local sent; sent="$(_sent_context)"
    [ "$sent" = "The pump needs a new seal every 400 hours of running." ] || { echo "sent: [$sent]"; return 1; }
    [[ "$sent" != *"Memory to save"* && "$sent" != *"Suggested"* && "$sent" != *"Scope:"* ]]
}

@test "SC3: --context alone: the text sent is exactly the context (control) (#35252)" {
    run bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" --context "We chose the blue pump."
    [ "$status" -eq 0 ]
    [ "$(_sent_context)" = "We chose the blue pump." ]
}

@test "SC4: --topic given: the script says MMRY AI chooses the topic, and the save still succeeds (#35252)" {
    run --separate-stderr bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" \
        --topic "Pump maintenance" --content "The pump needs a new seal every 400 hours of running."
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"MMRY AI chooses the topic for this memory, so the --topic you gave was not used."* ]] || { echo "stderr: [$stderr]"; return 1; }
    [[ "$output" != *"chooses the topic"* ]]
}

@test "SC5: no --topic: no topic line (control for SC4) (#35252)" {
    run --separate-stderr bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" --context "We chose the blue pump."
    [ "$status" -eq 0 ]
    [[ "$stderr" != *"chooses the topic"* ]]
}

@test "SC6: a correction save (--supersedes) with --topic: no topic line, since the replaced memory's topic is kept (#35252, CMO 446)" {
    export MOCK_CURL_HTTP_CODE="202"
    export MOCK_CURL_RESPONSE='{"message":"Stored 1 memory under Operational tier. It replaces memory 42, which is no longer active.","stored":1,"supersede":{"memoryId":42,"applied":true,"reason":"replaced"}}'
    run --separate-stderr bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" \
        --topic "Pump maintenance" --content "The pump needs a new seal every 400 hours of running." --supersedes 42
    [ "$status" -eq 0 ]
    [[ "$stderr" != *"chooses the topic"* ]] || { echo "stderr: [$stderr]"; return 1; }
}
