#!/usr/bin/env bats
# mcp-server-waiting-limit.bats - the Codex tool formation_waiting_limit (#36175, DD-256 in MMRY-AI/mmry).
#
# Moved out of mcp-server.bats in fix round 1: that file passed 64,000 bytes with these cases in it, and
# structural/test-file-size.bats refuses any test file that large, because bats hangs gathering a file past
# 65,536 bytes on Windows. The setup, the fake curl and the JSON-RPC helpers below are mcp-server.bats's own,
# copied unchanged, so the tool is driven exactly as there.

load '../helpers/test-helper'

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    mkdir -p "$BIN" "$TEST_TMPDIR/codexhome" "$TEST_TMPDIR/proj"
    export REQLOG="$TEST_TMPDIR/requests.log"
    : > "$REQLOG"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI. Logs "METHOD URL BODY" per request; answers by route.
out=""; method="GET"; body=""; url=""; prev=""
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -X) method="$arg" ;;
        --data-binary) [[ "$arg" == @* ]] && body="$(cat "${arg#@}")" || body="$arg" ;;
        -d) body="$arg" ;;
    esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s %s %s\n' "$method" "$url" "$body" >> "$REQLOG"
code=200; resp='{}'
if [[ -n "${FAKE_FAIL_ALL:-}" ]]; then
    code=500; resp='{"error":"boom"}'
elif [[ -n "${FAKE_402_BODY+set}" ]]; then
    # #33716: every request answered 402 with this body, as the API does mid-renewal.
    code=402; resp="$FAKE_402_BODY"
else
case "$method $url" in
    "POST "*/api/memories/process*)
        code=202; resp='{"message":"Memory sent to MMRY AI for processing.","stored":1}'
        # A save that replaces memory 42 (#32640 req3): the shape the API answers with.
        [[ "$body" == *'"supersedesId":42'* ]] \
            && resp='{"message":"Stored 1 memory under Operational tier. It replaces memory 42, which is no longer active.","stored":1,"supersede":{"memoryId":42,"applied":true,"reason":"replaced"}}' ;;
    "GET "*/api/memories/search*) resp='[{"id":41,"memoryTier":"Operational","scope":"backend","topic":"Refund Handling","content":"Refund through the API."}]'
        # #32107: a test answers the search with its own body and, for a refusal, its own code.
        [[ -n "${FAKE_SEARCH_BODY+set}" ]] && resp="$FAKE_SEARCH_BODY"
        [[ -n "${FAKE_SEARCH_CODE:-}" ]] && code="$FAKE_SEARCH_CODE" ;;
    "DELETE "*/api/memories/*) code=204; resp='' ;;
    "GET "*/api/memories/startup*) resp='[]' ;;
    "GET "*/api/memories*) resp='[]' ;;
    "POST "*/api/sessions) code=201; resp='' ;;
    "POST "*/api/formations/leave) resp='{"left":true}' ;;
    "POST "*/api/formations/*/join) resp='{"formation":{"id":77,"objective":"Ship it"}}' ;;
    "POST "*/api/formations/*/transmissions) code=201; resp='{"transmissionId":7,"stored":1}' ;;
    "GET "*/api/formations/*/transmissions/sent*) resp='{"member":true,"messages":[]}' ;;
    "PUT "*/api/formations/*/members/*/progress) resp='{"progress":"Accepted"}' ;;
    "POST "*/api/formations) code=201; resp='{"id":77,"objective":"Ship it"}' ;;
    "DELETE "*/api/formations/*/members/*) resp='{"id":6,"role":"Wingman","leftDate":"2026-10-16T02:14:33.1234567","removedByEmail":"a@test.mnemo"}' ;;
    "PUT "*/api/formations/*/idle-limit) resp='{"message":"This Formation'"'"'s idle limit is now 30 minutes."}'
        # #34521: a server that answers with no message and no number (older than the idle-limit route's reply).
        [[ -n "${FAKE_IDLE_LIMIT_BODY+set}" ]] && resp="$FAKE_IDLE_LIMIT_BODY" ;;
    "PUT "*/api/formations/*/progress-limit) resp='{"message":"This Formation'"'"'s progress limit is now 30 minutes."}'
        # #34089: a server that answers with no message and no number.
        [[ -n "${FAKE_PROGRESS_LIMIT_BODY+set}" ]] && resp="$FAKE_PROGRESS_LIMIT_BODY" ;;
    # #36175: the waiting limit, answered as the API does.
    "PUT "*/api/formations/*/waiting-limit) resp='{"message":"This Formation'"'"'s waiting limit is now 30 minutes."}' ;;
    "PUT "*/api/formations/*/members/*) resp='{"id":6,"role":"Wingman","assignment":"write the tests"}' ;;
    "GET "*/api/formations/*/close-out|"GET "*/api/formations/*/close-out"?sessionId="*) resp='{"record":"CLOSE-OUT RECORD: member 6 Wingman, write the tests, Done"}' ;;
    "POST "*/api/formations/*/debrief) resp='{"closeOut":{"record":"CLOSE-OUT RECORD: member 6 Wingman, write the tests, Done"}}' ;;
    "GET "*/api/formations/[0-9]*) resp='{"formation":{"id":77,"objective":"Ship it"},"members":[{"id":5,"sessionId":"conv-A","role":"Lead","email":"a@test.mnemo"},{"id":6,"sessionId":"conv-B","role":"Wingman","email":"b@test.mnemo"}]}' ;;
    *) code=404; resp='{"error":"no fake route"}' ;;
esac
fi
[[ -n "$out" ]] && printf '%s' "$resp" > "$out"
printf '%s' "$code"
exit 0
FAKECURL
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH"
    export MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    unset MMRY_CONFIG_FILE CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
}

# Feed the server one JSON-RPC message per argument; the answers land in $output.
mcp() {
    run bash -c 'printf "%s\n" "$@" | bash "$0"' "$SERVER" "$@"
}
# A tools/call request. $1 id, $2 tool, $3 arguments JSON, $4 _meta JSON (optional).
call() {
    local meta="${4:-}"
    if [[ -n "$meta" ]]; then
        printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s,"_meta":%s}}' "$1" "$2" "$3" "$meta"
    else
        printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s}}' "$1" "$2" "$3"
    fi
}
# The answer with id $1, from $output.
answer() { printf '%s\n' "$output" | jq -c --argjson i "$1" 'select(.id == $i)'; }
text_of() { answer "$1" | jq -r '.result.content[0].text'; }
is_error() { answer "$1" | jq -r '.result.isError'; }

INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"codex","version":"0.160.0"}}}'

# #36175 (DD-256 in MMRY-AI/mmry): formation_waiting_limit, beside formation_progress_limit, with cmo-mmry's H2
# and L1. Anything that is not a whole number from 5 to 1440 is answered with L1 alone, before any handler
# runs; a value in range reaches the handler, which sends this conversation's session with it.
WAITING_RANGE_36175="The waiting limit is between 5 and 1440 minutes. Leave it unset to use the default of 15 minutes."

@test "36175 tool: formation_waiting_limit with 4, 1441, \"abc\", 2.5 or true answers the approved range sentence alone and asks nothing" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3610 formation_waiting_limit '{"minutes":4}' '{"sessionId":"conv-A"}')" \
        "$(call 3611 formation_waiting_limit '{"minutes":1441}' '{"sessionId":"conv-A"}')" \
        "$(call 3612 formation_waiting_limit '{"minutes":"abc"}' '{"sessionId":"conv-A"}')" \
        "$(call 3613 formation_waiting_limit '{"minutes":2.5}' '{"sessionId":"conv-A"}')" \
        "$(call 3614 formation_waiting_limit '{"minutes":true}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3610 3611 3612 3613 3614; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i: isError $(is_error $i): $(text_of $i)"; return 1; }
        [ "$(text_of $i | tr -d '\r')" = "$WAITING_RANGE_36175" ] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ ! -s "$REQLOG" ] || { cat "$REQLOG"; return 1; }
}

@test "36175 tool: formation_waiting_limit 5 and \"30\" reach the handler, which PUTs the session and the value; use_default sends null" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3615 formation_waiting_limit '{"minutes":5}' '{"sessionId":"conv-A"}')" \
        "$(call 3616 formation_waiting_limit '{"minutes":"30"}' '{"sessionId":"conv-A"}')" \
        "$(call 3617 formation_waiting_limit '{"use_default":true}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3615 3616 3617; do
        [ "$(is_error $i)" = "false" ] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    grep -c . "$REQLOG" | grep -qx 3 || { cat "$REQLOG"; return 1; }
    sed -n 1p "$REQLOG" | grep -qE '^PUT http://fake.invalid/api/formations/77/waiting-limit \{"sessionId":"[^"]+","minutes":5\}$' || { cat "$REQLOG"; return 1; }
    sed -n 2p "$REQLOG" | grep -qE '"minutes":30\}$' || { cat "$REQLOG"; return 1; }
    sed -n 3p "$REQLOG" | grep -qE '"minutes":null\}$' || { cat "$REQLOG"; return 1; }
}

@test "36175 tool: the server's range sentence and the handler's are the same words" {
    local server handler
    server="$(grep -E '^MMRY_MCP_WAITING_LIMIT_RANGE=' "$PLUGIN_ROOT/hooks-handlers/mcp-server.sh" | sed -E 's/^[^=]+="(.*)"$/\1/')"
    handler="$(grep -E '^WAITING_LIMIT_RANGE=' "$PLUGIN_ROOT/hooks-handlers/formation-waiting-limit.sh" | sed -E 's/^[^=]+="(.*)"$/\1/')"
    [ -n "$server" ] && [ "$server" = "$handler" ] && [ "$server" = "$WAITING_RANGE_36175" ] || { echo "server: $server"; echo "handler: $handler"; return 1; }
}
