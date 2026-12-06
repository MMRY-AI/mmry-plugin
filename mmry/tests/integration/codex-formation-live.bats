#!/usr/bin/env bats
# codex-formation-live.bats - J-019@codex, live (#31318; also proving ticket 33240).
#
# THE JOURNEY. A member of a Formation, working from Codex: it joins, a message directed to it
# reaches it as it works, and it sends one back. Every step on the member's side runs the plugin's
# own handler, signed in with the person's API key, against a real service (Integration, never
# production). The structural specs prove the same handlers against a mocked service.
#
#   1. The lead's window (a second session of the same person, arranged with direct service calls)
#      starts a Formation.
#   2. The member joins with hooks-handlers/formation-join.sh.
#   3. The lead sends a message directed to the member's roster entry, carrying a marker unique to
#      this run.
#   4. The member's message check, hooks-handlers/formation-check.sh, runs as it does after a tool
#      call on Codex (PostToolUse additionalContext, exit 0). The marker must be in what the session is handed.
#   5. The member replies with hooks-handlers/formation-say.sh, directed to the lead, and the lead's
#      own session is then served that reply by the service.
#
# THE MESSAGE CHECK IS THE KEY-AUTHENTICATED POLL (GET /api/formations/{id}/transmissions with
# X-Api-Key). #31318 decided who may use it: a key, only for a session its own person registered
# and that is still on the roster (DD-31318). The member here is exactly that caller, so this spec
# goes red if that rule ever refuses the plugin.
#
# SEEN RED WITH DELIVERY BROKEN. The delivery test fails when the member is handed nothing. Two ways
# to see it, both to be run and recorded in the Integration window:
#   a. remove the member's roster entry before step 4 (the lead removes it), or
#   b. run against a service whose message check refuses every key.
# The control test in this file is the same failure by construction: a session of the same key that
# is not on the roster runs the same check and must NOT be handed the marker.
#
# WHAT THIS FILE DOES NOT PROVE. It runs the handler with MMRY_HOST=codex, not a Codex session; that the Codex CLI itself runs the hook and shows the message is the Codex proof named in the ticket, and codex-hook.sh is covered by hooks-registered-delivery.bats.
#
# Run:   MMRY_LIVE_REQUIRED=1 MMRY_LIVE_API_URL=https://integration.mmryai.com MMRY_INTEGRATION_API_KEY=... \
#          mmry/tests/libs/bats-core/bin/bats mmry/tests/integration/codex-formation-live.bats
# Without MMRY_LIVE_API_URL and MMRY_INTEGRATION_API_KEY every test SKIPS with the reason and nothing
# is contacted (helpers/live-formation.bash). A skip is not a pass: the proving run sets
# MMRY_LIVE_REQUIRED=1. Everything runs in a private HOME and TMPDIR.

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/live-journey'
load '../helpers/live-formation'

# _member_env - the member's window: a private machine, Codex configured with the test account's key
# where setup writes it, and this window's own session id. Prints nothing; runs the command given.
_member_run() {
    local session="$1"; shift
    local S="$BATS_FILE_TMPDIR"
    ( cd "$S/work" && live_timeout 120 env \
        -u CLAUDE_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CLAUDE_PLUGIN_ROOT -u MMRY_FORMATION_MODE \
        HOME="$S/home" TMPDIR="$S/tmp" MMRY_TMPDIR="$S/tmp" TEMP="$S/tmp" TMP="$S/tmp" \
        MMRY_HOST=codex CODEX_HOME="$S/home/.codex" PLUGIN_ROOT="$PLUGIN_ROOT" CODEX_SESSION_ID="$session" MMRY_NO_SELF_UPDATE=1 \
        MMRY_CONFIG_FILE= MMRY_API_URL= MMRY_API_KEY= MMRY_AUTH_METHOD= \
        "$@" )
}

setup_file() {
    export PLUGIN_ROOT="${PLUGIN_ROOT:-$(cd "$BATS_TEST_DIRNAME/../.." && pwd)}"
    export LIVE_SPEC_NAME="codex-formation-live.bats"
    local gate=0
    lf_gate || gate=$?
    [[ "$gate" -eq 2 ]] && return 0      # skipping: nothing is contacted
    [[ "$gate" -eq 0 ]] || return 1
    export LIVE_JQ LIVE_URL

    local S="$BATS_FILE_TMPDIR" H="$PLUGIN_ROOT/hooks-handlers"
    mkdir -p "$S/state" "$S/home" "$S/tmp" "$S/work"
    live_write_config "$S/home/.codex/mmry-config.json" "$MMRY_INTEGRATION_API_KEY"

    local member stranger directed reply fid
    member="$(lf_nonce)-m"; member="${member:0:50}"
    stranger="$(lf_nonce)-x"; stranger="${stranger:0:50}"
    directed="directed-$(lf_nonce)"; reply="reply-$(lf_nonce)"
    printf '%s' "$member" > "$S/state/member-session"
    printf '%s' "$directed" > "$S/state/nonce-directed"
    printf '%s' "$reply" > "$S/state/nonce-reply"

    # 1. The lead's window.
    lf_lead_opens "$S/state" "codex" || return 1
    fid="$(cat "$S/state/formation-id")"

    # 2. The member joins, through the plugin.
    _member_run "$member" bash "$H/formation-join.sh" "$fid" --name "J-019 member" \
        > "$S/state/join.out" 2> "$S/state/join.err" || true
    lf_roster_ids "$S/state" || true

    # 3. The lead directs a message to the member.
    if [[ -f "$S/state/member-id" ]]; then
        lf_lead_says "$S/state" "For the member only. Marker ${directed}." "$(cat "$S/state/member-id")" || return 1
    fi

    # The control: another session of the same key, registered and told locally that it is in this
    # Formation, but never on the roster. It runs the same check first.
    lf_call POST /api/sessions "$("$LIVE_JQ" -cn --arg s "$stranger" '{sessionId:$s,clientName:"codex"}')"
    _member_run "$stranger" bash "$H/formation-state.sh" set "$fid" "$stranger" >/dev/null 2>&1 || true
    _member_run "$stranger" env MMRY_FORMATION_MODE=tool bash "$H/formation-check.sh" \
        > "$S/state/stranger-check.out" 2>&1 || true
    _member_run "$stranger" bash "$H/formation-state.sh" clear "$stranger" >/dev/null 2>&1 || true

    # 4. The member's message check, as after a tool call. Twice: the second must bring nothing back.
    local rc=0
    _member_run "$member" env MMRY_FORMATION_MODE=tool bash "$H/formation-check.sh" \
        > "$S/state/check1.out" 2> "$S/state/check1.err" || rc=$?
    printf '%s' "$rc" > "$S/state/check1.status"
    _member_run "$member" env MMRY_FORMATION_MODE=tool bash "$H/formation-check.sh" \
        > "$S/state/check2.out" 2>&1 || true

    # 5. The member replies to the lead, through the plugin, and the lead's session is asked what it hears.
    rc=0
    if [[ -f "$S/state/lead-member-id" ]]; then
        _member_run "$member" bash "$H/formation-say.sh" "Reply for the lead. Marker ${reply}." "$(cat "$S/state/lead-member-id")" \
            > "$S/state/say.out" 2>&1 || rc=$?
    else
        rc=99
    fi
    printf '%s' "$rc" > "$S/state/say.status"
    lf_lead_hears "$S/state" && printf '%s' "$LF_BODY" > "$S/state/lead-heard.json"
    [[ -f "$S/state/lead-heard.json" ]] || printf '[]' > "$S/state/lead-heard.json"

    # The key rule from the plugin's side: this key, a session nobody registered.
    lf_call GET "/api/formations/${fid}/transmissions?sessionId=$(lf_nonce)-none"
    printf '%s' "$LF_CODE" > "$S/state/unregistered.code"
    printf '%s' "$LF_BODY" | tr -d '\r\n ' > "$S/state/unregistered.body"
}

teardown_file() {
    [[ -f "$BATS_FILE_TMPDIR/skip-reason" ]] && return 0
    [[ -d "$BATS_FILE_TMPDIR/state" ]] || return 0
    live_resolve_jq >/dev/null 2>&1 || true
    live_service_url >/dev/null 2>&1 || return 0
    local S="$BATS_FILE_TMPDIR"
    if [[ -f "$S/state/member-session" ]]; then
        _member_run "$(cat "$S/state/member-session")" bash "$PLUGIN_ROOT/hooks-handlers/formation-leave.sh" >/dev/null 2>&1 || true
    fi
    lf_stand_down "$S/state"
}

_s() { printf '%s' "$BATS_FILE_TMPDIR/state"; }

@test "J-019 codex: the member joins through the plugin and is on the roster" {
    lf_skip_unless_live
    run cat "$(_s)/join.out"
    assert_output --partial "Joined formation $(cat "$(_s)/formation-id")"
    [[ -f "$(_s)/member-id" ]] || { echo "the lead's roster shows no member entry after the join"; cat "$(_s)/join.err"; return 1; }
    run cat "$(_s)/member-id"
    assert_output --regexp '^[0-9]+$'
}

@test "J-019 codex: a session of the same key that never joined is handed nothing (the check can fail)" {
    lf_skip_unless_live
    # THE CONTROL. This window signs in with the same key and asks about the same Formation, but its
    # session is not on the roster, so the service serves it nothing. If this test saw the message,
    # the test below would prove nothing about the member.
    run cat "$(_s)/stranger-check.out"
    refute_output --partial "$(cat "$(_s)/nonce-directed")"
}

@test "J-019 codex: a message directed to the member reaches its session through the key-authenticated check" {
    lf_skip_unless_live
    local directed; directed="$(cat "$(_s)/nonce-directed")"
    # On Codex a message found after a tool call is PostToolUse additionalContext with exit 0, so a
    # colleague's message never cancels the tool call.
    run cat "$(_s)/check1.status"
    assert_output "0" || { echo "stdout: $(cat "$(_s)/check1.out")"; echo "stderr: $(cat "$(_s)/check1.err")"; return 1; }
    run "$LIVE_JQ" -r '.hookSpecificOutput.hookEventName // empty' "$(_s)/check1.out"
    assert_output "PostToolUse"
    run "$LIVE_JQ" -r '.hookSpecificOutput.additionalContext // empty' "$(_s)/check1.out"
    assert_output --partial "Marker ${directed}."
}

@test "J-019 codex: the same message is not delivered a second time" {
    lf_skip_unless_live
    run cat "$(_s)/check2.out"
    refute_output --partial "$(cat "$(_s)/nonce-directed")"
}

@test "J-019 codex: the member sends a message to the lead through the plugin, and the lead receives it" {
    lf_skip_unless_live
    local reply lead_id member_id
    reply="$(cat "$(_s)/nonce-reply")"; lead_id="$(cat "$(_s)/lead-member-id")"; member_id="$(cat "$(_s)/member-id")"
    run cat "$(_s)/say.status"
    assert_output "0" || { echo "the say handler said: $(cat "$(_s)/say.out")"; return 1; }
    # What the LEAD's own session is served by the service: the reply, sent by the member's roster
    # entry and directed to the lead's.
    run "$LIVE_JQ" -r --arg n "$reply" '[.[] | select(.content | contains($n))] | length' "$(_s)/lead-heard.json"
    assert_output "1"
    run "$LIVE_JQ" -r --arg n "$reply" '.[] | select(.content | contains($n)) | "\(.senderMemberID) \(.recipientMemberID)"' "$(_s)/lead-heard.json"
    assert_output "${member_id} ${lead_id}"
}

@test "J-019 codex: the member's key naming a session nobody registered is served an empty list" {
    lf_skip_unless_live
    # The key rule (DD-31318) seen from the plugin's side: HTTP 200 and an empty array.
    run cat "$(_s)/unregistered.code"
    assert_output "200"
    run cat "$(_s)/unregistered.body"
    assert_output "[]"
}
