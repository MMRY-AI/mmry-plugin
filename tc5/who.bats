
_who_ref() { # sid, extra JSON item, file with its wanted bytes: a set over six parts
    local w i id copy
    w="$(printf 'r%.0s' $(seq 1 7900))"
    { printf '['; for i in 1 2 3 4 5 6 7 8; do printf '{"memoryTier":"Foundation","topic":"R%s","content":"%s"},' "$i" "$w"; done
      cat "$2"; printf ']'; } > "$TEST_TMPDIR/resp.json"
    { for i in 1 2 3 4 5 6 7 8; do printf -- '- R%s: %s\n' "$i" "$w"; done; cat "$3"; } > "$TEST_TMPDIR/want.bin"
    bash -c 'source "$1/hooks-handlers/mmry-client.sh" >/dev/null 2>&1; mmry_write_foundation_cache "$(cat "$2")" "$3"' _ "$PLUGIN_ROOT" "$TEST_TMPDIR/resp.json" "$SET" || { echo "the writer failed"; return 1; }
    _prompt "$1"
    grep -q 'too large to show here' "$TEST_TMPDIR/prompt.json" || { echo "not by reference: $(cut -c1-260 "$TEST_TMPDIR/prompt.json")"; return 1; }
    id="$(fnd_set_record "$SET")"; id="${id##*cksum=}"; id="${id%% *}"; copy="$(fnd_byref_file "$1")"
    { cat "$TEST_TMPDIR/want.bin"; printf '\n\nEND OF FOUNDATION SET %s\n' "$id"; } | cmp - "$copy"
}
_who_parts() { # sid, words per memory, extra JSON, wanted: a set that is shown
    local w i; w="$(printf 'w%.0s' $(seq 1 "$2"))"
    export MOCK_CURL_HTTP_CODE=200 MOCK_CURL_RESPONSE="[$(for i in 1 2 3; do printf '{"memoryTier":"Foundation","topic":"D%s","content":"%s"},' "$i" "$w"; done)$(cat "$3")]"
    { for i in 1 2 3; do printf -- '- D%s: %s\n' "$i" "$w"; done; cat "$4"; } > "$TEST_TMPDIR/want.bin"
    _start "$1"; _prompt "$1"; echo "parts: $(grep -c additionalContext "$TEST_TMPDIR/prompt.json")"
    _received "$TEST_TMPDIR/got.bin"; cmp "$TEST_TMPDIR/want.bin" "$TEST_TMPDIR/got.bin"
}
_item() { printf "{\"memoryTier\":\"Foundation\",\"topic\":\"X\",\"content\":\"$1\"}" > "$TEST_TMPDIR/item"; printf -- "- X: $2\n" > "$TEST_TMPDIR/wantx"; }
@test "WHO ref 1: accents and emoji, no NUL" { _item 'caf\303\251 na\303\257ve \360\237\230\200 \346\227\245\346\234\254' 'caf\303\251 na\303\257ve \360\237\230\200 \346\227\245\346\234\254'; _who_ref w1 "$TEST_TMPDIR/item" "$TEST_TMPDIR/wantx"; }
@test "WHO ref 2: the letter U+00FF" { _item 'a\303\277b' 'a\303\277b'; _who_ref w2 "$TEST_TMPDIR/item" "$TEST_TMPDIR/wantx"; }
@test "WHO ref 3: a raw 0xFF byte in the answer" { _item 'a\377b' 'a\357\277\275b'; _who_ref w3 "$TEST_TMPDIR/item" "$TEST_TMPDIR/wantx"; }
@test "WHO ref 4: a NUL" { _item 'a\\u0000b' 'a\000b'; _who_ref w4 "$TEST_TMPDIR/item" "$TEST_TMPDIR/wantx"; }
@test "WHO parts 1: one part, accents, emoji and a NUL" { _item 'caf\303\251 \360\237\230\200\\u0000z' 'caf\303\251 \360\237\230\200\000z'; _who_parts p1 50 "$TEST_TMPDIR/item" "$TEST_TMPDIR/wantx"; }
@test "WHO parts 2: several parts, accents, emoji and a NUL" { _item 'caf\303\251 \360\237\230\200\\u0000z' 'caf\303\251 \360\237\230\200\000z'; _who_parts p2 6000 "$TEST_TMPDIR/item" "$TEST_TMPDIR/wantx"; }
