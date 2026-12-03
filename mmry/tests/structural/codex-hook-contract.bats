#!/usr/bin/env bats
# codex-hook-contract.bats - #35034: the Codex hook names and fields the plugin relies on are checked against
# what each Codex version actually sends.
#
# WHY. The Codex plugin follows a member's helpers by the exact names Codex gives the events and tools:
# SubagentStart and SubagentStop, and the main thread's PostToolUse of "collaborationspawn_agent",
# "collaborationinterrupt_agent" and "collaborationfollowup_task" (formation-helper.sh, formation-check.sh;
# #34678). Codex updates itself, and moved from 0.172.0 to 0.173.0 overnight on 2026-12-02, so a renamed tool
# or field would make the plugin stop noticing helpers with nothing failing. The contract
# (tests/tools/codex-hook-contract/contract.json) lists what the plugin matches; check.sh compares a capture
# with it and exits non-zero naming each miss; probe.sh records a capture on the Codex installed, with MMRY
# off, and records the version.
#
#   CC1  check.sh passes on the committed fixtures (tests/fixtures/codex-interrupt-34678) and prints the Codex
#        version they came from
#   CC2  one character changed in a tool name, an event name or a field name: non-zero, naming the item
#        (one case per contract item kind, each seen to refuse)
#   CC3  a missing payload kind (no SubagentStop at all): non-zero, naming it
#   CC4  a main-thread tool payload that carries agent_id: non-zero (the plugin ignores those as helper calls)
#   CC5  the fixtures carry their Codex version: CODEX_VERSION exists, and every fixture's header names it
#   CC6  the contract agrees with the plugin: every tool name it lists is matched in the handlers, and every
#        event it lists is registered in hooks/codex-hooks.json
#   CC7  check.sh reads a probe capture (one JSON object per line) as well as a fixture folder
#   CC8  probe.sh refuses a CODEX_HOME that is the member's own (~/.codex) or that holds the MMRY plugin
#   CC9  probe.sh with a stand-in codex on PATH: writes the capture and CODEX_VERSION into the out folder,
#        installs logging-only hooks (no MMRY command anywhere in them), and runs the check on the result

load '../helpers/test-helper'

TOOLS="${BATS_TEST_DIRNAME}/../tools/codex-hook-contract"
FIX="${BATS_TEST_DIRNAME}/../fixtures/codex-interrupt-34678"

setup() {
    WORK="$TEST_TMPDIR/cc"
    mkdir -p "$WORK"
    cp "$FIX"/* "$WORK"/
}

# Change one character of TEXT in every fixture of the working copy.
_mutate() {
    local from="$1" to="$2" f
    for f in "$WORK"/*.json; do
        sed "s/${from}/${to}/g" "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    done
}

@test "CC1: the committed fixtures pass the check and the version is printed" {
    run bash "$TOOLS/check.sh" "$FIX"
    assert_success
    ver="$(tr -d '\r\n' < "$FIX/CODEX_VERSION")"
    [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    assert_output --partial "Codex version: ${ver}"
    assert_output --partial "contract OK"
}

@test "CC2a: a spawn tool name changed by one character fails, naming it" {
    _mutate '"collaborationspawn_agent"' '"collaborationspawn_agenx"'
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "MISSING spawn-tool"
}

@test "CC2b: an interrupt tool name changed by one character fails, naming it" {
    _mutate '"collaborationinterrupt_agent"' '"collaborationinterrupt_agenx"'
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "MISSING interrupt-tool"
}

@test "CC2c: a follow-up tool name changed by one character fails, naming it" {
    _mutate '"collaborationfollowup_task"' '"collaborationfollowup_tasx"'
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "MISSING followup-tool"
}

@test "CC2d: an event name changed by one character fails, naming it" {
    _mutate '"SubagentStart"' '"SubagentStarx"'
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "MISSING subagent-start"
}

@test "CC2e: the interrupt's target field renamed fails, naming the field" {
    _mutate '"target"' '"targex"'
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "interrupt-tool"
    assert_output --partial "tool_input.target"
}

@test "CC2f: the spawn's task_name field renamed fails, naming the field" {
    _mutate '"task_name"' '"task_namx"'
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "spawn-tool"
    assert_output --partial "tool_input.task_name"
}

@test "CC2h: the task_name inside the spawn's tool_response renamed fails, naming the field" {
    # formation-helper.sh takes the helper's name from the spawn's ANSWER first (tool_response, JSON text
    # {"task_name":"/root/tick_loop"}) and from tool_input only when there is no answer, so a rename inside
    # the answer would leave the link empty. Only the escaped form inside tool_response is changed here.
    sed 's/\\"task_name\\"/\\"task_namx\\"/' "$FIX/spawn-post.json" > "$WORK/spawn-post.json"
    ! grep -q '\\"task_name\\"' "$WORK/spawn-post.json"
    grep -q '"tool_input":{"task_name"' "$WORK/spawn-post.json"
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "spawn-tool"
    assert_output --partial "tool_response.task_name"
}

@test "CC2g: agent_id renamed fails for the helper events" {
    _mutate '"agent_id"' '"agent_ix"'
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "subagent-start"
    assert_output --partial "agent_id"
}

@test "CC3: no SubagentStop at all fails, naming it" {
    rm -f "$WORK/subagent-stop.json"
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "MISSING subagent-stop"
}

@test "CC4: a main-thread tool payload carrying agent_id fails" {
    jq -c '. + {agent_id: "01a23406-969f-7942-8d2d-70b1a34ca243"}' < <(grep -v '^#' "$FIX/interrupt-post.json") > "$WORK/interrupt-post.json"
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "interrupt-tool"
    assert_output --partial "agent_id"
}

@test "CC5: the fixtures carry the Codex version they came from" {
    [ -f "$FIX/CODEX_VERSION" ]
    ver="$(tr -d '\r\n' < "$FIX/CODEX_VERSION")"
    [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    for f in "$FIX"/*.json; do
        grep -q "Codex CLI ${ver}" "$f" || { echo "no 'Codex CLI ${ver}' header in $f"; return 1; }
    done
}

@test "CC5b: a fixture header naming another version fails the check" {
    sed 's/Codex CLI [0-9.]*/Codex CLI 9.9.9/' "$FIX/subagent-start.json" > "$WORK/subagent-start.json"
    run bash "$TOOLS/check.sh" "$WORK"
    assert_failure
    assert_output --partial "version"
}

@test "CC6: the contract agrees with the plugin's handlers and Codex registration" {
    run bash "$TOOLS/check.sh" --self-check
    assert_success
    assert_output --partial "self-check OK"
}

@test "CC6b: a contract tool name the handlers do not match fails the self-check" {
    jq '(.items[] | select(.id == "interrupt-tool") | .tool_name) = "collaborationinterrupt_agenx"' \
        "$TOOLS/contract.json" > "$WORK/contract.json"
    run env MMRY_CODEX_CONTRACT="$WORK/contract.json" bash "$TOOLS/check.sh" --self-check
    assert_failure
    assert_output --partial "collaborationinterrupt_agenx"
}

@test "CC6c: a contract event the Codex registration does not have fails the self-check" {
    jq '(.items[] | select(.id == "subagent-stop") | .event) = "SubagentStopx"' \
        "$TOOLS/contract.json" > "$WORK/contract.json"
    run env MMRY_CODEX_CONTRACT="$WORK/contract.json" bash "$TOOLS/check.sh" --self-check
    assert_failure
    assert_output --partial "SubagentStopx"
}

@test "CC7: a probe capture (one JSON object per line) is read too" {
    cap="$TEST_TMPDIR/cap"
    mkdir -p "$cap"
    for f in "$FIX"/*.json; do grep -v '^#' "$f" | jq -c . ; done > "$cap/hook-log.jsonl"
    cp "$FIX/CODEX_VERSION" "$cap/CODEX_VERSION"
    run bash "$TOOLS/check.sh" "$cap"
    assert_success
    assert_output --partial "contract OK"
}

@test "CC8a: probe.sh refuses the member's own CODEX_HOME" {
    run env CODEX_HOME="$HOME/.codex" bash "$TOOLS/probe.sh" "$TEST_TMPDIR/out"
    assert_failure
    assert_output --partial "refused"
}

@test "CC8b: probe.sh refuses a CODEX_HOME that holds the MMRY plugin" {
    ch="$TEST_TMPDIR/codexhome"
    mkdir -p "$ch/plugins/cache/mmry-plugin/mmry"
    run env CODEX_HOME="$ch" bash "$TOOLS/probe.sh" "$TEST_TMPDIR/out"
    assert_failure
    assert_output --partial "refused"
    assert_output --partial "MMRY"
}

@test "CC8c: probe.sh refuses any extra exec flag other than the hook-trust bypass" {
    ch="$TEST_TMPDIR/codexhome"
    mkdir -p "$ch"
    run env CODEX_HOME="$ch" CODEX_PROBE_EXEC_FLAGS="--dangerously-bypass-approvals-and-sandbox" bash "$TOOLS/probe.sh" "$TEST_TMPDIR/out"
    assert_failure
    assert_output --partial "may only be --dangerously-bypass-hook-trust"
}

@test "CC9: probe.sh with a stand-in codex writes the capture, the version and logging-only hooks" {
    ch="$TEST_TMPDIR/codexhome"
    out="$TEST_TMPDIR/out"
    bin="$TEST_TMPDIR/bin"
    mkdir -p "$ch" "$bin"
    # The stand-in plays Codex: --version answers, exec runs every registered hook command once per fixture
    # payload of that event, as Codex would (payload on stdin).
    cat > "$bin/codex" <<STUB
#!/usr/bin/env bash
if [[ "\$1" == "--version" ]]; then echo "codex-cli 9.8.7"; exit 0; fi
hooks="\$CODEX_HOME/hooks.json"
for f in "$FIX"/*.json; do
    p="\$(grep -v '^#' "\$f" | jq -c .)"
    ev="\$(jq -r .hook_event_name <<< "\$p")"
    jq -r --arg e "\$ev" '.hooks[\$e][]?.hooks[]?.command' "\$hooks" | while IFS= read -r c; do
        printf '%s\n' "\$p" | sh -c "\$c"
    done
done
STUB
    chmod +x "$bin/codex"
    run env PATH="$bin:$PATH" CODEX_HOME="$ch" bash "$TOOLS/probe.sh" "$out"
    assert_success
    [ -s "$out/hook-log.jsonl" ]
    [ "$(tr -d '\r\n' < "$out/CODEX_VERSION")" = "9.8.7" ]
    ! grep -q 'hooks-handlers' "$ch/hooks.json"
    grep -q 'probe-log' "$ch/hooks.json"
    for ev in PostToolUse SubagentStart SubagentStop Stop; do
        jq -e --arg e "$ev" '.hooks[$e]' "$ch/hooks.json" >/dev/null || { echo "no logging hook for $ev"; return 1; }
    done
    assert_output --partial "contract OK"
}
