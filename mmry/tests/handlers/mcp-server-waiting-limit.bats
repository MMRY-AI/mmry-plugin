#!/usr/bin/env bats
# mcp-server-waiting-limit.bats - the Codex tool formation_waiting_limit (#36175, DD-256 in MMRY-AI/mmry).
#
# Moved out of mcp-server.bats in fix round 1: that file passed 64,000 bytes with these cases in it, and
# structural/test-file-size.bats refuses any test file that large, because bats hangs gathering a file past
# 65,536 bytes on Windows. The setup, the fake curl and the JSON-RPC helpers below are mcp-server.bats's own,
# copied unchanged, so the tool is driven exactly as there.
#
# formation_progress_limit's cases (#34089) are here too, moved unchanged from mcp-server.bats by #36577 for
# the same size limit.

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

# #34089 (DD-203 in MMRY-AI/mmry), finish round item 14: formation_progress_limit, beside
# formation_idle_limit, with cmo-mmry's C3 words (Revision 1, 5 to 1440, {stall_default} = 5) and
# #169's range handling: anything that is not a whole number from 5 to 1440 is answered with the
# approved C4 sentence alone, before any handler runs.
PROGRESS_RANGE_34089="The progress limit is between 5 and 1440 minutes. Leave it unset to use the default of 5 minutes."

@test "34089 tool: formation_progress_limit with 4, 0, 1441 or \"abc\" answers the approved range sentence alone and asks nothing" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3470 formation_progress_limit '{"minutes":4}' '{"sessionId":"conv-A"}')" \
        "$(call 3471 formation_progress_limit '{"minutes":0}' '{"sessionId":"conv-A"}')" \
        "$(call 3472 formation_progress_limit '{"minutes":1441}' '{"sessionId":"conv-A"}')" \
        "$(call 3473 formation_progress_limit '{"minutes":"abc"}' '{"sessionId":"conv-A"}')" \
        "$(call 3474 formation_progress_limit '{"minutes":"4"}' '{"sessionId":"conv-A"}')" \
        "$(call 3475 formation_progress_limit '{"minutes":2.5}' '{"sessionId":"conv-A"}')" \
        "$(call 3476 formation_progress_limit '{"minutes":-5}' '{"sessionId":"conv-A"}')" \
        "$(call 3477 formation_progress_limit '{"minutes":true}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3470 3471 3472 3473 3474 3475 3476 3477; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i: isError $(is_error $i): $(text_of $i)"; return 1; }
        [ "$(text_of $i | tr -d '\r')" = "$PROGRESS_RANGE_34089" ] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ ! -s "$REQLOG" ] || { cat "$REQLOG"; return 1; }
}

@test "34089 tool: formation_progress_limit 5, 1440 and \"30\" reach the handler, which PUTs that value to progress-limit" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3478 formation_progress_limit '{"minutes":5}' '{"sessionId":"conv-A"}')" \
        "$(call 3479 formation_progress_limit '{"minutes":1440}' '{"sessionId":"conv-A"}')" \
        "$(call 3480 formation_progress_limit '{"minutes":"30"}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3478 3479 3480; do
        [ "$(is_error $i)" = "false" ] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ "$(sed -n 1p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/progress-limit {"minutes":5}' ] || { cat "$REQLOG"; return 1; }
    [ "$(sed -n 2p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/progress-limit {"minutes":1440}' ] || { cat "$REQLOG"; return 1; }
    [ "$(sed -n 3p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/progress-limit {"minutes":30}' ] || { cat "$REQLOG"; return 1; }
    [ "$(grep -c . "$REQLOG")" -eq 3 ]
    [ "$(text_of 3480)" = "This Formation's progress limit is now 30 minutes." ] || { text_of 3480; return 1; }
}

@test "34089 tool: formation_progress_limit use_default sends null; no minutes reads, and a server with no progress limit reads as the default of 5" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3481 formation_progress_limit '{"use_default":true}' '{"sessionId":"conv-A"}')" \
        "$(call 3482 formation_progress_limit '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3481)" = "false" ] || { text_of 3481; return 1; }
    [ "$(is_error 3482)" = "false" ] || { text_of 3482; return 1; }
    [ "$(sed -n 1p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/progress-limit {"minutes":null}' ] || { cat "$REQLOG"; return 1; }
    [[ "$(sed -n 2p "$REQLOG")" == "GET http://fake.invalid/api/formations/77?sessionId=conv-A "* ]] || { cat "$REQLOG"; return 1; }
    # The fake Formation answer carries no progressNoticeAfterSeconds, as an older server's does not.
    [ "$(text_of 3482)" = "This Formation's progress limit is 5 minutes." ] || { text_of 3482; return 1; }
}

@test "34089 tool: formation_progress_limit use_default, answered with no message and no number, reports the 5-minute default" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_PROGRESS_LIMIT_BODY='{}'
    mcp "$(call 3483 formation_progress_limit '{"use_default":true}' '{"sessionId":"conv-A"}')"
    unset FAKE_PROGRESS_LIMIT_BODY
    [ "$(is_error 3483)" = "false" ] || { text_of 3483; return 1; }
    [ "$(text_of 3483)" = "This Formation's progress limit is now 5 minutes." ] || { text_of 3483; return 1; }
}

@test "34089 tool: formation_progress_limit carries cmo-mmry's C3 description, title and argument words" {
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    local tool; tool="$(answer 2 | jq -c '.result.tools[] | select(.name == "formation_progress_limit")')"
    [ -n "$tool" ] || { echo "no formation_progress_limit tool"; return 1; }
    [ "$(jq -r '.description' <<< "$tool" | tr -d '\r')" = "Read or set how many minutes a member with an assignment can go without progress before the lead is told. Any member can read it; only the lead of this Formation, the person who created it, or an account administrator can set it. 5 to 1440 minutes; leave it unset for the default of 5." ] || { echo "$tool"; return 1; }
    [ "$(jq -r '.title' <<< "$tool" | tr -d '\r')" = "Read or set the progress limit" ] || { echo "$tool"; return 1; }
    [ "$(jq -r '.inputSchema.properties.minutes.description' <<< "$tool" | tr -d '\r')" = "Optional: the new progress limit in minutes, 5 to 1440. Omit to read the current limit." ] || { echo "$tool"; return 1; }
    [ "$(jq -r '.inputSchema.properties.use_default.description' <<< "$tool" | tr -d '\r')" = "Optional: true to go back to the default of 5 minutes." ] || { echo "$tool"; return 1; }
    [ "$(jq -r '.inputSchema.properties.minutes.type' <<< "$tool" | tr -d '\r')" = "integer" ] || { echo "$tool"; return 1; }
}

@test "34089: the MCP server's progress range sentence and formation-progress-limit.sh's are the same, word for word" {
    local server handler
    server="$(bash -c "$(grep -m1 '^MMRY_MCP_PROGRESS_LIMIT_RANGE=' "$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"); printf '%s' \"\$MMRY_MCP_PROGRESS_LIMIT_RANGE\"")"
    handler="$(bash -c "$(grep -m1 '^PROGRESS_LIMIT_RANGE=' "$PLUGIN_ROOT/hooks-handlers/formation-progress-limit.sh"); printf '%s' \"\$PROGRESS_LIMIT_RANGE\"")"
    [ -n "$server" ] && [ "$server" = "$handler" ] || { echo "server: $server"; echo "handler: $handler"; return 1; }
    [ "$server" = "$PROGRESS_RANGE_34089" ] || { echo "$server"; return 1; }
}

@test "34089 control: the idle limit's range is unchanged by the progress limit (1 and 4 still reach the idle handler)" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3484 formation_idle_limit '{"minutes":1}' '{"sessionId":"conv-A"}')" \
        "$(call 3485 formation_idle_limit '{"minutes":4}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3484)" = "false" ] && [ "$(is_error 3485)" = "false" ] || { text_of 3484; text_of 3485; return 1; }
    [ "$(sed -n 2p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/idle-limit {"minutes":4}' ] || { cat "$REQLOG"; return 1; }
}
