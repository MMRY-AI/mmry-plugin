#!/usr/bin/env bats
# search-wording-35664.bats - the service ships with search by meaning switched off, so the plugin
# says what word search does (#35664, lead decision 18 of 1.45). Each line of each text that ships must
# be a part of a line of its file, and the held wording must not be in any file a customer or an
# assistant reads. The held wording is cleared (copy-search-cleared.md section E) and goes back, with
# these tests turned round, in the patch that switches search by meaning on
# (plans/MMRY/v1.45/35664/wording-to-put-back.md).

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
        '# search-memories.sh: Search memories by keyword.' \
        '# Usage: bash search-memories.sh [--ids] <KEYWORDS> [SCOPE]'
    _lacks hooks-handlers/search-memories.sh '<QUERY> [SCOPE]'
    _lacks hooks-handlers/search-memories.sh 'QUERY is a question'
}

@test "35664 E2: memory_search is described as a keyword search" {
    local got
    got="$(_memory_search .description)"
    [ "$got" = 'Search MMRY AI memories by keyword. Search finds memories that were not loaded at session start. Each match is printed with its id, tier, scope and topic, then its content. Use the id with memory_retire, or memory_save and supersedes; do not show ids to the customer unless they ask.' ] || { echo "$got"; return 1; }
}

@test "35664 E3: the query argument says keywords" {
    local got
    got="$(_memory_search .inputSchema.properties.query.description)"
    [ "$got" = 'Keywords.' ] || { echo "$got"; return 1; }
}

@test "35664 E4: /mmry:search description and opening" {
    _has commands/search.md \
        'description: "Search your MMRY AI memories by keyword, on demand, during a session."' \
        'Search your MMRY AI memories by keyword, on demand, during a session.' \
        'Usage: `/mmry:search <keywords> [scope]`' \
        'Runs a live keyword search against your memories and shows the matches. Use it any'
    _lacks commands/search.md 'Runs a live search of your memories'
}

@test "35664 E5: /mmry:search reads keywords" {
    _has commands/search.md '   - **keywords** - the words to search for (may be more than one word).'
    _lacks commands/search.md '**query**'
}

@test "35664 E6: /mmry:search passes the keywords" {
    _has commands/search.md \
        'narrow to a scope, leave scope empty and treat the entire input as keywords.' \
        'passing keywords as the first' '"KEYWORDS" "SCOPE"'
    _lacks commands/search.md '"QUERY" "SCOPE"'
    _lacks commands/search.md 'the entire input as the query'
}

@test "35664 E7: /mmry:search results" {
    _has commands/search.md \
        '  add memory IDs; present what the hook returned.' \
        '  nothing matched, and suggest broadening the keywords or dropping the scope.' \
        '- **Empty keywords:** the hook exits with "Keywords required". Do not surface a raw'
    _lacks commands/search.md 'If exactly 50 come back'
    _lacks commands/search.md 'suggest different words'
    _lacks commands/search.md '**Empty search:**'
}

@test "35664 E8: /mmry:search advice" {
    _has commands/search.md \
        '- Keep keywords tight. One to three meaningful words search better than a full sentence.'
    _lacks commands/search.md 'Search the way the user would say it'
}

@test "35664 E9: /mmry:help quick list" {
    _has commands/help.md '- `/mmry:search <keywords> [scope]` searches your memories and lists the matches.'
}

@test "35664 E10: /mmry:help detail" {
    _has commands/help.md '- **`/mmry:search <keywords> [scope]`** runs a search on demand and lists the matches,'
}

@test "35664 E11: the skill scripts table" {
    _has skills/memory-system/SKILL.md '| `search-memories.sh` | Search memories by keyword |'
}

@test "35664 E12: the skill Search section" {
    _has skills/memory-system/SKILL.md \
        'Search finds memories by keyword across their topic and content, including memories that were not loaded at session start.'
    _lacks skills/memory-system/SKILL.md 'Pass a short question'
}

@test "35664 E13: the command named in the skill" {
    _has skills/memory-system/SKILL.md 'with the `/mmry:search <keywords> [scope]` command'
}

@test "35664 E14: the Codex skill" {
    _has skills-codex/memory-system/SKILL.md \
        'Call `memory_search` with keywords as `query`, and optionally a `scope` such as `backend`. Each' \
        'match is printed with its id, tier, scope and topic, then its content.' \
        'Search finds memories that were not loaded at session start.'
    _lacks skills-codex/memory-system/SKILL.md 'Keep any exact word, number or code'
}

# Every file a customer or an assistant reads, not only the ones above. README.md is beside the plugin folder.
@test "35664: no plugin text says search matches by meaning" {
    local dir="$BATS_TEST_TMPDIR/read" phrase found=0
    mkdir -p "$dir"
    cp -R "$PLUGIN_ROOT/commands" "$PLUGIN_ROOT/skills" "$PLUGIN_ROOT/skills-codex" "$PLUGIN_ROOT/hooks-handlers" \
        "$PLUGIN_ROOT/hooks" "$PLUGIN_ROOT/../README.md" "$dir/"
    # The files were read, so finding nothing is not an empty search.
    grep -rqF 'by keyword' "$dir/commands" || { echo "commands not read"; return 1; }
    grep -qF 'MMRY' "$dir/README.md" || { echo "README not read"; return 1; }
    while IFS= read -r phrase; do
        if grep -rniF -- "$phrase" "$dir"; then echo "held wording: $phrase"; found=1; fi
    done <<'PHRASES'
by meaning
by what they mean
meaning or words
question or words
question or a few words
question or keywords
short question
loosely related
matches may be loose
PHRASES
    [ "$found" -eq 0 ] || return 1
}
