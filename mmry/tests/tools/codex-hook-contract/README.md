# Codex hook contract (#35034)

The Codex plugin follows a member's helpers by the exact names Codex gives its hook events and tools. Codex updates itself, so a new version can rename one of them, and the plugin would then stop noticing helpers without anything failing. These files make that visible.

- `contract.json` lists what the plugin matches: SubagentStart and SubagentStop with `agent_id`, the main thread's PostToolUse of `collaborationspawn_agent` (`tool_input.task_name`), `collaborationinterrupt_agent` and `collaborationfollowup_task` (`tool_input.target`), and the main-thread Stop. Main-thread payloads must carry no `agent_id`.
- `check.sh <folder>` compares a capture with the contract and exits non-zero, naming each missing item. The folder holds fixture files (`*.json`, `#` lines dropped) or a probe capture (`hook-log.jsonl`), plus `CODEX_VERSION`. In a fixture folder every file's header must name that version. `check.sh --self-check` confirms the contract agrees with the handlers and with `hooks/codex-hooks.json`.
- `probe.sh <out-folder>` records a live capture on the Codex installed, with MMRY genuinely off, and runs the check.
- `tests/structural/codex-hook-contract.bats` runs all of this offline (CC1 to CC9).

## Running the probe on a new Codex version

On a machine with Codex installed and signed in (a Codex Formation member):

```
mkdir -p ~/codex-probe/home
cp ~/.codex/auth.json ~/codex-probe/home/
CODEX_HOME=~/codex-probe/home bash mmry/tests/tools/codex-hook-contract/probe.sh ~/codex-probe/out
```

- The scratch home holds no MMRY plugin, hook or config, so MMRY is not running. The probe refuses your own `~/.codex` and any home that holds MMRY.
- Copy only `auth.json` into it, and never print it.
- The probe writes logging-only hooks into the scratch home, records `codex --version`, and runs one turn that starts a helper named `tick_loop`, interrupts it and resumes it.
- It then runs the check. The output ends `contract OK` or lists each `MISSING` item.

### Codex 0.173.0 and later: untrusted hooks are skipped

Measured on 2026-12-02 (probe-35034-mac-H.md): Codex 0.173.0's `codex exec` skips hooks that have no stored trust, so the probe records 0 payloads and every item reads MISSING. That is not a contract failure. Run the same probe with hook trust bypassed, only in the scratch home, which holds nothing but the probe's own logging hooks:

```
CODEX_PROBE_EXEC_FLAGS=--dangerously-bypass-hook-trust CODEX_HOME=~/codex-probe/home bash mmry/tests/tools/codex-hook-contract/probe.sh ~/codex-probe/out
```

Never use this flag in your own `~/.codex`, and never use Codex's sandbox bypass for the probe.

`permission_mode` in the payloads follows Codex's approval policy, not the hook trust: a plain `codex exec` (approval never) reports `bypassPermissions`, and an on-request session reports `default` (measured by H on 0.173.0, probe-35034-mac-H.md). The plugin does not read it, so the contract does not check it and either value is fine in the fixtures.

## Refreshing the fixtures

When the check fails on a new version, update the plugin's handlers first, then the fixtures, then `contract.json`. When it passes on a new version, refresh the fixtures so they match what members run:

1. From `hook-log.jsonl`, take one payload of each kind into `tests/fixtures/codex-interrupt-34678`: spawn-post, subagent-start, helper-bash-post, interrupt-post, followup-post, subagent-stop and main-stop. Shorten encrypted message bodies.
2. Start each file with a `#` header naming `Codex CLI <version>`, the date and who captured it.
3. Write the version to `CODEX_VERSION`.
4. Run `check.sh tests/fixtures/codex-interrupt-34678`, then `codex-helper-interrupt.bats` and `formation-queue-helper.bats`.
