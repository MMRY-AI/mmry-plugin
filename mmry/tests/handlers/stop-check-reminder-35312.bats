#!/usr/bin/env bats
# stop-check-reminder-35312.bats - the end-of-turn save reminder reads as a reminder and does not repeat
# after a skip (#35312).
#
# WHY. On Claude Code stop-check delivered the reminder as stderr with exit 2. Claude Code records that
# as a hook ERROR and raises "stop hook problem" on the person's screen, at the end of almost every turn
# (Eric, 2026-12-05: "It's nto an error it is a legitimate check"). Measured on Claude Code 2.1.337
# (plans/MMRY/v1.40/35312/measurement-35312-N.md): exit 2 and a JSON "decision":"block" both land in
# hookErrors with a stop-hook-error notification; Stop hookSpecificOutput.additionalContext with exit 0
# reaches the model as "Stop hook additional context" and raises nothing. So the reminder now goes out
# that way.
#
# AND A SKIP IS REMEMBERED. When the turn the reminder caused ends with no save, the assistant has
# decided nothing is worth keeping. The next Stop stays quiet until new work has been done: a tool call
# in the transcript after that point other than a read-only one, or 15 minutes. A save still silences
# the next Stop as before (#34973 test case 5).

load '../helpers/test-helper'

SID="bats-35312"

setup() {
    rm -f "$TEST_TMPDIR"/.mmry-stop-* "$TEST_TMPDIR/.mmry-last-save"
    TRANSCRIPT="$TEST_TMPDIR/transcript-35312.jsonl"
    printf '%s\n' '{"type":"user","message":{"role":"user","content":"hello"}}' > "$TRANSCRIPT"
    unset CLAUDE_CODE_SESSION_ID MMRY_HOOK_LAUNCH_SECS
}

# One Claude Code Stop for $SID, stop_hook_active $1, with the transcript path, as Claude Code runs it
# (CLAUDE_PROJECT_DIR set, the payload on stdin). Sets status, OUT, ERR.
_fire() {
    printf '{"session_id":"%s","transcript_path":"%s","hook_event_name":"Stop","stop_hook_active":%s,"last_assistant_message":"done"}' \
        "$SID" "$TRANSCRIPT" "$1" > "$TEST_TMPDIR/stop.json"
    status=0
    env -u MMRY_HOST CLAUDE_SESSION_ID="$SID" CLAUDE_PROJECT_DIR="$TEST_TMPDIR" bash "$PLUGIN_ROOT/hooks-handlers/stop-check.sh" \
        < "$TEST_TMPDIR/stop.json" > "$TEST_TMPDIR/out" 2> "$TEST_TMPDIR/err" || status=$?
    OUT="$(cat "$TEST_TMPDIR/out")"
    ERR="$(cat "$TEST_TMPDIR/err")"
}

# The assistant used tool $1 (appends a transcript line in Claude Code's own shape).
_tool() {
    printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_%s","name":"%s","input":{}}]}}\n' \
        "$RANDOM" "$1" >> "$TRANSCRIPT"
}

# True when this Stop delivered the reminder the 35312 way.
_reminded() {
    [[ "$status" -eq 0 ]] || return 1
    [[ -z "$ERR" ]] || return 1
    jq -e '.hookSpecificOutput.hookEventName == "Stop"
           and (.hookSpecificOutput.additionalContext | startswith("Save what is new since the last memory"))' \
        <<<"$OUT" >/dev/null 2>&1
}
_quiet() { [[ "$status" -eq 0 && -z "$OUT" && -z "$ERR" ]]; }

# ---- requirement 1 and 2: delivered as additionalContext, never as an error ------------------------

@test "35312 R1/R2: a Stop with unsaved work delivers the directive as Stop additionalContext, exit 0, nothing on stderr" {
    _fire false
    _reminded || { echo "status $status, stdout [$OUT], stderr [$ERR]"; return 1; }
}

@test "35312 R1: the payload is one JSON object that parses, with the directive's quotes escaped" {
    _fire false
    local ctx
    ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$OUT")" || { echo "not JSON: $OUT"; return 1; }
    [[ "$ctx" == *'call "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/save-memory.sh" with --context for each'* ]] \
        || { echo "the directive lost its quoted command: $ctx"; return 1; }
    [[ "$(jq -r 'keys | join(",")' <<<"$OUT")" == "hookSpecificOutput" ]] || { echo "extra top-level keys: $OUT"; return 1; }
}

@test "35312 R1: nothing in the Claude Code output asks Claude Code to block (no decision, no exit 2)" {
    _fire false
    [[ "$status" -ne 2 ]] || return 1
    ! jq -e 'has("decision") or has("reason") or has("continue")' <<<"$OUT" >/dev/null 2>&1 \
        || { echo "a blocking field is present: $OUT"; return 1; }
}

# ---- requirement 3: a skip is not reminded again until new work -------------------------------------

@test "35312 R3: reminder shown, no save, the next Stop with no new work is quiet" {
    _fire false; _reminded || { echo "first: $status [$OUT] [$ERR]"; return 1; }
    _fire true;  _quiet    || { echo "the reminder's own turn spoke: $status [$OUT] [$ERR]"; return 1; }
    _fire false; _quiet    || { echo "the turn after a skip was reminded: $status [$OUT] [$ERR]"; return 1; }
    _fire false; _quiet    || { echo "a second quiet turn was reminded: $status [$OUT] [$ERR]"; return 1; }
}

@test "35312 R3: after a skip, the next Stop after new work (a tool that changes something) reminds again" {
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    _fire false; _quiet || { echo "no new work yet, but reminded"; return 1; }
    _tool Edit
    _fire false; _reminded || { echo "new work was not reminded: $status [$OUT] [$ERR]"; return 1; }
}

@test "35312 R3: Bash and Write count as new work" {
    local t
    for t in Bash Write; do
        rm -f "$TEST_TMPDIR"/.mmry-stop-*
        _fire false; _reminded || return 1
        _fire true;  _quiet || return 1
        _tool "$t"
        _fire false; _reminded || { echo "$t did not count as new work: $status [$OUT]"; return 1; }
    done
}

@test "35312 R3: read-only tools (Read, Grep, Glob, WebFetch, WebSearch) are not new work" {
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    _tool Read; _tool Grep; _tool Glob; _tool WebFetch; _tool WebSearch
    _fire false; _quiet || { echo "a read-only turn was reminded: $status [$OUT]"; return 1; }
}

@test "35312 R3: work done BEFORE the skip does not count as new work after it" {
    _tool Edit; _tool Bash
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    _fire false; _quiet || { echo "earlier work re-triggered the reminder after a skip: $status [$OUT]"; return 1; }
}

@test "35312 R3: after a skip, 15 minutes is new enough on its own" {
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    local f="$TEST_TMPDIR/.mmry-stop-skipped-$SID" at off
    [[ -f "$f" ]] || { echo "no skip recorded"; return 1; }
    read -r at off < "$f"
    printf '%s %s\n' "$(( at - 901 ))" "$off" > "$f"
    _fire false; _reminded || { echo "a skip older than 15 minutes still silenced: $status [$OUT]"; return 1; }
}

@test "35312 R3 (34973 TC5 kept): a save still silences the next Stop, and the turn after work is reminded" {
    _fire false; _reminded || return 1
    sleep 1
    date +%s > "$TEST_TMPDIR/.mmry-last-save"
    : > "$TEST_TMPDIR/.mmry-stop-count"
    _fire false; _quiet || { echo "the Stop after a save spoke: $status [$OUT]"; return 1; }
    sleep 1
    _tool Edit
    _fire false; _reminded || { echo "the turn after the quiet one was not reminded: $status [$OUT]"; return 1; }
}

@test "35312 R3: a save made in the reminder's own turn is not a skip" {
    _fire false; _reminded || return 1
    sleep 1
    date +%s > "$TEST_TMPDIR/.mmry-last-save"
    _fire true; _quiet || return 1
    [[ ! -e "$TEST_TMPDIR/.mmry-stop-skipped-$SID" ]] || { echo "a save was recorded as a skip"; return 1; }
    sleep 1
    _fire false; _reminded || { echo "the turn after a saving reminder turn was silenced: $status [$OUT]"; return 1; }
}

@test "35312 R3: a quiet skipped Stop does not raise the skip count or escalate" {
    _fire false; _reminded || return 1
    local before; before="$(cat "$TEST_TMPDIR/.mmry-stop-count")"
    _fire true; _fire false; _fire false
    [[ "$(cat "$TEST_TMPDIR/.mmry-stop-count")" == "$before" ]] || { echo "count moved on quiet Stops"; return 1; }
}

@test "35312 R3: with no readable transcript the hook cannot see new work, so it reminds (delivery is never lost)" {
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    rm -f "$TRANSCRIPT"
    _fire false; _reminded || { echo "no transcript, and the reminder was dropped: $status [$OUT]"; return 1; }
}

@test "35312 R3: a transcript that shrank after the skip (rewritten or compacted) still gets the reminder" {
    # The skip records where the transcript ended. If the file is now shorter, the bytes after that point
    # no longer exist and new work cannot be seen there, so the hook reminds rather than stay quiet.
    _tool Edit; _tool Bash; _tool Write
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    printf '%s\n' '{"type":"user","message":{"role":"user","content":"compacted"}}' > "$TRANSCRIPT"
    _fire false; _reminded || { echo "a shrunk transcript silenced the reminder: $status [$OUT] [$ERR]"; return 1; }
}

@test "35312 R3: another session's skip does not silence this session" {
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    local keep="$SID"; SID="bats-35312-other"
    _fire false; _reminded || { echo "another session's skip silenced this one: $status [$OUT]"; SID="$keep"; return 1; }
    SID="$keep"
}

@test "35312 R3: a Windows transcript path (escaped backslashes in the payload) is read" {
    # Claude Code on Windows sends "C:\\Users\\..." in JSON. The hook must turn it into a path bash can
    # open; on this platform the forward-slash form of TEST_TMPDIR stands in for it.
    _fire false; _reminded || return 1
    _fire true;  _quiet || return 1
    local real="$TRANSCRIPT"
    TRANSCRIPT="${real//\//\\\\}"
    _fire false
    TRANSCRIPT="$real"
    _quiet || { echo "the escaped path was not read (no transcript would remind): $status [$OUT]"; return 1; }
    _tool Edit
    TRANSCRIPT="${real//\//\\\\}"
    _fire false
    TRANSCRIPT="$real"
    _reminded || { echo "new work behind an escaped path was not seen: $status [$OUT]"; return 1; }
}

# ---- requirement 2 on older Claude Code: the channel follows the client version ----------------------
# Measured 2026-12-06 (plans/MMRY/v1.40/35312/measurement-35312-N.md, older versions): Claude Code
# 2.0.77 to 2.1.162 accept Stop additionalContext and DROP it, so the assistant never sees the reminder;
# 2.1.163 (2026-06-04) is the first that delivers it. Every transcript line carries "version", so the
# hook reads the client's version there and keeps the #30642 delivery (stderr, exit 2) below 2.1.163.

# The session's client is version $1 (a transcript line in Claude Code's shape).
_client() {
    printf '{"type":"user","version":"%s","message":{"role":"user","content":"hi"}}\n' "$1" >> "$TRANSCRIPT"
}
_reminded_old() {
    [[ "$status" -eq 2 && -z "$OUT" && "$ERR" == 'Save what is new since the last memory'* ]]
}

@test "35312 R2: on Claude Code older than 2.1.163 the reminder keeps stderr and exit 2, which those versions deliver" {
    local v
    for v in 2.1.162 2.1.100 2.0.77 1.0.128; do
        rm -f "$TEST_TMPDIR"/.mmry-stop-* "$TEST_TMPDIR/.mmry-last-save"
        printf '%s\n' '{"type":"user","message":{"role":"user","content":"hello"}}' > "$TRANSCRIPT"
        _client "$v"
        _fire false
        _reminded_old || { echo "$v: status $status, stdout [$OUT], stderr [$ERR]"; return 1; }
    done
}

@test "35312 R2: on Claude Code 2.1.163 and later the reminder is Stop additionalContext" {
    local v
    for v in 2.1.163 2.1.200 2.1.337 2.2.0 3.0.1; do
        rm -f "$TEST_TMPDIR"/.mmry-stop-* "$TEST_TMPDIR/.mmry-last-save"
        printf '%s\n' '{"type":"user","message":{"role":"user","content":"hello"}}' > "$TRANSCRIPT"
        _client "$v"
        _fire false
        _reminded || { echo "$v: status $status, stdout [$OUT], stderr [$ERR]"; return 1; }
    done
}

@test "35312 R2: the client version is the LAST one in the transcript (a session that updated mid-way)" {
    _client 2.1.100; _client 2.1.337
    _fire false; _reminded || { echo "an updated session got the old channel: $status [$OUT] [$ERR]"; return 1; }
    rm -f "$TEST_TMPDIR"/.mmry-stop-*
    _client 2.1.162
    _fire false; _reminded_old || { echo "last version 2.1.162 got the new channel: $status [$OUT] [$ERR]"; return 1; }
}

@test "35312 R2: an unreadable or odd version, or no transcript, uses Stop additionalContext (the current client's channel)" {
    _client "abc"
    _fire false; _reminded || { echo "odd version: $status [$OUT] [$ERR]"; return 1; }
    rm -f "$TEST_TMPDIR"/.mmry-stop-* "$TRANSCRIPT"
    _fire false; _reminded || { echo "no transcript: $status [$OUT] [$ERR]"; return 1; }
}

@test "35312 R2: run without CLAUDE_PROJECT_DIR (not launched by Claude Code) it reads no stdin and uses Stop additionalContext" {
    _client 2.1.100
    local t0 t1
    t0=$SECONDS
    run env -u MMRY_HOST -u CLAUDE_PROJECT_DIR CLAUDE_SESSION_ID="$SID" bash -c \
        'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" 2>/dev/null < <(sleep 6)'
    t1=$SECONDS
    (( t1 - t0 < 2 )) || { echo "waited $(( t1 - t0 )) s on stdin"; return 1; }
    [[ "$status" -eq 0 && "$output" == '{"hookSpecificOutput":{"hookEventName":"Stop"'* ]] || { echo "$status $output"; return 1; }
}

@test "35312 R2/R3: on an old client a skip still waits for new work, and the turn after work is reminded the old way" {
    _client 2.1.100
    _fire false; _reminded_old || return 1
    _fire true;  _quiet || { echo "the reminder's own turn spoke: $status [$OUT] [$ERR]"; return 1; }
    _fire false; _quiet || { echo "no new work, but reminded: $status [$OUT] [$ERR]"; return 1; }
    _tool Edit
    _fire false; _reminded_old || { echo "new work on an old client: $status [$OUT] [$ERR]"; return 1; }
}

# ---- Codex is unchanged ----------------------------------------------------------------------------

@test "35312: Codex still answers on UserPromptSubmit with its own additionalContext, and keeps no skip record" {
    run env MMRY_HOST=codex bash -c 'bash "'"$PLUGIN_ROOT"'/hooks-handlers/stop-check.sh" < /dev/null'
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"Save what is new since the last memory'* ]] \
        || { echo "Codex output changed: $output"; return 1; }
    ! ls "$TEST_TMPDIR"/.mmry-stop-skipped-* >/dev/null 2>&1 || { echo "Codex wrote a skip record"; return 1; }
}
