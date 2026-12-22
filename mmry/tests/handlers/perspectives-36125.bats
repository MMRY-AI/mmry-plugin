#!/usr/bin/env bats
# perspectives-36125.bats - Perspectives on recall and on request, in Claude Code (#36125).
#
# The API (#36124) adds "perspectives": {"label":"Perspectives","synthesis":"..."} to a recalled
# memory when it has a current synthesis, leaves the key out when it has none, and never sends it on a
# Foundation memory. GET /api/memories/{id}/perspectives gives the full reflections: 200 with ready
# true or false, and 404 with an EMPTY body for any memory the caller cannot read.
#
# What is proved here, against the fake curl in helpers/mock-curl.sh:
#   - search (J-005), the session-start load (J-011) and the on-request reload print the labelled
#     synthesis beside a non-Foundation memory when the answer carries one, and exactly today's output
#     when it does not;
#   - the every-prompt Foundation output (J-016) and the before-shortening Foundation output are byte
#     for byte the same with Perspectives on and off, even if a Foundation memory were to carry one;
#   - the details script prints the reflections, the not-ready sentence, and the plugin's own refusal
#     for a 404, and asks for nothing when the id is not a memory id.

load '../helpers/test-helper'
load '../helpers/mock-config'
load '../helpers/foundation-set'

SYN="One possibility is to plan ahead."

setup() {
    setup_mock_curl
    create_test_config "http://localhost:5291" "test-api-key" "apikey"
    export HOME="$TEST_TMPDIR/fakehome"
    mkdir -p "$HOME/.claude/mmry/hooks-handlers" "$HOME/.claude/mmry/setup"
    export MMRY_NO_SELF_UPDATE=1 MMRY_FOUNDATION_REFRESH_SECONDS=0
    DETAILS="$PLUGIN_ROOT/hooks-handlers/memory-perspectives.sh"
}

# The account's memories, as mock-curl.sh serves them from mock-moments.json. $1: off (no field),
# on (the Operational memory carries a synthesis, as the API sends it), or defect (the Foundation
# memory carries one too, which the API never sends; the plugin must still show none for it).
_account() {
    local p=',"perspectives":{"label":"Perspectives","synthesis":"'"$SYN"'"}' f="" o=""
    case "$1" in
        on) o="$p" ;;
        defect) o="$p"; f=',"perspectives":{"label":"Perspectives","synthesis":"Never shown for Foundation."}' ;;
    esac
    printf '[{"id":11,"topic":"Values","content":"Clarity first.","memoryTier":"Foundation","scope":"global","category":"Fact","moments":["conversation-start","every-message","reload","before-shortening"]%s},{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global","category":"Fact"%s}]' "$f" "$o" \
        > "$TEST_TMPDIR/mock-moments.json"
}

# A negated command part-way through a bats test cannot fail it, so absence is asserted with this.
_absent() { if grep -q "$@"; then echo "found: $*"; return 1; fi; }

# The memory file a load wrote, without its first line (the heading names the account).
_loaded_body() { tail -n +2 "$(fnd_memories_file "$1")" | tr -d '\r'; }

# Today's memory file body for the two memories (plugin 2.24.0, before #36125).
TODAY_LOAD=$'\nid: 11\ntopic: Values\ncontent: Clarity first.\nmemoryTier: Foundation\nscope: global\ncategory: Fact\n---\nid: 12\ntopic: Deploy day\ncontent: We deploy on Tuesdays.\nmemoryTier: Operational\nscope: global\ncategory: Fact\n---'

# ---------------------------------------------------------------------------------------------
# The fake answers (R48): each route a proof below relies on is seen to answer before it is trusted.
# ---------------------------------------------------------------------------------------------

@test "36125 canary: the fake serves the details route, its override, the account fixture, and refuses an unknown route" {
    local out
    out="$(curl -s -o "$TEST_TMPDIR/o1" -w '%{http_code}' "http://localhost:5291/api/memories/12/perspectives")"
    [ "$out" = 200 ]; grep -q '"ready":true' "$TEST_TMPDIR/o1"
    echo 404 > "$TEST_TMPDIR/mock-override-perspectives-code"
    out="$(curl -s -o "$TEST_TMPDIR/o2" -w '%{http_code}' "http://localhost:5291/api/memories/12/perspectives")"
    [ "$out" = 404 ]; [ ! -s "$TEST_TMPDIR/o2" ]
    _account on
    out="$(curl -s -o "$TEST_TMPDIR/o3" -w '%{http_code}' "http://localhost:5291/api/memories/startup?foundationMoment=conversation-start")"
    [ "$out" = 200 ]; grep -q "$SYN" "$TEST_TMPDIR/o3"
    out="$(curl -s -o "$TEST_TMPDIR/o4" -w '%{http_code}' "http://localhost:5291/api/nothing-here")"
    [ "$out" = 500 ]
}

# ---------------------------------------------------------------------------------------------
# J-005 search
# ---------------------------------------------------------------------------------------------

SEARCH_OFF='[{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global","category":"Fact"},{"id":11,"topic":"Values","content":"Clarity first.","memoryTier":"Foundation","scope":"global","category":"Fact"}]'
TODAY_SEARCH=$'Found 2 memories:\n\nOperational | global | Deploy day\n  We deploy on Tuesdays.\n---\nFoundation | global | Values\n  Clarity first.\n---'

@test "36125 J-005: search prints exactly today's output when no synthesis comes back" {
    export MOCK_CURL_RESPONSE="$SEARCH_OFF"
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "deploy day"
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | tr -d '\r')" = "$TODAY_SEARCH" ] || { echo "$output"; return 1; }
}

@test "36125 J-005: search prints the synthesis, labelled Perspectives, under the original of a non-Foundation memory" {
    export MOCK_CURL_RESPONSE='[{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global","category":"Fact","perspectives":{"label":"Perspectives","synthesis":"'"$SYN"'"}},{"id":11,"topic":"Values","content":"Clarity first.","memoryTier":"Foundation","scope":"global","category":"Fact","perspectives":{"label":"Perspectives","synthesis":"Never shown for Foundation."}}]'
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "deploy day"
    [ "$status" -eq 0 ]
    local want=$'Found 2 memories:\n\nOperational | global | Deploy day\n  We deploy on Tuesdays.\n  Perspectives: '"$SYN"$'\n---\nFoundation | global | Values\n  Clarity first.\n---'
    [ "$(printf '%s' "$output" | tr -d '\r')" = "$want" ] || { echo "$output"; return 1; }
}

@test "36125 J-005: with --ids the synthesis line sits in the same place" {
    export MOCK_CURL_RESPONSE='[{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global","perspectives":{"label":"Perspectives","synthesis":"'"$SYN"'"}}]'
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" --ids "deploy"
    [ "$status" -eq 0 ]
    [[ "$(printf '%s' "$output" | tr -d '\r')" == *$'\nid 12 | Operational | global | Deploy day\n  We deploy on Tuesdays.\n  Perspectives: '"$SYN"$'\n---' ]] || { echo "$output"; return 1; }
}

@test "36125 J-005: a null, empty, blank or malformed synthesis gives the original alone" {
    local v
    for v in '"perspectives":null' '"perspectives":{"label":"Perspectives","synthesis":null}' \
             '"perspectives":{"label":"Perspectives","synthesis":""}' '"perspectives":{"label":"Perspectives","synthesis":"   "}' \
             '"perspectives":"text"' '"perspectives":{"label":"Perspectives","synthesis":7}'; do
        export MOCK_CURL_RESPONSE='[{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global",'"$v"'}]'
        run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "deploy"
        [ "$status" -eq 0 ]
        [ "$(printf '%s' "$output" | tr -d '\r')" = $'Found 1 memories:\n\nOperational | global | Deploy day\n  We deploy on Tuesdays.\n---' ] || { echo "[$v] $output"; return 1; }
    done
}

@test "36125 J-005: control characters in a synthesis become spaces, so it cannot break the line or the terminal" {
    export MOCK_CURL_RESPONSE='[{"id":12,"topic":"T","content":"C","memoryTier":"Operational","scope":"global","perspectives":{"label":"Perspectives","synthesis":" Plan\nahead\u001b[31m now\u009b. "}}]'
    run bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "t"
    [ "$status" -eq 0 ]
    [[ "$(printf '%s' "$output" | tr -d '\r')" == *$'\n  Perspectives: Plan ahead [31m now .\n---' ]] || { printf '%s' "$output" | od -c | tail -5; return 1; }
}

@test "36125 J-005: search asks for nothing more when Perspectives are on (no added wait)" {
    export MOCK_CURL_RESPONSE="$SEARCH_OFF"
    bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "deploy" >/dev/null
    local off; off="$(grep -c . "$TEST_TMPDIR/curl-log.txt")"
    : > "$TEST_TMPDIR/curl-log.txt"
    export MOCK_CURL_RESPONSE='[{"id":12,"topic":"T","content":"C","memoryTier":"Operational","scope":"global","perspectives":{"label":"Perspectives","synthesis":"S"}}]'
    bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" "deploy" >/dev/null
    [ "$(grep -c . "$TEST_TMPDIR/curl-log.txt")" -eq "$off" ]
    _absent "/perspectives" "$TEST_TMPDIR/curl-log.txt"
}

# ---------------------------------------------------------------------------------------------
# J-011 the session-start load, and the on-request reload
# ---------------------------------------------------------------------------------------------

@test "36125 J-011: the session-start load writes exactly today's memory file when no synthesis comes back" {
    _account off
    export CLAUDE_SESSION_ID="p-off"
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"MMRY AI loaded 2 memories"* ]] || { echo "$output"; return 1; }
    [ "$(_loaded_body p-off)" = "$TODAY_LOAD" ] || { _loaded_body p-off; return 1; }
}

@test "36125 J-011: the session-start load writes the synthesis, labelled Perspectives, beside a non-Foundation memory only" {
    _account defect
    export CLAUDE_SESSION_ID="p-on"
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"MMRY AI loaded 2 memories"* ]] || { echo "$output"; return 1; }
    local want="${TODAY_LOAD%---}Perspectives: ${SYN}"$'\n---'
    [ "$(_loaded_body p-on)" = "$want" ] || { _loaded_body p-on; return 1; }
    _absent 'perspectives:' "$(fnd_memories_file p-on)"
    _absent 'Never shown for Foundation' "$(fnd_memories_file p-on)"
}

@test "36125 J-011: the on-request reload writes the synthesis the same way, and today's file without one" {
    export CLAUDE_SESSION_ID="p-reload"
    _account on
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh" --reload
    [ "$status" -eq 0 ]
    [ "$(_loaded_body p-reload)" = "${TODAY_LOAD%---}Perspectives: ${SYN}"$'\n---' ] || { _loaded_body p-reload; return 1; }
    _account off
    run bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh" --reload
    [ "$status" -eq 0 ]
    [ "$(_loaded_body p-reload)" = "$TODAY_LOAD" ] || { _loaded_body p-reload; return 1; }
}

@test "36125 J-011: the load makes the same requests with Perspectives on and off (no added wait)" {
    _account off
    CLAUDE_SESSION_ID="p-req1" bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh" >/dev/null 2>&1
    local off_urls; off_urls="$(awk '{print $1, $2}' "$TEST_TMPDIR/curl-log.txt" | sed 's/p-req1/SID/g')"
    : > "$TEST_TMPDIR/curl-log.txt"
    _account on
    CLAUDE_SESSION_ID="p-req1" bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh" >/dev/null 2>&1
    local on_urls; on_urls="$(awk '{print $1, $2}' "$TEST_TMPDIR/curl-log.txt" | sed 's/p-req1/SID/g')"
    [ -n "$off_urls" ]
    [ "$on_urls" = "$off_urls" ] || { echo "off: $off_urls"; echo "on: $on_urls"; return 1; }
    [[ "$on_urls" != */perspectives* ]]
}

# ---------------------------------------------------------------------------------------------
# J-016 the every-prompt Foundation output, and the before-shortening one
# ---------------------------------------------------------------------------------------------

# Load as Claude Code does, then fire every per-prompt part and the before-shortening hook, and keep
# their exact bytes in $TEST_TMPDIR/foundation-$1.out.
_foundation_bytes() {
    local variant="$1" k out="$TEST_TMPDIR/foundation-$1.out"
    _account "$variant"
    : > "$out"
    # Each variant in a temp folder of its own, so no set, marker or record of an earlier variant is
    # read in place of the one this variant's load writes.
    local TMPDIR="$TEST_TMPDIR/v-$variant" MMRY_TMPDIR="$TEST_TMPDIR/v-$variant"
    mkdir -p "$TMPDIR"; export TMPDIR MMRY_TMPDIR
    printf '{"session_id":"fnd-sid","hook_event_name":"SessionStart","source":"startup"}' \
        | CLAUDE_SESSION_ID="fnd-sid" bash "$PLUGIN_ROOT/hooks-handlers/session-start.sh" >/dev/null 2>&1
    for k in 1 2 3 4 5 6; do
        printf '{"session_id":"fnd-sid","hook_event_name":"UserPromptSubmit","prompt":"hi"}' \
            | CLAUDE_SESSION_ID="fnd-sid" bash "$PLUGIN_ROOT/hooks-handlers/userpromptsubmit-foundation.sh" --part "$k" >> "$out" 2>/dev/null
        printf '\n[part %s end]\n' "$k" >> "$out"
    done
    printf '{"session_id":"fnd-sid","hook_event_name":"PreCompact","trigger":"auto"}' \
        | CLAUDE_SESSION_ID="fnd-sid" bash "$PLUGIN_ROOT/hooks-handlers/precompact-foundation.sh" >> "$out" 2>/dev/null
    printf '\n[precompact end]\n' >> "$out"
}

@test "36125 J-016: the every-prompt and before-shortening Foundation output is byte-identical with Perspectives on and off" {
    _foundation_bytes off
    _foundation_bytes on
    _foundation_bytes defect
    # The proof is only worth something if the Foundation memory was really delivered.
    grep -q 'Clarity first' "$TEST_TMPDIR/foundation-off.out" || { cat "$TEST_TMPDIR/foundation-off.out"; return 1; }
    cmp "$TEST_TMPDIR/foundation-off.out" "$TEST_TMPDIR/foundation-on.out"
    cmp "$TEST_TMPDIR/foundation-off.out" "$TEST_TMPDIR/foundation-defect.out"
    _absent -i 'perspectives\|plan ahead\|Never shown' "$TEST_TMPDIR/foundation-defect.out"
}

# ---------------------------------------------------------------------------------------------
# The details command (new journey: read a memory's Perspectives in Claude Code)
# ---------------------------------------------------------------------------------------------

DETAILS_READY=$'Perspectives: One possibility is to plan ahead.\n\nReflections:\nTeacher | Hope\n  First reflection.\n---\nCoach | Doubt\n  Second reflection.\n---'
NOT_READY="No Perspectives are ready for this memory yet."
BAD_ID="To see Perspectives, enter the memory ID as a positive whole number."
REFUSAL="No memory with that ID is available to you. Describe what you remember, and your assistant can search the memories you can read."

@test "36125 details: prints the synthesis and every reflection with its position and mindset" {
    run bash "$DETAILS" 12
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | tr -d '\r')" = "$DETAILS_READY" ] || { echo "$output"; return 1; }
    grep -q '^GET http://localhost:5291/api/memories/12/perspectives' "$TEST_TMPDIR/curl-log.txt"
    [ "$(grep -c . "$TEST_TMPDIR/curl-log.txt")" -eq 1 ]
}

@test "36125 details: not ready prints the server's sentence, and the same sentence when the server sent none" {
    echo 200 > "$TEST_TMPDIR/mock-override-perspectives-code"
    printf '%s' '{"memoryId":12,"ready":false,"label":"Perspectives","synthesis":null,"reflections":[],"generatedAt":null,"message":"No Perspectives are ready for this memory yet."}' > "$TEST_TMPDIR/mock-override-perspectives-body"
    run bash "$DETAILS" 12
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | tr -d '\r')" = "$NOT_READY" ] || { echo "$output"; return 1; }
    printf '%s' '{"memoryId":12,"ready":false,"synthesis":null,"reflections":[],"message":null}' > "$TEST_TMPDIR/mock-override-perspectives-body"
    run bash "$DETAILS" 12
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | tr -d '\r')" = "$NOT_READY" ] || { echo "$output"; return 1; }
}

@test "36125 details: a 404 with an empty body gives the plugin's own refusal sentence and nothing else" {
    echo 404 > "$TEST_TMPDIR/mock-override-perspectives-code"
    run bash "$DETAILS" 999
    [ "$status" -eq 1 ]
    [ "$(printf '%s' "$output" | tr -d '\r')" = "$REFUSAL" ] || { echo "$output"; return 1; }
}

@test "36125 details: a 404 with any body gives the same sentence, so no body text reaches the person" {
    echo 404 > "$TEST_TMPDIR/mock-override-perspectives-code"
    printf '%s' '{"error":"Resource not found","detail":"memory 999 belongs to another account"}' > "$TEST_TMPDIR/mock-override-perspectives-body"
    run bash "$DETAILS" 999
    [ "$status" -eq 1 ]
    [ "$(printf '%s' "$output" | tr -d '\r')" = "$REFUSAL" ] || { echo "$output"; return 1; }
}

@test "36125 details: an id that is not a positive whole number is refused and nothing is asked" {
    local id
    for id in "" abc 0 -3 "12;ls" "1 2" 12a; do
        run bash "$DETAILS" "$id"
        [ "$status" -eq 1 ] || { echo "[$id] status $status"; return 1; }
        [ "$(printf '%s' "$output" | tr -d '\r')" = "$BAD_ID" ] || { echo "[$id] $output"; return 1; }
    done
    [ ! -s "$TEST_TMPDIR/curl-log.txt" ]
}

@test "36125 details: other failures keep the client's own wording (401 re-authenticate, 500 the error)" {
    echo 401 > "$TEST_TMPDIR/mock-override-perspectives-code"
    run bash "$DETAILS" 12
    [ "$status" -eq 1 ]; [[ "$output" == *"invalid or expired"* ]] || { echo "$output"; return 1; }
    echo 500 > "$TEST_TMPDIR/mock-override-perspectives-code"
    printf '%s' '{"error":"boom"}' > "$TEST_TMPDIR/mock-override-perspectives-body"
    run bash "$DETAILS" 12
    [ "$status" -eq 1 ]; [[ "$output" == *"Error (HTTP 500)"* ]] || { echo "$output"; return 1; }
}

@test "36125 details: control characters in the server's text become spaces" {
    echo 200 > "$TEST_TMPDIR/mock-override-perspectives-code"
    printf '%s' '{"memoryId":12,"ready":true,"synthesis":"S\u001b]0;x\u0007 y","reflections":[{"position":"P\nQ","mindset":"M","text":"line one\nline two\u009b"}],"message":null}' > "$TEST_TMPDIR/mock-override-perspectives-body"
    run bash "$DETAILS" 12
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | tr -d '\r')" = $'Perspectives: S ]0;x y\n\nReflections:\nP Q | M\n  line one line two\n---' ] || { printf '%s' "$output" | od -c | head; return 1; }
}
