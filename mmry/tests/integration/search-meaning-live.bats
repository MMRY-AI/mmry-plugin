#!/usr/bin/env bats
# search-meaning-live.bats - save a memory, then find it in other words, live (#35664).
#
# What a customer does: something is saved in one conversation and asked for later in words the memory does not
# hold. Both hosts' own code is run against the service: Claude Code's save-memory.sh and search-memories.sh, and
# Codex's memory_save and memory_search tools through the server its plugin registers (mcp/mmry-mcp).
#
# WHAT A FIND MEANS HERE. Two memories are saved, the one asked for and another about something else. The question
# shares no word with either, topic included (checked, not assumed). By meaning, a small account answers with
# everything it holds, so "it is in the answer" would prove little: the memory must be among the first five and
# stand before the other one.
#
# WHEN THE SERVICE ANSWERS BY WORDS ONLY THIS SPEC IS SKIPPED, WITH THE REASON, AND NEVER PASSES. It finds out by
# asking made-up words that no memory holds: words alone answer nothing, search by meaning answers its nearest
# memories. No answer within the wait means search by meaning is off there, or that no memory got its vector.
# Run it with MNEMO_TEST_SEARCH_MEANING=on, as the API suite is, wherever search by meaning is meant to be on:
# then no answer is a failure, not a skip.
#
#   MMRY_INTEGRATION_API_KEY    the throwaway account's key, as for the other integration specs; skipped without it
#   MMRY_LIVE_API_URL           optional; Integration by default, and only Integration or a loopback address
#   MNEMO_TEST_SEARCH_MEANING   on: search by meaning must answer. Unset: skipped where it does not
#   MMRY_LIVE_MEANING_WAIT      seconds to wait for a vector, 90 by default (a memory is ready within 60)

load '../helpers/test-helper'
load '../helpers/live-journey'

# Two questions for the one memory: the service names a memory's topic itself, and may use a question's word in it.
QUESTIONS=("unlock back door" "getting inside building")

setup_file() {
    export PLUGIN_ROOT="${PLUGIN_ROOT:-$(cd "$BATS_TEST_DIRNAME/../.." && pwd)}"
    [[ -n "${MMRY_INTEGRATION_API_KEY:-}" ]] || return 0
    live_resolve_jq || return 1
    live_service_url || return 1
    export LIVE_JQ LIVE_URL
    local S="$BATS_FILE_TMPDIR"
    mkdir -p "$S/claude" "$S/codex" "$S/codexhome" "$S/tmp"
    # Each host has its own home with its own config, written where its setup writes it.
    live_write_config "$S/claude/.claude/mmry-config.json" "$MMRY_INTEGRATION_API_KEY"
    live_write_config "$S/codexhome/mmry-config.json" "$MMRY_INTEGRATION_API_KEY"
    : > "$S/saved"
}

teardown_file() {
    local id
    [[ -s "$BATS_FILE_TMPDIR/saved" ]] || return 0
    while read -r id; do live_retire "$MMRY_INTEGRATION_API_KEY" "$id"; done < "$BATS_FILE_TMPDIR/saved"
}

setup() {
    [[ -n "${MMRY_INTEGRATION_API_KEY:-}" ]] || skip "No API key (MMRY_INTEGRATION_API_KEY)"
    if [[ -f "$BATS_FILE_TMPDIR/words-only" ]]; then skip "$(cat "$BATS_FILE_TMPDIR/words-only")"; fi
}

# _as HOST CMD... - runs a command as that host does: its own home, and nothing of this shell's MMRY settings.
_as() {
    local host="$1" S="$BATS_FILE_TMPDIR"; shift
    if [[ "$host" == "codex" ]]; then
        env -u CLAUDE_PLUGIN_ROOT -u MMRY_CONFIG_FILE -u MMRY_HOST HOME="$S/codex" CODEX_HOME="$S/codexhome" \
            MMRY_API_URL="" MMRY_API_KEY="" MMRY_AUTH_METHOD="" MMRY_TMPDIR="$S/tmp" "$@"
    else
        env -u CLAUDE_PLUGIN_ROOT -u MMRY_CONFIG_FILE -u MMRY_HOST -u CODEX_HOME HOME="$S/claude" \
            MMRY_API_URL="" MMRY_API_KEY="" MMRY_AUTH_METHOD="" MMRY_TMPDIR="$S/tmp" "$@"
    fi
}

# _tool NAME ARGUMENTS - one call of one of MMRY's tools in Codex; prints its text, fails when the tool says it failed.
_tool() {
    local answer
    answer="$({
        printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"bats","version":"1"}}}'
        "$LIVE_JQ" -cn --arg n "$1" --argjson a "$2" '{jsonrpc:"2.0",id:2,method:"tools/call",params:{name:$n,arguments:$a}}'
    } | _as codex sh "$PLUGIN_ROOT/mcp/mmry-mcp" | "$LIVE_JQ" -c 'select(.id==2)')"
    printf '%s' "$answer" | "$LIVE_JQ" -r '.result.content[0].text // .error.message // "no answer"' | tr -d '\r'
    [[ "$(printf '%s' "$answer" | "$LIVE_JQ" -r '.result.isError // false' | tr -d '\r')" == "false" && "$answer" == *'"result"'* ]]
}

_save() {
    if [[ "$1" == "codex" ]]; then _tool memory_save "$("$LIVE_JQ" -cn --arg c "$2" '{content:$c}')"
    else _as claude bash "$PLUGIN_ROOT/hooks-handlers/save-memory.sh" --context "$2"; fi
}

_find() {
    if [[ "$1" == "codex" ]]; then _tool memory_search "$("$LIVE_JQ" -cn --arg q "$2" '{query:$q}')"
    else _as claude bash "$PLUGIN_ROOT/hooks-handlers/search-memories.sh" --ids "$2"; fi
}

# _saved_as MARK - the saved memory that holds MARK, as JSON, read from the service with the account's key.
_saved_as() {
    local resp i
    for i in 1 2 3 4 5; do
        resp="$(live_api GET "/api/memories/search?q=$1" "$MMRY_INTEGRATION_API_KEY")"
        if [[ "${resp##*$'\n'}" == "200" ]]; then
            resp="$(printf '%s' "${resp%$'\n'*}" | "$LIVE_JQ" -c --arg m "$1" '[.[] | select(.content | contains($m))][0] // empty' | tr -d '\r')"
            [[ -n "$resp" ]] && { printf '%s' "$resp"; return 0; }
        fi
        sleep 1
    done
    echo "the save was reported, and no memory holding $1 could be read back" >&2
    return 1
}

# _shares QUESTION TEXT - true when any word of the question is anywhere in the text, inside a longer word too.
_shares() {
    local word text
    text="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
    for word in $1; do [[ "$text" == *"$word"* ]] && return 0; done
    return 1
}

# _place ID OUTPUT - where that memory stands in an answer printed with --ids, from 1; 0 when it is not in it.
_place() {
    printf '%s\n' "$2" | sed -n 's/^id \([0-9][0-9]*\) | .*/\1/p' | awk -v id="$1" '$1 == id { print NR; found = 1; exit } END { if (!found) print 0 }'
}

# _journey HOST - the whole of it on one host.
_journey() {
    local host="$1" mark other wanted decoy both question="" q out="" place=0 behind=0 deadline made_up="zqxjvk wvkptz"
    mark="$((RANDOM % 9000 + 1000))$((RANDOM % 9000 + 1000))"; other="$((RANDOM % 9000 + 1000))$((RANDOM % 9000 + 1000))x"

    out="$(_save "$host" "The keypad beside the rear entrance takes ${mark}.")" || { echo "the save failed: $out"; return 1; }
    wanted="$(_saved_as "$mark")" || return 1
    "$LIVE_JQ" -r '.id' <<< "$wanted" | tr -d '\r' >> "$BATS_FILE_TMPDIR/saved"
    out="$(_save "$host" "The cafeteria serves soup every Tuesday, menu ${other}.")" || { echo "the second save failed: $out"; return 1; }
    decoy="$(_saved_as "$other")" || return 1
    "$LIVE_JQ" -r '.id' <<< "$decoy" | tr -d '\r' >> "$BATS_FILE_TMPDIR/saved"

    both="$(printf '%s%s' "$wanted" "$decoy" | "$LIVE_JQ" -r '.topic + " " + .content')"
    for q in "${QUESTIONS[@]}"; do if ! _shares "$q" "$both"; then question="$q"; break; fi; done
    [[ -n "$question" ]] || { echo "every question shares a word with what was saved: $both"; return 1; }

    # Is search by meaning on? Words that nothing holds are answered only then.
    deadline=$(( $(date +%s) + ${MMRY_LIVE_MEANING_WAIT:-90} ))
    while :; do
        out="$(_find "$host" "$made_up")" || { echo "the search failed: $out"; return 1; }
        [[ "$out" == *"id "*" | "* ]] && break
        if (( $(date +%s) >= deadline )); then
            if [[ "${MNEMO_TEST_SEARCH_MEANING:-}" == "on" ]]; then
                echo "search by meaning is declared on for ${LIVE_URL} and it answered nothing in ${MMRY_LIVE_MEANING_WAIT:-90} s: it is off, or no memory got its vector"
                return 1
            fi
            printf 'Search by meaning is off on %s (or no memory got its vector in %s s), so nothing here can be proved' "$LIVE_URL" "${MMRY_LIVE_MEANING_WAIT:-90}" > "$BATS_FILE_TMPDIR/words-only"
            skip "$(cat "$BATS_FILE_TMPDIR/words-only")"
        fi
        sleep 2
    done

    # It is on. The memory just saved is found once its own vector is stored, within the same wait.
    while :; do
        out="$(_find "$host" "$question")" || { echo "the search failed: $out"; return 1; }
        place="$(_place "$("$LIVE_JQ" -r '.id' <<< "$wanted" | tr -d '\r')" "$out")"
        behind="$(_place "$("$LIVE_JQ" -r '.id' <<< "$decoy" | tr -d '\r')" "$out")"
        if (( place >= 1 && place <= 5 )) && (( behind == 0 || place < behind )); then return 0; fi
        (( $(date +%s) < deadline )) || break
        sleep 2
    done
    echo "asked \"${question}\", the memory about the entrance stands at ${place} and the one about soup at ${behind} (0 is not answered); it must be in the first five and before the other"
    return 1
}

@test "Claude Code: a memory saved with save-memory.sh is found by search-memories.sh in other words" {
    _journey claude
}

@test "Codex: a memory saved with memory_save is found by memory_search in other words" {
    _journey codex
}
