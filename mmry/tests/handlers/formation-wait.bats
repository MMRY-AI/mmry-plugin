#!/usr/bin/env bats
# #34433 (DD-216 in MMRY-AI/mmry): mark work as waiting on the person, formation-wait.sh, and the waits
# on the roster, the person's view and the Codex tools.
#
# LIGHT PHASE (Seat E, 2026-11-29): written first, red until the build phase (Seat C) adds
# hooks-handlers/formation-wait.sh, the two mmry-client.sh calls, the roster's "Waiting on you:" section,
# the person's view in formation-status.sh and the Codex tools formation_wait and formation_wait_clear.
#
# Every customer string is cmo-mmry's APPROVED set, byte for byte (v1.39/wording-drafts-34433-cmo.md):
# A1 and A2 the command help, A3 and A4 the answers, R1 to R4 the refusals (the server's, printed as
# sent), A5 and A6 the roster heading and line, A9 and A10 the person's view. Member-typed text is
# always between >>> and <<<.
#
# The service is a fake transport: no network; each request is logged as "METHOD URL BODY". Routes per
# build-plan-34433-B: POST /api/formations/{id}/waits {sessionId, need} -> 201 {number, need};
# DELETE /api/formations/{id}/waits/{waitId}?sessionId= -> 204; GET /api/formations/{id} carries `waits`.
# Field names inside `waits` (number, raisedByMemberId, raisedByName, need, raisedAt, waitedMinutes,
# waited) are Seat E's proposal, matching FormationPersonWaitResponse in the mmry branch; Seat C confirms.
#
# Runs on GitHub CI only in this phase (the machine is over its load limit).

load '../helpers/test-helper'

setup() {
    HH="$PLUGIN_ROOT/hooks-handlers"
    SID="bats-wait-$$"
    LOG="$TEST_TMPDIR/wait.log"
    : > "$LOG"
    BIN="$TEST_TMPDIR/wait-bin"
    mkdir -p "$BIN"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI that answers by method: FAKE_<METHOD>_CODE and FAKE_<METHOD>_BODY.
out=""; prev=""; url=""; method="GET"; data=""
for arg in "$@"; do
    [[ "$prev" == "-o" ]] && out="$arg"
    [[ "$prev" == "-X" ]] && method="$arg"
    [[ "$prev" == "-d" || "$prev" == "--data" || "$prev" == "--data-binary" || "$prev" == "--data-raw" ]] && data="$arg"
    [[ "$arg" == http* ]] && url="$arg"
    prev="$arg"
done
[[ "$data" == @* ]] && data="$(cat "${data#@}" 2>/dev/null)"
[[ -n "$data" && "$method" == "GET" ]] && method="POST"
printf '%s %s %s\n' "$method" "$url" "$data" >> "$FAKE_URL_LOG"
code_var="FAKE_${method}_CODE"; body_var="FAKE_${method}_BODY"
[[ -n "$out" ]] && printf '%s' "${!body_var:-}" > "$out"
printf '%s' "${!code_var:-200}"
exit 0
FAKECURL
    chmod +x "$BIN/curl"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1 MMRY_CONFIG_FILE="$TEST_TMPDIR/no-such-config.json" FAKE_URL_LOG="$LOG"
    unset MMRY_HOST CODEX_HOME CODEX_SESSION_ID CODEX_THREAD_ID
    export CLAUDE_CODE_SESSION_ID="$SID" CLAUDE_SESSION_ID="$SID"
    CODEX_DIR="$TEST_TMPDIR/codexhome"
    mkdir -p "$CODEX_DIR/mmry"
    bash "$HH/formation-state.sh" set 4242 "$SID" >/dev/null

    A1='/mmry:formation wait "<what is needed>": Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait.'
    A2='/mmry:formation wait clear <number>: Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster.'
    R1='Only the member that set this wait, from its own session, or the lead can clear it. Nothing was changed.'
    R2='There is no open wait with that number in this Formation. Nothing was changed.'
    R3='Say what you need from the person in 1 to 500 characters. Nothing was recorded.'
    R4='This Formation is no longer active, so no wait can be recorded or cleared. Nothing was changed.'
    ROSTER_ONE='{"formation":{"id":4242,"objective":"Ship 1.39"},"members":[{"id":11,"role":"Lead","email":"l@x","displayName":"Lead"},{"id":12,"role":"Wingman","email":"c@x","displayName":"Seat C","assignment":"Build 34433","progress":"Accepted","availability":"waiting on you and free for other work"}],"waits":[{"number":7,"raisedByMemberId":12,"raisedByName":"Seat C","need":"the staging API key","raisedAt":"2026-11-29T08:35:00Z","waitedMinutes":25,"waited":"25 minutes"}]}'
    ROSTER_NONE='{"formation":{"id":4242,"objective":"Ship 1.39"},"members":[{"id":11,"role":"Lead","email":"l@x","displayName":"Lead"}],"waits":[]}'
    LINE7='Member 12 >>> Seat C <<<: needs >>> the staging API key <<< for 25 minutes (wait 7)'
}

teardown() {
    bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    bash "$HH/formation-state.sh" clear "conv-wait-$$" >/dev/null 2>&1 || true
}

_assert_customer_typography() {
    # No em dash, en dash or curly quote in anything a customer may read (codex-formation-lead.bats's rule).
    if printf '%s' "$1" | grep -q $'\xe2\x80\x94\|\xe2\x80\x93\|\xe2\x80\x98\|\xe2\x80\x99\|\xe2\x80\x9c\|\xe2\x80\x9d'; then
        echo "customer text carries a dash or curly quote: $1"; return 1
    fi
}

_wait() { PATH="$BIN:$PATH" run env -u MMRY_HOST bash "$HH/formation-wait.sh" "$@"; }
_wait_codex() { PATH="$BIN:$PATH" run env MMRY_HOST=codex CODEX_HOME="$CODEX_DIR" CODEX_SESSION_ID="$SID" bash "$HH/formation-wait.sh" "$@"; }

# ---- the command help (A1, A2) ---------------------------------------------------------------------

@test "34433 W-01: help prints the two approved command lines, A1 then A2" {
    _wait help
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$output" = "$A1"$'\n'"$A2" ] || { echo "$output"; return 1; }
}

@test "34433 W-02: commands/formation.md and help.md carry A1 and A2 byte for byte, and no clear without a number" {
    for f in "$PLUGIN_ROOT/commands/formation.md" "$PLUGIN_ROOT/commands/help.md"; do
        grep -qF 'Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait.' "$f" || { echo "A1 missing in $f"; return 1; }
        grep -qF 'Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster.' "$f" || { echo "A2 missing in $f"; return 1; }
        ! grep -qF 'With no number, it clears your own open wait' "$f" || { echo "dropped no-number form in $f"; return 1; }
    done
}

# ---- Set (A3) ----------------------------------------------------------------------------------------

@test "34433 W-03: wait sends the need and this session to POST /waits and prints A3 with the wait number" {
    FAKE_POST_CODE=201 FAKE_POST_BODY='{"formationId":4242,"number":7,"need":"the staging API key"}' _wait "the staging API key"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$output" = 'Recorded as wait 7. Every member of this Formation and the person who started it can see that you are waiting on >>> the staging API key <<<. You are shown as free for other work, so the lead can give you something else.' ] || { echo "$output"; return 1; }
    grep -q "^POST http://fake.invalid/api/formations/4242/waits " "$LOG" || { cat "$LOG"; return 1; }
    local body; body="$(grep '^POST ' "$LOG" | head -n1 | cut -d' ' -f3-)"
    [ "$(printf '%s' "$body" | jq -r '.sessionId')" = "$SID" ] || { echo "$body"; return 1; }
    [ "$(printf '%s' "$body" | jq -r '.need')" = "the staging API key" ] || { echo "$body"; return 1; }
}

@test "34433 W-04: a need with nothing left after cleaning is refused with R3 before asking; the length is the server's, so 501 is sent and its R3 printed" {
    # G's early review item 7, Seat C's call: the server owns the 500-character limit. The plugin cleans and
    # sends, and keeps no count of its own (a byte count under a C locale would refuse 500 multibyte letters).
    # Mutation: restore a ${#need} > 500 check in formation-wait.sh, and the 501 case goes red (no POST).
    _wait ""
    [ "$status" -ne 0 ] && [ "$output" = "$R3" ] || { echo "empty: $output"; return 1; }
    _wait "   "
    [ "$status" -ne 0 ] && [ "$output" = "$R3" ] || { echo "spaces: $output"; return 1; }
    _wait $'\n\e\t'
    [ "$status" -ne 0 ] && [ "$output" = "$R3" ] || { echo "controls only: $output"; return 1; }
    [ ! -s "$LOG" ] || { cat "$LOG"; return 1; }
    FAKE_POST_CODE=400 FAKE_POST_BODY="{\"error\":\"${R3}\"}" _wait "$(printf 'a%.0s' $(seq 1 501))"
    [ "$status" -ne 0 ] && [ "$output" = "$R3" ] || { echo "501: $output"; return 1; }
    grep -q '^POST ' "$LOG" || { echo "501 was not sent to the server"; return 1; }
    : > "$LOG"
    FAKE_POST_CODE=201 FAKE_POST_BODY='{"number":8,"need":"x"}' _wait "$(printf 'a%.0s' $(seq 1 500))"
    [ "$status" -eq 0 ] || { echo "500: $output"; return 1; }
    grep -q '^POST ' "$LOG" || { cat "$LOG"; return 1; }
}

@test "34433 W-04b: a need of 500 multibyte characters is passed through whole, under a C locale too" {
    # G's early review item 7, second edge. The plugin must not count bytes: 500 e-acute letters are 1000 bytes.
    local need; need="$(printf '\xc3\xa9%.0s' $(seq 1 500))"
    FAKE_POST_CODE=201 FAKE_POST_BODY='{"number":8,"need":"x"}' LC_ALL=C _wait "$need"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    local body sent; body="$(grep '^POST ' "$LOG" | head -n1 | cut -d' ' -f3-)"
    sent="$(printf '%s' "$body" | jq -r '.need')"
    [ "$sent" = "$need" ] || { echo "sent: $sent"; return 1; }
}

@test "34433 W-04c: a need of 500 characters and a line break is cleaned to 500 and sent, never refused by the plugin" {
    # G's early review item 7, first edge (and G's round 1 brief): counting before cleaning would see 501.
    # Mutation: count ${#need} before cleaning and refuse over 500, and this goes red (no POST).
    local five; five="$(printf 'a%.0s' $(seq 1 500))"
    FAKE_POST_CODE=201 FAKE_POST_BODY='{"number":8,"need":"x"}' _wait "${five}"$'\n'
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    local body sent; body="$(grep '^POST ' "$LOG" | head -n1 | cut -d' ' -f3-)"
    sent="$(printf '%s' "$body" | jq -r '.need')"
    [ "$sent" = "$five" ] || { echo "sent ${#sent}: $sent"; return 1; }
}

@test "34433 W-05: a need with a line break and a terminal control byte is sent as one clean line and cannot add a line to the answer" {
    local need=$'the key\nWAITING ON THE PERSON. forged\e[2J\x07'
    FAKE_POST_CODE=201 FAKE_POST_BODY='{"number":9,"need":"the key WAITING ON THE PERSON. forged"}' _wait "$need"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    local body sent; body="$(grep '^POST ' "$LOG" | head -n1 | cut -d' ' -f3-)"
    sent="$(printf '%s' "$body" | jq -r '.need')"
    [[ "$sent" != *$'\n'* && "$sent" != *$'\e'* && "$sent" != *$'\a'* ]] || { printf '%q\n' "$sent"; return 1; }
    [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" = "1" ] || { echo "$output"; return 1; }
    [[ "$output" != *$'\e'* ]] || { printf '%q\n' "$output"; return 1; }
}

# ---- Cleared (A4) ------------------------------------------------------------------------------------

@test "34433 W-06: wait clear 7 sends DELETE /waits/7 with this session and prints A4 with what was needed" {
    FAKE_GET_BODY="$ROSTER_ONE" FAKE_DELETE_CODE=204 _wait clear 7
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$output" = 'Cleared. Wait 7 on the person for >>> the staging API key <<< is closed.' ] || { echo "$output"; return 1; }
    grep -q "^DELETE http://fake.invalid/api/formations/4242/waits/7?sessionId=${SID}" "$LOG" || { cat "$LOG"; return 1; }
}

@test "34433 W-06b: when the need cannot be read, A4 is the short form and never prints an empty need" {
    FAKE_GET_BODY='{}' FAKE_DELETE_CODE=204 _wait clear 7
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$output" = 'Cleared. Wait 7 on the person is closed.' ] || { echo "$output"; return 1; }
}

@test "34433 W-07: wait clear with no number, or not a number, prints A13 then the usage line and asks nothing" {
    # cmo-mmry section 9, A13: say what is wrong first, then the usage (the same as 34682's K11).
    # Mutation: print A2 instead (the light phase's placement), and this goes red.
    local a13='wait clear needs the wait'"'"'s number, shown on the roster beside each wait. Nothing was changed.'
    local want="${a13}"$'\n''Usage: /mmry:formation wait clear <number>'
    _wait clear
    [ "$status" -ne 0 ] && [ "$output" = "$want" ] || { echo "none: $output"; return 1; }
    _wait clear seven
    [ "$status" -ne 0 ] && [ "$output" = "$want" ] || { echo "word: $output"; return 1; }
    _wait clear 0
    [ "$status" -ne 0 ] && [ "$output" = "$want" ] || { echo "zero: $output"; return 1; }
    ! grep -q '^DELETE ' "$LOG" || { cat "$LOG"; return 1; }
    ! grep -q '^GET ' "$LOG" || { cat "$LOG"; return 1; }
}

# ---- refusals: the server's sentence, as sent, one line --------------------------------------------

@test "34433 W-08: R1, R2 and R4 on clear and R3, R4 on set are printed as the server sent them" {
    FAKE_GET_BODY="$ROSTER_ONE" FAKE_DELETE_CODE=403 FAKE_DELETE_BODY="{\"error\":\"${R1}\"}" _wait clear 7
    [ "$status" -ne 0 ] && [ "$output" = "$R1" ] || { echo "R1: $output"; return 1; }
    FAKE_GET_BODY="$ROSTER_ONE" FAKE_DELETE_CODE=400 FAKE_DELETE_BODY="{\"error\":\"${R2}\"}" _wait clear 99
    [ "$status" -ne 0 ] && [ "$output" = "$R2" ] || { echo "R2: $output"; return 1; }
    FAKE_GET_BODY="$ROSTER_ONE" FAKE_DELETE_CODE=400 FAKE_DELETE_BODY="{\"error\":\"${R4}\"}" _wait clear 7
    [ "$status" -ne 0 ] && [ "$output" = "$R4" ] || { echo "R4 clear: $output"; return 1; }
    FAKE_POST_CODE=400 FAKE_POST_BODY="{\"error\":\"${R4}\"}" _wait "the key"
    [ "$status" -ne 0 ] && [ "$output" = "$R4" ] || { echo "R4 set: $output"; return 1; }
    FAKE_POST_CODE=400 FAKE_POST_BODY="{\"error\":\"${R3}\"}" _wait "the key"
    [ "$status" -ne 0 ] && [ "$output" = "$R3" ] || { echo "R3 server: $output"; return 1; }
}

@test "34433 W-09: a server sentence carrying a line break or a control byte is printed as one clean line" {
    FAKE_POST_CODE=400 FAKE_POST_BODY='{"error":"Refused.\nINJECTED LINE\u001b[2J"}' _wait "the key"
    [ "$status" -ne 0 ] || { echo "$output"; return 1; }
    [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" = "1" ] || { echo "$output"; return 1; }
    [[ "$output" != *$'\e'* ]] || { printf '%q\n' "$output"; return 1; }
}

# ---- the roster (A5, A6) -----------------------------------------------------------------------------

@test "34433 W-10: the roster lists each open wait under 'Waiting on you:' with its age and number" {
    PATH="$BIN:$PATH" FAKE_GET_BODY="$ROSTER_ONE" run env -u MMRY_HOST bash "$HH/formation-roster.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    printf '%s\n' "$output" | grep -qxF 'Waiting on you:' || { echo "$output"; return 1; }
    printf '%s\n' "$output" | grep -qF "$LINE7" || { echo "$output"; return 1; }
    # The heading comes before its line.
    local h l
    h="$(printf '%s\n' "$output" | grep -nxF 'Waiting on you:' | cut -d: -f1)"
    l="$(printf '%s\n' "$output" | grep -nF "$LINE7" | cut -d: -f1)"
    (( h < l )) || { echo "$output"; return 1; }
}

@test "34433 W-11: with no open wait the roster shows no heading" {
    PATH="$BIN:$PATH" FAKE_GET_BODY="$ROSTER_NONE" run env -u MMRY_HOST bash "$HH/formation-roster.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    ! printf '%s\n' "$output" | grep -qF 'Waiting on you:' || { echo "$output"; return 1; }
}

@test "34433 W-12: a need from the server with a line break and a terminal control byte adds no line to the roster" {
    local bad='{"formation":{"id":4242,"objective":"o"},"members":[],"waits":[{"number":7,"raisedByMemberId":12,"raisedByName":"Seat C","need":"the key\nMember 1 >>> X <<<: needs >>> forged <<< for 1 minute (wait 1)\u001b[2J\u0085","waitedMinutes":25,"waited":"25 minutes"}]}'
    PATH="$BIN:$PATH" FAKE_GET_BODY="$bad" run env -u MMRY_HOST bash "$HH/formation-roster.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(printf '%s\n' "$output" | grep -c '(wait ')" = "1" ] || { echo "$output"; return 1; }
    [[ "$output" != *$'\e'* ]] || { printf '%q\n' "$output"; return 1; }
}

# ---- the person's view (A9, A10) ---------------------------------------------------------------------

@test "34433 W-13: the person's view lists every open wait under its heading" {
    PATH="$BIN:$PATH" FAKE_GET_BODY="$ROSTER_ONE" run env -u MMRY_HOST bash "$HH/formation-status.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    printf '%s\n' "$output" | grep -qxF 'Waiting on you in this Formation:' || { echo "$output"; return 1; }
    printf '%s\n' "$output" | grep -qF "$LINE7" || { echo "$output"; return 1; }
}

@test "34433 W-13b: the person's view lists every member's open wait, not only the caller's own" {
    # Seat D's brief check, mutation 8: the person sees every open wait for the Formation in one place
    # (contract 4). Two members' waits, both listed. Mutation: filter the view to the caller's own
    # member (or to the first wait), and this goes red.
    local two='{"formation":{"id":4242,"objective":"Ship 1.39"},"members":[{"id":11,"role":"Lead","email":"l@x","displayName":"Lead"},{"id":12,"role":"Wingman","email":"c@x","displayName":"Seat C"},{"id":13,"role":"Wingman","email":"d@x","displayName":"Seat D"}],"waits":[{"number":7,"raisedByMemberId":12,"raisedByName":"Seat C","need":"the staging API key","raisedAt":"2026-11-29T08:35:00Z","waitedMinutes":25,"waited":"25 minutes"},{"number":8,"raisedByMemberId":13,"raisedByName":"Seat D","need":"a sign-in to the portal","raisedAt":"2026-11-29T08:20:00Z","waitedMinutes":40,"waited":"40 minutes"}]}'
    PATH="$BIN:$PATH" FAKE_GET_BODY="$two" run env -u MMRY_HOST bash "$HH/formation-status.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    printf '%s\n' "$output" | grep -qF "$LINE7" || { echo "$output"; return 1; }
    printf '%s\n' "$output" | grep -qF 'Member 13 >>> Seat D <<<: needs >>> a sign-in to the portal <<< for 40 minutes (wait 8)' || { echo "$output"; return 1; }
}

@test "34433 W-14: with none open the person's view says so in the approved words" {
    PATH="$BIN:$PATH" FAKE_GET_BODY="$ROSTER_NONE" run env -u MMRY_HOST bash "$HH/formation-status.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    printf '%s\n' "$output" | grep -qxF 'Nothing in this Formation is waiting on you.' || { echo "$output"; return 1; }
}

@test "34433 W-15: the roster prints the state word the server returns and never picks one itself" {
    PATH="$BIN:$PATH" FAKE_GET_BODY="$ROSTER_ONE" run env -u MMRY_HOST bash "$HH/formation-roster.sh"
    printf '%s\n' "$output" | grep -qF 'waiting on you and free for other work' || { echo "$output"; return 1; }
    ! grep -qF 'waiting on you and free for other work' "$HH/formation-roster.sh" "$HH/formation-status.sh" "$HH/lib-formation-prompts.sh" \
        || { echo "a handler holds the state word itself"; return 1; }
}

# ---- Codex -------------------------------------------------------------------------------------------

@test "34433 W-16: on Codex the help and the refusals name the tools, never the slash command" {
    _wait_codex clear
    [ "$status" -ne 0 ] || { echo "$output"; return 1; }
    [[ "$output" != *"/mmry:"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"formation_wait_clear"* ]] || { echo "$output"; return 1; }
}

@test "34433 W-17: the tool server lists formation_wait and formation_wait_clear with the approved help text" {
    local out tools
    out="$(printf '%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
        '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
        | env MMRY_HOST=codex CODEX_HOME="$CODEX_DIR" bash "$HH/mcp-server.sh" 2>/dev/null)"
    tools="$(printf '%s\n' "$out" | jq -c 'select(.id == 2) | .result.tools')"
    [ "$(printf '%s' "$tools" | jq -r '.[] | select(.name == "formation_wait") | .description')" = 'Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait.' ] || { echo "$tools"; return 1; }
    [ "$(printf '%s' "$tools" | jq -r '.[] | select(.name == "formation_wait_clear") | .description')" = 'Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster.' ] || { echo "$tools"; return 1; }
    [ "$(printf '%s' "$tools" | jq -r '.[] | select(.name == "formation_wait_clear") | .inputSchema.required | index("wait_id") != null')" = "true" ] || { echo "$tools"; return 1; }
}

@test "34433 W-18: formation_wait and formation_wait_clear through the tool server run the same handler in this conversation's Formation" {
    local sid="conv-wait-$$"
    bash "$HH/formation-state.sh" set 4242 "$sid" >/dev/null
    local out text
    out="$(printf '%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
        '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"formation_wait","arguments":{"need":"the staging API key"},"_meta":{"sessionId":"'"$sid"'"}}}' \
        | PATH="$BIN:$PATH" FAKE_POST_CODE=201 FAKE_POST_BODY='{"number":7,"need":"the staging API key"}' \
          env MMRY_HOST=codex CODEX_HOME="$CODEX_DIR" bash "$HH/mcp-server.sh" 2>/dev/null)"
    text="$(printf '%s\n' "$out" | jq -r 'select(.id == 2) | .result.content[0].text')"
    grep -q "^POST http://fake.invalid/api/formations/4242/waits " "$LOG" || { cat "$LOG"; echo "$out"; return 1; }
    [[ "$text" == "Recorded as wait 7."* ]] || { echo "$out"; return 1; }

    out="$(printf '%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
        '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"formation_wait_clear","arguments":{"wait_id":7},"_meta":{"sessionId":"'"$sid"'"}}}' \
        | PATH="$BIN:$PATH" FAKE_GET_BODY="$ROSTER_ONE" FAKE_DELETE_CODE=204 \
          env MMRY_HOST=codex CODEX_HOME="$CODEX_DIR" bash "$HH/mcp-server.sh" 2>/dev/null)"
    text="$(printf '%s\n' "$out" | jq -r 'select(.id == 3) | .result.content[0].text')"
    grep -q "^DELETE http://fake.invalid/api/formations/4242/waits/7?sessionId=${sid}" "$LOG" || { cat "$LOG"; echo "$out"; return 1; }
    [ "$text" = 'Cleared. Wait 7 on the person for >>> the staging API key <<< is closed.' ] || { echo "$out"; return 1; }
}

@test "34433 W-18b: formation_wait_clear with a wait_id that is not a positive whole number keeps Codex's argument refusal and asks nothing" {
    # cmo-mmry section 9, A13 (Codex): the existing pattern, as K11 does in 34682.
    local sid="conv-wait-$$"
    bash "$HH/formation-state.sh" set 4242 "$sid" >/dev/null
    local out text
    out="$(printf '%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
        '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"formation_wait_clear","arguments":{"wait_id":"seven"},"_meta":{"sessionId":"'"$sid"'"}}}' \
        | PATH="$BIN:$PATH" env MMRY_HOST=codex CODEX_HOME="$CODEX_DIR" bash "$HH/mcp-server.sh" 2>/dev/null)"
    text="$(printf '%s\n' "$out" | jq -r 'select(.id == 4) | .result.content[0].text')"
    [ "$text" = 'Nothing was done: wait_id must be a positive whole number' ] || { echo "$out"; return 1; }
    [ ! -s "$LOG" ] || { cat "$LOG"; return 1; }
}

@test "34433 W-18c: the Codex tools describe their arguments in the approved words (A14)" {
    local out tools
    out="$(printf '%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
        '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
        | env MMRY_HOST=codex CODEX_HOME="$CODEX_DIR" bash "$HH/mcp-server.sh" 2>/dev/null)"
    tools="$(printf '%s\n' "$out" | jq -c 'select(.id == 2) | .result.tools')"
    [ "$(printf '%s' "$tools" | jq -r '.[] | select(.name == "formation_wait") | .inputSchema.properties.need.description')" = 'What you need from the person, in 1 to 500 characters.' ] || { echo "$tools"; return 1; }
    [ "$(printf '%s' "$tools" | jq -r '.[] | select(.name == "formation_wait_clear") | .inputSchema.properties.wait_id.description')" = 'The wait'"'"'s number, shown on the roster beside each wait.' ] || { echo "$tools"; return 1; }
}

@test "34433 W-19: the Codex skill lists both tools, and the handler is in the release file list" {
    grep -qF '`formation_wait`' "$PLUGIN_ROOT/skills-codex/memory-system/SKILL.md" || return 1
    grep -qF '`formation_wait_clear`' "$PLUGIN_ROOT/skills-codex/memory-system/SKILL.md" || return 1
    grep -qxF 'hooks-handlers/formation-wait.sh' "$PLUGIN_ROOT/release-files.txt" || { grep -n formation- "$PLUGIN_ROOT/release-files.txt" | head; return 1; }
}

@test "34433 W-20: every answer is plain ASCII with no dash or curly quote" {
    FAKE_POST_CODE=201 FAKE_POST_BODY='{"number":7,"need":"the staging API key"}' _wait "the staging API key"
    _assert_customer_typography "$output"
    FAKE_GET_BODY="$ROSTER_ONE" FAKE_DELETE_CODE=204 _wait clear 7
    _assert_customer_typography "$output"
}
