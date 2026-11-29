#!/usr/bin/env bats
# rate-limit-retry-34828.bats - the client waits as told on a 429 (#34828, requirement 5).
#
# Test case 5 of #34828: "the plugin client waits for Retry-After on a 429, on Claude Code
# (mmry-client.sh) and on Codex (mcp-server.sh)". Before #34828 neither path had any 429 branch:
# a refused request was simply reported, so a seat retried by hand or by script at once, which is
# the retry storm the 2026-11-26 measurement saw (F47).
#
# The contract these tests hold the client to:
#   - a 429 carrying Retry-After N (whole seconds) is waited for, N seconds, ONCE, and the same
#     request (method, path and body) is sent again;
#   - with no usable header, the body's retryAfterSeconds is used the same way;
#   - with neither, or a value that is not whole seconds (an HTTP date), nothing is waited for and
#     the 429 is returned as it is;
#   - a wait longer than the cap (MMRY_RETRY_AFTER_MAX, which a hook lowers to fit its budget) is
#     not waited at all: the 429 is returned, so a hook never overruns its budget;
#   - a second 429 is returned, never retried again: one retry per call, no storm;
#   - nothing but a 429 is retried.
#
# THE CLOCK IS SIMULATED. A fake `sleep` first on PATH records each wait in sleeps.log and returns at
# once, so no test waits in real time. Waits of 90 seconds or more go to the real sleep: that is the
# MCP server's own handler watcher (MMRY_MCP_HANDLER_TIMEOUT, 100 s), which must keep working.
#
# The fake API answers 429 to the first FAKE_429_TIMES requests whose URL matches FAKE_429_MATCH, and
# writes the response headers to the file curl was given with -D (or --dump-header), so the client may
# read Retry-After from the header file or from the body; both carry the value.
#
# Written for #34828 before the client change: the waiting tests are red on plugin 4f8a318.

load '../helpers/test-helper'

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    mkdir -p "$BIN" "$TEST_TMPDIR/codexhome"
    export REQLOG="$TEST_TMPDIR/requests.log" SLEEPLOG="$TEST_TMPDIR/sleeps.log"
    export COUNT_FILE="$TEST_TMPDIR/count-429-route"
    : > "$REQLOG"; : > "$SLEEPLOG"
    REAL_SLEEP="$(command -v sleep)"
    export REAL_SLEEP

    cat > "$BIN/sleep" <<'FAKESLEEP'
#!/usr/bin/env bash
# Records the wait; long waits (the MCP handler watcher) are real.
printf '%s\n' "$*" >> "$SLEEPLOG"
case "$1" in
    ''|*[!0-9.]*) exit 0 ;;
esac
if [[ "${1%%.*}" -ge 90 ]]; then exec "$REAL_SLEEP" "$@"; fi
exit 0
FAKESLEEP
    chmod +x "$BIN/sleep"

    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI that refuses the first FAKE_429_TIMES requests matching FAKE_429_MATCH.
out=""; hdr=""; url=""; method="GET"; body=""; prev=""
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -D|--dump-header) hdr="$arg" ;;
        -X) method="$arg" ;;
        --data-binary) [[ "$arg" == @* ]] && body="$(cat "${arg#@}")" || body="$arg" ;;
        -d) body="$arg" ;;
    esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s %s %s\n' "$method" "$url" "$body" >> "$REQLOG"

code=200; resp='{}'
case "$method $url" in
    "GET "*/api/memories/search*) resp='[{"id":41,"memoryTier":"Operational","scope":"backend","topic":"Refund Handling","content":"Refund through the API."}]' ;;
    "POST "*/api/memories*) code=201; resp='{"id":99}' ;;
    "GET "*/api/memories*) resp='[]' ;;
    "POST "*/api/sessions) code=201; resp='' ;;
    "GET "*/api/unknown*) code=500; resp='{"error":"boom"}' ;;
esac

refuse=0
if [[ -n "${FAKE_429_MATCH:-}" && "$url" == *"$FAKE_429_MATCH"* ]]; then
    n=$(( $(cat "$COUNT_FILE" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$COUNT_FILE"
    (( n <= ${FAKE_429_TIMES:-0} )) && refuse=1
fi

headers="HTTP/1.1 ${code} OK"$'\r\n'"Content-Type: application/json; charset=utf-8"$'\r\n'
if (( refuse == 1 )); then
    code=429
    ra="${FAKE_RETRY_AFTER-2}"
    # The body carries the same number the header does, or FAKE_BODY_RETRY when a test sets it
    # (null when the header is absent or not whole seconds), as the API's OnRejected writes it.
    if [[ -n "${FAKE_BODY_RETRY+set}" ]]; then bra="$FAKE_BODY_RETRY"
    elif [[ "$ra" =~ ^[0-9]+$ ]]; then bra="$ra"
    else bra="null"; fi
    resp='{"error":"Too many requests","retryAfterSeconds":'"$bra"'}'
    headers="HTTP/1.1 429 Too Many Requests"$'\r\n'"Content-Type: application/json; charset=utf-8"$'\r\n'
    [[ -n "$ra" ]] && headers+="Retry-After: ${ra}"$'\r\n'
fi
[[ -n "$hdr" ]] && printf '%s\r\n' "$headers" > "$hdr"
[[ -n "$out" ]] && printf '%s' "$resp" > "$out"
printf '%s' "$code"
exit 0
FAKECURL
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH"

    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    unset MMRY_RETRY_AFTER_MAX FAKE_429_MATCH FAKE_429_TIMES FAKE_RETRY_AFTER FAKE_BODY_RETRY
}

# How many requests reached the fake API for a URL fragment.
requests_to() { grep -c -- "$1" "$REQLOG" || true; }
# The waits taken, one per line, the MCP watcher's long waits left out.
waits() { awk '$1 < 90' "$SLEEPLOG"; }

client() { source "$PLUGIN_ROOT/hooks-handlers/mmry-client.sh"; }

# ---------------------------------------------------------------------------------------------
# Claude Code: mmry-client.sh _mmry_request
# ---------------------------------------------------------------------------------------------

@test "claude-code: a 429 with Retry-After 2 is waited for, 2 seconds once, and the request then succeeds" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=2
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 0 ]
    [ "$(requests_to /api/memories/search)" -eq 2 ]
    [ "$(waits)" = "2" ]
}

@test "claude-code: after the retry the caller sees the success, not the 429" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=1
    client
    _mmry_request GET "/api/memories/search?q=refund" || true
    [ "$MMRY_HTTP_CODE" = "200" ]
    [[ "$MMRY_RESPONSE" == *'"id":41'* ]]
}

@test "claude-code: a second 429 is returned, never retried again (one retry per call, no storm)" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=50 FAKE_RETRY_AFTER=1
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 1 ]
    [ "$(requests_to /api/memories/search)" -eq 2 ]
    [ "$(waits | wc -l | tr -d ' ')" -eq 1 ]
}

@test "claude-code: the second 429 is what the caller sees, code and body" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=50 FAKE_RETRY_AFTER=1
    client
    _mmry_request GET "/api/memories/search?q=refund" || true
    [ "$MMRY_HTTP_CODE" = "429" ]
    [[ "$MMRY_RESPONSE" == *"Too many requests"* ]]
}

@test "claude-code: with no Retry-After header, the body's retryAfterSeconds is waited for" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER="" FAKE_BODY_RETRY=3
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 0 ]
    [ "$(requests_to /api/memories/search)" -eq 2 ]
    [ "$(waits)" = "3" ]
}

@test "claude-code: with neither header nor body number, nothing is waited for and the 429 is returned" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER="" FAKE_BODY_RETRY=null
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 1 ]
    [ "$(requests_to /api/memories/search)" -eq 1 ]
    [ -z "$(waits)" ]
}

@test "claude-code: a Retry-After that is an HTTP date, not seconds, is not slept on" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER="Wed, 21 Oct 2026 07:28:00 GMT" FAKE_BODY_RETRY=null
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 1 ]
    [ "$(requests_to /api/memories/search)" -eq 1 ]
    [ -z "$(waits)" ]
}

@test "claude-code: a wait longer than the default cap is not waited at all; the 429 is returned at once" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=600
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 1 ]
    [ "$(requests_to /api/memories/search)" -eq 1 ]
    [ -z "$(waits)" ]
}

@test "claude-code: a caller with a short budget lowers the cap (MMRY_RETRY_AFTER_MAX) and a longer wait is not taken" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=3 MMRY_RETRY_AFTER_MAX=2
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 1 ]
    [ "$(requests_to /api/memories/search)" -eq 1 ]
    [ -z "$(waits)" ]
}

@test "claude-code: a wait at exactly the cap is taken" {
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=2 MMRY_RETRY_AFTER_MAX=2
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 0 ]
    [ "$(waits)" = "2" ]
}

@test "claude-code: a save refused with 429 is sent again with the same method, path and body" {
    export FAKE_429_MATCH="/api/memories" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=1
    client
    run _mmry_request POST "/api/memories" '{"topic":"rate-limit-34828","content":"same body"}'
    [ "$status" -eq 0 ]
    [ "$(grep -c '^POST http://fake.invalid/api/memories {"topic":"rate-limit-34828","content":"same body"}$' "$REQLOG")" -eq 2 ]
}

@test "claude-code: a 500 is not retried and nothing is waited for (only a 429 is)" {
    client
    run _mmry_request GET "/api/unknown-path"
    [ "$status" -eq 1 ]
    [ "$(requests_to /api/unknown-path)" -eq 1 ]
    [ -z "$(waits)" ]
}

# ---------------------------------------------------------------------------------------------
# Codex: mcp-server.sh, a tool call whose handler meets a 429
# ---------------------------------------------------------------------------------------------

codex_env() {
    export MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome"
    unset MMRY_CONFIG_FILE CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
}
mcp() { run bash -c 'printf "%s\n" "$@" | bash "$0"' "$SERVER" "$@"; }
answer() { printf '%s\n' "$output" | jq -c --argjson i "$1" 'select(.id == $i)'; }
SEARCH='{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"memory_search","arguments":{"query":"refund","scope":"backend"}}}'

@test "codex: memory_search refused once with Retry-After 2 waits 2 seconds, retries once and answers the match" {
    codex_env
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=2
    mcp "$SEARCH"
    [ "$(requests_to /api/memories/search)" -eq 2 ]
    [ "$(waits)" = "2" ]
    [ "$(answer 20 | jq -r '.result.isError // false')" = "false" ]
    [[ "$(answer 20 | jq -r '.result.content[0].text')" == *"Refund Handling"* ]]
}

@test "codex: memory_search refused every time is retried once only and answered as an error" {
    codex_env
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=50 FAKE_RETRY_AFTER=1
    mcp "$SEARCH"
    [ "$(requests_to /api/memories/search)" -eq 2 ]
    [ "$(waits | wc -l | tr -d ' ')" -eq 1 ]
    [ "$(answer 20 | jq -r '.result.isError')" = "true" ]
}

@test "codex: a wait longer than the cap is not taken by the tool either" {
    codex_env
    export FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1 FAKE_RETRY_AFTER=600
    mcp "$SEARCH"
    [ "$(requests_to /api/memories/search)" -eq 1 ]
    [ -z "$(waits)" ]
}
