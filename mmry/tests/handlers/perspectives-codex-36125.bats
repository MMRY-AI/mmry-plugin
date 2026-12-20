#!/usr/bin/env bats
# perspectives-codex-36125.bats - Perspectives on recall and on request, on Codex (#36125).
#
# Codex has no typed commands. Its customer reaches MMRY through the plugin's tool server
# (mcp-server.sh): memory_search (J-005@codex), memory_load (J-011@codex, on request) and the new
# memory_perspectives (the new details journey on Codex). The session start and the every-prompt
# Foundation hook run through codex-hook.sh, the real Codex entry point (J-011@codex, J-016@codex).
# The API is helpers/mock-curl.sh, whose answers perspectives-36125.bats proves with its canary.

load '../helpers/test-helper'
load '../helpers/mock-config'
load '../helpers/foundation-set'

SYN="One possibility is to plan ahead."
REFUSAL="No Perspectives can be shown: no memory with that id is available to you. It may never have existed, may have been forgotten, or may not be one you can see. Name the memory by what it says, and your assistant can find its id."

setup() {
    setup_mock_curl
    export HOME="$TEST_TMPDIR/fakehome"
    mkdir -p "$HOME"
    CX="$TEST_TMPDIR/codexhome"
    mkdir -p "$CX" "$TEST_TMPDIR/proj"
    printf '{"apiUrl":"http://localhost:5291","authMethod":"apikey","apiKey":"test-api-key-12345","foundationRefreshSeconds":0}' > "$CX/mmry-config.json"
    export MMRY_NO_SELF_UPDATE=1 MMRY_FOUNDATION_REFRESH_SECONDS=0
    unset MMRY_CONFIG_FILE MMRY_HOST CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
}

_account() {
    local p=',"perspectives":{"label":"Perspectives","synthesis":"'"$SYN"'"}' f="" o=""
    case "$1" in
        on) o="$p" ;;
        defect) o="$p"; f=',"perspectives":{"label":"Perspectives","synthesis":"Never shown for Foundation."}' ;;
    esac
    printf '[{"id":11,"topic":"Values","content":"Clarity first.","memoryTier":"Foundation","scope":"global","category":"Fact","moments":["conversation-start","every-message","reload","before-shortening"]%s},{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global","category":"Fact"%s}]' "$f" "$o" \
        > "$TEST_TMPDIR/mock-moments.json"
}

_absent() { if grep -q "$@"; then echo "found: $*"; return 1; fi; }

# The tool server, as Codex runs it: one JSON-RPC line per argument, answers in $output.
mcp() {
    run env MMRY_HOST=codex CODEX_HOME="$CX" bash -c 'printf "%s\n" "$@" | bash "$0"' "$SERVER" "$@"
}
call() {
    printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s,"_meta":{"sessionId":"cx-thread-1"}}}' "$1" "$2" "$3"
}
answer() { printf '%s\n' "$output" | jq -c --argjson i "$1" 'select(.id == $i)'; }
text_of() { answer "$1" | jq -r '.result.content[0].text' | tr -d '\r'; }
is_error() { answer "$1" | jq -r '.result.isError'; }

TODAY_SEARCH=$'Found 1 memories:\n\nid 12 | Operational | global | Deploy day\n  We deploy on Tuesdays.\n---'

# ---------------------------------------------------------------------------------------------
# memory_perspectives, the details tool
# ---------------------------------------------------------------------------------------------

@test "36125 codex: tools/list offers memory_perspectives, read-only, taking one whole-number id" {
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    local t; t="$(answer 2 | jq -c '.result.tools[] | select(.name == "memory_perspectives")')"
    [ -n "$t" ] || { echo "$output" | head -c 600; return 1; }
    [ "$(jq -r '.inputSchema.properties.id.type' <<<"$t")" = integer ]
    [ "$(jq -c '.inputSchema.required' <<<"$t")" = '["id"]' ]
    [ "$(jq -c '.annotations | [.readOnlyHint, .destructiveHint, .idempotentHint, .openWorldHint]' <<<"$t")" = '[true,false,true,false]' ]
    [[ "$(jq -r '.description' <<<"$t")" == *Perspectives* ]]
}

@test "36125 codex: memory_perspectives prints the synthesis and every reflection, as the script does" {
    mcp "$(call 3 memory_perspectives '{"id":12}')"
    [ "$(is_error 3)" = false ]
    [ "$(text_of 3)" = $'Perspectives: One possibility is to plan ahead.\n\nReflections:\nTeacher | Hope\n  First reflection.\n---\nCoach | Doubt\n  Second reflection.\n---' ] || { text_of 3; return 1; }
    grep -q '^GET http://localhost:5291/api/memories/12/perspectives' "$TEST_TMPDIR/curl-log.txt"
}

@test "36125 codex: memory_perspectives says when none are ready, and it is not an error" {
    echo 200 > "$TEST_TMPDIR/mock-override-perspectives-code"
    printf '%s' '{"memoryId":12,"ready":false,"label":"Perspectives","synthesis":null,"reflections":[],"generatedAt":null,"message":"No Perspectives are ready for this memory yet."}' > "$TEST_TMPDIR/mock-override-perspectives-body"
    mcp "$(call 4 memory_perspectives '{"id":12}')"
    [ "$(is_error 4)" = false ]
    [ "$(text_of 4)" = "No Perspectives are ready for this memory yet." ] || { text_of 4; return 1; }
}

@test "36125 codex: memory_perspectives for a memory the person cannot read is the refusal sentence, as an error" {
    echo 404 > "$TEST_TMPDIR/mock-override-perspectives-code"
    mcp "$(call 5 memory_perspectives '{"id":999}')"
    [ "$(is_error 5)" = true ]
    [ "$(text_of 5)" = "$REFUSAL" ] || { text_of 5; return 1; }
}

@test "36125 codex: memory_perspectives refuses a missing or bad id and asks nothing" {
    local a n=10
    for a in '{}' '{"id":"abc"}' '{"id":0}' '{"id":1.5}' '{"id":"12; ls"}'; do
        n=$((n + 1))
        mcp "$(call "$n" memory_perspectives "$a")"
        [ "$(is_error "$n")" = true ] || { echo "[$a] $(answer "$n")"; return 1; }
        [[ "$(text_of "$n")" == "Nothing was done:"* ]] || { echo "[$a] $(text_of "$n")"; return 1; }
    done
    [ ! -s "$TEST_TMPDIR/curl-log.txt" ]
}

# ---------------------------------------------------------------------------------------------
# J-005@codex memory_search
# ---------------------------------------------------------------------------------------------

@test "36125 J-005 codex: memory_search prints exactly today's text when no synthesis comes back" {
    export MOCK_CURL_RESPONSE='[{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global","category":"Fact"}]'
    mcp "$(call 20 memory_search '{"query":"deploy day"}')"
    [ "$(text_of 20)" = "$TODAY_SEARCH" ] || { text_of 20; return 1; }
}

@test "36125 J-005 codex: memory_search prints the labelled synthesis under a non-Foundation memory only" {
    export MOCK_CURL_RESPONSE='[{"id":12,"topic":"Deploy day","content":"We deploy on Tuesdays.","memoryTier":"Operational","scope":"global","perspectives":{"label":"Perspectives","synthesis":"'"$SYN"'"}},{"id":11,"topic":"Values","content":"Clarity first.","memoryTier":"Foundation","scope":"global","perspectives":{"label":"Perspectives","synthesis":"Never shown for Foundation."}}]'
    mcp "$(call 21 memory_search '{"query":"deploy day"}')"
    [ "$(text_of 21)" = $'Found 2 memories:\n\nid 12 | Operational | global | Deploy day\n  We deploy on Tuesdays.\n  Perspectives: '"$SYN"$'\n---\nid 11 | Foundation | global | Values\n  Clarity first.\n---' ] || { text_of 21; return 1; }
}

# ---------------------------------------------------------------------------------------------
# J-011@codex: the session start through codex-hook.sh, and memory_load on request
# ---------------------------------------------------------------------------------------------

# The memory file a load named in its answer ("Read them now: PATH").
_named_file() { local p="${1##*Read them now: }"; p="${p%%\"*}"; p="${p%%$'\n'*}"; printf '%s' "$p"; }

_codex_start() {
    printf '{"session_id":"%s","hook_event_name":"SessionStart","source":"startup","cwd":"%s"}' "$1" "$TEST_TMPDIR/proj" \
        | env CODEX_HOME="$CX" bash "$PLUGIN_ROOT/hooks-handlers/codex-hook.sh" session-start 2>/dev/null
}

@test "36125 J-011 codex: the session start writes the labelled synthesis beside a non-Foundation memory, and today's file without one" {
    local out f
    _account defect
    out="$(_codex_start cx-on)"
    f="$(_named_file "$out")"
    [ -f "$f" ] || { echo "no file named: $out"; return 1; }
    grep -qx "Perspectives: $SYN" "$f" || { cat "$f"; return 1; }
    _absent 'Never shown for Foundation' "$f"
    _absent 'perspectives:' "$f"
    _account off
    out="$(_codex_start cx-off)"
    f="$(_named_file "$out")"
    [ -f "$f" ] || { echo "no file named: $out"; return 1; }
    [ "$(tail -n +2 "$f" | tr -d '\r')" = $'\nid: 11\ntopic: Values\ncontent: Clarity first.\nmemoryTier: Foundation\nscope: global\ncategory: Fact\n---\nid: 12\ntopic: Deploy day\ncontent: We deploy on Tuesdays.\nmemoryTier: Operational\nscope: global\ncategory: Fact\n---' ] || { cat "$f"; return 1; }
}

@test "36125 J-011 codex: memory_load on request writes the labelled synthesis into the file it names" {
    _account on
    mcp "$(call 30 memory_load "{\"working_dir\":\"$TEST_TMPDIR/proj\"}")"
    [ "$(is_error 30)" = false ] || { text_of 30; return 1; }
    local f; f="$(_named_file "$(text_of 30)")"
    [ -f "$f" ] || { echo "no file named: $(text_of 30)"; return 1; }
    grep -qx "Perspectives: $SYN" "$f" || { cat "$f"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# J-016@codex: the every-prompt Foundation output through codex-hook.sh
# ---------------------------------------------------------------------------------------------

_codex_foundation_bytes() {
    local variant="$1" k out="$TEST_TMPDIR/cx-foundation-$1.out"
    local TMPDIR="$TEST_TMPDIR/cxv-$variant" MMRY_TMPDIR="$TEST_TMPDIR/cxv-$variant"
    mkdir -p "$TMPDIR"; export TMPDIR MMRY_TMPDIR
    _account "$variant"
    : > "$out"
    _codex_start cx-fnd >/dev/null
    for k in 1 2 3 4 5 6; do
        printf '{"session_id":"cx-fnd","turn_id":"t1","transcript_path":null,"cwd":"%s","hook_event_name":"UserPromptSubmit","model":"m","permission_mode":"default","prompt":"hi"}' "$TEST_TMPDIR/proj" \
            | env CODEX_HOME="$CX" bash "$PLUGIN_ROOT/hooks-handlers/codex-hook.sh" userpromptsubmit-foundation --part "$k" >> "$out" 2>/dev/null
        printf '\n[part %s end]\n' "$k" >> "$out"
    done
}

@test "36125 J-016 codex: the every-prompt Foundation output is byte-identical with Perspectives on and off" {
    _codex_foundation_bytes off
    _codex_foundation_bytes on
    _codex_foundation_bytes defect
    grep -q 'Clarity first' "$TEST_TMPDIR/cx-foundation-off.out" || { cat "$TEST_TMPDIR/cx-foundation-off.out"; return 1; }
    cmp "$TEST_TMPDIR/cx-foundation-off.out" "$TEST_TMPDIR/cx-foundation-on.out"
    cmp "$TEST_TMPDIR/cx-foundation-off.out" "$TEST_TMPDIR/cx-foundation-defect.out"
    _absent -i 'perspectives\|plan ahead\|Never shown' "$TEST_TMPDIR/cx-foundation-defect.out"
}
