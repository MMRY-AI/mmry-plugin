#!/usr/bin/env bats
# rate-limit-session-34828.bats - the client names its session, and a hook's wait fits its budget
# (#34828, requirements 3 and 5; DD-219 points 1 and 6).
#
# THE SESSION HEADER. The service's first limit is per session (DD-219): a runaway session is refused
# before it touches its person's allowance, while the person's other sessions carry on. The service can
# only tell sessions apart if the client says which one it is, so every request sends
#   X-MMRY-Session: <the session id>
# taken from the plugin's own mmry_session_id (lib-host.sh): on Codex, CODEX_SESSION_ID wins over an
# inherited Claude variable; elsewhere CLAUDE_SESSION_ID, then CLAUDE_CODE_SESSION_ID. With no session
# id, no header. An id holding anything outside A-Z a-z 0-9 . _ - (a space, a colon, a line break) or
# longer than 128 characters is not sent at all, so nothing can be smuggled into the request's headers.
# The header names the conversation only: it is neither a credential nor content.
#
# THE HOOK'S CAP. formation-check.sh works to a deadline inside its registered budget (#31746), and
# _fc_limit_request sets the request's limits from the time left. Since #34828 the client may wait on a
# 429's Retry-After and send the request once more, so _fc_limit_request also sets MMRY_RETRY_AFTER_MAX
# so that the wait and BOTH requests fit before the deadline:
#   MMRY_RETRY_AFTER_MAX + 2 x MMRY_HTTP_MAX_TIME <= the seconds left
# and to 0 (wait for nothing) when they cannot. Like the two limits beside it, it is not exported. The
# idle poller, which has no budget, leaves it unset (the client's default).
#
# Written for #34828 light phase 2 before the client change: the header and cap tests are red on plugin
# 4f8a318; the guard tests (no id, an unsafe id, not exported, no budget) are green there and must be seen
# red against a client that sends an unsafe id or a hook that exports the cap.

load '../helpers/test-helper'

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    mkdir -p "$BIN" "$TEST_TMPDIR/codexhome"
    export REQLOG="$TEST_TMPDIR/requests.log" SLEEPLOG="$TEST_TMPDIR/sleeps.log"
    export COUNT_FILE="$TEST_TMPDIR/count-429"
    : > "$REQLOG"; : > "$SLEEPLOG"
    REAL_SLEEP="$(command -v sleep)"
    export REAL_SLEEP

    cat > "$BIN/sleep" <<'FAKESLEEP'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SLEEPLOG"
case "$1" in ''|*[!0-9.]*) exit 0 ;; esac
if [[ "${1%%.*}" -ge 90 ]]; then exec "$REAL_SLEEP" "$@"; fi
exit 0
FAKESLEEP
    chmod +x "$BIN/sleep"

    # A fake MMRY AI that logs, per request, the URL and the X-MMRY-Session header ("none" if absent),
    # and refuses the first FAKE_429_TIMES requests matching FAKE_429_MATCH with Retry-After 1.
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
out=""; hdr=""; url=""; method="GET"; prev=""; session="none"; sessions=0
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -D|--dump-header) hdr="$arg" ;;
        -X) method="$arg" ;;
        -H) case "$arg" in [Xx]-[Mm][Mm][Rr][Yy]-[Ss]ession:*) session="${arg#*:}"; session="${session# }"; sessions=$((sessions + 1)) ;; esac ;;
    esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s %s session=%s headers=%s\n' "$method" "$url" "$session" "$sessions" >> "$REQLOG"

code=200; resp='{}'
case "$method $url" in
    "GET "*/api/memories/search*) resp='[{"id":41,"memoryTier":"Operational","scope":"backend","topic":"Refund Handling","content":"Refund through the API."}]' ;;
    "GET "*/api/memories*) resp='[]' ;;
esac
headers="HTTP/1.1 200 OK"$'\r\n'
if [[ -n "${FAKE_429_MATCH:-}" && "$url" == *"$FAKE_429_MATCH"* ]]; then
    n=$(( $(cat "$COUNT_FILE" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$COUNT_FILE"
    if (( n <= ${FAKE_429_TIMES:-0} )); then
        code=429; resp='{"error":"Too many requests","retryAfterSeconds":1}'
        headers="HTTP/1.1 429 Too Many Requests"$'\r\n'"Retry-After: 1"$'\r\n'
    fi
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
    unset MMRY_HOST MMRY_RETRY_AFTER_MAX FAKE_429_MATCH FAKE_429_TIMES
    unset CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID CODEX_SESSION_ID CODEX_THREAD_ID
}

client() { source "$PLUGIN_ROOT/hooks-handlers/mmry-client.sh"; }
# The X-MMRY-Session values sent for a URL fragment, one per request.
sessions_to() { grep -- "$1" "$REQLOG" | sed -E 's/.* session=(.*) headers=.*/\1/'; }

# ---------------------------------------------------------------------------------------------
# Claude Code: mmry-client.sh _mmry_request
# ---------------------------------------------------------------------------------------------

@test "S1 claude-code: a request carries X-MMRY-Session with the session id" {
    export CLAUDE_CODE_SESSION_ID="cc-sess-34828"
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 0 ]
    [ "$(sessions_to /api/memories/search)" = "cc-sess-34828" ]
}

@test "S2 claude-code: CLAUDE_SESSION_ID is preferred, as mmry_session_id prefers it, and the header is sent once" {
    export CLAUDE_SESSION_ID="explicit-1" CLAUDE_CODE_SESSION_ID="cc-sess-34828"
    client
    _mmry_request GET "/api/memories/search?q=refund" || true
    [ "$(sessions_to /api/memories/search)" = "explicit-1" ]
    grep -q 'headers=1$' "$REQLOG"
}

@test "S3 claude-code: with no session id there is no X-MMRY-Session header (guard)" {
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 0 ]
    [ "$(sessions_to /api/memories/search)" = "none" ]
}

@test "S4 claude-code: an id with a space, a colon or a line break is never sent (guard)" {
    client
    for bad in "two words" "a:b" $'line\nX-Other: 1'; do
        : > "$REQLOG"
        CLAUDE_CODE_SESSION_ID="$bad" _mmry_request GET "/api/memories/search?q=refund" || true
        [ "$(sessions_to /api/memories/search)" = "none" ]
        ! grep -q 'X-Other' "$REQLOG"
    done
}

@test "S5 claude-code: an id longer than 128 characters is never sent (guard)" {
    export CLAUDE_CODE_SESSION_ID="$(printf 'a%.0s' $(seq 1 129))"
    client
    _mmry_request GET "/api/memories/search?q=refund" || true
    [ "$(sessions_to /api/memories/search)" = "none" ]
}

@test "S6 claude-code: the retry after a 429 names the same session as the first request" {
    export CLAUDE_CODE_SESSION_ID="cc-sess-34828" FAKE_429_MATCH="/api/memories/search" FAKE_429_TIMES=1
    client
    run _mmry_request GET "/api/memories/search?q=refund"
    [ "$status" -eq 0 ]
    [ "$(sessions_to /api/memories/search | tr '\n' ' ')" = "cc-sess-34828 cc-sess-34828 " ]
}

# ---------------------------------------------------------------------------------------------
# Codex: mcp-server.sh, a tool call
# ---------------------------------------------------------------------------------------------

codex_env() {
    export MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome"
    unset MMRY_CONFIG_FILE
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
}
mcp() { run bash -c 'printf "%s\n" "$@" | bash "$0"' "$SERVER" "$@"; }
SEARCH='{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"memory_search","arguments":{"query":"refund","scope":"backend"}}}'

# Codex names the conversation on every tools/call as params._meta.sessionId, and mcp-server.sh hands
# it to the handler as CODEX_SESSION_ID; a variable inherited by the server process is deliberately not
# used, because one server serves several conversations (mcp-server.sh, WHICH CONVERSATION A CALL
# BELONGS TO). So the session the header names is the call's own.
SEARCH_META='{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"memory_search","arguments":{"query":"refund","scope":"backend"},"_meta":{"sessionId":"codex-sess-34828"}}}'

@test "S7 codex: a tool call carries X-MMRY-Session with the call's own sessionId (CODEX_SESSION_ID to the handler)" {
    codex_env
    mcp "$SEARCH_META"
    [ "$(sessions_to /api/memories/search)" = "codex-sess-34828" ]
}

@test "S8 codex: the call's sessionId wins over session ids inherited from the launching shell" {
    codex_env
    export CODEX_SESSION_ID="inherited-codex" CLAUDE_SESSION_ID="inherited-claude" CLAUDE_CODE_SESSION_ID="inherited-cc"
    mcp "$SEARCH_META"
    [ "$(sessions_to /api/memories/search)" = "codex-sess-34828" ]
}

# ---------------------------------------------------------------------------------------------
# formation-check.sh: the wait and both requests fit inside the hook's deadline
# ---------------------------------------------------------------------------------------------

# Runs formation-check.sh's own _fc_limit_request, taken from the file, with a budget, a request limit
# and SECONDS already spent, and prints "left max_time cap exported".
fc_limits() {
    local budget="$1" request="$2" spent="$3"
    bash -c '
        # No brace in the sed addresses: macOS (BSD) sed rejects "{" there (CI run 46252231320, F1 to F4).
        # "^_fc_limit_request()" at column 0 is only the definition; every call is indented.
        eval "$(sed -n "/^_fc_limit_request()/,/^[}]/p" "$0")"
        declare -F _fc_limit_request >/dev/null || { echo "no _fc_limit_request in formation-check.sh"; exit 3; }
        _fc_budget=$1; _fc_reserve=4; _fc_request=$2; _fc_deadline=$(( _fc_budget - _fc_reserve ))
        unset MMRY_RETRY_AFTER_MAX
        SECONDS=$3
        if _fc_limit_request; then
            exported=no; [[ "$(declare -p MMRY_RETRY_AFTER_MAX 2>/dev/null)" == "declare -x"* ]] && exported=yes
            echo "$(( _fc_deadline - $3 )) ${MMRY_HTTP_MAX_TIME:-unset} ${MMRY_RETRY_AFTER_MAX:-unset} $exported"
        else
            echo "declined"
        fi
    ' "$PLUGIN_ROOT/hooks-handlers/formation-check.sh" "$budget" "$request" "$spent"
}

@test "F1 formation-check: the tool check's cap fits a wait and two requests before the deadline" {
    for spent in 0 1 2 3 4 5 6 7 8 9 10; do
        out="$(fc_limits 15 3 "$spent")"
        [[ "$out" == "declined" ]] && continue
        read -r left max cap exported <<< "$out"
        [[ "$cap" =~ ^[0-9]+$ ]] || { echo "spent $spent: MMRY_RETRY_AFTER_MAX is '$cap', not a number"; false; }
        (( cap + 2 * max <= left )) || (( cap == 0 )) || { echo "spent $spent: cap $cap + 2 x $max > $left"; false; }
    done
    # At the start the tool check has 11 seconds and a 3-second request: a real wait must fit.
    read -r left max cap exported <<< "$(fc_limits 15 3 0)"
    (( cap >= 1 )) || { echo "fresh tool check: cap $cap, so a 429 would never be waited on"; false; }
}

@test "F2 formation-check: the prompt check's cap is 0 whenever a wait and two requests do not fit" {
    out="$(fc_limits 15 6 0)"      # 11 seconds left, two 6-second requests do not fit
    read -r left max cap exported <<< "$out"
    [[ "$cap" =~ ^[0-9]+$ ]] || return 1
    (( cap + 2 * max <= left )) || [ "$cap" = "0" ]
    out="$(fc_limits 15 6 8)"      # 3 seconds left: one request, no wait
    read -r left max cap exported <<< "$out"
    [ "$cap" = "0" ]
}

@test "F3 formation-check: the cap is not exported, so nothing the check starts inherits it (guard)" {
    out="$(fc_limits 15 3 0)"
    read -r left max cap exported <<< "$out"
    [ "$exported" = "no" ]
}

@test "F4 formation-check: the idle poller, with no budget, leaves the client's default cap (guard)" {
    out="$(fc_limits 0 0 0)"
    read -r left max cap exported <<< "$out"
    [ "$cap" = "unset" ]
}
