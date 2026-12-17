#!/usr/bin/env bats
# coordination-backlog.bats - a long backlog at the Coordination Formation arrives in parts (#32010,
# DD-235, design section 4a).
#
# Claude Code cuts hook output of more than 10,000 characters to a short preview. A lead seated late
# is owed everything said there since it started, so the plugin prints what fits and saves the position
# of the last line PRINTED. The stub honours the position it is sent, so these tests collect every
# delivery over several checks and compare the whole with the full list: complete, in order, once each.

load '../helpers/coordination-stub'

setup() { cf_setup; }

LIMIT=9000

# _backlog COUNT LENGTH [JQ changes]   COUNT lines at the Coordination Formation, "m001 xxxx" onward.
_backlog() {
    jq -c -n --argjson n "$1" --argjson len "$2" "
        [ range(1; \$n + 1) as \$i
          | {transmissionID: (1000 + \$i), formationID: 160, formationType: \"Coordination\",
             formationName: \"January launch\", senderRole: \"Lead\", senderSessionID: null, senderUserID: 9,
             senderMemberID: null, senderName: \"Dana\", senderSeatID: 32, senderTeamName: \"Portal team\",
             recipientMemberID: null, recipientSeatID: null,
             content: (\"m\" + ((1000 + \$i) | tostring | .[1:]) + \" \" + (\"x\" * \$len)),
             sentDate: (\"2026-12-16T09:\" + ((100 + (\$i / 60 | floor)) | tostring | .[1:]) + \":\" + ((100 + (\$i % 60)) | tostring | .[1:]))}
            ${3:+| $3} ]" > "$STUB/table.json"
}

_expected() { local i; for (( i = 1; i <= $1; i++ )); do printf 'm%03d\n' "$i"; done; }

# Runs checks until one says nothing, collecting the message numbers shown in $GOT, one per line, and
# the number of deliveries in $PARTS. Every delivery is held to the limit as it arrives.
_collect() {
    local mode="$1" quiet="$2" total="$3" i shown seen=0
    GOT=""; PARTS=0
    for (( i = 0; i < 12; i++ )); do
        cf_check "$mode"
        # The turn a re-armed watch wakes ends with an ordinary Stop, which listens from then on.
        [[ "$mode" != "rearm" ]] || mode=idle
        [[ "$output" == *"MMRY AI Formation Transmission"* ]] || break
        PARTS=$(( PARTS + 1 ))
        (( ${#output} <= LIMIT )) || { echo "part $PARTS is ${#output} characters"; return 1; }
        shown="$(grep -oE '\] m[0-9]{3} ' <<< "$output" | tr -d '] ')"
        [[ -n "$shown" ]] || { echo "part $PARTS shows no line: $output"; return 1; }
        GOT+="${GOT:+$'\n'}$shown"
        seen=$(( seen + $(wc -l <<< "$shown") ))
        # It says how many are still to come, and nothing of the kind with the last part.
        local left=$(( total - seen ))
        if (( left > 1 )); then
            [[ "$output" == *"$left more messages from the Coordination Formation are waiting."* ]] || { echo "left $left: ${output: -900}"; return 1; }
        elif (( left == 1 )); then
            [[ "$output" == *"1 more message from the Coordination Formation is waiting."* ]] || { echo "${output: -900}"; return 1; }
        else
            [[ "$output" != *"waiting. "* ]] || { echo "${output: -900}"; return 1; }
        fi
    done
    [ "$status" -eq "$quiet" ] || { echo "the last check ended $status: $output"; return 1; }
    [[ "$GOT" == "$(_expected "$total")" ]] || { echo "got:"; echo "$GOT"; return 1; }
}

@test "32010 backlog: after a tool, 30 long messages arrive in parts, complete, in order, once each" {
    _backlog 30 850
    _collect tool 0 30
    (( PARTS >= 3 )) || { echo "$PARTS"; return 1; }
    [ "$(cf_position)" = "160 2026-12-16T09:00:30 1030" ]
}
@test "32010 backlog: with prompts, 30 long messages arrive in parts, complete, in order, once each" {
    _backlog 30 850
    _collect prompt 0 30
    (( PARTS >= 3 ))
}
@test "32010 backlog: at session start, 30 long messages arrive in parts, complete, in order, once each" {
    _backlog 30 850
    _collect start 0 30
    (( PARTS >= 3 ))
}
@test "32010 backlog: while idle, 30 long messages arrive in parts, complete, in order, once each" {
    _backlog 30 850
    _collect idle 0 30
    (( PARTS >= 3 ))
}
@test "32010 backlog: on the watch started after a compaction, 30 long messages arrive in parts, complete, in order, once each" {
    _backlog 30 850
    _collect rearm 0 30
    (( PARTS >= 3 ))
}

@test "32010 backlog: the parts mix with the Team's own lines, which are all shown at once" {
    _backlog 15 850
    cf_team 901 08:00:00 "team one"
    cf_team 902 08:01:00 "team two"
    cf_check tool
    [ "$status" -eq 2 ]
    [[ "$output" == *"team one"* && "$output" == *"team two"* && "$output" == *"] m001 "* ]] || { echo "$output"; return 1; }
    (( ${#output} <= LIMIT )) || { echo "${#output}"; return 1; }
    local first; first="$(grep -cE '\] m[0-9]{3} ' <<< "$output")"
    [[ "$output" == *"($(( first + 2 )) new)"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"$(( 15 - first )) more messages from the Coordination Formation are waiting."* ]] || { echo "$output"; return 1; }
    [ "$(cf_state_line 2)" = "2026-12-16T08:01:00" ]
    cf_check tool
    [[ "$output" != *"team one"* && "$output" == *"] m$(printf '%03d' $(( first + 1 ))) "* && "$output" != *"] m$(printf '%03d' "$first") "* ]] || { echo "$output"; return 1; }
}

@test "32010 backlog: when the Team's lines leave no room, none is printed, the position stays, and the block says how many wait" {
    _backlog 2 850
    cf_team 901 08:00:00 "$(printf 'z%.0s' $(seq 1 8900))"
    cf_check tool
    [ "$status" -eq 2 ]
    [[ "$output" == *"zzzz"* && "$output" != *"] m001 "* ]] || { echo "${output: -900}"; return 1; }
    [[ "$output" == *"(1 new)"* ]] || { echo "${output:0:900}"; return 1; }
    [[ "$output" == *"2 more messages from the Coordination Formation are waiting."* ]] || { echo "${output: -900}"; return 1; }
    [ -z "$(cf_position)" ] || { cf_position; return 1; }
    cf_check tool
    [[ "$output" == *"] m001 "* && "$output" == *"] m002 "* && "$output" != *"zzzz"* ]] || { echo "$output"; return 1; }
}

@test "32010 backlog: one message too long to share is shown on its own, and does not hold back the rest" {
    _backlog 3 100 'if .transmissionID == 1002 then .content = "m002 " + ("L" * 9500) else . end'
    cf_check tool
    [[ "$output" == *"] m001 "* && "$output" != *"] m002 "* ]] || { echo "${output:0:900}"; return 1; }
    cf_check tool
    [[ "$output" == *"] m002 "* && "$output" != *"] m003 "* ]] || { echo "${output:0:900}"; return 1; }
    cf_check tool
    [[ "$output" == *"] m003 "* && "$output" != *"] m002 "* ]] || { echo "${output:0:900}"; return 1; }
    cf_check tool
    [ "$status" -eq 0 ]
}

@test "32010 backlog: only the directed lines that were printed are reported as read" {
    _backlog 20 850 '.recipientSeatID = 31'
    cf_check tool
    local first; first="$(grep -cE 'YOUR TEAM: m[0-9]{3} ' <<< "$output")"
    (( first > 0 && first < 20 )) || { echo "$first"; return 1; }
    local want="" i
    for (( i = 1; i <= first; i++ )); do want+="${want:+,}$(( 1000 + i ))"; done
    [ "$(cf_state_line 3)" = "$want" ] || { cf_state_line 3; return 1; }
    cf_check tool
    [[ "$(cf_last_poll)" == *"shownIds=${want}&"* || "$(cf_last_poll)" == *"shownIds=${want}" ]] || { cf_last_poll; return 1; }
}

@test "32010 backlog: characters that take two units are counted as two" {
    # 4,000 of these are 8,000 units, so two such lines never share a block.
    _backlog 2 1 '.content = .content[0:5] + ("🚀" * 4000)'
    cf_check tool
    [[ "$output" == *"] m001 "* && "$output" != *"] m002 "* ]] || { echo "both or neither"; return 1; }
    cf_check tool
    [[ "$output" == *"] m002 "* && "$output" != *"] m001 "* ]]
}

@test "32010 backlog: a notice owed beside the messages is counted in the same limit" {
    # A watch that stopped early owes the member a notice, printed under the block. The lines are short,
    # so a block that did not leave room for the notice would run over by most of its length.
    local now; now="$(date +%s)"
    _backlog 100 100
    printf 'stopped 999999 %s %s 145\n' "$(( now - 8000 ))" "$(( now - 4000 ))" > "${TMPDIR}/.mmry-listen-${SID}"
    cf_check prompt
    [[ "$output" == *"] m001 "* && "$output" == *"MMRY FORMATION LISTENING HAD STOPPED"* ]] || { echo "$output"; return 1; }
    (( ${#output} <= LIMIT )) || { echo "prompt: ${#output}"; return 1; }

    # The same notice on the idle path, where the watch left a marker for it.
    printf '%s 145\n' "$(( now - 4000 ))" > "${TMPDIR}/.mmry-listen-notice-${SID}"
    cf_check idle
    [[ "$output" == *"] m0"* && "$output" == *"MMRY FORMATION LISTENING HAD STOPPED"* ]] || { echo "$output"; return 1; }
    (( ${#output} <= LIMIT )) || { echo "idle: ${#output}"; return 1; }
}
