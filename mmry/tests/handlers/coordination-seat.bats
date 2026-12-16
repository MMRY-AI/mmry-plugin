#!/usr/bin/env bats
# coordination-seat.bats - starting a Coordination Formation, seating a Team in one, giving the seat up,
# and the gate every formation hook goes through (#32010, DD-235).
#
# The session is in its Team and nowhere else. So every test here also reads the local record: it must
# name the Team whatever the service answered.

load '../helpers/coordination-stub'

setup() {
    cf_setup
    # The wording file switches on nounset and pipefail; those two go back off. errexit stays ON: bats
    # fails a test only through it, so without it no line of a test below could ever fail.
    source "${HANDLERS}/lib-wording-32010.sh"; set +u +o pipefail
    C=/api/formations/160
    T=/api/formations/145
    SEATED='{"seatId":31,"coordinationFormationId":160,"coordinationName":"January launch","teamFormationId":145,"teamName":"MMRY 1.42","leftDate":null,"isLive":true}'
}

_requests() { sed -E 's/\?.*//' "$STUB/log"; }
_body() { grep -F "$1 $2 " "$STUB/bodies" | tail -1 | sed -E 's/^[^ ]+ [^ ]+ //'; }
_says() { local t="$1"; shift; local want; printf -v want "$t" "$@"; [[ "$output" == *"$want"* ]] || { echo "wanted: $want"; echo "got: $output"; return 1; }; }
_no_membership_file() { [ ! -e "${TMPDIR}/.mmry-formation-${SID}" ]; }
_started() {   # _started TEAM_ID SEAT_ID    (contract 1.5: seatedTeam has no teamCreated)
    cf_reply POST /api/formations 201 "{\"id\":160,\"formationType\":\"Coordination\",\"seatedTeam\":{\"seatId\":$2,\"teamFormationId\":$1,\"teamName\":\"MMRY 1.42\"}}"
}

# ---- start --coordination -------------------------------------------------------------------------

@test "32010 start: a lead with a Team starts a Coordination Formation and stays recorded in its Team" {
    _started 145 31 false
    cf_run start --coordination "January launch"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    # The session is registered first, as for every start; then the one start.
    [ "$(_requests)" = "POST /api/sessions"$'\n'"POST /api/formations" ] || { _requests; return 1; }
    [ "$(_body POST /api/formations | jq -c '[.objective, .sessionId, .formationType, has("teamName")]' | tr -d '\r')" = "[\"January launch\",\"$SID\",\"Coordination\",false]" ] || { cat "$STUB/bodies"; return 1; }
    _says "$MMRY_CF_STARTED" 160 "January launch"
    _says "$MMRY_CF_STARTED_SEAT" 145 31
    _says "$MMRY_CF_STARTED_INVITE" "/mmry:formation seat 160"
    _says "$MMRY_CF_STARTED_USE"
    [[ "$output" != *"This session was not in a Formation"* ]] || { echo "$output"; return 1; }
    [ "$(cf_state_line 1)" = "145" ]
}

# STARTING IS ALWAYS TWO STEPS (Eric, 2026-12-16; contract 1.5): a session starts its own Team first,
# then starts the Coordination Formation from it. MMRY AI never makes a Team for a session in no Formation.
@test "32010 start: a session in no Formation is refused with row 52 before anything is sent, and nothing is written" {
    bash "${HANDLERS}/formation-state.sh" clear "$SID"
    _no_membership_file
    _started 170 41 false
    local a
    for a in "--coordination|January launch" "January launch|--coordination" "--coordination|January launch|--team-name|Plugin team"; do
        : > "$STUB/log"
        local -a args; IFS='|' read -r -a args <<< "$a"
        cf_run start "${args[@]}"
        [ "$status" -eq 1 ] || { echo "[$a] $output"; return 1; }
        local want; printf -v want "$MMRY_CF_START_NO_TEAM" '/mmry:formation start "what the formation is for"'
        [ "$output" = "$want" ] || { echo "[$a] $output"; return 1; }
        [ -z "$(_requests)" ] || { echo "[$a] sent:"; _requests; return 1; }
        _no_membership_file || { echo "[$a] a record was written"; return 1; }
        [ -z "$(cf_position)" ] || { echo "[$a] a position was written"; return 1; }
    done
}

@test "32010 start: the service's start_your_formation_first is told with row 52, and the Team record stands" {
    cf_reply POST /api/formations 403 '{"error":"This session is not in a Formation.","code":"start_your_formation_first"}'
    cf_run start --coordination "January launch"
    [ "$status" -eq 1 ]
    local want; printf -v want "$MMRY_CF_START_NO_TEAM" '/mmry:formation start "what the formation is for"'
    [ "$output" = "$want" ] || { echo "$output"; return 1; }
    [ "$(cf_state_line 1)" = "145" ]
}

@test "32010 start: no Team is ever made here: no team name is sent, and the withdrawn sentence is gone" {
    _started 145 31 false
    cf_run start --coordination "January launch" --team-name "Plugin team"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_body POST /api/formations | jq -c 'has("teamName")' | tr -d '\r')" = "false" ] || { cat "$STUB/bodies"; return 1; }
    [ -z "${MMRY_CF_STARTED_TEAM+set}" ] || { echo "row 19 is still defined"; return 1; }
    ! grep -rn "STARTED_TEAM\|team-name\|teamCreated" "${HANDLERS}" || return 1
    [ "$(cf_state_line 1)" = "145" ]
}

@test "32010 start: with no flag nothing new is sent, and a session already in a Formation is still refused" {
    cf_run start "Another one"
    [ "$status" -eq 1 ]
    [[ "$output" == "This session is already in formation 145"* ]] || { echo "$output"; return 1; }
    [ -z "$(_requests)" ] || { _requests; return 1; }
    bash "${HANDLERS}/formation-state.sh" clear "$SID"
    cf_reply POST /api/formations 201 '{"id":171,"objective":"Another one"}'
    cf_run start "Another one"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_body POST /api/formations | jq -c '[has("formationType"), has("teamName")]' | tr -d '\r')" = "[false,false]" ] || { cat "$STUB/bodies"; return 1; }
    [ "$(cf_state_line 1)" = "171" ]
}

# An older service refuses a session it counts in a Formation (409, below). It starts an ordinary one only
# for a session it counts in none, whose local record was stale; that session now leads what it started.
@test "32010 start: an older service starts an ordinary Formation, and no Coordination Formation is claimed" {
    cf_reply POST /api/formations 201 '{"id":172,"objective":"January launch"}'
    cf_run start --coordination "January launch"
    [ "$status" -eq 1 ]
    local want; printf -v want "$MMRY_CF_STARTED_OLDER" 172
    [ "$output" = "$want" ] || { echo "$output"; return 1; }
    [ "$(cf_state_line 1)" = "172" ]
}

@test "32010 start: an answer that cannot be read says to check first, and records nothing new" {
    cf_reply POST /api/formations 201 'not json'
    cf_run start --coordination "January launch"
    [ "$status" -eq 1 ]
    _says "$MMRY_CF_STARTED_UNREAD" "/mmry:formation list"
    [ "$(cf_state_line 1)" = "145" ]
}

@test "32010 start: the service's refusal is printed as sent, for a Wingman too, and the Team record stands" {
    cf_reply POST /api/formations 403 '{"error":"Only a lead can start a Coordination Formation. Ask your lead to do it.","code":"not_lead"}'
    cf_run start --coordination "January launch"
    [ "$status" -eq 1 ]
    [ "$output" = "Only a lead can start a Coordination Formation. Ask your lead to do it." ] || { echo "$output"; return 1; }
    [ "$(cf_state_line 1)" = "145" ]
}

# ---- seat -----------------------------------------------------------------------------------------

@test "32010 seat: a lead seats its Team, in one request, and stays recorded in its Team" {
    cf_reply POST "$C/seats" 201 "$SEATED"
    cf_run seat 160
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "POST $C/seats" ] || { _requests; return 1; }
    [ "$(_body POST "$C/seats" | jq -c . | tr -d '\r')" = "{\"teamFormationId\":145,\"sessionId\":\"$SID\"}" ] || { cat "$STUB/bodies"; return 1; }
    _says "$MMRY_CF_SEATED" 145 31 160 " (January launch)"
    _says "$MMRY_CF_SEATED_HISTORY"
    _says "$MMRY_CF_STARTED_USE"
    [ "$(cf_state_line 1)" = "145" ]
}

# TEST CASE 1. Two leads, two sessions, each with its own record, through one stub.
@test "32010 seat: one lead starts the Coordination Formation and a second lead seats their Team from another session" {
    _started 145 31 false
    cf_run start --coordination "January launch"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    local first="$SID" second="${SID}-two"
    bash "${HANDLERS}/formation-state.sh" set 150 "$second"
    cf_reply POST "$C/seats" 201 "$(jq -c '.seatId = 32 | .teamFormationId = 150 | .teamName = "Portal team"' <<< "$SEATED")"
    SID="$second"; CF_ENV+=(CLAUDE_SESSION_ID="$second" CLAUDE_CODE_SESSION_ID="$second")
    # The command the first lead was told to pass on, as it was printed.
    [[ "$output" == *"its lead runs /mmry:formation seat 160."* ]] || { echo "$output"; return 1; }
    cf_run seat 160
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_body POST "$C/seats" | jq -c . | tr -d '\r')" = "{\"teamFormationId\":150,\"sessionId\":\"$second\"}" ] || { cat "$STUB/bodies"; return 1; }
    _says "$MMRY_CF_SEATED" 150 32 160 " (January launch)"
    [ "$(head -1 "${TMPDIR}/.mmry-formation-${second}")" = "150" ]
    [ "$(head -1 "${TMPDIR}/.mmry-formation-${first}")" = "145" ]
}

# TEST CASE 4.
@test "32010 seat: a Wingman is told plainly that only a lead can take the seat, and nothing is changed" {
    cf_reply POST "$C/seats" 403 '{"error":"Only a lead of the Team can take a seat for it in a Coordination Formation. Ask your lead to do it.","code":"not_lead"}'
    cf_run seat 160
    [ "$status" -eq 1 ]
    [ "$output" = "Only a lead of the Team can take a seat for it in a Coordination Formation. Ask your lead to do it." ] || { echo "$output"; return 1; }
    [ "$(cf_state_line 1)" = "145" ]
}

@test "32010 seat: no id, a bad id and a session in no Formation are told what to do, and nothing is sent" {
    local a
    for a in "" "January" "0" "-1"; do
        cf_run seat ${a:+"$a"}
        [ "$status" -eq 1 ]
        _says "$MMRY_CF_SEAT_USAGE" "/mmry:formation seat <id>" "/mmry:formation list" || { echo "[$a]"; return 1; }
    done
    bash "${HANDLERS}/formation-state.sh" clear "$SID"
    cf_run seat 160
    [ "$status" -eq 1 ]
    _says "$MMRY_CF_SEAT_NO_TEAM" '/mmry:formation start "what the formation is for"'
    [ -z "$(_requests)" ] || { _requests; return 1; }
}

# Contract 1.5: the service gives seat the same refusal as start. Row 25 is the seat's own words for it.
@test "32010 seat: the service's start_your_formation_first is told with row 25, and the Team record stands" {
    cf_reply POST "$C/seats" 403 '{"error":"This session is not in a Formation.","code":"start_your_formation_first"}'
    cf_run seat 160
    [ "$status" -eq 1 ]
    local want; printf -v want "$MMRY_CF_SEAT_NO_TEAM" '/mmry:formation start "what the formation is for"'
    [ "$output" = "$want" ] || { echo "$output"; return 1; }
    [ "$(cf_state_line 1)" = "145" ]
}

@test "32010 seat: no answer, a server error or an unreadable answer is never reported as seated" {
    local reply
    for reply in '502|<html>' '201|not json' '201|{"seatId":31}'; do
        : > "$STUB/replies"
        cf_reply POST "$C/seats" "${reply%%|*}" "${reply#*|}"
        cf_run seat 160
        [ "$status" -eq 1 ] || { echo "[$reply] $output"; return 1; }
        local want; printf -v want "$MMRY_CF_NOT_CONFIRMED" "${reply%%|*}"
        [ "$output" = "$want" ] || { echo "[$reply] $output"; return 1; }
    done
}

# The same rule as every Formation command (#34285): the sentence once, and nothing more is asked for.
@test "32010 seat: an account without Formation is told once, by seat and by unseat, and the membership is cleared" {
    local sentence="Formation is not on this account. An account administrator can add it." a
    for a in 160 --release; do
        : > "$STUB/replies"; : > "$STUB/log"
        bash "${HANDLERS}/formation-state.sh" set 145 "$SID"
        cf_reply POST "$C/seats" 403 "{\"error\":\"$sentence\",\"code\":\"formation_upgrade_required\"}"
        cf_reply GET "$T" 403 "{\"error\":\"$sentence\",\"code\":\"formation_upgrade_required\"}"
        cf_run seat "$a"
        [ "$status" -eq 1 ]
        [ "$output" = "$sentence" ] || { echo "[$a] $output"; return 1; }
        _no_membership_file || { echo "[$a] the membership was kept"; return 1; }
        [ "$(cf_calls)" = "1" ] || { _requests; return 1; }
    done
}

# ---- unseat ---------------------------------------------------------------------------------------

@test "32010 unseat: the Team's own seat is released, and the session stays in its Team" {
    printf '%s\n' "160 2026-12-16T09:00:00 1001" > "${TMPDIR}/.mmry-table-${SID}"
    cf_team_answer Lead 160 31
    cf_reply DELETE "$C/seats/31" 200 "$(jq -c '.leftDate = "2026-12-16T10:00:00" | .isLive = false' <<< "$SEATED")"
    cf_run seat --release
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"DELETE $C/seats/31" ] || { _requests; return 1; }
    _says "$MMRY_CF_UNSEATED" 31 160 " (January launch)"
    [ "$(cf_state_line 1)" = "145" ]
    [ -z "$(cf_position)" ]
}

@test "32010 unseat: with no seat, as a Wingman, or refused, nothing is changed and the position is kept" {
    printf '%s\n' "160 2026-12-16T09:00:00 1001" > "${TMPDIR}/.mmry-table-${SID}"
    cf_team_answer Lead
    cf_run seat --release
    [ "$status" -eq 1 ]; _says "$MMRY_CF_NO_SEAT" "/mmry:formation seat <id>" '/mmry:formation start "what it is for" --coordination'
    : > "$STUB/replies"; cf_team_answer Wingman 160 31
    cf_run seat --release
    [ "$status" -eq 1 ]; [ "$output" = "$MMRY_CF_NOT_LEAD" ] || { echo "$output"; return 1; }
    ! grep -q '^DELETE' "$STUB/log" || { _requests; return 1; }
    : > "$STUB/replies"; cf_team_answer Lead 160 31
    cf_reply DELETE "$C/seats/31" 409 '{"error":"That seat has already ended.","code":"seat_ended"}'
    cf_run seat --release
    [ "$status" -eq 1 ]; [ "$output" = "That seat has already ended." ] || { echo "$output"; return 1; }
    [ "$(cf_position)" = "160 2026-12-16T09:00:00 1001" ]
}

# ---- join -----------------------------------------------------------------------------------------

@test "32010 join: joining a Coordination Formation prints the service's own directions" {
    bash "${HANDLERS}/formation-state.sh" clear "$SID"
    cf_reply POST "$C/join" 400 '{"error":"Formation 160 is a Coordination Formation. A Team takes a seat in it; sessions do not join.","code":"join_by_seat"}'
    cf_run join 160
    [ "$status" -eq 1 ]
    [ "$output" = "Formation 160 is a Coordination Formation. A Team takes a seat in it; sessions do not join." ] || { echo "$output"; return 1; }
    _no_membership_file
}

# ---- The gate (TEST CASE 5) -----------------------------------------------------------------------

# What hooks.json registers for a tool call, word for word, with the plugin root filled in.
_registered() {
    local cmd; cmd="$(jq -r '[.hooks.PostToolUse[].hooks[].command | select(test("formation-gate"))][0]' "${HANDLERS}/../hooks/hooks.json" | tr -d '\r')"
    [[ "$cmd" == *formation-gate.sh* ]] || { echo "no gate registered: $cmd"; return 1; }
    printf '%s' '{"session_id":"'"$SID"'","hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{}}' > "$STUB/payload"
    local root; root="$(cd "${HANDLERS}/.." && pwd)"
    run env -u MMRY_HOST "${CF_ENV[@]}" CLAUDE_PLUGIN_ROOT="$root" SECONDS=-100000 bash -c "$cmd"' < "$STUB/payload" 2>&1'
}

@test "32010 gate: the registered hook passes for a session that holds a seat through its Team" {
    cf_reply POST "$C/seats" 201 "$SEATED"
    cf_run seat 160
    [ "$status" -eq 0 ]
    cf_table 1001 09:00:00 "Portal is ready"
    : > "$STUB/log"
    _registered
    grep -q "^GET $T/transmissions" "$STUB/log" || { echo "$output"; cat "$STUB/log"; return 1; }
    [[ "$output" == *"Portal is ready"* ]] || { echo "$output"; return 1; }
}

@test "32010 gate: the registered hook asks nothing for a session in no Formation, even with a position left behind" {
    bash "${HANDLERS}/formation-state.sh" clear "$SID"
    printf '%s\n' "160 2026-12-16T09:00:00 1001" > "${TMPDIR}/.mmry-table-${SID}"
    cf_table 1002 09:05:00 "Portal is ready"
    : > "$STUB/log"
    _registered
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "$output"; return 1; }
    [ -z "$(_requests)" ] || { _requests; return 1; }

    # The check would stay quiet by itself, so the gate is also watched alone: the real gate, beside a
    # stand-in for what it opens onto.
    local root="${BATS_TEST_TMPDIR}/root"; mkdir -p "$root/hooks-handlers"
    cp "${HANDLERS}/formation-gate.sh" "$root/hooks-handlers/"
    printf '#!/usr/bin/env bash\necho OPENED\n' > "$root/hooks-handlers/hook-guard.sh"
    run env "${CF_ENV[@]}" bash "$root/hooks-handlers/formation-gate.sh" formation-check
    [ -z "$output" ] || { echo "open with only a position left behind"; return 1; }
    bash "${HANDLERS}/formation-state.sh" set 145 "$SID"
    run env "${CF_ENV[@]}" bash "$root/hooks-handlers/formation-gate.sh" formation-check
    [ "$output" = "OPENED" ] || { echo "shut for a member: $output"; return 1; }
}
