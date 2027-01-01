#!/usr/bin/env bats
# mcp-server-long-answers.bats - Codex always gets an answer, however long it is (#32349, LT-4).
#
# Windows refuses a command line over about 32,000 characters. The Codex server handed an answer's text
# to jq as an argument, so for 50 ordinary memories jq never started, an empty line went out, and Codex
# waited for ever. Linux and macOS allow far more, so there these tests put a jq on the PATH that
# refuses long arguments as Windows does; on Windows the real jq is the test.

load '../helpers/test-helper'

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    mkdir -p "$BIN" "$TEST_TMPDIR/codexhome"
    REAL_JQ="$(command -v jq)"
    export REAL_JQ JQ_FAULT="$TEST_TMPDIR/jq-fault" BODY_FILE="$TEST_TMPDIR/body.json" SENT="$TEST_TMPDIR/sent.json"
    printf '[]' > "$BODY_FILE"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
out=""; url=""; prev=""; body=""
for arg in "$@"; do
    case "$prev" in -o) out="$arg" ;; --data-binary) body="${arg#@}" ;; esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
code=200
case "$url" in
    */api/memories/process*) cat "$body" > "$SENT"; printf '{"message":"Memory sent to MMRY AI for processing.","stored":1}' > "$out"; code=202 ;;
    */api/memories/search*|*/api/memories/startup*) cat "$BODY_FILE" > "$out" ;;
    *) printf '[]' > "$out" ;;
esac
printf '%s' "$code"
FAKECURL
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH"
    export MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    unset MMRY_CONFIG_FILE MMRY_JQ CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID
    HANDLERS="$PLUGIN_ROOT/hooks-handlers"
    case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) stand_in_jq ;; esac
}

# A jq that starts only with a command line Windows would accept. While $JQ_FAULT holds a text, a call
# with that text in its arguments fails, as a jq that could not start does; "once:" in front of the text
# ends the fault after one call.
stand_in_jq() {
    cat > "$BIN/jq" <<'JQ'
#!/usr/bin/env bash
all="$*"
if (( ${#all} > 32000 )); then echo "jq: Argument list too long" >&2; exit 126; fi
if [[ -s "$JQ_FAULT" ]]; then
    fault="$(< "$JQ_FAULT")"
    if [[ "$all" == *"${fault#once:}"* ]]; then
        [[ "$fault" != once:* ]] || : > "$JQ_FAULT"
        exit 126
    fi
fi
exec "$REAL_JQ" "$@"
JQ
    chmod +x "$BIN/jq"
}

# $1 memories of at least $2 characters each, as the service answers them.
memories() {
    local text='He said \"the key is in C:\\loft\" and left a caf\u00e9 note 😀. ' long="" i
    while (( ${#long} < $2 * 6 / 5 )); do long+="$text"; done   # a fifth more, for the escapes
    {
        printf '['
        for (( i = 1; i <= $1; i++ )); do
            (( i == 1 )) || printf ','
            printf '{"id":%d,"memoryTier":"Operational","scope":"backend","topic":"Loft %d","content":"%s"}' "$i" "$i" "$long"
        done
        printf ']'
    } > "$BODY_FILE"
}

mcp() { run bash -c 'printf "%s\n" "$@" | bash "$0" 2>"$TEST_TMPDIR/stderr"' "${SERVER:-$HANDLERS/mcp-server.sh}" "$@"; }
call() { printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s,"_meta":{"sessionId":"conv-A"}}}' "$1" "$2" "$3"; }
PING='{"jsonrpc":"2.0","id":99,"method":"ping"}'
answer() { printf '%s\n' "$output" | jq -c --argjson i "$1" 'select(.id == $i)'; }
text_of() { answer "$1" | jq -r '.result.content[0].text' | tr -d '\r'; }

# A copy of the server whose search handler prints exactly the bytes of $TEST_TMPDIR/said.
server_that_says() {
    mkdir -p "$TEST_TMPDIR/plug/.claude-plugin"
    cp -R "$HANDLERS" "$TEST_TMPDIR/plug/hooks-handlers"
    cp "$PLUGIN_ROOT/.claude-plugin/plugin.json" "$TEST_TMPDIR/plug/.claude-plugin/"
    printf '#!/usr/bin/env bash\ncat "%s"\n' "$TEST_TMPDIR/said" > "$TEST_TMPDIR/plug/hooks-handlers/search-memories.sh"
    SERVER="$TEST_TMPDIR/plug/hooks-handlers/mcp-server.sh"
}

search_is_answered_in_full() {
    memories 50 "$1"
    local want
    want="$(CODEX_SESSION_ID=conv-A CODEX_THREAD_ID=conv-A bash "$HANDLERS/search-memories.sh" --ids loft 2>&1 </dev/null | tr -d '\r')"
    (( ${#want} > 50 * $1 )) || { echo "the handler itself printed only ${#want} characters"; return 1; }
    mcp "$(call 7 memory_search '{"query":"loft"}')" "$PING"
    [ -n "$(answer 7)" ] || { echo "no answer to the search"; cat "$TEST_TMPDIR/stderr"; return 1; }
    [ "$(answer 7 | jq -r '.result.isError' | tr -d '\r')" = "false" ]
    [ "$(text_of 7)" = "$want" ] || { echo "the answer is not what the handler printed"; return 1; }
    [ -n "$(answer 99)" ]
}

@test "32349: 50 memories of 1,000 characters reach Codex whole by memory_search, and the next call is answered" {
    search_is_answered_in_full 1000
}

@test "32349: 50 memories of 3,000 characters reach Codex whole by memory_search, and the next call is answered" {
    search_is_answered_in_full 3000
}

@test "32349: memory_load answers with 50 memories of 1,000 and of 3,000 characters, and its file holds them" {
    local n file
    for n in 1000 3000; do
        memories 50 "$n"
        mcp "$(call 7 memory_load '{}')" "$PING"
        [[ "$(text_of 7)" == *"MMRY AI loaded 50 memories. Read them now: "* ]] || { echo "$n: $output"; return 1; }
        [ -n "$(answer 99)" ]
        file="$(text_of 7)"; file="${file#*Read them now: }"; file="${file%%$'\n'*}"
        [ "$(grep -c '^topic: Loft ' "$file")" -eq 50 ] || { echo "$n: $file"; return 1; }
    done
}

@test "32349: an answer longer than Windows allows as an argument, whatever its bytes, arrives byte for byte" {
    server_that_says
    # CR LF, a lone CR, Ctrl-Z (the end of a file to a Windows program reading text), other control
    # characters, backslashes, quotes, an ampersand, an emoji, and bytes that are not UTF-8.
    local pad; printf -v pad '%*s' 40000 ''
    printf "$pad"'a\\n"q"\\\r\nb\rc\032d\001\033\013\t&\360\237\230\200\377e\303\n\n\n' > "$TEST_TMPDIR/said"
    mcp "$(call 7 memory_search '{"query":"loft"}')"
    local want='  a\\n\"q\"\\\r\nb\rc\u001ad\u0001\u001b\u000b\t&😀'$'\xef\xbf\xbd''e'$'\xef\xbf\xbd''"'
    printf '%s\n' "$output" | LC_ALL=C grep -qF -- "$want" || { printf '%s\n' "$output" | od -c | head -30; return 1; }
}

@test "32349: every control character in an answer arrives, and a minus sign is left alone" {
    server_that_says
    local n
    for (( n = 1; n < 32; n++ )); do printf "\\$(printf '%03o' "$n")"; done > "$TEST_TMPDIR/said"
    printf ' - \177.' >> "$TEST_TMPDIR/said"
    mcp "$(call 7 memory_search '{"query":"loft"}')"
    [ "$(answer 7 | jq -c '.result.content[0].text | explode' | tr -d '\r')" = "[$(seq -s, 1 31 | sed 's/,$//'),32,45,32,127,46]" ] || { echo "$output"; return 1; }
}

@test "32349: one line of 50,000 characters of more than one byte loses none of them, wherever a read ends" {
    server_that_says
    local pad
    for pad in "" x xx; do
        { printf '%s' "$pad"; printf '%50000s' '' | sed 's/ /あ/g'; } > "$TEST_TMPDIR/said"
        mcp "$(call 7 memory_search '{"query":"loft"}')"
        answer 7 | jq -j '.result.content[0].text' > "$TEST_TMPDIR/got"
        cmp "$TEST_TMPDIR/said" "$TEST_TMPDIR/got" || { echo "changed with ${#pad} in front"; return 1; }
    done
}

@test "32349: a handler that prints nothing is still answered" {
    server_that_says
    : > "$TEST_TMPDIR/said"
    mcp "$(call 7 memory_search '{"query":"loft"}')"
    [ "$(text_of 7)" = "(no output, exit status 0)" ]
}

@test "32349: a method name longer than Windows allows as an argument gets its error" {
    local long; long="$(printf '%40000s' '' | tr ' ' m)"
    mcp "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"$long\"}" "$PING"
    [ "$(answer 7 | jq -r '.error.message' | tr -d '\r')" = "Method not found: $long" ]
    [ -n "$(answer 99)" ]
}

@test "32349: when jq cannot build the answer, Codex gets an error for that call, and the next call works" {
    stand_in_jq
    memories 2 100
    printf 'once:isError' > "$JQ_FAULT"
    mcp "$(call 7 memory_search '{"query":"loft"}')" "$(call 8 memory_search '{"query":"loft"}')"
    [ "$(answer 7 | jq -c '[.jsonrpc, .error.code, .error.message]' | tr -d '\r')" = '["2.0",-32603,"(no output, exit status 126)"]' ] || { echo "$output"; return 1; }
    [[ "$(text_of 8)" == "Found 2 memories:"* ]] || { echo "$output"; return 1; }
}

@test "32349: when jq cannot build a result or an error, Codex still gets an error for that call" {
    stand_in_jq
    local words request
    for words in 'result:' 'error:{'; do
        [[ "$words" == result: ]] && request='{"jsonrpc":"2.0","id":"a-7","method":"ping"}' || request='{"jsonrpc":"2.0","id":"a-7","method":"nope"}'
        printf 'once:%s' "$words" > "$JQ_FAULT"
        mcp "$request" "$PING"
        [ "$(printf '%s\n' "$output" | jq -r 'select(.id == "a-7") | .error.code' | tr -d '\r')" = "-32603" ] || { echo "$words: $output"; return 1; }
        [ -n "$(answer 99)" ]
    done
}

@test "32349: when jq cannot even read the request, the error carries the request's own id" {
    stand_in_jq
    printf 'once:has_id' > "$JQ_FAULT"
    mcp "$(call 7 memory_search '{"query":"loft"}')" "$PING"
    [ "$(answer 7 | jq -r '.error.code' | tr -d '\r')" = "-32700" ] || { echo "$output"; return 1; }
    [ -n "$(answer 99)" ]
}

@test "32349: a memory of 8,000 characters is saved through the server, every character of it" {
    local long i; long=""
    for (( i = 0; i < 1000; i++ )); do long+='caf\u00e9 "'; long="${long%\"}\\\" "; done
    mcp "$(call 7 memory_save "{\"content\":\"$long end\"}")" "$PING"
    [[ "$(text_of 7)" == "Memory sent to MMRY AI for processing."* ]] || { echo "$output"; return 1; }
    [ "$(jq -r '.context | length' < "$SENT" | tr -d '\r')" -eq "$(printf '"%s end"' "$long" | jq length | tr -d '\r')" ]
    [[ "$(jq -r .context < "$SENT")" == *" end"* ]]
}

@test "32349: a list of tools longer than Windows allows as an argument is still listed" {
    server_that_says
    local long; long="$(printf '%10000s' '' | tr ' ' t)"
    sed "s/\"title\": \"Save a memory\"/\"title\": \"$long\"/" "$SERVER" > "$SERVER.long"
    SERVER="$SERVER.long"
    mcp '{"jsonrpc":"2.0","id":7,"method":"tools/list"}' "$PING"
    [ "$(answer 7 | jq -r '.result.tools[0].title' | tr -d '\r')" = "$long" ] || { printf '%s\n' "${output:0:300}"; return 1; }
    [ -n "$(answer 99)" ]
}

# Runs the function $1 of the handler $2 in a bash of its own, where bats traces nothing, with the
# timing code on stdin. ms_of COMMAND leaves its milliseconds in $ms.
timed() {
    {
        sed -n "/^ *$1() {/,/^ *}\$/p" "$HANDLERS/$2"
        printf '%s\n' 'ms_of() { local TIMEFORMAT=%3R t; t="$( { time "$@" >/dev/null 2>&1; } 2>&1 )"; t="${t//[!0-9]/}"; ms=$((10#$t)); }'
        cat
    } > "$TEST_TMPDIR/timed.sh"
    run bash "$TEST_TMPDIR/timed.sh"
    echo "$output"
    [ "$status" -eq 0 ]
}

@test "32349: one control character in each memory hardly slows an answer" {
    timed _mcp_json_v mcp-server.sh <<'T'
memory="$(printf '%3990s' '' | tr ' ' a)"; plain=""; coloured=""
for (( i = 0; i < 50; i++ )); do plain+="$memory"$'\n'; coloured+="$memory"$'\033\n'; done
ms_of _mcp_json_v "$plain"; without=$ms
ms_of _mcp_json_v "$coloured"
echo "without $without ms, with $ms ms"
(( ms <= 3 * without + 300 )) || exit 1
T
}

@test "32349: the Codex start counts a large set of memories quickly on any bash" {
    timed _mmry_count_tier session-start.sh <<'T'
one="{\"id\":1,\"memoryTier\":\"Operational\",\"content\":\"$(printf '%2000s' '' | sed 's/    /say \\"/g')\"},"
# One replacement over the whole set is quickest on a new bash, and takes minutes on the Mac's 3.2.
if (( BASH_VERSINFO[0] < 4 )); then n=20; else n=1000; fi
MMRY_RESPONSE="["; for (( i = 0; i < n; i++ )); do MMRY_RESPONSE+="$one"; done
_mmry_count_tier; echo "counted $count of $n"
(( count == n )) || exit 1
ms_of _mmry_count_tier; took=$ms
if (( BASH_VERSINFO[0] < 4 )); then echo "$took ms"; (( took <= 5000 )); exit; fi
one_line() { local LC_ALL=C; local r="${MMRY_RESPONSE//\"memoryTier\":/}"; }
ms_of one_line; echo "$took ms, one line $ms ms"
(( took <= 2 * ms + 300 )) || exit 1
T
}
