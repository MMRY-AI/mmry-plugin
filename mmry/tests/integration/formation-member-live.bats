#!/usr/bin/env bats
# formation-member-live.bats - J-019 on Claude Code, live: same-instant messages arrive (#31288).
#
# THE JOURNEY. Members of one formation speak at once, and a member that keeps checking hears every
# message exactly once. Two members send to the others in the same instant, and each receiving
# session hears both, once each. structural/formation-since-id.bats proves the handlers against a
# stand-in for the service; this file proves the journey against the real service (Integration,
# never production), through the plugin's own scripts:
#
#   1. A lead starts a formation with formation-start.sh; two senders and the receivers join with
#      formation-join.sh. Every one is a separate Claude Code session of the same test account.
#   2. Each round, every receiver runs formation-check.sh with a PostToolUse payload in a loop, as
#      the after-tool hook does; the two senders, released together, each say a marker unique to
#      the round with formation-say.sh; the receivers keep checking a few seconds more.
#   3. The lead reads the formation from the start to learn each marker's (sentDate, transmissionID)
#      as the service stored it, and the receivers' poll log shows whether a batch held one marker of
#      a same-instant pair without the other: a SPLIT. Only a split can lose a message to a
#      timestamp-only position, so the rounds go on until one has been seen.
#
# WHY RETRY UNTIL A SPLIT. SentDate comes from SYSUTCDATETIME(), measured at about 0.30 ms on
# Integration (#31202, prod_046): two sessions sending together share an instant on almost every
# attempt, but a receiver's read has to land between the two writes to be served one without the
# other. A run in which that never happened cannot tell the fix from the defect, so it FAILS and
# says so rather than passing. Several receivers check in parallel to make it likelier.
#
# SEEN RED: MMRY_LIVE_31288_DROP_SINCE_ID=1 takes &sinceId= off the receivers' requests (the plugin
# before #31288). A run that split a same-instant pair then fails "heard exactly once": the second
# message of the pair is never served again.
#
# NEEDS: MMRY_INTEGRATION_API_KEY for an account with the Formation upgrade; see
# helpers/live-formation.bash for the optional settings. Not in run-tests.sh's `integration`
# category, which CI runs on every push: it is a heavy run, booked on Integration, and
# `run-tests.sh journeys` runs it.
#
# The machine's real ~/.claude and temporary folder are never written: HOME, TMPDIR, TEMP and TMP
# all point inside BATS_FILE_TMPDIR.

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/live-formation'

# One after-tool check by receiver SID, the way Claude Code runs it: the hook payload on stdin.
cc_check() {
    local sid="$1" bin
    bin="${LF_STATE}/receiver-bin"
    printf '{"session_id":"%s","hook_event_name":"PostToolUse","tool_name":"Bash"}' "$sid" \
        | PATH="${bin}:${PATH}" CLAUDE_SESSION_ID="$sid" live_timeout 60 \
            bash "${PLUGIN_ROOT}/hooks-handlers/formation-check.sh"
}

cc_join() {
    lf_cc "$1" formation-join.sh "$LF_FID" --name "receiver ${1##*-r}"
}

setup_file() {
    export PLUGIN_ROOT="${PLUGIN_ROOT:-$(cd "$BATS_TEST_DIRNAME/../.." && pwd)}"
    export LIVE_SPEC_NAME="formation-member-live.bats"
    lf_require || return 1
    lf_isolate "$BATS_FILE_TMPDIR"
    lf_receiver_curl_dir >/dev/null
    lf_start_formation || return 1
    lf_join_receivers cc_join cc_check || return 1
    lf_rounds cc_check || return 1
}

teardown_file() {
    lf_stop_background
    lf_close
}

@test "J-019 live (Claude Code): two senders shared an instant in at least one round" {
    run awk '$3 == $5 { n++ } END { print n + 0 }' "$LF_STATE/pairs"
    [ "$output" -ge 1 ] || { echo "no round produced a same-instant pair:"; cat "$LF_STATE/pairs"; return 1; }
}

@test "J-019 live (Claude Code): a receiver's batch split a same-instant pair (the case the defect lost)" {
    run wc -l < "$LF_STATE/splits"
    [ "${output// /}" -ge 1 ] || {
        echo "after $(cat "$LF_STATE/rounds") rounds no batch held one message of a same-instant pair without the other,"
        echo "so this run cannot tell the fix from the defect. Raise MMRY_LIVE_31288_ROUNDS or MMRY_LIVE_31288_RECEIVERS."
        return 1
    }
}

@test "J-019 live (Claude Code): every receiver heard every message exactly once" {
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

@test "J-019 live (Claude Code): once a batch is shown, the next poll carries both halves of its position" {
    local r
    # On the red run the opposite must hold, or the mutation did not apply and the run proves nothing.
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
