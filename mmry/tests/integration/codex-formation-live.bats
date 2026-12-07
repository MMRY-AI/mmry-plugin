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
# and that is still on the roster (DD-230). The member here is exactly that caller, so this spec
# goes red if that rule ever refuses the plugin.
#
# SEEN RED WITH DELIVERY BROKEN. The delivery test fails when the member is handed nothing. Two ways
# to see it, both to be run and recorded in the Integration window:
#   a. remove the member's roster entry before step 4 (the lead removes it): set
#      MMRY_LIVE_31318_REMOVE_MEMBER=1 and setup makes the lead's removal call at that point, or
#   b. run against a service whose message check refuses every key.
# The control test in this file is the same failure by construction: a session of the same key that
# is not on the roster runs the same check and must NOT be handed the marker.
#
# WHAT THIS FILE DOES NOT PROVE. It runs the handler with MMRY_HOST=codex, not a Codex session; that the Codex CLI itself runs the hook and shows the message is the Codex proof named in the ticket, and codex-hook.sh is covered by hooks-registered-delivery.bats.
#
# Run:   MMRY_LIVE_API_URL=https://integration.mmryai.com MMRY_INTEGRATION_API_KEY=... \
#          mmry/tests/libs/bats-core/bin/bats mmry/tests/integration/codex-formation-live.bats
# Without MMRY_LIVE_API_URL and MMRY_INTEGRATION_API_KEY every test FAILS with the reason and nothing
# is contacted (helpers/live-formation.bash); a journey spec never skips. Everything runs in a
# private HOME and TMPDIR.
#
# ALSO IN THIS FILE: SAME-INSTANT MESSAGES ARRIVE (#31288, merged from plugin develop 0525584c).
# codex-formation-live.bats - J-019 on Codex, live: same-instant messages arrive (#31288).
#
# THE SAME JOURNEY AS formation-member-live.bats, with the receivers on Codex. Codex runs the same
# formation-check.sh as Claude Code, through codex-hook.sh, with the same poll and the same state
# file, so the same-instant defect and its fix are the same; what differs is the route. Here each
# receiver is a Codex conversation's session: MMRY_HOST=codex, its own Codex home holding the
# credential, and every check runs THE EXACT COMMAND hooks/codex-hooks.json registers on PostToolUse
# (read from the manifest at run time, gate included), with Codex's PostToolUse payload on stdin.
# The lead and the two senders are Claude Code sessions of the same account; who sends does not
# change what a receiver is served.
#
# WHAT THIS DOES NOT USE: a real `codex exec` conversation. A same-instant split needs a receiver
# checking many times a second for minutes, which a real conversation cannot be driven to do, and the
# hook command Codex would run is run here byte for byte. integration/codex-session-live.bats is the
# spec that proves Codex itself runs MMRY's hooks at all.
#
# On Windows the manifest's POSIX command is run under Git Bash's sh, not commandWindows through
# cmd.exe; codex-hook.cmd hands the same handler the same payload (codex-hook-cmd tests).
#
# Rounds, splits and the red run (MMRY_LIVE_31288_DROP_SINCE_ID=1) are as in
# formation-member-live.bats and helpers/live-formation.bash. Not in run-tests.sh's `integration`
# category; `run-tests.sh journeys` runs it.
#
# ONE setup_file AND ONE teardown_file. Both journeys share this file, so each side's setup is a
# function below and setup_file runs both (31318 first, then 31288's rounds), and teardown_file
# closes both sides' Formations. bats keeps only the last definition of a function, so two
# setup_file definitions would silently drop one side. Both gates run: the run needs
# MMRY_LIVE_API_URL set (31318's rule, the stricter of the two: a run that names no address
# contacts nothing) as well as the key.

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

# The Codex receiver's environment: its own Codex home with the credential, no Claude Code ids.
cx_env() {
    CX_ENV=(env -u CLAUDE_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CLAUDE_PLUGIN_ROOT -u MMRY_CONFIG_FILE
        MMRY_HOST=codex CODEX_HOME="$HOME/.codex" CODEX_SESSION_ID="$1" PLUGIN_ROOT="$PLUGIN_ROOT")
}

cx_check() {
    local sid="$1" bin="${LF_STATE}/receiver-bin"
    cx_env "$sid"
    printf '{"session_id":"%s","hook_event_name":"PostToolUse","tool_name":"shell","cwd":"%s"}' "$sid" "$HOME" \
        | live_timeout 60 "${CX_ENV[@]}" PATH="${bin}:${PATH}" sh -c "$CX_POST_TOOL_COMMAND"
}

cx_join() {
    cx_env "$1"
    live_timeout 120 "${CX_ENV[@]}" bash "${PLUGIN_ROOT}/hooks-handlers/formation-join.sh" "$LF_FID" --name "codex receiver ${1##*-r}"
}

# _setup_31318 - the member journey (#31318): one member joins, is handed a directed message, replies.
_setup_31318() {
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

    # THE RED SWITCH (#31318 TC5): test-only, and inert unless MMRY_LIVE_31318_REMOVE_MEMBER=1.
    # When set, the lead removes the member's roster entry HERE, after the directed message was
    # sent and before the member's check, so the delivery test must go red (way a in the header).
    # It cannot be done by hand: every step in this function runs within seconds, and the member's
    # roster id exists only inside this run. The answer is kept, so a test can show that the removal
    # really happened when the switch is set, and that nothing was removed when it is not.
    if [[ "${MMRY_LIVE_31318_REMOVE_MEMBER:-}" == "1" ]]; then
        if [[ -f "$S/state/member-id" ]]; then
            lf_call DELETE "/api/formations/${fid}/members/$(cat "$S/state/member-id")"
            printf '%s' "$LF_CODE" > "$S/state/red-removal.code"
        else
            printf '%s' "no-member-id" > "$S/state/red-removal.code"
        fi
    fi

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

# _setup_31288 - the same-instant rounds (#31288): senders, receivers and the rounds.
_setup_31288() {
    live_write_config "$HOME/.codex/mmry-config.json" "$MMRY_INTEGRATION_API_KEY"
    # The PostToolUse formation check, exactly as the manifest registers it.
    CX_POST_TOOL_COMMAND="$("$LIVE_JQ" -r '[.hooks.PostToolUse[]?.hooks[]? | select(.command | test("formation-check")) | .command] | first // empty' \
        "$PLUGIN_ROOT/hooks/codex-hooks.json" | tr -d '\r')"
    [[ -n "$CX_POST_TOOL_COMMAND" ]] || { echo "hooks/codex-hooks.json registers no PostToolUse formation check" >&2; return 1; }
    export CX_POST_TOOL_COMMAND
    lf_receiver_curl_dir >/dev/null
    LF_NONCE="cx$(date +%H%M%S)$$${RANDOM}"
    lf_start_formation || return 1
    lf_join_receivers cx_join cx_check || return 1
    lf_rounds cx_check || return 1
}

setup_file() {
    export PLUGIN_ROOT="${PLUGIN_ROOT:-$(cd "$BATS_TEST_DIRNAME/../.." && pwd)}"
    export LIVE_SPEC_NAME="codex-formation-live.bats"
    lf_gate || return 1
    lf_require || return 1
    export LIVE_JQ LIVE_URL
    lf_isolate "$BATS_FILE_TMPDIR"
    _setup_31318 || return 1
    _setup_31288 || return 1
}

# _teardown_31318 - the member leaves and the 31318 Formation is stood down.
_teardown_31318() {
    [[ -d "$BATS_FILE_TMPDIR/state" ]] || return 0
    live_resolve_jq >/dev/null 2>&1 || true
    live_service_url >/dev/null 2>&1 || return 0
    local S="$BATS_FILE_TMPDIR"
    if [[ -f "$S/state/member-session" ]]; then
        _member_run "$(cat "$S/state/member-session")" bash "$PLUGIN_ROOT/hooks-handlers/formation-leave.sh" >/dev/null 2>&1 || true
    fi
    lf_stand_down "$S/state"
}

teardown_file() {
    lf_stop_background
    lf_close
    _teardown_31318
}

_s() { printf '%s' "$BATS_FILE_TMPDIR/state"; }

@test "J-019 codex: the member joins through the plugin and is on the roster" {
    run cat "$(_s)/join.out"
    assert_output --partial "Joined formation $(cat "$(_s)/formation-id")"
    [[ -f "$(_s)/member-id" ]] || { echo "the lead's roster shows no member entry after the join"; cat "$(_s)/join.err"; return 1; }
    run cat "$(_s)/member-id"
    assert_output --regexp '^[0-9]+$'
}

@test "J-019 codex: a session of the same key that never joined is handed nothing (the check can fail)" {
    # THE CONTROL. This window signs in with the same key and asks about the same Formation, but its
    # session is not on the roster, so the service serves it nothing. If this test saw the message,
    # the test below would prove nothing about the member.
    run cat "$(_s)/stranger-check.out"
    refute_output --partial "$(cat "$(_s)/nonce-directed")"
}

@test "J-019 codex: a message directed to the member reaches its session through the key-authenticated check" {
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
    run cat "$(_s)/check2.out"
    refute_output --partial "$(cat "$(_s)/nonce-directed")"
}

@test "J-019 codex: the member sends a message to the lead through the plugin, and the lead receives it" {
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
    # The key rule (DD-230) seen from the plugin's side: HTTP 200 and an empty array.
    run cat "$(_s)/unregistered.code"
    assert_output "200"
    run cat "$(_s)/unregistered.body"
    assert_output "[]"
}

@test "J-019 live (Codex): two senders shared an instant in at least one round" {
    run awk '$3 == $5 { n++ } END { print n + 0 }' "$LF_STATE/pairs"
    [ "$output" -ge 1 ] || { echo "no round produced a same-instant pair:"; cat "$LF_STATE/pairs"; return 1; }
}

@test "J-019 live (Codex): a receiver's batch split a same-instant pair (the case the defect lost)" {
    run wc -l < "$LF_STATE/splits"
    [ "${output// /}" -ge 1 ] || {
        echo "after $(cat "$LF_STATE/rounds") rounds no batch held one message of a same-instant pair without the other,"
        echo "so this run cannot tell the fix from the defect. Raise MMRY_LIVE_31288_ROUNDS or MMRY_LIVE_31288_RECEIVERS."
        return 1
    }
}

@test "J-019 live (Codex): every receiver heard every message exactly once" {
    local r m n bad=""
    for r in $LF_RECEIVERS; do
        while IFS= read -r m; do
            [[ -n "$m" ]] || continue
            n="$(lf_heard_count "$r" "$m")"
            [[ "$n" == 1 ]] || bad+="${r} heard ${m} ${n} time(s)"$'\n'
        done < "$LF_STATE/markers"
    done
    [ -z "$bad" ] || { printf '%s' "$bad"; echo "pairs (round idA dateA idB dateB):"; cat "$LF_STATE/pairs"; echo "splits:"; cat "$LF_STATE/splits"; return 1; }
}

@test "J-019 live (Codex): once a batch is shown, the next poll carries both halves of its position" {
    local r
    if [[ "${MMRY_LIVE_31288_DROP_SINCE_ID:-}" == "1" ]]; then
        for r in $LF_RECEIVERS; do
            ! grep -q 'sinceId=' "$LF_STATE/polls-${r}" || { echo "red run: ${r} still sent sinceId"; return 1; }
        done
        return 0
    fi
    for r in $LF_RECEIVERS; do
        grep -q '^URL .*&since=[^&]*&sinceId=[0-9][0-9]*' "$LF_STATE/polls-${r}" \
            || { echo "${r} never polled with since and sinceId together"; return 1; }
    done
}

@test "J-019 codex: the red switch removed the member only when it was set" {
    # #31318 TC5. Set: the removal must have answered 200, or the red run proves nothing.
    # Not set: nothing may have been removed, so an ordinary run is untouched by the switch.
    if [[ "${MMRY_LIVE_31318_REMOVE_MEMBER:-}" == "1" ]]; then
        run cat "$(_s)/red-removal.code"
        assert_output "200"
    else
        [[ ! -e "$(_s)/red-removal.code" ]] || { echo "the red switch is not set, yet a removal was made: $(cat "$(_s)/red-removal.code")"; return 1; }
    fi
}
