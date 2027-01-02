#!/usr/bin/env bats
# mcp-server-setup-35419.bats - a Codex save and search refused while a new account's setup is still
# being finished show the service's approved sentence (#35419).
#
# Kept out of mcp-server.bats, which past 64000 bytes would hang bats on Windows
# (structural/test-file-size.bats). The harness is the one mcp-server.bats uses. The same two in
# Claude Code are in signup-setup-refusal-35419.bats.

load '../helpers/test-helper'

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    mkdir -p "$BIN" "$TEST_TMPDIR/codexhome" "$TEST_TMPDIR/proj"
    export REQLOG="$TEST_TMPDIR/requests.log"
    : > "$REQLOG"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI. Logs "METHOD URL BODY" per request; answers every one 402 with FAKE_402_BODY.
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
code=402; resp="$FAKE_402_BODY"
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

@test "35419 codex: a save and a search refused while the account is being set up show the approved sentence" {
    local setting_up="We're still setting up your MMRY AI account, so we couldn't complete this request yet. Try it again shortly. If you keep seeing this message, email info@mmryai.com."
    export FAKE_402_BODY="{\"error\":\"${setting_up}\",\"code\":\"account_setup_unfinished\"}"
    mcp "$(call 3541 memory_save '{"content":"We chose UPC as the key."}' '{"sessionId":"conv-A"}')" \
        "$(call 3542 memory_search '{"query":"refund"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3541)" = "true" ] || { echo "save: $(text_of 3541)"; return 1; }
    [[ "$(text_of 3541)" == *"$setting_up"* ]] || { echo "save: $(text_of 3541)"; return 1; }
    [[ "$(text_of 3541)" != *"Memory sent to MMRY AI"* && "$(text_of 3541)" != *"Stored"* && "$(text_of 3541)" != *'{"error"'* ]] || { echo "save: $(text_of 3541)"; return 1; }
    [[ "$(text_of 3542)" == *"$setting_up"* ]] || { echo "search: $(text_of 3542)"; return 1; }
    [[ "$(text_of 3542)" != *"Credits exhausted"* && "$(text_of 3542)" != *'{"error"'* ]] || { echo "search: $(text_of 3542)"; return 1; }
}
