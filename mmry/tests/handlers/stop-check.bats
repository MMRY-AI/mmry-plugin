#!/usr/bin/env bats
# stop-check.bats — Test stop-check.sh debounce, output, and the #29912/#30642 contract.

load '../helpers/test-helper'

setup() {
    # Each test starts with clean state files.
    rm -f "$TEST_TMPDIR/.mmry-stop-checked"
    rm -f "$TEST_TMPDIR/.mmry-stop-count"
    rm -f "$TEST_TMPDIR/.mmry-last-save"
    rm -f "$TEST_TMPDIR"/.mmry-stop-skipped-*
    printf '%s\n' '{"type":"user","message":{"role":"user","content":"hello"}}' > "$TEST_TMPDIR/sc-transcript.jsonl"
}

# #35312: on Claude Code the reminder is Stop hookSpecificOutput.additionalContext on stdout with exit 0,
# and nothing on stderr. Claude Code records exit 2 (the #30642 form) as a hook ERROR and shows "stop hook
# problem"; measured on 2.1.337, plans/MMRY/v1.40/35312/measurement-35312-N.md. `run` merges the two
# streams, so a reminder is status 0 with the JSON object as the whole output, and quiet is status 0 with
# no output at all.
_said() {
    [[ "$status" -eq 0 && "$output" == '{"hookSpecificOutput":{"hookEventName":"Stop","additionalContext":"Save what is new since the last memory'* ]]
}

# --- Debounce and basic block contract -------------------------------------

@test "stop-check: first invocation delivers the directive as Stop additionalContext on stdout, exit 0, stderr empty (#35312, was #30642)" {
    # #30642 delivered on stderr with exit 2, which Claude Code shows as a hook error. #35312: the same
    # directive reaches the model as Stop additionalContext with exit 0, shown as "Stop hook says".
    run bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>/dev/null'
    _said || { echo "stdout: $status $output"; return 1; }
    run bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>&1 1>/dev/null'
    [[ -z "$output" ]] || { echo "stderr is not empty: $output"; return 1; }
}

@test "stop-check: creates marker file" {
    bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh" 2>/dev/null || true
    [[ -f "$TEST_TMPDIR/.mmry-stop-checked" ]]
}

@test "stop-check: on Claude Code a fresh marker does not silence the next Stop (no 15-minute debounce, #34973)" {
    # #34973 requirement 3: the reminder arrives at the end of every turn with unsaved work. The
    # 15-minute debounce stays on Codex only, where the prompt arrives with the customer's next message.
    touch "$TEST_TMPDIR/.mmry-stop-checked"
    run env -u MMRY_HOST bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" < /dev/null'
    _said || { echo "expected the reminder: $status $output"; return 1; }
}

@test "stop-check: on Codex a fresh marker still debounces for 15 minutes (unchanged, #34973)" {
    touch "$TEST_TMPDIR/.mmry-stop-checked"
    run env MMRY_HOST=codex bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" < /dev/null'
    [[ "$status" -eq 0 ]] || return 1
    [[ -z "$output" ]]
}

# --- #34973: every turn with unsaved work, never twice for one turn ---------------------------------

# A Claude Code Stop payload for session $1 with stop_hook_active $2.
# The payload names the session's transcript (#35312), so a skip can look for new work after it.
_sc_stop() {
    printf '{"session_id":"%s","transcript_path":"%s","hook_event_name":"Stop","stop_hook_active":%s,"last_assistant_message":"done"}' \
        "$1" "$TEST_TMPDIR/sc-transcript.jsonl" "$2" > "$TEST_TMPDIR/stop.json"
}
# The assistant did new work: a tool call that changes something, in Claude Code's transcript shape.
_sc_work() {
    printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_%s","name":"Edit","input":{}}]}}\n' \
        "$RANDOM" >> "$TEST_TMPDIR/sc-transcript.jsonl"
}
# One Stop in session bats-34973-sc, as Claude Code sends it. Sets status and output (stderr merged).
_sc_fire() {
    _sc_stop bats-34973-sc "$1"
    run env -u MMRY_HOST CLAUDE_SESSION_ID=bats-34973-sc \
        bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" < "'"$TEST_TMPDIR"'/stop.json"'
}

@test "34973 TC5: with unsaved work, two consecutive Stops each deliver the directive" {
    # #35312 narrows "unsaved work": after the reminder's own turn ends with no save (a skip), the next
    # Stop is reminded only once new work has been done (a tool call other than a read-only one, or 15
    # minutes; stop-check-reminder-35312.bats). Each turn of work below does an Edit, so each is reminded,
    # with no 15-minute silence, exactly as 34973 asks.
    _sc_fire false
    _said || { echo "first Stop: $status $output"; return 1; }
    # The turn the reminder caused ends without a save.
    _sc_fire true
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "the reminder's own turn: $status $output"; return 1; }
    # The next turn of work: delivered again at once, no 15-minute silence.
    _sc_work
    _sc_fire false
    _said || { echo "second Stop: $status $output"; return 1; }
    # And again, with no reminder turn between (the person interrupted it).
    _sc_work
    _sc_fire false
    _said || { echo "third Stop: $status $output"; return 1; }
}

@test "34973 TC5: after a save, the next Stop is quiet; the turn after that is prompted again" {
    _sc_fire false
    _said || return 1
    # The assistant saves during an ordinary turn (the client writes the sentinel and clears the count).
    sleep 1
    date +%s > "$TEST_TMPDIR/.mmry-last-save"
    : > "$TEST_TMPDIR/.mmry-stop-count"
    _sc_fire false
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "the Stop after a save spoke: $status $output"; return 1; }
    sleep 1
    _sc_fire false
    _said || { echo "the following turn was not prompted: $status $output"; return 1; }
}

# Pin the marker to second $1, as a Stop stamped in that second leaves it: the record beside the
# marker first, then the marker, so the marker is not older than its record and the record is believed.
_sc_pin_marker() {
    printf '%s\n' "$1" > "$TEST_TMPDIR/.mmry-stop-checked.at"
    : > "$TEST_TMPDIR/.mmry-stop-checked"
}

@test "34973 TC5 same second: a save and the quiet Stop after it in one second silence only that Stop" {
    # CI run 46794362853 (ubuntu, test 2890): the save and the quiet Stop fell in the same whole
    # second, the quiet Stop restamped the marker to that second, and the next turn still read
    # save >= marker and stayed silent. Forced here, not left to machine speed: the save is pinned to
    # second S and, after the quiet Stop, the marker is pinned back to S, exactly what a quiet Stop
    # in second S leaves behind.
    _sc_fire false
    _said || return 1
    local s; s="$(date +%s)"
    printf '%s\n' "$s" > "$TEST_TMPDIR/.mmry-last-save"
    : > "$TEST_TMPDIR/.mmry-stop-count"
    _sc_fire false
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "the Stop after a save spoke: $status $output"; return 1; }
    _sc_pin_marker "$s"
    _sc_fire false
    _said || { echo "the same-second save silenced the following turn too: $status $output"; return 1; }
}

@test "34973 same second: a save in the reminder's own turn, in the second that turn ends, does not silence the next turn" {
    _sc_fire false
    _said || return 1
    local s; s="$(date +%s)"
    printf '%s\n' "$s" > "$TEST_TMPDIR/.mmry-last-save"
    : > "$TEST_TMPDIR/.mmry-stop-count"
    _sc_fire true
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "the reminder's own turn: $status $output"; return 1; }
    _sc_pin_marker "$s"
    _sc_fire false
    _said || { echo "the save in the reminder's own turn silenced the next turn: $status $output"; return 1; }
}

@test "34973 same second: a save newer than the one already honoured still silences the next Stop" {
    _sc_fire false
    _said || return 1
    local s; s="$(date +%s)"
    printf '%s\n' "$s" > "$TEST_TMPDIR/.mmry-last-save"
    _sc_fire false
    [[ "$status" -eq 0 ]] || return 1
    _sc_pin_marker "$s"
    printf '%s\n' "$(( s + 1 ))" > "$TEST_TMPDIR/.mmry-last-save"
    _sc_fire false
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "a new save did not silence the next Stop: $status $output"; return 1; }
}

@test "34973 same second: Codex is unchanged and keeps no record of the save it honoured" {
    touch -t 202001010000 "$TEST_TMPDIR/.mmry-stop-checked"
    date +%s > "$TEST_TMPDIR/.mmry-last-save"
    run env MMRY_HOST=codex bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" < /dev/null'
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "Codex spoke after a save: $status $output"; return 1; }
    [[ ! -e "$TEST_TMPDIR/.mmry-stop-save-seen" ]] || { echo "Codex wrote the Claude Code record"; return 1; }
}

@test "34973: a save made in the turn the reminder caused does not silence the next turn's reminder" {
    _sc_fire false
    _said || return 1
    sleep 1
    date +%s > "$TEST_TMPDIR/.mmry-last-save"
    : > "$TEST_TMPDIR/.mmry-stop-count"
    sleep 1
    _sc_fire true
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "the reminder's own turn: $status $output"; return 1; }
    sleep 1
    _sc_fire false
    _said || { echo "the turn after the save turn was silenced: $status $output"; return 1; }
}

@test "34973 TC6: the turn the reminder caused (stop_hook_active true) exits 0 with no directive, so it cannot loop" {
    _sc_fire false
    _said || return 1
    local count_before; count_before="$(cat "$TEST_TMPDIR/.mmry-stop-count")"
    _sc_fire true
    [[ "$status" -eq 0 ]] || { echo "exit $status on the reminder's own turn: $output"; return 1; }
    [[ -z "$output" ]] || { echo "said: $output"; return 1; }
    [[ "$(cat "$TEST_TMPDIR/.mmry-stop-count")" == "$count_before" ]] || { echo "the count moved"; return 1; }
    # Repeated continuations stay quiet only once per reminder: a second true without a new reminder
    # is a turn something else continued (a formation message), which is real work and is prompted.
    # #35312: after the skip above it is prompted once it has done new work, as here.
    _sc_work
    _sc_fire true
    _said || { echo "a continuation the reminder did not cause was silenced: $status $output"; return 1; }
    _sc_fire true
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "the turn that reminder caused prompted again: $status $output"; return 1; }
}

@test "34973: stop_hook_active true from another session's reminder does not silence this session" {
    _sc_stop other-session false
    run env -u MMRY_HOST CLAUDE_SESSION_ID=other-session \
        bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" < "'"$TEST_TMPDIR"'/stop.json"'
    _said || return 1
    _sc_fire true
    _said || { echo "another session's reminder silenced this one: $status"; return 1; }
}

@test "34973: a formation renewal turn stays quiet and leaves the count and marker as they were" {
    _sc_fire false
    _said || return 1
    _sc_fire true
    local count_before marker_before
    count_before="$(cat "$TEST_TMPDIR/.mmry-stop-count")"
    marker_before="$(cat "$TEST_TMPDIR/.mmry-stop-checked.at")"
    date +%s > "$TEST_TMPDIR/.mmry-renewal-turn-bats-34973-sc"
    sleep 1
    _sc_fire true
    [[ "$status" -eq 0 && -z "$output" ]] || { echo "the renewal turn prompted: $status $output"; return 1; }
    [[ ! -e "$TEST_TMPDIR/.mmry-renewal-turn-bats-34973-sc" ]] || { echo "the renewal marker was not spent"; return 1; }
    [[ "$(cat "$TEST_TMPDIR/.mmry-stop-count")" == "$count_before" ]] || return 1
    [[ "$(cat "$TEST_TMPDIR/.mmry-stop-checked.at")" == "$marker_before" ]] || { echo "the renewal turn restamped the marker"; return 1; }
}

@test "34973: an ordinary Stop with no reminder pending never waits on stdin" {
    # Stdin held open and never written: the common path must not read it (formation-renewal-turn.bats
    # pins the same for the renewal check).
    local t0 t1
    t0="$(date +%s%N)"
    env -u MMRY_HOST CLAUDE_SESSION_ID=bats-34973-sc bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh" \
        < <(sleep 8 2>/dev/null) >/dev/null 2>&1 || true
    t1="$(date +%s%N)"
    (( (t1 - t0) / 1000000 < 2000 )) || { echo "waited $(( (t1 - t0) / 1000000 )) ms on stdin"; return 1; }
}

@test "stop-check: old marker (>900s) triggers block again" {
    # #29912 — debounce extended from 120s to 900s. Use a clearly-old marker.
    touch -t 202001010000.00 "$TEST_TMPDIR/.mmry-stop-checked"
    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    # #35312: the reminder is the Stop additionalContext object on stdout, exit 0.
    [[ "$output" == *'Save what is new since the last memory'* ]]
}

# --- #30642 delivery contract ----------------------------------------------

@test "stop-check: the directive is in Stop additionalContext on stdout, the non-error channel (#35312, was #30642 stderr)" {
    # Capture stdout only; the parsed additionalContext is what the model reads.
    run bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>/dev/null'
    local ctx
    ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$output")" || return 1
    [[ "$ctx" == *'Save what is new since the last memory'* ]] || return 1
    [[ "$ctx" == *'save-memory.sh'* ]] || return 1
    [[ "$ctx" == *'skip'* ]]
}

@test "stop-check: stdout is one Stop additionalContext object, with no decision, reason or systemMessage (#35312, was #30642)" {
    # #30642 kept stdout empty because exit 2 discards it. #35312 delivers on stdout with exit 0, and a
    # "decision":"block" there is recorded as a hook error just like exit 2 (measured), so none is sent.
    run bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>/dev/null'
    [[ "$(jq -r 'keys | join(",")' <<<"$output")" == "hookSpecificOutput" ]] || { echo "keys: $output"; return 1; }
    [[ "$(jq -r '.hookSpecificOutput | keys | join(",")' <<<"$output")" == "additionalContext,hookEventName" ]] || return 1
    ! jq -e 'has("decision") or has("reason") or has("systemMessage") or has("continue")' <<<"$output" >/dev/null || return 1
    ! jq -e '.hookSpecificOutput | has("decision") or has("reason")' <<<"$output" >/dev/null
}

@test "stop-check: does not use systemMessage (user-only) anywhere (#30642)" {
    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    [[ "$output" != *'systemMessage'* ]] || return 1
    # Old status-line phrasing must be gone.
    [[ "$output" != *'Mnemo: saving important memories'* ]]
}

@test "stop-check: the directive the model reads carries no literal backslash-n or escaped quotes (#35312, was #30642 regression)" {
    # The JSON escaping must not leak into the text: once parsed, the directive is clean.
    run bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>/dev/null'
    local ctx
    ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$output")" || return 1
    [[ "$ctx" != *'\n'* ]] || return 1
    [[ "$ctx" != *'\"'* ]]
}

@test "stop-check: directive is a single imperative with an explicit skip clause" {
    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    [[ "$output" == *'Save what is new since the last memory'* ]] || return 1
    [[ "$output" == *'save-memory.sh'* ]] || return 1
    [[ "$output" == *'skip'* ]]
}

# --- #29912 escalation / anchoring contract --------------------------------

@test "stop-check: increments firings counter on each unique trigger" {
    bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh" >/dev/null 2>&1 || true
    local first
    first="$(cat "$TEST_TMPDIR/.mmry-stop-count" 2>/dev/null)"
    [[ "$first" == "1" ]] || return 1

    # Force the marker old so the next call is not debounced.
    touch -t 202001010000.00 "$TEST_TMPDIR/.mmry-stop-checked"
    bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh" >/dev/null 2>&1 || true
    local second
    second="$(cat "$TEST_TMPDIR/.mmry-stop-count" 2>/dev/null)"
    [[ "$second" == "2" ]]
}

@test "stop-check: compliance escalation triggers at 3+ firings without save" {
    # Pre-set counter to 2 so this firing becomes the 3rd.
    echo "2" > "$TEST_TMPDIR/.mmry-stop-count"
    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    [[ "$output" == *'You have skipped 3 Stop firings without saving'* ]] || return 1
    [[ "$output" == *'briefly state'* ]]
}

@test "stop-check: no escalation on first firing" {
    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    [[ "$output" != *'You have skipped'* ]]
}

@test "stop-check: surfaces last-save anchor when .mmry-last-save exists" {
    # 5-minute-old save.
    python_or_date_ts=$(($(date +%s) - 300))
    echo "$python_or_date_ts" > "$TEST_TMPDIR/.mmry-last-save"

    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    [[ "$output" == *'Your last save was 5 minute(s) ago'* ]] || return 1
    [[ "$output" == *'save only what is new'* ]]
}

@test "stop-check: no last-save clause when sentinel absent" {
    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    [[ "$output" != *'Your last save was'* ]]
}

@test "stop-check: successful save (deleting counter file) drops escalation" {
    # Counter reset is what mmry-client.sh's _mmry_mark_save_success does.
    echo "5" > "$TEST_TMPDIR/.mmry-stop-count"
    rm -f "$TEST_TMPDIR/.mmry-stop-count"  # simulate save success reset
    run bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh"
    _said || return 1
    [[ "$output" != *'You have skipped'* ]]
}

# --- #31245 QA (2026-09-22): Claude Code control for the marker-plus-save state ----------------

@test "stop-check: on Claude Code a save recorded after the last reminder makes the next Stop quiet (#34973, was #31245 TC4)" {
    # #31245 kept Claude Code prompting in this state because it changed nothing on Claude Code then.
    # #34973 moved Claude Code to a prompt on every turn, and its test case 5 asks for exactly this:
    # "after a save, the next Stop is quiet". A save since the last reminder is the only evidence the
    # hook has that nothing is outstanding. The marker is aged with touch -t rather than touch -d,
    # which BSD touch on macOS does not have.
    touch -t 202001010000.00 "$TEST_TMPDIR/.mmry-stop-checked"
    date +%s > "$TEST_TMPDIR/.mmry-last-save"
    run env -u MMRY_HOST bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>&1 1>/dev/null < /dev/null'
    [[ "$status" -eq 0 ]] || { echo "exit $status, expected 0: $output"; return 1; }
    [[ -z "$output" ]]
}

@test "stop-check: on Claude Code a save from before the last reminder still prompts, with the last-save clause" {
    printf '%s\n' "$(( $(date +%s) - 120 ))" > "$TEST_TMPDIR/.mmry-last-save"
    touch "$TEST_TMPDIR/.mmry-stop-checked"
    run env -u MMRY_HOST bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>/dev/null < /dev/null'
    _said || { echo "expected the reminder: $status $output"; return 1; }
    [[ "$output" == *'Save what is new since the last memory'* ]] || return 1
    [[ "$output" == *'Your last save was 2 minute(s) ago'* ]]
}
