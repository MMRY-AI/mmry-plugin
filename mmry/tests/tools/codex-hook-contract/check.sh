#!/usr/bin/env bash
# check.sh - #35034: compare Codex hook payloads with the names and fields the MMRY plugin relies on.
#
# Usage:
#   check.sh <folder>       the folder holds either fixture files (*.json, lines starting with # dropped) or a
#                           probe capture (hook-log.jsonl, one JSON object per line), and a CODEX_VERSION file
#   check.sh --self-check   the contract agrees with the plugin: every tool name it lists for a handler is
#                           matched in that handler, and every event it lists is registered in
#                           hooks/codex-hooks.json
#
# The contract is contract.json beside this script (MMRY_CODEX_CONTRACT overrides it, for the tests).
#
# For each contract item, at least one payload must have the item's hook_event_name (and tool_name, for a
# tool), carry every listed field with a non-empty value, and, for a main-thread item, carry no agent_id (the
# plugin treats a payload with agent_id as a helper's own call). tool_input and tool_response may arrive as
# JSON text; both are read either way (the spawn's tool_response.task_name is what the handler reads first). In a fixture folder every file's header must also name the version in CODEX_VERSION
# ("Codex CLI <version>").
#
# Prints "Codex version: <v>", one "MISSING <id>: <why>" line per failure, then "contract OK" or
# "contract FAILED". Exits 0 only when every item is found. Reads only; writes nothing.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugin_root="$(cd "$here/../../.." && pwd)"
contract="${MMRY_CODEX_CONTRACT:-$here/contract.json}"

jq_bin="$(command -v jq 2>/dev/null || true)"
if [[ -z "$jq_bin" && -f "$plugin_root/hooks-handlers/lib-jq.sh" ]]; then
    # shellcheck source=/dev/null
    source "$plugin_root/hooks-handlers/lib-jq.sh"
    mmry_resolve_jq >/dev/null 2>&1 || true
    jq_bin="${MMRY_JQ:-}"
fi
[[ -n "$jq_bin" ]] || { echo "check.sh: no jq found" >&2; exit 2; }
[[ -f "$contract" ]] || { echo "check.sh: no contract at $contract" >&2; exit 2; }

if [[ "${1:-}" == "--self-check" ]]; then
    fails=0
    while IFS=$'\t' read -r id tool handler; do
        [[ -n "$handler" ]] || continue
        if [[ ! -f "$plugin_root/$handler" ]]; then
            echo "MISMATCH $id: handler $handler not found"; fails=$((fails + 1)); continue
        fi
        if ! grep -qF -- "$tool" "$plugin_root/$handler"; then
            echo "MISMATCH $id: $handler does not match the tool name $tool"; fails=$((fails + 1))
        fi
    done < <("$jq_bin" -r '.items[] | select(.tool_name) | .id as $i | .tool_name as $t
        | (.handlers // [])[] | [$i, $t, .] | @tsv' "$contract" | tr -d '\r')
    registered="$("$jq_bin" -r '.hooks | keys[]' "$plugin_root/hooks/codex-hooks.json" | tr -d '\r')"
    while IFS=$'\t' read -r id ev; do
        if ! grep -qxF -- "$ev" <<< "$registered"; then
            echo "MISMATCH $id: the event $ev is not registered in hooks/codex-hooks.json"; fails=$((fails + 1))
        fi
    done < <("$jq_bin" -r '.items[] | [.id, .event] | @tsv' "$contract" | tr -d '\r')
    if (( fails > 0 )); then echo "self-check FAILED ($fails)"; exit 1; fi
    echo "self-check OK"
    exit 0
fi

dir="${1:-}"
[[ -n "$dir" && -d "$dir" ]] || { echo "Usage: check.sh <folder> | --self-check" >&2; exit 2; }

fails=0
version=""
if [[ -f "$dir/CODEX_VERSION" ]]; then
    version="$(tr -d '\r\n' < "$dir/CODEX_VERSION")"
fi
if [[ -z "$version" ]]; then
    echo "MISSING version: no CODEX_VERSION in $dir"; fails=$((fails + 1))
fi
echo "Codex version: ${version:-unknown}"

# Every payload, one compact JSON object per line.
payloads="$(mktemp)"
trap 'rm -f "$payloads"' EXIT
if [[ -f "$dir/hook-log.jsonl" ]]; then
    tr -d '\r' < "$dir/hook-log.jsonl" | awk 'NF' | "$jq_bin" -c . > "$payloads"
else
    shopt -s nullglob
    files=("$dir"/*.json)
    shopt -u nullglob
    if (( ${#files[@]} == 0 )); then
        echo "MISSING payloads: no hook-log.jsonl and no *.json in $dir"; fails=$((fails + 1))
    fi
    for f in "${files[@]}"; do
        if [[ -n "$version" ]] && ! grep -qE "^#.*Codex CLI ${version//./\\.}([^0-9.]|$)" "$f"; then
            echo "MISSING version: $(basename "$f") does not name Codex CLI $version in its header"
            fails=$((fails + 1))
        fi
        tr -d '\r' < "$f" | grep -v '^#' | awk 'NF' | "$jq_bin" -c . >> "$payloads"
    done
fi

# One line per contract item: "OK <id>" or "MISSING <id>: <why>".
report="$("$jq_bin" -r -s --slurpfile c "$contract" '
    def obj: if type == "string" then (try fromjson catch null) else . end;
    def norm: . + {tool_input: (.tool_input | obj), tool_response: (.tool_response | obj)};
    def has_field($p): ($p | split(".")) as $k | ((try getpath($k) catch null) // "") | tostring | length > 0;
    (map(norm)) as $all
    | $c[0].items[]
    | . as $it
    | ($all | map(select(.hook_event_name == $it.event
        and (if $it.tool_name then .tool_name == $it.tool_name else true end)))) as $kind
    | if ($kind | length) == 0 then
        "MISSING \($it.id): no \($it.event) payload\(if $it.tool_name then " for tool \($it.tool_name)" else "" end)"
      else
        ($kind | map(select(. as $p | all($it.fields[]; . as $f | $p | has_field($f))))) as $full
        | if ($full | length) == 0 then
            "MISSING \($it.id): no \($it.event) payload carries every field of \($it.fields | join(", ")) (missing: \(
                [$it.fields[] | . as $f | select(all($kind[]; has_field($f) | not))] | join(", ")))"
          elif $it.thread == "main" and ($full | map(select((.agent_id // "") == "")) | length) == 0 then
            "MISSING \($it.id): every main-thread \($it.event) payload carries agent_id"
          else "OK \($it.id)" end
      end
' "$payloads" | tr -d '\r')"

while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    echo "$line"
    [[ "$line" == OK* ]] || fails=$((fails + 1))
done <<< "$report"

if (( fails > 0 )); then
    echo "contract FAILED ($fails)"
    exit 1
fi
echo "contract OK"
