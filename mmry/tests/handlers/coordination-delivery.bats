#!/usr/bin/env bats
# coordination-delivery.bats - hearing a Coordination Formation beside the Team (#32010, DD-235).
#
# One request carries both Formations, each with its own position. The parts most likely to go wrong
# are the positions: a Team position taken from a Coordination line would skip Team messages, and a
# batch of Coordination lines alone must still be recorded or it is shown again at every check.

load '../helpers/coordination-stub'

setup() { cf_setup; }

@test "32010 position: a batch holding only Coordination lines saves that position and the directed ids, and is not shown again" {
    printf '%s\n' 145 "2026-12-16T08:00:00" "" 900 > "${TMPDIR}/.mmry-formation-${SID}"
    cf_table 1001 09:00:00 "first at the table"
    cf_table 1002 09:01:00 "second, for your Team" '.recipientSeatID = 31'

    cf_check tool
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"first at the table"* && "$output" == *"second, for your Team"* ]] || { echo "$output"; return 1; }

    # The Team's position did not move; the Coordination position and the directed id are saved.
    [ "$(cf_state_line 1)" = "145" ]
    [ "$(cf_state_line 2)" = "2026-12-16T08:00:00" ]
    [ "$(cf_state_line 3)" = "1002" ]
    [ "$(cf_state_line 4)" = "900" ]
    [ "$(cf_position)" = "160 2026-12-16T09:01:00 1002" ]

    # The next check sends both positions, reports the directed line as shown, and says nothing.
    cf_check tool
    [ "$status" -eq 0 ] || { echo "repeated: $output"; return 1; }
    [ -z "$output" ]
    local url; url="$(cf_last_poll)"
    [[ "$url" == *"&since=2026-12-16T08%3A00%3A00&sinceId=900"* ]] || { echo "$url"; return 1; }
    [[ "$url" == *"&withTable=1&tableId=160&tableSince=2026-12-16T09%3A01%3A00&tableSinceId=1002"* ]] || { echo "$url"; return 1; }
    [[ "$url" == *"shownIds=1002"* ]] || { echo "$url"; return 1; }
}

@test "32010 position: with no position yet, a Coordination-only batch leaves the Team position empty" {
    cf_table 1001 09:00:00 "hello" '.recipientSeatID = 31'
    cf_check tool
    [ "$status" -eq 2 ]
    [ "$(cf_state_line 1)" = "145" ]
    [ -z "$(cf_state_line 2)" ]
    [ "$(cf_state_line 3)" = "1001" ]
    cf_team 901 08:30:00 "an earlier Team line"
    cf_check tool
    [[ "$output" == *"an earlier Team line"* && "$output" != *"hello"* ]] || { echo "$output"; return 1; }
}

@test "32010 position: in a mixed batch the Team position is the last Team line, not the last line" {
    cf_team  901 08:00:00 "team one"
    cf_team  902 08:01:00 "team two" '.recipientMemberID = 713'
    cf_table 1001 09:00:00 "table one"
    cf_table 1002 09:01:00 "table two"

    cf_check tool
    [ "$status" -eq 2 ]
    [ "$(cf_state_line 2)" = "2026-12-16T08:01:00" ] || { cat "${TMPDIR}/.mmry-formation-${SID}"; return 1; }
    [ "$(cf_state_line 3)" = "902" ]
    [ "$(cf_state_line 4)" = "902" ]
    [ "$(cf_position)" = "160 2026-12-16T09:01:00 1002" ]

    # A Team line sent before the table's last line is still heard.
    cf_team 903 08:30:00 "team three"
    cf_check tool
    [[ "$output" == *"team three"* && "$output" != *"team two"* && "$output" != *"table two"* ]] || { echo "$output"; return 1; }
}
