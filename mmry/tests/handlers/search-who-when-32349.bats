#!/usr/bin/env bats
# =============================================================================================
# #32349: A SEARCH SAYS WHO SAVED EACH MEMORY, WHEN, AND HOW THE REQUEST WAS READ.
#
# Found live on 2027-01-01: "What is Tamsin working on today" brought back exactly Tamsin's two memories of
# the day, and Claude told the person it could not tell, because the script printed neither her name nor the
# time. With the API stubbed this file proves, in Claude Code's form, in the --ids form and through the tool
# server Codex uses:
#
#   W1  the search asks with explain=true, and prints each note on its own line under the count.
#   W2  a memory with savedByName says who and when, with the assistant's name between them when it has one.
#   W3  an array, which is what an older service answers, prints byte for byte what 2.27.1 printed.
#   W4  nothing in a name or a note can break a line; zero memories still print the notes.
# =============================================================================================

load '../helpers/test-helper'
load '../helpers/mock-config'

SEARCH() { printf '%s' "$PLUGIN_ROOT/hooks-handlers/search-memories.sh"; }
# jq on a Windows host ends each line with CR LF; the format under test is the text, so compare without CR.
_lf() { output="${output//$'\r'/}"; }

setup() {
    setup_mock_curl
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    rm -f "$TEST_TMPDIR/curl-log.txt"
    export MOCK_CURL_HTTP_CODE=200
}

NOTE='Everything in this answer was saved by Tamsin Okoro between January 1, 2027 12:00 AM and January 2, 2027 12:00 AM (America/Los_Angeles).'
# $1 = more keys for the memory, with their leading comma.
_memory() { printf '{"id":41,"memoryTier":"Operational","category":"Fact","scope":"yard","topic":"Crane","content":"The crane is rented.","createdDate":"2027-01-01T11:30:43.805"%s}' "$1"; }
# $1 = the memories, $2 = the notes, both as JSON without their brackets.
_explained() { export MOCK_CURL_RESPONSE="{\"memories\":[$1],\"notes\":[$2]}"; }
_ask() { run bash "$(SEARCH)" "$@"; _lf; [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }; }
_is() { [ "$output" = "$1" ] || { printf 'wanted:\n%s\ngot:\n%s\n' "$1" "$output"; return 1; }; }

@test "32349 W1: the search asks the service to explain, beside the words and the scope" {
    _explained "" ""
    _ask "what is Tamsin working on today" "yard"
    grep -q '/api/memories/search?q=what%20is%20Tamsin%20working%20on%20today&scope=yard&explain=true' "$TEST_TMPDIR/curl-log.txt" || { cat "$TEST_TMPDIR/curl-log.txt"; return 1; }
}

@test "32349 W1 W2: the count, each note on its own line, then who saved the memory and when" {
    _explained "$(_memory ',"savedByName":"Tamsin Okoro"')" "\"2 people match.\",\"$NOTE\""
    _ask "x"
    _is "Found 1 memories:
2 people match.
$NOTE

Operational | yard | Crane | saved by Tamsin Okoro, 2027-01-01 11:30 UTC
  The crane is rented.
---"
    _ask --ids "x"
    [[ "$output" == *$'\nid 41 | Operational | yard | Crane | saved by Tamsin Okoro, 2027-01-01 11:30 UTC\n  The crane is rented.\n---' ]] || { echo "$output"; return 1; }
}

@test "32349 W2: the assistant's name stands between the person and the time" {
    _explained "$(_memory ',"savedByName":"Tamsin Okoro","agentName":"Codex"')" ""
    _ask "x"
    _is "Found 1 memories:

Operational | yard | Crane | saved by Tamsin Okoro with Codex, 2027-01-01 11:30 UTC
  The crane is rented.
---"
}

@test "32349 W2: a memory with no savedByName prints as it always did, beside one that has it" {
    local extra
    for extra in '' ',"savedByName":null' ',"savedByName":""' ',"savedByName":"  "' ',"savedByName":7'; do
        _explained "$(_memory "$extra"),$(_memory ',"savedByName":"Tamsin Okoro"'),$(_memory ',"agentName":"Codex"')" ""
        _ask "x"
        _is "Found 3 memories:

Operational | yard | Crane
  The crane is rented.
---
Operational | yard | Crane | saved by Tamsin Okoro, 2027-01-01 11:30 UTC
  The crane is rented.
---
Operational | yard | Crane | saved by Codex
  The crane is rented.
---" || { echo "with [$extra]"; return 1; }
    done
}

@test "32349 W2: a date that is no date is left out and the name stays" {
    local date
    for date in null '""' '"yesterday"' 5; do
        _explained "{\"id\":1,\"memoryTier\":\"Operational\",\"scope\":\"yard\",\"topic\":\"Crane\",\"content\":\"c\",\"savedByName\":\"Tamsin Okoro\",\"createdDate\":$date}" ""
        _ask "x"
        [[ "$output" == *$'\nOperational | yard | Crane | saved by Tamsin Okoro\n  c\n---' ]] || { echo "[$date] $output"; return 1; }
    done
}

# What 2.27.1 printed for these two memories, byte for byte, CR included where jq writes one.
OLD='[{"id":41,"memoryTier":"Operational","category":"Fact","scope":"backend","topic":"Refund Handling","content":"Refund through the API.","createdDate":"2027-01-01T11:30:43.805","agentName":"Billing Agent"},{"id":42,"memoryTier":"Strategic","category":"Fact","scope":"yard","topic":"Crane","content":"Two\nlines","createdDate":"2027-01-01T11:30:43.805","agentName":null,"perspectives":{"label":"Perspectives","synthesis":"Rent it."}}]'

@test "32349 W3: an older service's array prints exactly what 2.27.1 printed, in both forms" {
    export MOCK_CURL_RESPONSE="$OLD"
    _ask "x"
    _is "Found 2 memories:

Operational | backend | Refund Handling | saved by Billing Agent
  Refund through the API.
---
Strategic | yard | Crane
  Two
lines
  Perspectives: Rent it.
---"
    _ask --ids "x"
    _is "Found 2 memories:

id 41 | Operational | backend | Refund Handling | saved by Billing Agent
  Refund through the API.
---
id 42 | Strategic | yard | Crane
  Two
lines
  Perspectives: Rent it.
---"
}

@test "32349 W3: the same memories inside an object with no notes print the same bytes as the array" {
    export MOCK_CURL_RESPONSE="$OLD"
    bash "$(SEARCH)" --ids "x" > "$TEST_TMPDIR/array.out"
    export MOCK_CURL_RESPONSE="{\"memories\":$OLD,\"notes\":[]}"
    bash "$(SEARCH)" --ids "x" > "$TEST_TMPDIR/object.out"
    [ -s "$TEST_TMPDIR/array.out" ]
    cmp "$TEST_TMPDIR/array.out" "$TEST_TMPDIR/object.out"
}

@test "32349 W4: zero memories still print the notes, and an empty array prints what it did" {
    _explained "" "\"No memories you can see match this request.\""
    _ask "x"
    _is "Found 0 memories:
No memories you can see match this request."
    export MOCK_CURL_RESPONSE='[]'
    _ask "x"
    _is "Found 0 memories:"
}

@test "32349 W4: quotes, backslashes, accents, emoji, line breaks and 200 characters stay on one line" {
    local long; long="$(printf 'n%.0s' $(seq 1 200))"
    local sent shown i=0
    sent=('Ann \"Bo\" O'"'"'Neil' 'A\\nB $(id) `id` %s' 'José Müller-Łoś' 'Ann 🦀 Bo' 'Ann\r\nFound 9 memories:\u001b[31m\tBo\u0000' "$long")
    shown=('Ann "Bo" O'"'"'Neil' 'A\nB $(id) `id` %s' 'José Müller-Łoś' 'Ann 🦀 Bo' 'Ann Found 9 memories: [31m Bo' "$long")
    for i in "${!sent[@]}"; do
        _explained "$(_memory ",\"savedByName\":\"${sent[$i]}\",\"agentName\":\"${sent[$i]}\"")" "\"${sent[$i]}\""
        _ask "x"
        _is "Found 1 memories:
${shown[$i]}

Operational | yard | Crane | saved by ${shown[$i]} with ${shown[$i]}, 2027-01-01 11:30 UTC
  The crane is rented.
---" || { echo "case $i"; return 1; }
    done
}

@test "32349 W4: notes that are no text are left out and never stop the answer" {
    local notes
    for notes in '{"memories":[],"notes":[null,7,"",{"a":1},"One."]}' '{"memories":[],"notes":"One."}' '{"memories":[]}' '{"memories":null,"notes":null}'; do
        export MOCK_CURL_RESPONSE="$notes"
        _ask "x"
        case "$notes" in *'[null'*) _is $'Found 0 memories:\nOne.' ;; *) _is "Found 0 memories:" ;; esac || { echo "$notes"; return 1; }
    done
}

@test "32349: with no jq the search says so, as before" {
    MMRY_JQ="" run bash -c "sed 's/^if \[\[ -z \"\${MMRY_JQ:-}\" \]\]/MMRY_JQ=; &/' '$(SEARCH)' > '$PLUGIN_ROOT/hooks-handlers/.nojq-$$.sh'; bash '$PLUGIN_ROOT/hooks-handlers/.nojq-$$.sh' x; s=\$?; rm -f '$PLUGIN_ROOT/hooks-handlers/.nojq-$$.sh'; exit \$s"
    [ "$status" -eq 1 ]
    [[ "$output" == *jq* && "$output" != *"Found"* ]] || { echo "$output"; return 1; }
}

@test "32349: Codex's memory_search answers the same lines" {
    _explained "$(_memory ',"savedByName":"Tamsin Okoro"')" "\"$NOTE\""
    local got
    got="$(printf '%s\n' '{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"memory_search","arguments":{"query":"what is Tamsin working on today"}}}' \
        | env MMRY_HOST=codex bash "$PLUGIN_ROOT/hooks-handlers/mcp-server.sh" 2>/dev/null | jq -r 'select(.id == 20) | .result.content[0].text' | tr -d '\r')"
    [[ "$got" == *"Found 1 memories:
$NOTE

id 41 | Operational | yard | Crane | saved by Tamsin Okoro, 2027-01-01 11:30 UTC
  The crane is rented."* ]] || { echo "$got"; return 1; }
}

@test "32349: search, the skill and Codex's tool say to pass the request with the name and the time" {
    local file
    for file in commands/search.md skills/memory-system/SKILL.md skills-codex/memory-system/SKILL.md hooks-handlers/mcp-server.sh; do
        # The tool's text is inside a shell string, where an apostrophe is written '"'"'.
        tr -d '\r' < "$PLUGIN_ROOT/$file" | sed "s/'\"'\"'/'/g" | grep -qF "Pass the request in the user's own words, with any person, time or kind of memory they name." || { echo "missing in $file"; return 1; }
    done
}
