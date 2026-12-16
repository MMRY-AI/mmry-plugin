#!/usr/bin/env bats
# coordination-agent-cutoff.bats - a helper agent never takes its parent's messages, even when its event
# is cut off (#32010 run 3, the lead's rule of 2026-12-16 9:21 AM PT; finding-agent-swallow-seat3.md).
#
# THE RULE: when the hook cannot tell whose event it is, it shows nothing and does not move the position.
# The message waits for the next event that can be read.
#
# A large tool result makes a large event, and the reader gives up at its time limit with only the start of
# it. That start does not parse, so agent_id, session_id and the event name all came back empty, the check
# fell back to the session id in the environment (the parent's), and polled, printed and marked the
# parent's messages inside the agent. Every cut-off below is made with MMRY_HOOK_READ_TIMEOUT and a pipe
# that stays open, never by depending on how fast this machine is. Each has a Team message and a
# Coordination Formation message waiting, through the whole hook and the stand-in service.

load '../helpers/coordination-stub'

setup() {
    cf_setup
    cf_team 901 08:00:00 "team says hello" '.recipientMemberID = 713'
    cf_table 1001 08:05:00 "table says hello"
    BIG="$(printf 'r%.0s' $(seq 1 20000))"
}

# The fields a hook event carries, in the order Claude Code sends them (docs/evidence/31991: session_id,
# prompt_id, permission_mode, agent_id, agent_type, effort, hook_event_name, tool_name, tool_input).
# _claude_event AGENT_ID TOOL_INPUT TOOL_RESPONSE      (AGENT_ID empty for the session's own event)
_claude_event() {
    local agent=""
    [[ -z "$1" ]] || agent='"agent_id":"'"$1"'","agent_type":"general-purpose",'
    printf '{"session_id":"%s","prompt_id":"p-1","permission_mode":"default",%s"effort":{"level":"high"},"hook_event_name":"PostToolUse","tool_name":"Read","tool_input":%s,"tool_response":%s,"tool_use_id":"t-1"}' \
        "$SID" "$agent" "$2" "$3"
}
# The same for Codex, in schema.rs order (session_id, turn_id, ..., hook_event_name, model,
# permission_mode, agent_id, agent_type, tool_name, tool_use_id, tool_input, tool_response).
_codex_event() {
    local agent=""
    [[ -z "$1" ]] || agent='"agent_id":"'"$1"'","agent_type":"default",'
    printf '{"session_id":"%s","turn_id":"turn-1","transcript_path":null,"cwd":"/work","hook_event_name":"PostToolUse","model":"gpt-5","permission_mode":"default",%s"tool_name":"Bash","tool_use_id":"call-1","tool_input":%s,"tool_response":%s}' \
        "$SID" "$agent" "$2" "$3"
}

# _cut EVENT KEEP [VAR=value ...]   the hook reads the first KEEP characters of EVENT; the pipe then stays
# open past the 1-second read limit and the rest never arrives. $output is what was shown (tool mode).
_cut() {
    local event="$1" keep="$2"; shift 2
    printf '%s' "${event:0:keep}" > "$STUB/head"
    run env -u MMRY_HOST "${CF_ENV[@]}" SECONDS=-100000 MMRY_HOOK_READ_TIMEOUT=1 "$@" \
        bash -c '{ cat "$2"; sleep 2; } | bash "$1/formation-check.sh" 2>&1' _ "$HANDLERS" "$STUB/head"
}
# _whole EVENT [VAR=value ...]       the whole event, read in time.
_whole() {
    local event="$1"; shift
    printf '%s' "$event" > "$STUB/head"
    run env -u MMRY_HOST "${CF_ENV[@]}" SECONDS=-100000 "$@" \
        bash -c 'bash "$1/formation-check.sh" < "$2" 2>&1' _ "$HANDLERS" "$STUB/head"
}
# Where in EVENT the text NEEDLE starts, plus OFFSET.
_at() { local before="${1%%"$2"*}"; echo $(( ${#before} + ${3:-0} )); }

_polls()  { grep -c 'GET /api/formations/145/transmissions' "$STUB/log" || true; }
_state()  { cat "${TMPDIR}/.mmry-formation-${SID}" "${TMPDIR}/.mmry-table-${SID}" 2>/dev/null || true; }
_shows_both() {
    [[ "$output" == *"team says hello"* && "$output" == *"table says hello"* ]] || { echo "not both shown: $output"; return 1; }
    [ "$(grep -o 'team says hello' <<< "$output" | wc -l | tr -d ' ')" = "1" ] || { echo "$output"; return 1; }
    [ "$(grep -o 'table says hello' <<< "$output" | wc -l | tr -d ' ')" = "1" ] || { echo "$output"; return 1; }
}
_shows_neither() {
    [[ "$output" != *"team says hello"* && "$output" != *"table says hello"* ]] || { echo "shown: $output"; return 1; }
}

# ---- 1 ----------------------------------------------------------------------------------------------
@test "32010 cut-off 1: an agent's large result, cut off, shows neither message, polls nothing, marks nothing" {
    local ev before; ev="$(_claude_event agent-7 '{"file_path":"/x"}' "\"$BIG\"")"
    before="$(_state)"
    _cut "$ev" "$(_at "$ev" '"tool_response"' 5000)"
    [ -z "$output" ] || { echo "the agent was shown: $output"; return 1; }
    [ "$(_polls)" = "0" ] || { cat "$STUB/log"; return 1; }
    [ "$(_state)" = "$before" ] || { echo "the position moved"; _state; return 1; }
    # The parent's next event shows both, once; the one after shows neither.
    cf_check tool
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    _shows_both
    cf_check tool
    _shows_neither
}

# ---- 2 ----------------------------------------------------------------------------------------------
@test "32010 cut-off 2: the parent's own large result, cut off, delivers on that event" {
    local ev; ev="$(_claude_event "" '{"file_path":"/x"}' "\"$BIG\"")"
    _cut "$ev" "$(_at "$ev" '"tool_response"' 5000)"
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    _shows_both
    [ "$(cf_position)" = "160 2026-12-16T08:05:00 1001" ] || { cf_position; return 1; }
    cf_check tool
    _shows_neither
}

# ---- 3 ----------------------------------------------------------------------------------------------
@test "32010 cut-off 3: five large results in a row from the parent do not put a message off past the run" {
    local ev i; ev="$(_claude_event "" '{"file_path":"/x"}' "\"$BIG\"")"
    for i in 1 2 3 4 5; do
        [[ "$i" != 3 ]] || cf_table 1002 08:10:00 "said during the run"
        _cut "$ev" "$(_at "$ev" '"tool_response"' 3000)"
        case "$i" in
            1) _shows_both || { echo "[$i]"; return 1; } ;;
            3) [[ "$output" == *"said during the run"* ]] || { echo "[$i] $output"; return 1; } ;;
            *) [[ "$output" != *"hello"* && "$output" != *"said during the run"* ]] || { echo "[$i] repeated: $output"; return 1; } ;;
        esac
    done
}

# ---- 4 ----------------------------------------------------------------------------------------------
@test "32010 cut-off 4: text cut off before the agent field can be ruled out polls nothing, and the next readable event delivers" {
    local who ev before
    for who in agent-7 ""; do
        ev="$(_claude_event "$who" '{"file_path":"/x"}' "\"$BIG\"")"
        before="$(_state)"; : > "$STUB/log"
        # Cut inside the fields that come before agent_id: whose event it is cannot be told.
        _cut "$ev" "$(_at "$ev" '"permission_mode"' 4)"
        [ -z "$output" ] || { echo "[$who] shown: $output"; return 1; }
        [ "$(_polls)" = "0" ] || { echo "[$who]"; cat "$STUB/log"; return 1; }
        [ "$(_state)" = "$before" ] || { echo "[$who] the position moved"; return 1; }
    done
    # Cut part way through an agent's id: still cannot be ruled out.
    ev="$(_claude_event agent-7777 '{"file_path":"/x"}' "\"$BIG\"")"
    _cut "$ev" "$(_at "$ev" 'agent-7777' 5)"
    [ -z "$output" ] && [ "$(_polls)" = "0" ] || { echo "half an agent id: $output"; return 1; }
    cf_check prompt
    _shows_both
}

# ---- 5 ----------------------------------------------------------------------------------------------
@test "32010 cut-off 5: the parent's small and large results that contain the text agent_id both deliver" {
    # Small and whole: the text is in the tool's input and output, as a key and inside a string.
    local small; small="$(_claude_event "" '{"agent_id":"fake-1","command":"grep agent_id"}' '{"agent_id":"fake-2","stdout":"\"agent_id\": \"fake-3\""}')"
    _whole "$small"
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    _shows_both
    # Large and cut off, with the same words in the tool's input and the start of its output.
    cf_team 902 08:20:00 "team says more"
    cf_table 1003 08:25:00 "table says more"
    local large; large="$(_claude_event "" '{"agent_id":"fake-1"}' "{\"agent_id\":\"fake-2\",\"text\":\"$BIG\"}")"
    _cut "$large" "$(_at "$large" '"tool_response"' 4000)"
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"team says more"* && "$output" == *"table says more"* ]] || { echo "$output"; return 1; }
}

# ---- Codex runs the same file ----------------------------------------------------------------------
@test "32010 cut-off: Codex-shaped events, cut off, follow the same rule" {
    local ev before
    ev="$(_codex_event agent-c1 '{"command":"cat big.log"}' "\"$BIG\"")"
    before="$(_state)"
    _cut "$ev" "$(_at "$ev" '"tool_response"' 5000)" MMRY_HOST=codex CODEX_SESSION_ID="$SID"
    [ "$(_polls)" = "0" ] || { echo "a Codex helper polled"; cat "$STUB/log"; return 1; }
    [[ "$output" != *"hello"* ]] || { echo "$output"; return 1; }
    [ "$(_state)" = "$before" ] || { echo "the position moved"; return 1; }
    ev="$(_codex_event "" '{"command":"cat big.log"}' "\"$BIG\"")"
    _cut "$ev" "$(_at "$ev" '"tool_response"' 5000)" MMRY_HOST=codex CODEX_SESSION_ID="$SID"
    [ "$(_polls)" = "1" ] || { echo "the Codex session's own event did not poll"; cat "$STUB/log"; return 1; }
    _shows_both
}

# ---- The events with no tool fields ----------------------------------------------------------------
@test "32010 cut-off: a prompt cut off loses nothing: no poll, and the next readable event delivers" {
    local ev before
    ev="$(printf '{"session_id":"%s","prompt_id":"p-2","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"%s"}' "$SID" "$BIG")"
    before="$(_state)"
    _cut "$ev" "$(_at "$ev" '"prompt"' 5000)"
    [ "$(_polls)" = "0" ] || { cat "$STUB/log"; return 1; }
    [ "$(_state)" = "$before" ] || { echo "the position moved"; return 1; }
    cf_check prompt
    _shows_both
}
