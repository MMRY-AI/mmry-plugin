#!/usr/bin/env bash
# search-memories.sh — Search memories by keyword.
# Usage: bash search-memories.sh [--ids] <KEYWORDS> [SCOPE]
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

if mmry_search_memories "$KEYWORDS" "$SCOPE"; then
    count="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" 'length')"
    echo "Found ${count} memories:"
    echo ""
    # The assistant that saved the memory (#32107): " | saved by NAME" after the topic, only when the
    # service sent a name. A null, an empty or a blank name leaves the line exactly as it was; line
    # breaks and tabs inside a name become spaces so the name cannot break the line. One filter serves
    # both forms, so Claude Code and Codex (which runs this with --ids) print the same line.
    # shellcheck disable=SC2016  # the $ names are jq's, not the shell's
    RESULT_LINE_FILTER='def by: ((.agentName // "") | tostring | gsub("[\n\r\t]+"; " ") | gsub("^ +| +$"; "")) | if . == "" then "" else " | saved by \(.)" end;
        .[] | (if $ids then "id \(.id) | " else "" end) + "\(.memoryTier) | \(.scope) | \(.topic)\(by)\n  \(.content)\n---"'
    printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r --argjson ids "$([[ -n "$WITH_IDS" ]] && echo true || echo false)" "$RESULT_LINE_FILTER"
else
    _mmry_print_error search
    exit 1
fi
