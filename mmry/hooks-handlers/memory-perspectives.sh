#!/usr/bin/env bash
# memory-perspectives.sh - Show a memory's full Perspectives: its synthesis and every reflection (#36125).
# Usage: bash memory-perspectives.sh <MEMORY_ID>
#
# Run by /mmry:perspectives in Claude Code and by the memory_perspectives tool on Codex. It reads
# GET /api/memories/{id}/perspectives (#36124), which only reads and never starts work:
#   200, ready true   the synthesis, then each reflection under its position and mindset;
#   200, ready false  the service's sentence ("No Perspectives are ready for this memory yet."), or
#                     the same sentence when it sent none; exit 0, because nothing went wrong;
#   404               this plugin's own sentence, and nothing of the body. The service answers every
#                     memory the person cannot read with the same empty 404 (never issued, retired,
#                     another account's, a colleague's private memory, a group they are not in, a
#                     deny rule), so the sentence says only that there is no such memory they can read;
#   anything else     the client's usual error wording (_mmry_print_error).
# Every piece of the server's text is printed on one line, control characters made spaces.

set -euo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"
source "${PLUGIN_ROOT}/hooks-handlers/mmry-client.sh"

# Customer-facing sentences (#36125), cleared by cmo-mmry: plans/MMRY/v1.43/cmo/clear-36125-plugin-r1.md.
PERSPECTIVES_NOT_READY="No Perspectives are ready for this memory yet."
PERSPECTIVES_NOT_FOUND="No Perspectives can be shown: no memory with that id is available to you. It may never have existed, may have been forgotten, or may not be one you can see. Name the memory by what it says, and your assistant can find its id."
PERSPECTIVES_BAD_ID="Give the memory id, a positive whole number, to see its Perspectives."

ID="${1:-}"
if [[ ! "$ID" =~ ^[1-9][0-9]{0,18}$ ]]; then
    echo "$PERSPECTIVES_BAD_ID" >&2
    exit 1
fi

if [[ -z "${MMRY_JQ:-}" ]]; then
    mmry_jq_unavailable_message
    exit 1
fi

if ! mmry_get_memory_perspectives "$ID"; then
    if [[ "$MMRY_HTTP_CODE" == "404" ]]; then
        echo "$PERSPECTIVES_NOT_FOUND"
        exit 1
    fi
    _mmry_print_error perspectives
    exit 1
fi

# shellcheck disable=SC2016  # the $ names are jq's, not the shell's
DETAILS_FILTER='def line: if type == "string" then gsub("[[:cntrl:][:space:]]+"; " ") | gsub("^ +| +$"; "") else "" end;
    if type == "object" and .ready == true and ((.synthesis | line) != "") then
        "Perspectives: \(.synthesis | line)", "", "Reflections:",
        ((.reflections // []) | if type == "array" then .[] else empty end
            | select(type == "object")
            | "\(.position | line) | \(.mindset | line)\n  \(.text | line)\n---")
    else
        ((if type == "object" then .message else null end) | line) as $m
        | if $m != "" then $m else $not_ready end
    end'

printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r --arg not_ready "$PERSPECTIVES_NOT_READY" "$DETAILS_FILTER" 2>/dev/null \
    || echo "$PERSPECTIVES_NOT_READY"
