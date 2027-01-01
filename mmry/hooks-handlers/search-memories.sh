#!/usr/bin/env bash
# search-memories.sh: Search memories by meaning and by their words.
# Usage: bash search-memories.sh [--ids] <QUERY> [SCOPE]
#
# QUERY is a question or a few words, up to 200 characters.
#
# --ids (#31847): also print each memory's id, for correcting one. A correction replaces a memory
# by its id (save-memory.sh --supersedes), and the memories loaded at session start are the
# Foundation set, which a save cannot replace; so search is where the assistant finds the id of
# the memory being corrected. Without --ids the output is exactly what it always was.

set -euo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"
source "${PLUGIN_ROOT}/hooks-handlers/mmry-client.sh"

WITH_IDS=""
if [[ "${1:-}" == "--ids" ]]; then
    WITH_IDS=1
    shift
fi

KEYWORDS="${1:-}"
SCOPE="${2:-}"

if [[ -z "$KEYWORDS" ]]; then
    echo "Error: Keywords required as first argument" >&2
    exit 1
fi

if [[ -z "${MMRY_JQ:-}" ]]; then
    mmry_jq_unavailable_message
    exit 1
fi

if mmry_search_memories "$KEYWORDS" "$SCOPE" "" explain; then
    # THE ANSWER'S TWO SHAPES (#32349): an object {"memories":[...],"notes":[...]} from a service that explains how it
    # read the request, or the array of memories an older one answers, which prints as it always did.
    # shellcheck disable=SC2016  # the $ names are jq's, not the shell's
    ANSWER_JQ='def memories: if type == "object" then (.memories // []) else . end;
        # One line: control characters and white space of every kind become one space each run.
        def line: if type == "string" then gsub("[[:cntrl:][:space:]]+"; " ") | gsub("^ +| +$"; "") else "" end;
        '
    # The count, then each note, a line each, then the empty line that was always there.
    head="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r "${ANSWER_JQ}"'(memories | length),
        (if type == "object" and (.notes | type) == "array" then .notes[] | line | select(. != "") else empty end)')"
    head="${head//$'\r'/}"
    count="${head%%$'\n'*}"
    echo "Found ${count} memories:"
    [[ "$head" == "$count" ]] || printf '%s\n' "${head#*$'\n'}"
    echo ""
    # WHO SAVED IT AND WHEN (#32349): " | saved by PERSON, 2027-01-01 11:30 UTC", or " | saved by PERSON with ASSISTANT, ...",
    # only when the service sent savedByName, which it does for a request that names a person.
    # Otherwise the assistant that saved the memory (#32107): " | saved by NAME" after the topic, only when the
    # service sent a name. A null, an empty or a blank name leaves the line exactly as it was; line
    # breaks and tabs inside a name become spaces so the name cannot break the line. One filter serves
    # both forms, so Claude Code and Codex (which runs this with --ids) print the same line.
    # PERSPECTIVES (#36125): a memory with a current synthesis carries "perspectives" (#36124), and the
    # synthesis is printed on its own line under the original, "  Perspectives: ...". It is never
    # printed for a Foundation memory (the service sends none there; this holds even if it did), and a
    # memory without one prints exactly what it always did. The shared filter is in mmry-client.sh.
    # shellcheck disable=SC2016  # the $ names are jq's, not the shell's
    RESULT_LINE_FILTER="${ANSWER_JQ}${MMRY_PERSPECTIVES_JQ}"'def by: ((.agentName // "") | tostring | gsub("[\n\r\t]+"; " ") | gsub("^ +| +$"; "")) | if . == "" then "" else " | saved by \(.)" end;
        def saved: (.savedByName | line) as $who | if $who == "" then by else
            (.agentName | line) as $with | (.createdDate | if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}") then ", \(.[0:10]) \(.[11:16]) UTC" else "" end) as $when
            | " | saved by \($who)" + (if $with == "" then "" else " with \($with)" end) + $when end;
        memories[] | (if $ids then "id \(.id) | " else "" end) + "\(.memoryTier) | \(.scope) | \(.topic)\(saved)\n  \(.content)"
            + (mmry_perspective as $p | if $p == "" then "" else "\n  Perspectives: \($p)" end) + "\n---"'
    printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r --argjson ids "$([[ -n "$WITH_IDS" ]] && echo true || echo false)" "$RESULT_LINE_FILTER"
else
    _mmry_print_error search
    exit 1
fi
