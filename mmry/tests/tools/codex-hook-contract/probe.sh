#!/usr/bin/env bash
# probe.sh - #35034: record the hook payloads the installed Codex sends when a helper starts, is interrupted
# and resumes, with MMRY genuinely off, and compare them with the plugin's contract.
#
# Usage (on a machine with Codex installed and signed in):
#   CODEX_HOME=<an empty scratch folder> tests/tools/codex-hook-contract/probe.sh <out-folder>
#
# MMRY IS OFF BECAUSE IT IS NOT THERE. The plugin enable override did not stop the plugin's hooks (#32611), so
# the probe does not rely on a setting: it runs in a scratch CODEX_HOME that holds no MMRY plugin and no MMRY
# hook at all. It refuses to run in the member's own ~/.codex, and in any CODEX_HOME holding the MMRY plugin.
# Sign-in: copy only auth.json into the scratch folder first (cp ~/.codex/auth.json "$CODEX_HOME"/). Never
# print it. No MMRY credential is involved, so the probe cannot reach the MMRY service.
#
# What it does:
#   1. writes logging-only hooks to $CODEX_HOME/hooks.json for every event the plugin registers in
#      hooks/codex-hooks.json: each appends its stdin, as one line, to <out-folder>/hook-log.jsonl;
#   2. records `codex --version` in <out-folder>/CODEX_VERSION;
#   3. runs one `codex exec` turn that starts a helper named tick_loop, interrupts it, and resumes it with
#      a follow-up (the same moves member 588 made by hand on 0.172.0);
#   4. runs check.sh on <out-folder> and exits with its code.
# Then, if the check fails, compare hook-log.jsonl with tests/fixtures/codex-interrupt-34678 and update the
# plugin before the fixtures. If it passes on a newer version, refresh the fixtures from the capture
# (README.md, "Refreshing the fixtures").
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugin_root="$(cd "$here/../../.." && pwd)"
out="${1:-}"
[[ -n "$out" ]] || { echo "Usage: CODEX_HOME=<scratch> probe.sh <out-folder>" >&2; exit 2; }

case "${CODEX_PROBE_EXEC_FLAGS:-}" in
    ""|--dangerously-bypass-hook-trust) ;;
    *) echo "probe refused: CODEX_PROBE_EXEC_FLAGS may only be --dangerously-bypass-hook-trust"; exit 3 ;;
esac

ch="${CODEX_HOME:-}"
if [[ -z "$ch" ]]; then
    echo "probe refused: set CODEX_HOME to an empty scratch folder (not your own ~/.codex)"; exit 3
fi
mkdir -p "$ch"
ch_abs="$(cd "$ch" && pwd -P)"
own_abs=""
[[ -d "${HOME:-}/.codex" ]] && own_abs="$(cd "$HOME/.codex" && pwd -P)"
if [[ -n "$own_abs" && "$ch_abs" == "$own_abs" ]]; then
    echo "probe refused: CODEX_HOME is your own ~/.codex; use an empty scratch folder"; exit 3
fi
if find "$ch_abs" -maxdepth 6 \( -iname '*mmry*' -o -iname 'mmry-config.json' \) -print -quit 2>/dev/null | grep -q .; then
    echo "probe refused: CODEX_HOME holds MMRY (a plugin, a hook or a config); MMRY must be off for the probe"; exit 3
fi
if [[ -f "$ch_abs/config.toml" ]] && grep -qi 'mmry' "$ch_abs/config.toml"; then
    echo "probe refused: CODEX_HOME's config.toml names MMRY; MMRY must be off for the probe"; exit 3
fi
command -v codex >/dev/null 2>&1 || { echo "probe refused: no codex on PATH"; exit 3; }
command -v jq >/dev/null 2>&1 || { echo "probe refused: no jq on PATH"; exit 3; }

mkdir -p "$out"
out_abs="$(cd "$out" && pwd -P)"
log="$out_abs/hook-log.jsonl"
: > "$log"

# 1. Logging-only hooks, one per event the plugin registers. Each appends its payload as one line.
events="$(jq -r '.hooks | keys[]' "$plugin_root/hooks/codex-hooks.json" | tr -d '\r')"
logcmd="sh -c 'tr -d \"\\\\r\\\\n\" >> \"\$1\"; echo >> \"\$1\"' probe-log '$log'"
jq -n --arg cmd "$logcmd" --arg events "$events" '
    {hooks: ($events | split("\n") | map(select(length > 0))
        | map({key: ., value: [{hooks: [{type: "command", command: $cmd, timeout: 10}]}]}) | from_entries)}' \
    > "$ch_abs/hooks.json"
if grep -q 'hooks-handlers' "$ch_abs/hooks.json"; then
    echo "probe refused: the logging hooks would run an MMRY handler"; exit 3
fi

# 2. The version.
ver="$(codex --version 2>/dev/null | tr -d '\r' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
[[ -n "$ver" ]] || { echo "probe: could not read codex --version"; exit 4; }
printf '%s\n' "$ver" > "$out_abs/CODEX_VERSION"
echo "Codex version installed: $ver"

# 3. One turn: spawn a helper, interrupt it, resume it.
prompt='Start a helper agent with the task name tick_loop that runs a shell loop printing "tick N" once a second for 20 minutes. Wait about five seconds. Then interrupt the helper tick_loop with your interrupt tool. Then send tick_loop a follow-up asking it to stop its loop and reply "stopped". Wait for its reply, then answer "probe done".'
# CODEX_PROBE_EXEC_FLAGS: only --dangerously-bypass-hook-trust is accepted (Codex 0.173.0 exec skips untrusted
# hooks; README). It is safe here because this home holds only the logging hooks written above.
extra=()
case "${CODEX_PROBE_EXEC_FLAGS:-}" in
    "") ;;
    --dangerously-bypass-hook-trust) extra=(--dangerously-bypass-hook-trust) ;;
    *) echo "probe refused: CODEX_PROBE_EXEC_FLAGS may only be --dangerously-bypass-hook-trust"; exit 3 ;;
esac
CODEX_HOME="$ch_abs" codex exec --skip-git-repo-check ${extra[@]+"${extra[@]}"} "$prompt" > "$out_abs/codex-exec.txt" 2>&1 || true

lines="$(awk 'NF' "$log" | wc -l | tr -d ' ')"
echo "payloads recorded: $lines (in $log)"
if [[ "$lines" == 0 && -z "${CODEX_PROBE_EXEC_FLAGS:-}" ]]; then
    echo "No hook fired. Codex 0.173.0 and later skip untrusted hooks in exec: rerun with"
    echo "CODEX_PROBE_EXEC_FLAGS=--dangerously-bypass-hook-trust (scratch home only; README)."
fi

# 4. The comparison.
bash "$here/check.sh" "$out_abs"
