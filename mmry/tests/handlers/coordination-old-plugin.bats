#!/usr/bin/env bats
# coordination-old-plugin.bats - plugin 2.23.0 against a service that offers Coordination Formations
# (#32010, design section 7).
#
# A Team can hold a seat while one of its leads still runs 2.23.0. That lead's Team must work exactly
# as it did: the old scripts never ask for the Coordination Formation's lines, so none may arrive, and
# their one position must not move because of them. The old scripts are read out of the repository's own
# history into the test's folder; a checkout without that commit (a shallow one) skips, and says so.

load '../helpers/coordination-stub'

OLD_COMMIT=4cd77f6

setup() {
    local repo; repo="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
    git -C "$repo" cat-file -e "${OLD_COMMIT}^{commit}" 2>/dev/null || skip "this checkout has no history back to 2.23.0 (${OLD_COMMIT})"
    mkdir -p "${BATS_TEST_TMPDIR}/old"
    git -C "$repo" archive "$OLD_COMMIT" mmry/hooks-handlers mmry/vendor | tar -x -C "${BATS_TEST_TMPDIR}/old"
    HANDLERS="${BATS_TEST_TMPDIR}/old/mmry/hooks-handlers"
    # The control: these really are the old scripts.
    ! grep -q 'withTable' "${HANDLERS}/mmry-client.sh"
    cf_setup
}

@test "32010 old plugin: 2.23.0 shows the Team's lines as before, and nothing from the Coordination Formation" {
    cf_team  901 08:00:00 "team one"
    cf_team  902 08:01:00 "team two" '.recipientMemberID = 713'
    cf_table 1001 09:00:00 "table one"
    cf_check tool
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"MMRY AI Formation Transmission (2 new, formation 145)"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *$'\n''  [PM MMRY Lead (712)] team one'* ]] || { echo "$output"; return 1; }
    [[ "$output" == *$'\n''  [PM MMRY Lead (712)] DIRECTED TO YOU: team two'* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"table one"* ]] || { echo "$output"; return 1; }

    # Its position is the last Team line, and the next check repeats nothing and misses nothing.
    [ "$(cf_state_line 2)" = "2026-12-16T08:01:00" ]
    [ "$(cf_state_line 4)" = "902" ]
    [ ! -e "${TMPDIR}/.mmry-table-${SID}" ]
    cf_check tool
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "$output"; return 1; }
    cf_team 903 08:30:00 "team three"
    cf_check tool
    [[ "$output" == *"team three"* && "$output" != *"team two"* ]] || { echo "$output"; return 1; }
}

@test "32010 old plugin: the line that tells a 2.23.0 lead about its seat is an ordinary Team line, and is shown" {
    # Contract section 3: a directed [MMRY] line in the Team's own Formation.
    cf_team 901 08:00:00 "Your Team now has a seat at January launch." \
        '.senderUserID = null | .senderRole = null | .senderMemberID = null | .senderName = null | .recipientMemberID = 713'
    cf_check idle
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"[MMRY] DIRECTED TO YOU: Your Team now has a seat at January launch."* ]] || { echo "$output"; return 1; }
}
