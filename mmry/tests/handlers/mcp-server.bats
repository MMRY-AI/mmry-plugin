#!/usr/bin/env bats
# mcp-server.bats - MMRY's commands as MCP tools for Codex (#31743).
#
# Every test drives hooks-handlers/mcp-server.sh the way Codex does: JSON-RPC lines on stdin, one
# answer per request on stdout. The API is a fake curl that records each request (method, URL,
# body) and answers by route, so each tool is checked twice over: the request that reaches MMRY AI,
# and the response the assistant is given.
#
# Test case 1 asks for "plugin BATS cover each tool's request and response": the "tool:" tests below
# are that, one per tool. Test case 3 (two conversations, each its own membership) is the
# "identity:" group.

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
    # #36031: the claims routes formation-claim.sh uses. Each answer can be set by a test, and a claim's
    # status too, so a refusal can be answered with the service's own words.
    "POST "*/api/formations/*/claims) code="${FAKE_CLAIM_CODE:-201}"; resp='{"claimId":9,"isNew":true,"overlaps":[]}'
        [[ -n "${FAKE_CLAIM_BODY+set}" ]] && resp="$FAKE_CLAIM_BODY" ;;
    "GET "*/api/formations/*/claims"?"*) resp='[]'
        [[ -n "${FAKE_CLAIMS_BODY+set}" ]] && resp="$FAKE_CLAIMS_BODY" ;;
    "DELETE "*/api/formations/*/claims/*) code="${FAKE_RELEASE_CODE:-204}"; resp=''
        [[ -n "${FAKE_RELEASE_BODY+set}" ]] && resp="$FAKE_RELEASE_BODY" ;;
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

# ---------------------------------------------------------------------------------------------
# protocol
# ---------------------------------------------------------------------------------------------

@test "protocol: initialize answers with the client's protocol version, tools capability and MMRY's name" {
    mcp "$INIT"
    assert_success
    [ "$(answer 1 | jq -r '.result.protocolVersion')" = "2025-06-18" ]
    [ "$(answer 1 | jq -r '.result.capabilities.tools | type')" = "object" ]
    [ "$(answer 1 | jq -r '.result.serverInfo.name')" = "mmry" ]
    [[ "$(answer 1 | jq -r '.result.instructions')" == *"no Internet access approval"* ]] || return 1
}

@test "protocol: an unknown protocol version is answered with the newest this server speaks" {
    mcp '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}'
    [ "$(answer 1 | jq -r '.result.protocolVersion')" = "2025-06-18" ]
}

@test "protocol: a notification gets no answer, and stdout carries nothing but protocol" {
    mcp '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":2,"method":"ping"}'
    assert_success
    [ "$(printf '%s\n' "$output" | grep -c .)" -eq 1 ]
    [ "$(answer 2 | jq -c '.result')" = "{}" ]
}

@test "protocol: an unknown method is -32601 and a line that is not JSON is -32700, and the server goes on" {
    mcp '{"jsonrpc":"2.0","id":"x","method":"nope"}' 'this is not json' '{"jsonrpc":"2.0","id":3,"method":"ping"}'
    [ "$(printf '%s\n' "$output" | jq -r 'select(.id == "x") | .error.code')" = "-32601" ]
    [ "$(printf '%s\n' "$output" | jq -r 'select(.id == null) | .error.code')" = "-32700" ]
    [ "$(answer 3 | jq -c '.result')" = "{}" ]
}

@test "protocol: a CRLF line, as a Windows client may write, is read as the same request" {
    run bash -c 'printf "%s\r\n" "$1" | bash "$0"' "$SERVER" '{"jsonrpc":"2.0","id":9,"method":"ping"}'
    [ "$(answer 9 | jq -c '.result')" = "{}" ]
}

@test "protocol: tools/list names the thirty-four tools, each with an object input schema" {
    # #31789 added the lead's four: formation_start, formation_assign, formation_report and
    # formation_debrief. #32270 added formation_remove, so a lead or an administrator on Codex can
    # take off a member whose session has dropped without the Internet access prompt. #31410 added
    # formation_status, the status view with each member's name beside its member id. #33849 added
    # the work queue's four: formation_queue_add, formation_queue_list, formation_queue_take and
    # formation_queue_decline. #34432 added formation_idle_limit, the twentieth. #34089 added
    # formation_progress_limit, the twenty-first. #34680 adds the lead's formation_queue_withdraw and
    # formation_queue_done, the twenty-second and twenty-third. #34433 adds formation_wait and
    # formation_wait_clear, the twenty-fourth and twenty-fifth. #34465 adds formation_hold,
    # formation_resume, formation_stop_agents and formation_hold_member, the twenty-ninth. #32011 adds
    # formation_seat and formation_unseat, a Team's seat at a Coordination Formation: thirty-one.
    # #36031 adds formation_claim, formation_release and formation_claims, a member's areas: thirty-four.
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    [ "$(answer 2 | jq -r '.result.tools | map(.name) | sort | join(",")')" = \
      "formation_assign,formation_claim,formation_claims,formation_debrief,formation_hold,formation_hold_member,formation_idle_limit,formation_join,formation_leave,formation_progress,formation_progress_limit,formation_queue_add,formation_queue_decline,formation_queue_done,formation_queue_list,formation_queue_take,formation_queue_withdraw,formation_release,formation_remove,formation_report,formation_resume,formation_roster,formation_say,formation_seat,formation_start,formation_status,formation_stop_agents,formation_unseat,formation_wait,formation_wait_clear,memory_load,memory_retire,memory_save,memory_search" ]
    [ "$(answer 2 | jq -r '[.result.tools[] | .inputSchema.type] | unique | join(",")')" = "object" ]
}

# ---------------------------------------------------------------------------------------------
# annotations: what decides whether Codex asks (codex-rs core/src/mcp_tool_call.rs,
# requires_mcp_tool_approval). Auto mode prompts unless readOnlyHint, or unless destructiveHint and
# openWorldHint are both false.
# ---------------------------------------------------------------------------------------------

_codex_would_prompt() { # tool name -> "prompt" or "no-prompt", by Codex 0.160's auto-mode rule
    # Absent hints default as Codex defaults them: destructive and open-world to TRUE. Spelled with
    # == null, not jq's //, because // treats an explicit false as absent.
    answer 2 | jq -r --arg n "$1" '.result.tools[] | select(.name == $n) | .annotations
        | (if .destructiveHint == null then true else .destructiveHint end) as $d
        | (if .openWorldHint == null then true else .openWorldHint end) as $o
        | if .destructiveHint == true then "prompt"
          elif .readOnlyHint == true then "no-prompt"
          elif ($d or $o) then "prompt"
          else "no-prompt" end'
}

@test "annotations: every tool declares all four hints, and none claims an open world" {
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    [ "$(answer 2 | jq '[.result.tools[] | .annotations | has("readOnlyHint") and has("destructiveHint") and has("idempotentHint") and has("openWorldHint")] | all')" = "true" ]
    [ "$(answer 2 | jq '[.result.tools[] | .annotations.openWorldHint] | any')" = "false" ]
}

@test "annotations: search, roster, status, the close-out record, the queue list and the claimed areas are read-only; nothing that changes anything claims to be" {
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    [ "$(answer 2 | jq -r '[.result.tools[] | select(.annotations.readOnlyHint) | .name] | sort | join(",")')" = "formation_claims,formation_queue_list,formation_report,formation_roster,formation_status,memory_search" ]
}

@test "annotations: retiring a memory, closing a formation out and removing a member are the destructive tools, so Codex asks once and offers always" {
    # #31789: a debrief ends the formation for every member and cannot be undone, so it says so,
    # exactly as retiring a memory does. #32270: removing a member takes another session's place
    # away, and that session cannot put itself back, so it says so too.
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    [ "$(answer 2 | jq -r '[.result.tools[] | select(.annotations.destructiveHint) | .name] | sort | join(",")')" = "formation_debrief,formation_remove,memory_retire" ]
    [ "$(_codex_would_prompt memory_retire)" = "prompt" ]
    [ "$(_codex_would_prompt formation_debrief)" = "prompt" ]
    [ "$(_codex_would_prompt formation_remove)" = "prompt" ]
}

@test "annotations: by Codex's own rule, every other tool runs with no prompt at all" {
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    local t
    for t in memory_save memory_search memory_load \
             formation_join formation_say formation_progress formation_roster formation_leave \
             formation_start formation_assign formation_report formation_status formation_progress_limit \
             formation_claim formation_release formation_claims; do
        [ "$(_codex_would_prompt "$t")" = "no-prompt" ] || { echo "$t would prompt"; return 1; }
    done
}

# ---------------------------------------------------------------------------------------------
# tool: each tool's request and response (test case 1, requirement 2)
# ---------------------------------------------------------------------------------------------

@test "tool: memory_save sends the content for processing and says MMRY received it" {
    mcp "$(call 10 memory_save '{"content":"DECISION: MARK-31743 use UPC.","working_dir":"'"$TEST_TMPDIR/proj"'"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 10)" = "false" ]
    [[ "$(text_of 10)" == *"Memory sent to MMRY AI"* ]] || return 1
    grep -q '^POST http://fake.invalid/api/memories/process .*MARK-31743 use UPC' "$REQLOG"
}

@test "tool: memory_save with supersedes names the memory being replaced" {
    mcp "$(call 11 memory_save '{"content":"corrected","supersedes":42}')"
    grep -q '^POST http://fake.invalid/api/memories/process .*42' "$REQLOG"
}

@test "32640 req3: memory_save with supersedes replaces the memory in one request, and says so" {
    mcp "$(call 13 memory_save '{"content":"The office moved to the fourth floor.","supersedes":42}')"
    [ "$(is_error 13)" = "false" ]
    [[ "$(text_of 13)" == *"replaces memory 42"* ]] || { text_of 13; return 1; }
    # One request, the save itself, carrying the id it replaces. Nothing else is needed.
    [ "$(grep -c . "$REQLOG")" -eq 1 ] || { cat "$REQLOG"; return 1; }
    grep -q '^POST http://fake.invalid/api/memories/process .*"supersedesId":42' "$REQLOG"
}

@test "32640 req1: tools/list names neither removed tool, and calling one is an unknown tool that sends nothing" {
    local n
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    for n in "memory_rein""force" "memory_li""nk"; do
        [ "$(answer 2 | jq --arg n "$n" '[.result.tools[] | select(.name == $n)] | length')" = "0" ] \
            || { echo "$n is still listed"; return 1; }
    done
    mcp "$(call 14 "memory_rein""force" '{"id":41}')" \
        "$(call 15 "memory_li""nk" '{"source_id":41,"target_id":87,"link_type":"related"}')"
    [ "$(answer 14 | jq -r '.error.code')" = "-32602" ]
    [ "$(answer 15 | jq -r '.error.code')" = "-32602" ]
    [ ! -s "$REQLOG" ]
}

@test "tool: memory_save refuses with no content and sends nothing" {
    mcp "$(call 12 memory_save '{}')"
    [ "$(is_error 12)" = "true" ]
    [[ "$(text_of 12)" == *"content is required"* ]] || return 1
    [ ! -s "$REQLOG" ]
}

@test "tool: memory_search sends the query and prints each match with its id" {
    mcp "$(call 20 memory_search '{"query":"refund","scope":"backend"}')"
    [ "$(is_error 20)" = "false" ]
    [[ "$(text_of 20)" == *"id 41 | Operational | backend | Refund Handling"* ]] || return 1
    grep -q '^GET http://fake.invalid/api/memories/search?.*refund' "$REQLOG"
    grep -q '^GET http://fake.invalid/api/memories/search?.*backend' "$REQLOG"
}

@test "tool: memory_retire deactivates the memory" {
    mcp "$(call 50 memory_retire '{"id":41}')"
    [ "$(is_error 50)" = "false" ]
    [[ "$(text_of 50)" == *"Memory deactivated."* ]] || return 1
    grep -q '^DELETE http://fake.invalid/api/memories/41' "$REQLOG"
}

@test "tool: an id that is not a positive whole number is refused before anything is sent" {
    mcp "$(call 51 memory_retire '{"id":"41; rm -rf /"}')" "$(call 52 memory_retire '{"id":-3}')" "$(call 53 memory_retire '{"id":1.5}')"
    [ "$(is_error 51)" = "true" ]
    [ "$(is_error 52)" = "true" ]
    [ "$(is_error 53)" = "true" ]
    [ ! -s "$REQLOG" ]
}

@test "tool: an argument is never interpreted by a shell" {
    # The content reaches the API byte for byte: no expansion, no command substitution.
    mcp "$(call 13 memory_save '{"content":"$(touch PWNED) `id` ${HOME} '"'"'q'"'"' \"dq\""}')"
    [ "$(is_error 13)" = "false" ]
    [ ! -e "$PLUGIN_ROOT/PWNED" ] || return 1
    [ ! -e PWNED ] || return 1
    grep -qF '$(touch PWNED) `id` ${HOME}' "$REQLOG"
}

@test "tool: memory_load runs the session-start load for this conversation and returns its message, not hook JSON" {
    mcp "$(call 60 memory_load '{"working_dir":"'"$TEST_TMPDIR/proj"'"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 60)" = "false" ]
    [[ "$(text_of 60)" != *"hookSpecificOutput"* ]] || return 1
    [[ "$(text_of 60)" != *"could not be read from stdin"* ]] || return 1
    grep -q '^GET http://fake.invalid/api/memories/startup' "$REQLOG"
    grep -q '^POST http://fake.invalid/api/sessions .*conv-A' "$REQLOG"
}

@test "tool: formation_join enrols THIS conversation and records it locally" {
    mcp "$(call 70 formation_join '{"formation_id":77}' '{"sessionId":"conv-A","threadId":"conv-A"}')"
    [ "$(is_error 70)" = "false" ]
    [[ "$(text_of 70)" == *"Joined formation 77: Ship it"* ]] || return 1
    [[ "$(text_of 70)" == *"Report to the lead at every stopping point"* ]] || return 1
    grep -q '^POST http://fake.invalid/api/formations/77/join .*"sessionId":"conv-A"' "$REQLOG"
    [ "$(head -1 "$TMPDIR/.mmry-formation-conv-A")" = "77" ]
}

@test "tool: formation_say sends to the formation, or to one member" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 80 formation_say '{"message":"heads up"}' '{"sessionId":"conv-A"}')" \
        "$(call 81 formation_say '{"message":"for the lead","to_member_id":5}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 80)" = "false" ]
    [[ "$(text_of 80)" == *"Sent to formation 77"* ]] || return 1
    grep -q '^POST http://fake.invalid/api/formations/77/transmissions .*"sessionId":"conv-A".*heads up' "$REQLOG"
    grep -q '^POST http://fake.invalid/api/formations/77/transmissions .*for the lead.*"recipientMemberId":5' "$REQLOG"
}

@test "tool: formation_progress reports this conversation's own roster entry" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-B"
    mcp "$(call 90 formation_progress '{"state":"Blocked","note":"waiting on keys"}' '{"sessionId":"conv-B"}')"
    [ "$(is_error 90)" = "false" ]
    grep -q '^PUT http://fake.invalid/api/formations/77/members/6/progress .*"progress":"Blocked".*waiting on keys' "$REQLOG"
}

@test "tool: formation_progress refuses a state MMRY does not have, and sends nothing" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-B"
    mcp "$(call 91 formation_progress '{"state":"Finished"}' '{"sessionId":"conv-B"}')"
    [ "$(is_error 91)" = "true" ]
    [ ! -s "$REQLOG" ]
}

@test "34650 tool: formation_progress takes the state Free and runs the free report; an unknown state is still refused" {
    # The fake roster gives member 6 (conv-B) no assignment, so Free is answered as already free and
    # nothing is sent; formation-free.bats proves the Done report for a member holding work.
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-B"
    mcp "$(call 92 formation_progress '{"state":"Free"}' '{"sessionId":"conv-B"}')" \
        "$(call 93 formation_progress '{"state":"Freed"}' '{"sessionId":"conv-B"}')"
    [ "$(is_error 92)" = "false" ] || { text_of 92; return 1; }
    [[ "$(text_of 92)" == *"You have no work, so you are already free. Nothing was changed."* ]] || { text_of 92; return 1; }
    [ "$(is_error 93)" = "true" ]
    # cmo-mmry item 6 (fix round 1): the refusal names Free, last.
    [[ "$(text_of 93)" == *"state must be Accepted, Done, Blocked, Abandoned or Free"* ]] || { text_of 93; return 1; }
    ! grep -q '^PUT ' "$REQLOG"
}

@test "34650 fix 4: the unknown-state refusal is cmo-mmry's item 6 sentence and the old list is gone" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-B"
    mcp "$(call 94 formation_progress '{"state":"Finished"}' '{"sessionId":"conv-B"}')"
    [ "$(is_error 94)" = "true" ]
    [[ "$(text_of 94)" == *"state must be Accepted, Done, Blocked, Abandoned or Free"* ]] || { text_of 94; return 1; }
    ! grep -q -F -- 'state must be Accepted, Done, Blocked or Abandoned' "$SERVER" || return 1
}

@test "34650 tool: formation_progress lists Free in its schema and carries cmo-mmry's sentence" {
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    local tool; tool="$(answer 2 | jq -c '.result.tools[] | select(.name == "formation_progress")')"
    [ -n "$tool" ] || { echo "no formation_progress tool"; return 1; }
    [ "$(jq -r '.inputSchema.properties.state.enum | index("Free") != null' <<< "$tool" | tr -d '\r')" = "true" ] || { echo "$tool"; return 1; }
    [[ "$(jq -r '.description' <<< "$tool" | tr -d '\r')" == *"Free records your current work as Done and tells the lead you are free, so it can give you your next job; with no work, it changes nothing. While your work is reported as Blocked, Free is refused."* ]] || { echo "$tool"; return 1; }
    # cmo-mmry item 6: the description's first sentence lists Free last.
    [[ "$(jq -r '.description' <<< "$tool" | tr -d '\r')" == "Report how this conversation's assigned work is going: Accepted, Done, Blocked, Abandoned or Free, with an optional note for the lead. "* ]] || { echo "$tool"; return 1; }
}

@test "tool: formation_roster reads this conversation's formation and lists ids and the lead" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 100 formation_roster '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 100)" = "false" ]
    [[ "$(text_of 100)" == *"5  Lead"* ]] || return 1
    # #31854: the read names the calling conversation's session.
    grep -q '^GET http://fake.invalid/api/formations/77?sessionId=conv-A ' "$REQLOG"
}

@test "tool: formation_leave releases this conversation on the service and here" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 110 formation_leave '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 110)" = "false" ]
    grep -q '^POST http://fake.invalid/api/formations/leave .*"sessionId":"conv-A"' "$REQLOG"
    [ ! -e "$TMPDIR/.mmry-formation-conv-A" ]
}

# ---------------------------------------------------------------------------------------------
# #31789: the lead's tools. Each one's request and response, its refusals, and its identity.
# ---------------------------------------------------------------------------------------------

@test "tool: formation_start creates the formation for THIS conversation, records it, and returns its id" {
    mcp "$(call 400 formation_start '{"objective":"Ship the v2 checkout","working_dir":"'"$TEST_TMPDIR/proj"'"}' '{"sessionId":"conv-L"}')"
    [ "$(is_error 400)" = "false" ]
    [[ "$(text_of 400)" == *"Started formation 77: Ship the v2 checkout"* ]] || return 1
    [[ "$(text_of 400)" == *"the mmry_plugin formation_join tool with formation_id 77"* ]] || return 1
    grep '^POST http://fake.invalid/api/formations ' "$REQLOG" | grep -q 'Ship the v2 checkout'
    grep '^POST http://fake.invalid/api/formations ' "$REQLOG" | grep -q '"sessionId":"conv-L"'
    [ "$(head -1 "$TMPDIR/.mmry-formation-conv-L")" = "77" ]
}

@test "tool: formation_start tells a Codex lead it hears members on its next action, and recommends Claude Code to lead" {
    mcp "$(call 401 formation_start '{"objective":"Ship the v2 checkout"}' '{"sessionId":"conv-L"}')"
    local t; t="$(text_of 401)"
    [[ "$t" == *"Codex cannot wake an idle conversation"* ]] || { echo "$t"; return 1; }
    [[ "$t" == *"on its next action"* ]] || { echo "$t"; return 1; }
    [[ "$t" == *"never while it sits idle"* ]] || { echo "$t"; return 1; }
    [[ "$t" == *"start the formation from a Claude Code session"* ]] || { echo "$t"; return 1; }
    [[ "$t" == *"the mmry_plugin formation_roster tool"* ]] || { echo "$t"; return 1; }
}

@test "tool: formation_start passes task_id, and refuses with no objective and sends nothing" {
    mcp "$(call 402 formation_start '{"objective":"Ship the v2 checkout","task_id":31789}' '{"sessionId":"conv-L"}')"
    grep '^POST http://fake.invalid/api/formations ' "$REQLOG" | grep -q '31789'
    : > "$REQLOG"
    mcp "$(call 403 formation_start '{}' '{"sessionId":"conv-M"}')"
    [ "$(is_error 403)" = "true" ]
    [[ "$(text_of 403)" == *"objective is required"* ]] || return 1
    [ ! -s "$REQLOG" ]
}

@test "tool: formation_start's objective is never interpreted by a shell" {
    mcp "$(call 404 formation_start '{"objective":"$(touch PWNED) `id` ${HOME} '"'"'q'"'"' ship it"}' '{"sessionId":"conv-L"}')"
    [ "$(is_error 404)" = "false" ]
    [ ! -e "$PLUGIN_ROOT/PWNED" ] || return 1
    [ ! -e PWNED ] || return 1
    grep -qF '$(touch PWNED) `id` ${HOME}' "$REQLOG"
}

@test "tool: formation_assign sets one member's assignment, and the lead is told it hears back on its next action" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 410 formation_assign '{"member_id":6,"assignment":"write the tests"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 410)" = "false" ]
    [[ "$(text_of 410)" == *"Member 6 in formation 77 is now Wingman, working on: write the tests."* ]] || return 1
    [[ "$(text_of 410)" == *"Tell the customer this in your reply, every time you assign work"* ]] || return 1
    [[ "$(text_of 410)" == *"reaches me only when you next send a message here, not while this conversation sits idle"* ]] || return 1
    grep -q '^PUT http://fake.invalid/api/formations/77/members/6 .*write the tests' "$REQLOG"
}

@test "tool: formation_assign with a role only leaves the assignment alone" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 411 formation_assign '{"member_id":6,"role":"Lead"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 411)" = "false" ]
    grep -q '^PUT http://fake.invalid/api/formations/77/members/6 .*"role":"Lead"' "$REQLOG"
    ! grep -q '"assignment"' "$REQLOG" || return 1
}

@test "tool: formation_assign refuses a bad role, a missing member, a bad id and nothing to change, and sends nothing" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 412 formation_assign '{"member_id":6,"assignment":"x","role":"Boss"}' '{"sessionId":"conv-A"}')" \
        "$(call 413 formation_assign '{"assignment":"write the tests"}' '{"sessionId":"conv-A"}')" \
        "$(call 414 formation_assign '{"member_id":6}' '{"sessionId":"conv-A"}')" \
        "$(call 415 formation_assign '{"member_id":"6; rm -rf /","assignment":"x"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 412)" = "true" ]; [[ "$(text_of 412)" == *"role must be Lead or Wingman"* ]] || return 1
    [ "$(is_error 413)" = "true" ]; [[ "$(text_of 413)" == *"member_id is required"* ]] || return 1
    # #31410: a name alone is now a change too (a rename), so the refusal names all three.
    [ "$(is_error 414)" = "true" ]; [[ "$(text_of 414)" == *"assignment, role or name is required"* ]] || return 1
    [ "$(is_error 415)" = "true" ]; [[ "$(text_of 415)" == *"member_id must be a positive whole number"* ]] || return 1
    [ ! -s "$REQLOG" ]
}

@test "tool: formation_report reads this conversation's close-out record, or a named formation's" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 420 formation_report '{}' '{"sessionId":"conv-A"}')" \
        "$(call 421 formation_report '{"formation_id":88}' '{"sessionId":"conv-Z"}')"
    [ "$(is_error 420)" = "false" ]
    [[ "$(text_of 420)" == *"CLOSE-OUT RECORD: member 6 Wingman, write the tests, Done"* ]] || return 1
    grep -q '^GET http://fake.invalid/api/formations/77/close-out?sessionId=conv-A ' "$REQLOG"
    [ "$(is_error 421)" = "false" ]
    grep -q '^GET http://fake.invalid/api/formations/88/close-out?sessionId=conv-Z ' "$REQLOG"
}

@test "tool: formation_debrief closes this conversation's formation out, prints the record, and clears it here" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 430 formation_debrief '{"summary":"Shipped the checkout; decided UPC is the key; nothing went wrong."}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 430)" = "false" ]
    [[ "$(text_of 430)" == *"CLOSE-OUT RECORD: member 6 Wingman, write the tests, Done"* ]] || return 1
    [[ "$(text_of 430)" == *"Formation 77 closed out."* ]] || return 1
    grep -q '^POST http://fake.invalid/api/formations/77/debrief .*decided UPC is the key' "$REQLOG"
    [ ! -e "$TMPDIR/.mmry-formation-conv-A" ]
}

# ---- #33716 on Codex: the server's own sentence for a 402, through the tools Codex calls -----------
# memory_search reaches the client's _mmry_print_error, memory_load reaches session-start.sh's 402
# answer and formation_debrief reaches formation-debrief.sh: the three places the ticket changed.
RENEWING_33716="MMRY AI is renewing your credits right now. Try your request again in a minute."

@test "33716 codex: memory_search, memory_load and formation_debrief show the renewal sentence for a 402" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_402_BODY="{\"error\":\"${RENEWING_33716}\",\"code\":\"credits_exhausted\"}"
    mcp "$(call 3371 memory_search '{"query":"refund"}' '{"sessionId":"conv-A"}')" \
        "$(call 3372 memory_load '{"working_dir":"'"$TEST_TMPDIR/proj"'"}' '{"sessionId":"conv-A"}')" \
        "$(call 3373 formation_debrief '{"summary":"Shipped the checkout; decided UPC is the key; nothing went wrong."}' '{"sessionId":"conv-A"}')"
    [[ "$(text_of 3371)" == *"$RENEWING_33716"* ]] || { echo "search: $(text_of 3371)"; return 1; }
    [[ "$(text_of 3371)" != *"Credits exhausted"* ]] || { echo "search: $(text_of 3371)"; return 1; }
    [[ "$(text_of 3372)" == *"word for word: \"${RENEWING_33716}\""* ]] || { echo "load: $(text_of 3372)"; return 1; }
    [[ "$(text_of 3373)" == *"${RENEWING_33716} Formation 77 was not closed out."* ]] || { echo "debrief: $(text_of 3373)"; return 1; }
}

@test "33716 codex: with an empty 402 body the same three tools keep today's fixed text" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_402_BODY=""
    mcp "$(call 3374 memory_search '{"query":"refund"}' '{"sessionId":"conv-A"}')" \
        "$(call 3375 memory_load '{"working_dir":"'"$TEST_TMPDIR/proj"'"}' '{"sessionId":"conv-A"}')" \
        "$(call 3376 formation_debrief '{"summary":"Shipped the checkout; decided UPC is the key; nothing went wrong."}' '{"sessionId":"conv-A"}')"
    [[ "$(text_of 3374)" == *"Credits exhausted. Your MMRY AI subscription has run out of API credits."* ]] || { echo "search: $(text_of 3374)"; return 1; }
    [[ "$(text_of 3375)" == *"MMRY AI credits exhausted. Inform the user"* ]] || { echo "load: $(text_of 3375)"; return 1; }
    [[ "$(text_of 3376)" == *"run out of API credits, so formation 77 was not closed out."* ]] || { echo "debrief: $(text_of 3376)"; return 1; }
}

@test "tool: formation_debrief refuses with no summary and sends nothing" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 431 formation_debrief '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 431)" = "true" ]
    [[ "$(text_of 431)" == *"summary is required"* ]] || return 1
    [ ! -s "$REQLOG" ]
    [ -e "$TMPDIR/.mmry-formation-conv-A" ]
}

@test "tool: formation_remove takes one member off this conversation's formation and says who removed it and when (#32270)" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 460 formation_remove '{"member_id":6}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 460)" = "false" ]
    [[ "$(text_of 460)" == *"Member 6 was removed from formation 77 at 2026-10-16 02:14 UTC by a@test.mnemo."* ]] || { text_of 460; return 1; }
    # The route formation-remove.sh uses, with no body: the server decides who may.
    grep -qx 'DELETE http://fake.invalid/api/formations/77/members/6 ' "$REQLOG"
    [ "$(grep -c . "$REQLOG")" -eq 1 ]
    # Removing somebody else leaves this conversation in its formation.
    [ -e "$TMPDIR/.mmry-formation-conv-A" ]
}

@test "tool: formation_remove names a formation this conversation is not in, as an administrator would (#32270)" {
    mcp "$(call 461 formation_remove '{"member_id":6,"formation_id":88}' '{"sessionId":"conv-Z"}')"
    [ "$(is_error 461)" = "false" ]
    grep -qx 'DELETE http://fake.invalid/api/formations/88/members/6 ' "$REQLOG"
}

@test "tool: formation_remove refuses a missing member, a bad member id and a bad formation id, and sends nothing (#32270)" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 462 formation_remove '{}' '{"sessionId":"conv-A"}')" \
        "$(call 463 formation_remove '{"member_id":"6; rm -rf /"}' '{"sessionId":"conv-A"}')" \
        "$(call 464 formation_remove '{"member_id":0}' '{"sessionId":"conv-A"}')" \
        "$(call 465 formation_remove '{"member_id":6,"formation_id":"x"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 462)" = "true" ]; [[ "$(text_of 462)" == *"Nothing was done: member_id is required"* ]] || return 1
    [ "$(is_error 463)" = "true" ]; [[ "$(text_of 463)" == *"Nothing was done: member_id must be a positive whole number"* ]] || return 1
    [ "$(is_error 464)" = "true" ]; [[ "$(text_of 464)" == *"Nothing was done: member_id must be a positive whole number"* ]] || return 1
    [ "$(is_error 465)" = "true" ]; [[ "$(text_of 465)" == *"Nothing was done: formation_id must be a positive whole number"* ]] || return 1
    [ ! -s "$REQLOG" ]
}

@test "tool: formation_remove with no formation, here or named, is refused by the handler and sends nothing (#32270)" {
    mcp "$(call 466 formation_remove '{"member_id":6}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 466)" = "true" ]
    [[ "$(text_of 466)" == *"This session is not in a formation"* ]] || { text_of 466; return 1; }
    # The remedy names the tool, with formation_id, not the sandboxed script.
    [[ "$(text_of 466)" == *"the mmry_plugin formation_remove tool"* ]] || { text_of 466; return 1; }
    [[ "$(text_of 466)" != *"formation-remove.sh"* ]] || { text_of 466; return 1; }
    [ ! -s "$REQLOG" ]
}

@test "tool: formation_remove reports a failure from MMRY AI as an error and does not claim the removal (#32270)" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_FAIL_ALL=1
    mcp "$(call 467 formation_remove '{"member_id":6}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 467)" = "true" ]
    [[ "$(text_of 467)" == *"Could not remove member 6 from formation 77 (HTTP 500)"* ]] || { text_of 467; return 1; }
}

# #34432: formation_idle_limit answers cmo-mmry's approved out-of-range sentence (item 9), word for word
# and alone, for anything that is not a whole number from 1 to 1440, as /mmry:formation idle-limit does
# on Claude Code. Every other tool keeps the generic check and its "Nothing was done:" message.
# #33205, #34521 (DD-202): the default is now 5 minutes, cmo-mmry's item 4 (wording-33205-34521-cmo-approved.md).
IDLE_RANGE_34432="The idle limit is between 1 and 1440 minutes. Leave it unset to use the default of 5 minutes."

@test "34432 tool: formation_idle_limit with 0, 1441 or -5 answers the approved range sentence alone and asks nothing" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3440 formation_idle_limit '{"minutes":0}' '{"sessionId":"conv-A"}')" \
        "$(call 3441 formation_idle_limit '{"minutes":1441}' '{"sessionId":"conv-A"}')" \
        "$(call 3442 formation_idle_limit '{"minutes":-5}' '{"sessionId":"conv-A"}')" \
        "$(call 3443 formation_idle_limit '{"minutes":"0"}' '{"sessionId":"conv-A"}')" \
        "$(call 3444 formation_idle_limit '{"minutes":"1441"}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3440 3441 3442 3443 3444; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i: isError $(is_error $i)"; return 1; }
        [ "$(text_of $i)" = "$IDLE_RANGE_34432" ] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    # No handler ran: with this conversation in formation 77 the handler would have sent a request.
    [ ! -s "$REQLOG" ] || { cat "$REQLOG"; return 1; }
}

@test "34432 tool: formation_idle_limit with 2.5, \"abc\", \"30x\", \"-5\" or true answers the same sentence alone and asks nothing" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3445 formation_idle_limit '{"minutes":2.5}' '{"sessionId":"conv-A"}')" \
        "$(call 3446 formation_idle_limit '{"minutes":"abc"}' '{"sessionId":"conv-A"}')" \
        "$(call 3447 formation_idle_limit '{"minutes":"30x"}' '{"sessionId":"conv-A"}')" \
        "$(call 3448 formation_idle_limit '{"minutes":"-5"}' '{"sessionId":"conv-A"}')" \
        "$(call 3449 formation_idle_limit '{"minutes":true}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3445 3446 3447 3448 3449; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i: isError $(is_error $i)"; return 1; }
        [ "$(text_of $i)" = "$IDLE_RANGE_34432" ] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ ! -s "$REQLOG" ] || { cat "$REQLOG"; return 1; }
}

@test "34432 tool: a jq that ends its lines with CR (as on Windows) still gives the range sentence alone" {
    # A Windows jq can leave a CR on what it prints. The server strips a trailing CR from jq's error
    # before it compares it with the approved sentence (mcp-server.sh, _mcp_tools_call); without that
    # strip the sentence does not match and the caller gets the generic "Nothing was done:" answer.
    # Git Bash's command substitution already drops a trailing CR LF, so this jq ends its error with a
    # bare CR, the case the substitution keeps and only the server's strip removes.
    local real_jq
    real_jq="$(command -v jq)"
    mkdir -p "$TEST_TMPDIR/crlf-bin"
    cat > "$TEST_TMPDIR/crlf-bin/jq" <<JQCRLF
#!/usr/bin/env bash
# Real jq: stdout lines end CR LF, the error text ends with one bare CR (a jq that already writes CR,
# as a Windows jq writing to a file does, is not given a second); exit status kept.
err="\$(mktemp)"
"$real_jq" "\$@" 2>"\$err" | sed 's/\r*\$/\r/'
rc="\${PIPESTATUS[0]}"
sed 's/\r*\$/\r/' "\$err" | tr -d '\n' >&2
rm -f "\$err"
exit "\$rc"
JQCRLF
    chmod +x "$TEST_TMPDIR/crlf-bin/jq"
    # The control: it really does end its error text with CR.
    run bash -c '"$0" -n "error(\"x\")" 2>&1' "$TEST_TMPDIR/crlf-bin/jq"
    [[ "$output" == *$'\r' ]] || { printf '%q\n' "$output"; return 1; }
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    # Only the server sees it, first on its PATH; this test's own jq reads stay plain.
    local saved_path="$PATH"
    export PATH="$TEST_TMPDIR/crlf-bin:$PATH"
    mcp "$(call 3460 formation_idle_limit '{"minutes":0}' '{"sessionId":"conv-A"}')"
    export PATH="$saved_path"
    [ "$(is_error 3460)" = "true" ] || { echo "isError $(is_error 3460)"; return 1; }
    [ "$(text_of 3460 | tr -d '\r')" = "$IDLE_RANGE_34432" ] || { printf '%q\n' "$(text_of 3460)"; return 1; }
    [[ "$(text_of 3460)" != *"Nothing was done"* ]] || { echo "$(text_of 3460)"; return 1; }
    [ ! -s "$REQLOG" ] || { cat "$REQLOG"; return 1; }
}

@test "34432 tool: formation_idle_limit 1, 1440 and \"30\" reach the handler with that value" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3450 formation_idle_limit '{"minutes":1}' '{"sessionId":"conv-A"}')" \
        "$(call 3451 formation_idle_limit '{"minutes":1440}' '{"sessionId":"conv-A"}')" \
        "$(call 3452 formation_idle_limit '{"minutes":"30"}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3450 3451 3452; do
        [ "$(is_error $i)" = "false" ] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ "$(sed -n 1p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/idle-limit {"minutes":1}' ] || { cat "$REQLOG"; return 1; }
    [ "$(sed -n 2p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/idle-limit {"minutes":1440}' ] || { cat "$REQLOG"; return 1; }
    [ "$(sed -n 3p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/idle-limit {"minutes":30}' ] || { cat "$REQLOG"; return 1; }
    [ "$(grep -c . "$REQLOG")" -eq 3 ]
}

@test "34432 tool: formation_idle_limit use_default sends null, and no minutes reads the current limit" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3453 formation_idle_limit '{"use_default":true}' '{"sessionId":"conv-A"}')" \
        "$(call 3454 formation_idle_limit '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3453)" = "false" ] || { text_of 3453; return 1; }
    [ "$(is_error 3454)" = "false" ] || { text_of 3454; return 1; }
    [ "$(sed -n 1p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/idle-limit {"minutes":null}' ] || { cat "$REQLOG"; return 1; }
    [[ "$(sed -n 2p "$REQLOG")" == "GET http://fake.invalid/api/formations/77?sessionId=conv-A "* ]] || { cat "$REQLOG"; return 1; }
    [ "$(text_of 3454)" = "This Formation's idle limit is 5 minutes." ] || { text_of 3454; return 1; }
}

@test "34521 tool: formation_idle_limit use_default, answered with no message and no number, reports the 5-minute default" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_IDLE_LIMIT_BODY='{}'
    mcp "$(call 3460 formation_idle_limit '{"use_default":true}' '{"sessionId":"conv-A"}')"
    unset FAKE_IDLE_LIMIT_BODY
    [ "$(is_error 3460)" = "false" ] || { text_of 3460; return 1; }
    [ "$(sed -n 1p "$REQLOG")" = 'PUT http://fake.invalid/api/formations/77/idle-limit {"minutes":null}' ] || { cat "$REQLOG"; return 1; }
    [ "$(text_of 3460)" = "This Formation's idle limit is now 5 minutes." ] || { text_of 3460; return 1; }
}

@test "34432 tool: other tools keep the generic whole-number check and its Nothing was done message" {
    mcp "$(call 3455 memory_retire '{"id":0}' '{"sessionId":"conv-A"}')" \
        "$(call 3456 formation_queue_take '{"piece_id":"abc"}' '{"sessionId":"conv-A"}')"
    [ "$(text_of 3455)" = "Nothing was done: id must be a positive whole number" ] || { text_of 3455; return 1; }
    [ "$(text_of 3456)" = "Nothing was done: piece_id must be a positive whole number" ] || { text_of 3456; return 1; }
    [ ! -s "$REQLOG" ]
}

@test "34432: the MCP server's range sentence and formation-idle-limit.sh's are the same, word for word" {
    # Each copy read the way bash reads it, from its own assignment line, so they cannot drift apart.
    local server handler
    server="$(bash -c "$(grep -m1 '^MMRY_MCP_IDLE_LIMIT_RANGE=' "$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"); printf '%s' \"\$MMRY_MCP_IDLE_LIMIT_RANGE\"")"
    handler="$(bash -c "$(grep -m1 '^IDLE_LIMIT_RANGE=' "$PLUGIN_ROOT/hooks-handlers/formation-idle-limit.sh"); printf '%s' \"\$IDLE_LIMIT_RANGE\"")"
    [ -n "$server" ] && [ "$server" = "$handler" ] || { echo "server: $server"; echo "handler: $handler"; return 1; }
    [ "$server" = "$IDLE_RANGE_34432" ] || { echo "$server"; return 1; }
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

@test "identity: each lead tool that names no conversation is refused, never guessed, and sends nothing" {
    export CODEX_SESSION_ID="inherited-from-somewhere"
    printf '77\n' > "$TMPDIR/.mmry-formation-inherited-from-somewhere"
    mcp "$(call 440 formation_start '{"objective":"Ship the v2 checkout"}')" \
        "$(call 441 formation_assign '{"member_id":6,"assignment":"x"}')" \
        "$(call 442 formation_report '{"formation_id":77}')" \
        "$(call 443 formation_debrief '{"summary":"Shipped the checkout and nothing went wrong."}')" \
        "$(call 444 formation_remove '{"member_id":6}')"
    local i
    for i in 440 441 442 443 444; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i was not refused"; return 1; }
        [[ "$(text_of $i)" == *"did not say which conversation"* ]] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ ! -s "$REQLOG" ]
    [ -e "$TMPDIR/.mmry-formation-inherited-from-somewhere" ]
}

@test "identity: a lead's tools act for the conversation that called them, not another lead's" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    printf '88\n' > "$TMPDIR/.mmry-formation-conv-B"
    mcp "$(call 450 formation_assign '{"member_id":6,"assignment":"from A"}' '{"sessionId":"conv-A"}')" \
        "$(call 451 formation_assign '{"member_id":6,"assignment":"from B"}' '{"sessionId":"conv-B"}')"
    grep -q '/api/formations/77/members/6 .*from A' "$REQLOG"
    grep -q '/api/formations/88/members/6 .*from B' "$REQLOG"
    ! grep -q '/api/formations/77/members/6 .*from B' "$REQLOG" || return 1
}

@test "tool: an unknown tool is a JSON-RPC error, not a silent success" {
    mcp "$(call 120 memory_delete_everything '{}')"
    [ "$(answer 120 | jq -r '.error.code')" = "-32602" ]
}

@test "tool: a failure from MMRY AI is reported as an error and the server keeps serving" {
    FAKE_FAIL_ALL=1 mcp "$(call 130 memory_retire '{"id":41}')" '{"jsonrpc":"2.0","id":131,"method":"ping"}'
    [ "$(is_error 130)" = "true" ]
    [ "$(answer 131 | jq -c '.result')" = "{}" ]
}

@test "tool: with no credential the assistant is told how to set up, and the server keeps serving" {
    unset MMRY_API_KEY
    mcp "$(call 140 memory_search '{"query":"x"}')" '{"jsonrpc":"2.0","id":141,"method":"ping"}'
    [ "$(is_error 140)" = "true" ]
    [[ "$(text_of 140)" == *"no Codex credential was found"* ]] || return 1
    [ "$(answer 141 | jq -c '.result')" = "{}" ]
    [ ! -s "$REQLOG" ]
}

# ---------------------------------------------------------------------------------------------
# identity: which conversation a call belongs to (requirement 3, test case 3)
# ---------------------------------------------------------------------------------------------

@test "identity: two conversations on ONE server join different formations, each under its own id" {
    mcp "$(call 200 formation_join '{"formation_id":77}' '{"sessionId":"conv-A"}')" \
        "$(call 201 formation_join '{"formation_id":88}' '{"sessionId":"conv-B"}')"
    [ "$(is_error 200)" = "false" ]
    [ "$(is_error 201)" = "false" ]
    [ "$(head -1 "$TMPDIR/.mmry-formation-conv-A")" = "77" ]
    [ "$(head -1 "$TMPDIR/.mmry-formation-conv-B")" = "88" ]
    grep -q '/api/formations/77/join .*"sessionId":"conv-A"' "$REQLOG"
    grep -q '/api/formations/88/join .*"sessionId":"conv-B"' "$REQLOG"
    ! grep -q '/api/formations/77/join .*conv-B' "$REQLOG" || return 1
}

@test "identity: interleaved calls each speak for their own conversation" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    printf '88\n' > "$TMPDIR/.mmry-formation-conv-B"
    mcp "$(call 210 formation_say '{"message":"from A"}' '{"sessionId":"conv-A"}')" \
        "$(call 211 formation_say '{"message":"from B"}' '{"sessionId":"conv-B"}')" \
        "$(call 212 formation_say '{"message":"A again"}' '{"sessionId":"conv-A"}')"
    grep -q '/api/formations/77/transmissions .*"sessionId":"conv-A".*from A' "$REQLOG"
    grep -q '/api/formations/88/transmissions .*"sessionId":"conv-B".*from B' "$REQLOG"
    grep -q '/api/formations/77/transmissions .*"sessionId":"conv-A".*A again' "$REQLOG"
    [ "$(grep -c '/api/formations/88/' "$REQLOG")" -eq 1 ]
}

@test "identity: threadId is used when sessionId is absent (Codex's app call carries only threadId)" {
    mcp "$(call 220 formation_join '{"formation_id":77}' '{"threadId":"conv-T"}')"
    [ "$(is_error 220)" = "false" ]
    [ "$(head -1 "$TMPDIR/.mmry-formation-conv-T")" = "77" ]
}

@test "identity: sessionId wins over threadId, because it is the id Codex's hooks poll with" {
    mcp "$(call 225 formation_join '{"formation_id":77}' '{"sessionId":"conv-S","threadId":"conv-sub"}')"
    [ -e "$TMPDIR/.mmry-formation-conv-S" ]
    [ ! -e "$TMPDIR/.mmry-formation-conv-sub" ]
}

@test "identity: a formation call that names no conversation is refused, never guessed" {
    export CODEX_SESSION_ID="inherited-from-somewhere"
    mcp "$(call 230 formation_join '{"formation_id":77}')"
    [ "$(is_error 230)" = "true" ]
    [[ "$(text_of 230)" == *"did not say which conversation"* ]] || return 1
    [ ! -s "$REQLOG" ]
    [ ! -e "$TMPDIR/.mmry-formation-inherited-from-somewhere" ]
}

@test "identity: a Claude Code session id in the server's environment never stands in for the conversation" {
    export CLAUDE_CODE_SESSION_ID="claude-window" CLAUDE_SESSION_ID="claude-window"
    mcp "$(call 240 formation_join '{"formation_id":77}' '{"sessionId":"conv-A"}')"
    grep -q '"sessionId":"conv-A"' "$REQLOG"
    ! grep -q 'claude-window' "$REQLOG" || return 1
}

@test "identity: the server keeps nothing between calls; the conversation is read from each one" {
    # conv-A joins, then a call for conv-B with no state of its own must not see A's formation.
    mcp "$(call 250 formation_join '{"formation_id":77}' '{"sessionId":"conv-A"}')" \
        "$(call 251 formation_say '{"message":"who am I"}' '{"sessionId":"conv-B"}')"
    [ "$(is_error 251)" = "true" ]
    [[ "$(text_of 251)" == *"not in a formation"* ]] || return 1
    ! grep -q 'who am I' "$REQLOG" || return 1
}

@test "handlers never read the protocol stream: a burst of requests is answered one for one, in order" {
    mcp "$(call 300 memory_retire '{"id":1}')" "$(call 301 memory_retire '{"id":2}')" \
        "$(call 302 memory_retire '{"id":3}')" '{"jsonrpc":"2.0","id":303,"method":"ping"}'
    [ "$(printf '%s\n' "$output" | jq -r '.id' | tr -d '\r' | paste -sd, -)" = "300,301,302,303" ]
}

# ---- #32093 on Codex: a failed renewal's own reason (journey: learn why MMRY stopped answering, Codex) ----
load '../helpers/renewal-reasons-32093'

@test "32093 codex: memory_search, memory_load and formation_debrief show a failed renewal's reason whole, for every reason" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    local reason
    for reason in "${RENEWAL_REASONS_32093[@]}"; do
        export FAKE_402_BODY="$(renewal_402_body_32093 "$reason")"
        mcp "$(call 3209 memory_search '{"query":"refund"}' '{"sessionId":"conv-A"}')" \
            "$(call 3210 memory_load '{"working_dir":"'"$TEST_TMPDIR/proj"'"}' '{"sessionId":"conv-A"}')" \
            "$(call 3211 formation_debrief '{"summary":"Shipped the checkout; decided UPC is the key; nothing went wrong."}' '{"sessionId":"conv-A"}')"
        [[ "$(text_of 3209)" == *"$reason"* ]] || { echo "expected: $reason"; echo "search: $(text_of 3209)"; return 1; }
        [[ "$(text_of 3209)" != *"Credits exhausted"* ]] || { echo "search: $(text_of 3209)"; return 1; }
        [[ "$(text_of 3210)" == *"word for word: \"${reason}\""* ]] || { echo "expected: $reason"; echo "load: $(text_of 3210)"; return 1; }
        [[ "$(text_of 3211)" == *"${reason} Formation 77 was not closed out."* ]] || { echo "expected: $reason"; echo "debrief: $(text_of 3211)"; return 1; }
    done
}

# ---- #32107: the saving assistant's name in Codex search, the same line as Claude Code's --------------
# memory_search runs search-memories.sh --ids, so the line it returns is the handler's. Each case
# compares the tool's text with what the handler prints for the same stubbed reply.
_handler_text_32107() { bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" --ids "$1" | tr -d '\r'; }

@test "32107 req3 codex: memory_search shows the saving assistant's name, in the handler's own format" {
    export FAKE_SEARCH_BODY='[{"id":41,"memoryTier":"Operational","scope":"backend","topic":"Refund Handling","content":"Refund through the API.","agentName":"Billing Agent"},{"id":42,"memoryTier":"Operational","scope":"backend","topic":"Plain","content":"No name.","agentName":null}]'
    mcp "$(call 3210 memory_search '{"query":"refund"}')"
    [ "$(is_error 3210)" = "false" ]
    local got; got="$(text_of 3210 | tr -d '\r')"
    [[ "$got" == *$'\nid 41 | Operational | backend | Refund Handling | saved by Billing Agent\n  Refund through the API.\n---'* ]] || { echo "$got"; return 1; }
    [[ "$got" == *$'\nid 42 | Operational | backend | Plain\n  No name.\n---'* ]] || { echo "$got"; return 1; }
    [ "$got" = "$(_handler_text_32107 refund)" ] || { echo "tool: $got"; echo "handler: $(_handler_text_32107 refund)"; return 1; }
}

@test "32107 req3 codex: an empty, a blank and a missing name give no label and no empty separator" {
    local variant got
    for variant in ',"agentName":""' ',"agentName":"  "' ''; do
        export FAKE_SEARCH_BODY='[{"id":7,"memoryTier":"Operational","scope":"global","topic":"Topic","content":"Body"'"$variant"'}]'
        mcp "$(call 3211 memory_search '{"query":"x"}')"
        got="$(text_of 3211 | tr -d '\r')"
        [[ "$got" == *$'\nid 7 | Operational | global | Topic\n  Body\n---'* ]] || { echo "[$variant] $got"; return 1; }
        [[ "$got" != *"saved by"* ]] || { echo "[$variant] $got"; return 1; }
    done
}

@test "32107 req4 codex: a refused search (402 and 403) shows the service's own reason, and says what to do when it sent none" {
    local reason402="MMRY AI is renewing your credits right now. Try your request again in a minute."
    local reason403="Your free trial has ended. Choose a plan at https://mmryai.com to search your memories again."
    export FAKE_SEARCH_CODE=402 FAKE_SEARCH_BODY="{\"error\":\"${reason402}\"}"
    mcp "$(call 3212 memory_search '{"query":"refund"}')"
    [[ "$(text_of 3212)" == *"$reason402"* ]] || { echo "402: $(text_of 3212)"; return 1; }
    export FAKE_SEARCH_CODE=403 FAKE_SEARCH_BODY="{\"error\":\"${reason403}\"}"
    mcp "$(call 3213 memory_search '{"query":"refund"}')"
    [[ "$(text_of 3213)" == *"$reason403"* ]] || { echo "403: $(text_of 3213)"; return 1; }
    [[ "$(text_of 3213)" != *'{"error"'* ]] || { echo "403 raw: $(text_of 3213)"; return 1; }
    export FAKE_SEARCH_CODE=403 FAKE_SEARCH_BODY='{}'
    mcp "$(call 3214 memory_search '{"query":"refund"}')"
    [[ "$(text_of 3214)" == *"refused"* && "$(text_of 3214)" == *"https://mmryai.com"* ]] || { echo "403 bare: $(text_of 3214)"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# #36031: a Codex member claims, releases and lists Formation areas with its own tools.
#
# formation_claim, formation_release and formation_claims run formation-claim.sh, the handler the
# Claude Code /mmry:formation claim command runs, so the request goes out with this conversation's
# plugin membership (its session id and the formation recorded for it here) and the answer is the
# handler's own sentences. Where the same answer reaches both hosts, the Codex text is compared
# with what the handler prints on Claude Code for the same reply, so "word for word" is checked,
# not assumed.
# ---------------------------------------------------------------------------------------------

# formation-claim.sh run as Claude Code runs it, for conversation conv-A, against the same fake.
_cc_claim() {
    mkdir -p "$TEST_TMPDIR/claudecfg"
    env -u MMRY_HOST -u CODEX_HOME -u CODEX_SESSION_ID -u CODEX_THREAD_ID \
        CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg" CLAUDE_CODE_SESSION_ID=conv-A \
        bash "$PLUGIN_ROOT/hooks-handlers/formation-claim.sh" "$@" 2>&1 </dev/null
}

@test "36031 TC1: formation_claim declares the area with this conversation's membership and names it" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
        "$(call 3601 formation_claim '{"area":"src/Billing","repository":"mmry-plugin"}' '{"sessionId":"conv-A"}')"
    # The tool is offered, and takes the area it declares.
    [ "$(answer 2 | jq -r '.result.tools[] | select(.name == "formation_claim") | .inputSchema.required | index("area") != null')" = "true" ] \
        || { echo "formation_claim is not offered with a required area"; return 1; }
    [ "$(is_error 3601)" = "false" ] || { text_of 3601; return 1; }
    [ "$(text_of 3601 | tr -d '\r')" = $'Declared mmry-plugin :: src/Billing in formation 77.\nNobody else has declared an overlapping area.' ] \
        || { text_of 3601; return 1; }
    # One request, to the formation recorded for THIS conversation, carrying its session id.
    [ "$(grep -c . "$REQLOG")" -eq 1 ] || { cat "$REQLOG"; return 1; }
    local line body
    line="$(head -1 "$REQLOG")"
    [[ "$line" == "POST http://fake.invalid/api/formations/77/claims "* ]] || { echo "$line"; return 1; }
    body="${line#POST http://fake.invalid/api/formations/77/claims }"
    [ "$(jq -c '{sessionId, repository, pathPrefix}' <<< "$body")" = '{"sessionId":"conv-A","repository":"mmry-plugin","pathPrefix":"src/Billing"}' ] \
        || { echo "$body"; return 1; }
}

@test "36031 TC1: claiming an area another member holds answers with the holder named, word for word as on Claude Code" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_CLAIM_BODY='{"claimId":10,"isNew":true,"overlaps":[{"otherMemberId":58044,"otherRepository":"mmry-plugin","otherPathPrefix":"src"}]}'
    mcp "$(call 3602 formation_claim '{"area":"src/Billing","repository":"mmry-plugin"}' '{"sessionId":"conv-A"}')"
    local codex claude
    codex="$(text_of 3602 | tr -d '\r')"
    [[ "$codex" == *$'This overlaps 1 declared area(s):\n  member 58044  mmry-plugin :: src'* ]] || { echo "$codex"; return 1; }
    claude="$(_cc_claim src/Billing mmry-plugin | tr -d '\r')"
    [ "$codex" = "$claude" ] || { printf 'codex:\n%s\nclaude code:\n%s\n' "$codex" "$claude"; return 1; }

    # A claim the service refuses: its own sentence, whole, and the same on both hosts.
    local said='This member already holds 50 areas in this formation, which is the most one member can hold. Release one first.'
    export FAKE_CLAIM_CODE=400 FAKE_CLAIM_BODY="{\"message\":\"${said}\",\"claimed\":0}"
    mcp "$(call 3603 formation_claim '{"area":"src/Billing","repository":"mmry-plugin"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3603)" = "true" ] || { text_of 3603; return 1; }
    codex="$(text_of 3603 | tr -d '\r')"
    [ "$codex" = "The server refused the area, and nothing was declared. ${said}" ] || { echo "$codex"; return 1; }
    claude="$(_cc_claim src/Billing mmry-plugin | tr -d '\r')"
    [ "$codex" = "$claude" ] || { printf 'codex:\n%s\nclaude code:\n%s\n' "$codex" "$claude"; return 1; }
}

@test "36031 TC2: formation_release releases the area this conversation holds and names it" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3604 formation_release '{"claim_id":9}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3604)" = "false" ] || { text_of 3604; return 1; }
    [ "$(text_of 3604 | tr -d '\r')" = "Released area 9. It no longer collides with anybody, and nobody was notified: a release is not news." ] \
        || { text_of 3604; return 1; }
    [ "$(grep -c . "$REQLOG")" -eq 1 ] || { cat "$REQLOG"; return 1; }
    grep -qx 'DELETE http://fake.invalid/api/formations/77/claims/9?sessionId=conv-A ' "$REQLOG" || { cat "$REQLOG"; return 1; }
}

@test "36031 TC2: a release the service refuses is reported in its words and as still held" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    local said='This session holds no live area with that id in this formation.'
    export FAKE_RELEASE_CODE=400 FAKE_RELEASE_BODY="{\"message\":\"${said}\",\"released\":0}"
    mcp "$(call 3605 formation_release '{"claim_id":12}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3605)" = "true" ] || { text_of 3605; return 1; }
    [ "$(text_of 3605 | tr -d '\r')" = "Nothing was released. ${said}" ] || { text_of 3605; return 1; }
    [ "$(text_of 3605 | tr -d '\r')" = "$(_cc_claim --release 12 | tr -d '\r')" ] || return 1
}

@test "36031 TC3: formation_claims lists every claimed area with its holder, as the service returns them" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_CLAIMS_BODY='[{"claimId":9,"memberId":58046,"repository":"mmry-plugin","pathPrefix":"docs"},{"claimId":12,"memberId":58044,"repository":"mmry","pathPrefix":"src/Billing"}]'
    mcp "$(call 3606 formation_claims '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3606)" = "false" ] || { text_of 3606; return 1; }
    local want
    want=$'Declared areas in formation 77:\n\n  9  member 58046  mmry-plugin :: docs\n  12  member 58044  mmry :: src/Billing\n\nRelease one of your own with the mmry_plugin formation_release tool with claim_id. Leaving the formation\nreleases all of yours on its own.'
    [ "$(text_of 3606 | tr -d '\r')" = "$want" ] || { text_of 3606; return 1; }
    [ "$(grep -c . "$REQLOG")" -eq 1 ] || { cat "$REQLOG"; return 1; }
    grep -qx 'GET http://fake.invalid/api/formations/77/claims?sessionId=conv-A ' "$REQLOG" || { cat "$REQLOG"; return 1; }
}

@test "36031 TC3: an empty Formation is answered with the no-claims sentence, word for word as on Claude Code" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_CLAIMS_BODY='[]'
    mcp "$(call 3607 formation_claims '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3607)" = "false" ] || { text_of 3607; return 1; }
    [ "$(text_of 3607 | tr -d '\r')" = "No declared areas came back for formation 77. Either nobody has declared one, or this session is no longer a current member of it." ] \
        || { text_of 3607; return 1; }
    [ "$(text_of 3607 | tr -d '\r')" = "$(_cc_claim --list | tr -d '\r')" ] || return 1
}

@test "36031: by Codex's own rule the three run with no approval prompt, and only the list is read-only" {
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    local t
    for t in formation_claim formation_release formation_claims; do
        [ "$(answer 2 | jq -r --arg n "$t" '[.result.tools[] | select(.name == $n)] | length')" = "1" ] || { echo "$t is not offered"; return 1; }
        [ "$(_codex_would_prompt "$t")" = "no-prompt" ] || { echo "$t would prompt"; return 1; }
    done
    [ "$(answer 2 | jq -r '.result.tools[] | select(.name == "formation_claims") | .annotations.readOnlyHint')" = "true" ]
    [ "$(answer 2 | jq -r '.result.tools[] | select(.name == "formation_claim") | .annotations.readOnlyHint')" = "false" ]
    [ "$(answer 2 | jq -r '.result.tools[] | select(.name == "formation_release") | .annotations.readOnlyHint')" = "false" ]
    [ "$(answer 2 | jq -r '.result.tools[] | select(.name == "formation_release") | .inputSchema.required | index("claim_id") != null')" = "true" ]
}

@test "36031: an area or a claim id the handler cannot take is refused before anything is sent" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3610 formation_claim '{}' '{"sessionId":"conv-A"}')" \
        "$(call 3611 formation_claim '{"area":"--list"}' '{"sessionId":"conv-A"}')" \
        "$(call 3612 formation_claim '{"area":"--release"}' '{"sessionId":"conv-A"}')" \
        "$(call 3613 formation_release '{"claim_id":"nine"}' '{"sessionId":"conv-A"}')" \
        "$(call 3614 formation_release '{}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3610 3611 3612 3613 3614; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i was not refused: $(text_of $i)"; return 1; }
        [[ "$(text_of $i)" == "Nothing was done: "* ]] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [[ "$(text_of 3610)" == *"area is required"* ]] || { text_of 3610; return 1; }
    [[ "$(text_of 3613)" == *"claim_id must be a positive whole number"* ]] || { text_of 3613; return 1; }
    [[ "$(text_of 3614)" == *"claim_id is required"* ]] || { text_of 3614; return 1; }
    [ ! -s "$REQLOG" ] || { cat "$REQLOG"; return 1; }
}

@test "36031: a claim, release or list that names no conversation is refused, never guessed, and sends nothing" {
    export CODEX_SESSION_ID="inherited-from-somewhere"
    printf '77\n' > "$TMPDIR/.mmry-formation-inherited-from-somewhere"
    mcp "$(call 3615 formation_claim '{"area":"src"}')" \
        "$(call 3616 formation_release '{"claim_id":9}')" \
        "$(call 3617 formation_claims '{}')"
    local i
    for i in 3615 3616 3617; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i was not refused"; return 1; }
        [[ "$(text_of $i)" == *"did not say which conversation"* ]] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ ! -s "$REQLOG" ]
}

@test "36031: on Codex the claim handler's own pointers name the tools, never the script; Claude Code keeps its commands" {
    local codex claude
    codex="$(MMRY_HOST=codex bash -c 'source "$1/hooks-handlers/lib-host.sh"
        mmry_host_formation_ref claim --list; echo
        mmry_host_formation_ref claim "--release <id>"; echo
        mmry_host_formation_ref claim "\"src/Billing\""; echo
        mmry_host_formation_ref claim "\"<path>\" \"<repository>\""; echo' _ "$PLUGIN_ROOT")"
    [ "$codex" = "the mmry_plugin formation_claims tool
the mmry_plugin formation_release tool with claim_id
the mmry_plugin formation_claim tool with area
the mmry_plugin formation_claim tool with area and repository" ] || { echo "$codex"; return 1; }
    [[ "$codex" != *"formation-claim.sh"* ]] || return 1
    claude="$(env -u MMRY_HOST -u CODEX_HOME bash -c 'source "$1/hooks-handlers/lib-host.sh"
        mmry_host_formation_ref claim --list; echo
        mmry_host_formation_ref claim "--release <id>"; echo' _ "$PLUGIN_ROOT")"
    [ "$claude" = "/mmry:formation claim --list
/mmry:formation claim --release <id>" ] || { echo "$claude"; return 1; }
}
