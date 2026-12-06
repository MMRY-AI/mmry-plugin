#!/usr/bin/env bats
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

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/live-formation'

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

setup_file() {
    export PLUGIN_ROOT="${PLUGIN_ROOT:-$(cd "$BATS_TEST_DIRNAME/../.." && pwd)}"
    export LIVE_SPEC_NAME="codex-formation-live.bats"
    lf_require || return 1
    lf_isolate "$BATS_FILE_TMPDIR"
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

teardown_file() {
    lf_stop_background
    lf_close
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
