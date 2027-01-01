#!/usr/bin/env bats
# search-wording-35664.bats - pins the cleared wording for search by meaning, word for word
# (#35664; cmo-mmry, 2026-12-21, copy-search-cleared.md section E). Each line of each cleared text
# must be a part of a line of its file, and the word-only wording it replaces must be gone. Plugin
# 2.27.0 shipped with this wording held out, because the service shipped with search by meaning off; 2.27.1
# puts it back (plans/MMRY/v1.45/35664/wording-to-put-back.md) and is published once it is on.

load '../helpers/test-helper'

# $1 file under the plugin root, then one fixed string per line of the cleared text.
_has() {
    local file="$PLUGIN_ROOT/$1" line
    shift
    for line in "$@"; do
        tr -d '\r' < "$file" | grep -qF -- "$line" || { echo "missing in $file: $line"; return 1; }
    done
}

_lacks() {
    local file="$PLUGIN_ROOT/$1" line
    shift
    for line in "$@"; do
        if tr -d '\r' < "$file" | grep -qF -- "$line"; then echo "still in $file: $line"; return 1; fi
    done
}

# The description the tool server answers for memory_search, and for its query argument.
_memory_search() {
    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' \
        | env MMRY_HOST=codex bash "$PLUGIN_ROOT/hooks-handlers/mcp-server.sh" 2>/dev/null \
        | jq -r "select(.id == 1) | .result.tools[] | select(.name == \"memory_search\") | $1" | tr -d '\r'
}

@test "35664 E1: the search script header" {
    _has hooks-handlers/search-memories.sh \
        '# search-memories.sh: Search memories by meaning and by their words.' \
        '# Usage: bash search-memories.sh [--ids] <QUERY> [SCOPE]' \
        '#' \
        '# QUERY is a question or a few words, up to 200 characters.'
    _lacks hooks-handlers/search-memories.sh 'Search memories by keyword.'
    _lacks hooks-handlers/search-memories.sh '<KEYWORDS> [SCOPE]'
}

# #32349 added the sentence on the name and the time.
@test "35664 E2: memory_search is described by the cleared words, then the unchanged last sentence" {
    local got
    got="$(_memory_search .description)"
    [ "$got" = 'Search MMRY AI memories by meaning or words, even those not loaded at session start. Pass the request in the user'"'"'s own words, with any person, time or kind of memory they name. Some matches may be loose. Each is printed with its id, scope and topic, then content. Use the id with memory_retire, or memory_save and supersedes; do not show ids to the customer unless they ask.' ] || { echo "$got"; return 1; }
}

@test "35664 E3: the query argument says a question or words and names the limit" {
    local got
    got="$(_memory_search .inputSchema.properties.query.description)"
    [ "$got" = 'A question or words, up to 200 characters.' ] || { echo "$got"; return 1; }
}

@test "35664 E4: /mmry:search description and opening" {
    _has commands/search.md \
        'description: "Search your MMRY AI memories by meaning or by words, on demand, during a session."' \
        '---' \
        'Search your MMRY AI memories by meaning or by words, on demand, during a session.' \
        'Usage: `/mmry:search <question or words> [scope]`' \
        '## What This Does' \
        'Runs a live search of your memories, by what they mean or by the words in them, and shows the matches.'
    _lacks commands/search.md 'by keyword'
    _lacks commands/search.md 'live keyword search'
    _lacks commands/search.md '<keywords> [scope]'
}

@test "35664 E5: /mmry:search reads a question or keywords" {
    _has commands/search.md \
        '   - **query** - the question or keywords to search for, in the user'\''s own words, up to 200' \
        '     characters. If it is longer, shorten it and keep every exact word, number and code.'
    _lacks commands/search.md '**keywords** - the words to search for'
}

@test "35664 E6: /mmry:search passes the query" {
    _has commands/search.md \
        'narrow to a scope, leave scope empty and treat the entire input as the query.'
    _lacks commands/search.md 'treat the entire input as keywords'
    _lacks commands/search.md 'passing keywords as the first'
    _lacks commands/search.md '"KEYWORDS" "SCOPE"'
}

@test "35664 E6: the hook call and the sentence above it name the query" {
    _has commands/search.md 'passing the query as the first' '"QUERY" "SCOPE"'
}

@test "35664 E7: /mmry:search results" {
    _has commands/search.md \
        '  add memory IDs; present what the hook returned. Some matches may be only loosely related' \
        '  to the search, so do not present every one as an answer. If exactly 50 come back, there' \
        '  may be more: say so, and offer a more specific search.' \
        '- **No matches:** the hook prints "Found 0 memories". Relay that as a friendly note that' \
        '  nothing matched, and suggest different words or dropping the scope.' \
        '- **Empty search:** the hook exits'
    _lacks commands/search.md 'broadening the keywords'
    _lacks commands/search.md '**Empty keywords:**'
}

# The service's sentences on how a request was read are of use only if the assistant is told to use them.
@test "#32349 /mmry:search says what the lines under the count are, and to use them" {
    _has commands/search.md \
        'Lines right under the count say how the request was' \
        '   read; use them in your answer. Each match is formatted as'
}

@test "35664 E8: /mmry:search advice" {
    _has commands/search.md \
        '- Search the way the user would say it. A short question and a few meaningful words both work.' \
        '  Always keep an exact word, number or code the user gave.'
    _lacks commands/search.md 'Keep keywords tight'
}

@test "35664 E9: /mmry:help quick list" {
    _has commands/help.md \
        '- `/mmry:search <question or words> [scope]` searches your memories and lists the matches.'
    _lacks commands/help.md '/mmry:search <keywords> [scope]'
}

@test "35664 E10: /mmry:help detail" {
    _has commands/help.md \
        '- **`/mmry:search <question or words> [scope]`** runs a search on demand, by meaning or by words, and lists the matches,'
    _lacks commands/help.md 'runs a search on demand and lists'
}

@test "35664 E11: the skill scripts table" {
    _has skills/memory-system/SKILL.md \
        '| `search-memories.sh` | Search memories by meaning or by words |'
    _lacks skills/memory-system/SKILL.md 'Search memories by keyword'
}

@test "35664 E12: the skill Search section" {
    _has skills/memory-system/SKILL.md \
        'Search finds memories by meaning or by the words in their topic and content, including memories that were not loaded at session start. Pass a short question or a few words, up to 200 characters, and keep any exact word, number or code. Pass the request in the user'"'"'s own words, with any person, time or kind of memory they name. Some results may be only loosely related, so use the ones that answer the question.'
    _lacks skills/memory-system/SKILL.md 'Search finds memories by keyword'
}

@test "35664 E13: the command named in the skill" {
    _has skills/memory-system/SKILL.md \
        'with the `/mmry:search <question or words> [scope]` command'
    _lacks skills/memory-system/SKILL.md '/mmry:search <keywords> [scope]'
}

@test "35664 E14: the Codex skill" {
    _has skills-codex/memory-system/SKILL.md \
        'Call `memory_search` with a short question or a few words as `query`, up to 200 characters, and' \
        'optionally a `scope` such as `backend`. Keep any exact word, number or code.' \
        'Pass the request in the user'"'"'s own words, with any person, time or kind of memory they name.' \
        'Each match is printed with its id, tier, scope and topic, then its content.' \
        'When the request names whose memories it wants, a match that person saved can also show their name and when it was saved.' \
        'Search finds memories by meaning or by their words, including memories that were not loaded at' \
        'session start. Some results may be only loosely related, so use the ones that answer the question.'
    _lacks skills-codex/memory-system/SKILL.md 'with keywords as `query`'
}

# The plugin README tells a customer what is sent (copy-readme-a10.md, cleared 2026-12-23).
@test "35664 E15: the README says where the search words and memory text go" {
    _has README.md \
        '- The search words you or the assistant use to look up memories or AI database entries. To find memories by what they mean, MMRY AI passes the words of a memory search, and the topic and text of your active memories, including private ones and the words saved with AI database entries, to a search service that works for MMRY AI.'
}

# Every file a customer or an assistant reads, not only the ones above. The other README.md is beside the plugin folder.
@test "35664: no plugin text still says search matches keywords only" {
    local dir="$BATS_TEST_TMPDIR/read" phrase found=0
    mkdir -p "$dir/repo"
    cp -R "$PLUGIN_ROOT/commands" "$PLUGIN_ROOT/commands-codex" "$PLUGIN_ROOT/skills" "$PLUGIN_ROOT/skills-codex" \
        "$PLUGIN_ROOT/hooks-handlers" "$PLUGIN_ROOT/hooks" "$PLUGIN_ROOT/README.md" "$dir/"
    cp -R "$PLUGIN_ROOT/../README.md" "$PLUGIN_ROOT/../docs/codex.md" "$dir/repo/"
    # The files were read, so finding nothing is not an empty search.
    grep -rqF '/mmry:search' "$dir/commands" || { echo "commands not read"; return 1; }
    grep -rqF 'memory_search' "$dir/skills-codex" || { echo "the Codex skills were not read"; return 1; }
    grep -qF 'MMRY' "$dir/repo/README.md" || { echo "README not read"; return 1; }
    while IFS= read -r phrase; do
        if grep -rniF -- "$phrase" "$dir"; then echo "word-only wording: $phrase"; found=1; fi
    done <<'PHRASES'
memories by keyword
live keyword search
<keywords> [scope]
with keywords as `query`
"description": "Keywords."
broadening the keywords
keep keywords tight
PHRASES
    [ "$found" -eq 0 ] || return 1
}
