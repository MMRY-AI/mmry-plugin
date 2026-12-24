#!/usr/bin/env bats
# codex-coordination.bats - a Codex lead works in a Coordination Formation in plain words (#32011, DD-236).
#
# Codex customers have no typed commands: asking in plain words is their whole interface, and the
# model turns the words into a call on MMRY's own tool server (mcp-server.sh). So every test here
# drives the REAL server the way Codex does, one JSON-RPC tools/call with the conversation's id in
# _meta, and reads the stub's request log (helpers/coordination-stub.bash, the contract's shapes),
# never only the words printed. Nothing here touches the network.
#
#   145  the conversation's own Team (it is member 713 there, a Lead)
#   160  the Coordination Formation the Team sits at, seat 31; seat 32 is the Portal team
#
# Requirement 1 (start, seat and leave in plain words) and requirement 3 (the Team unless the
# Coordination Formation is named) are the "route" tests; requirement 2 (the enrolled identity is the
# one messages are delivered to) the "identity" tests; requirement 4 (every message names its
# Formation) the "label" tests. The "words" tests are the lead's ruling on the old "coordination
# group" titles (lead-rulings-32011-1.md): each renamed tool, and the plain words that must reach it.

load '../helpers/coordination-stub'

setup() {
    cf_setup
    cf_team_answer Lead 160 31
    source "${HANDLERS}/lib-wording-32010.sh"; set +u +o pipefail
    C=/api/formations/160
    T=/api/formations/145
    SKILL="${HANDLERS}/../skills-codex/memory-system/SKILL.md"
    SERVER="${HANDLERS}/mcp-server.sh"
    # How a Codex sentence names the start tool (lib-host.sh, #32010's two-step sentences).
    START_REF='the mmry_plugin formation_start tool with objective "what the formation is for"'
    SEAT32='{"seatId":32,"coordinationFormationId":160,"coordinationName":"January launch","teamFormationId":150,"teamName":"Portal team","leftDate":null,"isLive":true,"assignment":"Build the page","progress":"Assigned"}'
}

# One tools/call through the real server, as Codex sends it. $1 tool, $2 arguments (JSON), $3 the
# conversation id Codex puts in _meta (default this conversation's; "" sends none). The Claude Code
# session variables are set to ANOTHER identity on purpose: the server must enrol the one Codex named.
cx() {
    local sid="${3-$SID}" meta=""
    [[ -z "$sid" ]] || meta=",\"_meta\":{\"sessionId\":\"$sid\"}"
    printf '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"%s","arguments":%s%s}}\n' "$1" "$2" "$meta" > "$STUB/req"
    mkdir -p "$BATS_TEST_TMPDIR/codexhome"
    run env "${CF_ENV[@]}" MMRY_HOST=codex CODEX_HOME="$BATS_TEST_TMPDIR/codexhome" \
        CLAUDE_SESSION_ID=claude-intruder CLAUDE_CODE_SESSION_ID=claude-intruder \
        bash -c 'bash "$1" < "$2"' _ "$SERVER" "$STUB/req"
    CX_RAW="$output"
    # isError false must read as false, so not jq's //, which treats false as absent.
    CX_ERR="$(jq -r 'select(.id == 5) | if .result then (.result.isError | tostring) else "protocol-error" end' <<< "$CX_RAW" | tr -d '\r')"
    output="$(jq -r 'select(.id == 5) | .result.content[0].text // .error.message' <<< "$CX_RAW" | tr -d '\r')"
}

_requests() { sed -E 's/\?.*//' "$STUB/log"; }
_body() { grep -F "$1 $2 " "$STUB/bodies" | tail -1 | sed -E 's/^[^ ]+ [^ ]+ //'; }
_says() { local t="$1"; shift; local want; printf -v want "$t" "$@"; [[ "$output" == *"$want"* ]] || { echo "wanted: $want"; echo "got: $output"; return 1; }; }
_nothing_sent() { [ -z "$(_requests)" ] || { echo "sent:"; _requests; return 1; }; }
_no_team_write() { ! _requests | grep -E "^(POST|PUT|DELETE) $T" || return 1; }
_tools() { printf '{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n' | env MMRY_HOST=codex bash "$SERVER" | jq -c '.result.tools[]' | tr -d '\r'; }
_tool() { _tools | jq -c --arg n "$1" 'select(.name == $n)'; }

# =================================================================================================
# Requirement 1: start, seat and leave a Coordination Formation in plain words
# =================================================================================================

@test "32011 route: start with coordination true, from a Team lead, starts a Coordination Formation and names the seat tool" {
    cf_reply POST /api/formations 201 '{"id":160,"objective":"January launch","formationType":"Coordination","seatedTeam":{"teamFormationId":145,"seatId":31}}'
    cx formation_start '{"objective":"January launch","coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$CX_ERR: $output"; return 1; }
    [ "$(_body POST /api/formations | jq -r '.formationType, .sessionId, .objective' | tr -d '\r' | tr '\n' ' ')" = "Coordination $SID January launch " ]
    _says "$MMRY_CF_STARTED" 160 "January launch"
    _says "$MMRY_CF_STARTED_SEAT" 145 31
    # The invitation names a tool this server really offers.
    [[ "$output" == *"the mmry_plugin formation_seat tool with formation_id 160"* ]] || { echo "$output"; return 1; }
    [ -n "$(_tool formation_seat)" ] || { echo "the server offers no formation_seat"; return 1; }
    _says "$MMRY_CF_STARTED_USE_CODEX"
    # The conversation's record is still its Team.
    [ "$(cf_state_line 1 | cut -d' ' -f1)" = "145" ]
}

@test "32011 route: start without coordination starts an ordinary Formation, as before" {
    rm -f "${TMPDIR}/.mmry-formation-${SID}"
    cf_reply POST /api/formations 201 '{"id":170,"objective":"Ship the checkout page this week"}'
    cx formation_start '{"objective":"Ship the checkout page this week"}'
    [ "$(_body POST /api/formations | jq -r 'has("formationType")' | tr -d '\r')" = "false" ] || { echo "$output"; _requests; _body POST /api/formations; return 1; }
}

@test "32011 route: start with coordination true from a conversation in no Formation is refused, and nothing is created" {
    local other="codex-no-team-$$"
    cx formation_start '{"objective":"January launch","coordination":true}' "$other"
    [ "$CX_ERR" = "true" ] || { echo "$CX_ERR: $output"; return 1; }
    _says "$MMRY_CF_START_NO_TEAM" "$START_REF"
    [[ "$output" != *"/mmry:"* ]] || { echo "$output"; return 1; }
    ! _requests | grep -q "^POST /api/formations$" || { _requests; return 1; }
    [ ! -e "${TMPDIR}/.mmry-formation-${other}" ]
}

@test "32011 route: the service's start_your_formation_first comes back with the two-step sentence" {
    cf_reply POST /api/formations 403 '{"code":"start_your_formation_first","error":"This session is in no Formation."}'
    cx formation_start '{"objective":"January launch","coordination":true}'
    [ "$CX_ERR" = "true" ]
    _says "$MMRY_CF_START_NO_TEAM" "$START_REF"
}

@test "32011 route: seat sends the Team's seat request to the Coordination Formation given, from this conversation" {
    cf_reply POST "$C/seats" 201 '{"seatId":31,"coordinationFormationId":160,"coordinationName":"January launch"}'
    cx formation_seat '{"formation_id":160}'
    [ "$CX_ERR" = "false" ] || { echo "$CX_ERR: $output"; return 1; }
    [ "$(_requests)" = "POST $C/seats" ] || { _requests; return 1; }
    [ "$(_body POST "$C/seats" | jq -c . | tr -d '\r')" = "{\"teamFormationId\":145,\"sessionId\":\"$SID\"}" ]
    _says "$MMRY_CF_SEATED" 145 31 160 " (January launch)"
    # Seating is not joining: the conversation is still in its Team only.
    [ "$(cf_state_line 1 | cut -d' ' -f1)" = "145" ]
}

@test "32011 route: seat with no formation_id is refused before anything is sent" {
    cx formation_seat '{}'
    [ "$CX_ERR" = "true" ]
    [[ "$output" == *"formation_id is required"* ]] || { echo "$output"; return 1; }
    _nothing_sent
}

@test "32011 route: unseat gives up the Team's seat, and the Team is unchanged" {
    cf_reply DELETE "$C/seats/31" 200 '{}'
    cx formation_unseat '{}'
    [ "$CX_ERR" = "false" ] || { echo "$CX_ERR: $output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"DELETE $C/seats/31" ] || { _requests; return 1; }
    grep -q "DELETE $C/seats/31?sessionId=$SID" "$STUB/log" || { cat "$STUB/log"; return 1; }
    _says "$MMRY_CF_UNSEATED" 31 160 " (January launch)"
    [ "$(cf_state_line 1 | cut -d' ' -f1)" = "145" ]
}

@test "32011 route: leave never takes a coordination argument, so asking to leave the coordination cannot take the conversation out of its Team" {
    [ "$(_tool formation_leave | jq -r '.inputSchema.properties | has("coordination")')" = "false" ]
    # And its description sends the model to the seat tool for that.
    [[ "$(_tool formation_leave | jq -r .description)" == *"formation_unseat"* ]] || { _tool formation_leave; return 1; }
}

# =================================================================================================
# Requirement 2: the identity enrolled is the one messages are delivered to
# =================================================================================================

@test "32011 identity: seat and unseat with no conversation id from Codex are refused, and nothing is sent" {
    local t
    for t in formation_seat formation_unseat; do
        : > "$STUB/log"
        cx "$t" '{"formation_id":160}' ""
        [ "$CX_ERR" = "true" ] || { echo "$t: $output"; return 1; }
        # cmo-mmry W19h, word for word (wording-32011-cmo.md).
        [ "$output" = "Nothing was done: Codex did not say which conversation this call came from, and a Formation is joined by one conversation. Tell the person, and suggest updating Codex." ] || { echo "$t: $output"; return 1; }
        _nothing_sent
    done
}

@test "32011 identity: the seat is asked for by the conversation Codex named, never by another identity in the environment" {
    cf_reply POST "$C/seats" 201 '{"seatId":31,"coordinationFormationId":160,"coordinationName":"January launch"}'
    cx formation_seat '{"formation_id":160}'
    [ "$(_body POST "$C/seats" | jq -r .sessionId | tr -d '\r')" = "$SID" ]
    ! grep -q claude-intruder "$STUB/bodies" "$STUB/log" || { cat "$STUB/log"; return 1; }
}

@test "32011 identity: a second conversation in no Formation cannot seat the first one's Team" {
    cx formation_seat '{"formation_id":160}' "codex-other-$$"
    [ "$CX_ERR" = "true" ]
    _says "$MMRY_CF_SEAT_NO_TEAM" "$START_REF"
    _nothing_sent
}

@test "32011 identity: the conversation that seated is the one whose check hears the Coordination Formation" {
    # Seated through the tool...
    cf_reply POST "$C/seats" 201 '{"seatId":31,"coordinationFormationId":160,"coordinationName":"January launch"}'
    cx formation_seat '{"formation_id":160}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    # ...and the delivery check of the same conversation, on Codex, asks for and shows the table's line.
    cf_table 1001 09:00:00 "we need Integration tomorrow"
    cf_check tool MMRY_HOST=codex MMRY_FORMATION_MODE=tool CODEX_SESSION_ID="$SID"
    [[ "$CF_RAW" == *"we need Integration tomorrow"* ]] || { echo "$CF_RAW"; return 1; }
    [[ "$(cf_last_poll)" == *"sessionId=$SID"* ]] || { cf_last_poll; return 1; }
}

# =================================================================================================
# Requirement 3: the Team unless the Coordination Formation is named
# =================================================================================================

@test "32011 route: say goes to the Team without coordination, and to the Coordination Formation with it" {
    cf_reply POST "$T/transmissions" 201 '{"stored":1}'
    cf_reply POST "$C/transmissions" 201 '{"stored":1}'
    cx formation_say '{"message":"pause please"}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "POST $T/transmissions" ] || { _requests; return 1; }
    : > "$STUB/log"
    cx formation_say '{"message":"we need Integration tomorrow","coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"POST $C/transmissions" ] || { _requests; return 1; }
    _says "$MMRY_CF_SAID_ALL" 160
}

@test "32011 route: coordination false is the Team, exactly as leaving it out" {
    cf_reply POST "$T/transmissions" 201 '{"stored":1}'
    cx formation_say '{"message":"pause please","coordination":false}'
    [ "$(_requests)" = "POST $T/transmissions" ] || { _requests; return 1; }
}

@test "32011 route: to_seat_id with coordination goes to that one Team's seat" {
    cf_reply POST "$C/transmissions" 201 '{"stored":1,"recipientSeatId":32}'
    cx formation_say '{"message":"your page is next","coordination":true,"to_seat_id":32}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    [ "$(_body POST "$C/transmissions" | jq -c '[.recipientSeatId, has("recipientMemberId")]' | tr -d '\r')" = "[32,false]" ]
    _says "$MMRY_CF_SAID_SEAT" 32 160
}

@test "32011 route: to_seat_id or seat_id without coordination is refused before anything is sent" {
    # cmo-mmry W19i, word for word (wording-32011-cmo.md).
    cx formation_say '{"message":"hello","to_seat_id":32}'
    [ "$CX_ERR" = "true" ]; [ "$output" = "Nothing was done: to_seat_id is used only with coordination true, for a Coordination Formation." ] || { echo "$output"; return 1; }
    _nothing_sent
    cx formation_assign '{"seat_id":32,"assignment":"Test it"}'
    [ "$CX_ERR" = "true" ]; [ "$output" = "Nothing was done: seat_id is used only with coordination true, for a Coordination Formation." ] || { echo "$output"; return 1; }
    _nothing_sent
    cx formation_progress '{"state":"Done","seat_id":32}'
    [ "$CX_ERR" = "true" ]; [ "$output" = "Nothing was done: seat_id is used only with coordination true, for a Coordination Formation." ] || { echo "$output"; return 1; }
    _nothing_sent
}

@test "32011 route: member_id or to_member_id with coordination is refused before anything is sent" {
    # cmo-mmry W19j, word for word (wording-32011-cmo.md).
    cx formation_say '{"message":"hello","coordination":true,"to_member_id":12}'
    [ "$CX_ERR" = "true" ]; [ "$output" = "Nothing was done: to_member_id is not used with coordination true. Give to_seat_id, from formation_roster with coordination true." ] || { echo "$output"; return 1; }
    _nothing_sent
    cx formation_assign '{"member_id":12,"assignment":"Test it","coordination":true}'
    [ "$CX_ERR" = "true" ]; [ "$output" = "Nothing was done: member_id is not used with coordination true. Give seat_id, from formation_roster with coordination true." ] || { echo "$output"; return 1; }
    _nothing_sent
}

@test "32011 route: assign with coordination gives work to a seat; without it, to a Team member" {
    cf_reply PUT "$T/members/12" 200 '{"id":12,"role":"Wingman","assignment":"Build it"}'
    cx formation_assign '{"member_id":12,"assignment":"Build it"}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "PUT $T/members/12" ] || { _requests; return 1; }
    : > "$STUB/log"
    cf_reply GET "$C" 200 "{\"formation\":{\"id\":160},\"members\":[],\"seats\":[${SEAT32}]}"
    cf_reply PUT "$C/seats/32" 200 "$(jq -c '.assignment = "Test it"' <<< "$SEAT32")"
    cx formation_assign '{"seat_id":32,"assignment":"Test it","coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    _no_team_write
    _says "$MMRY_CF_ASSIGNED" 32 " (Portal team)" 160 "Test it"
}

@test "32011 route: assign with coordination and a role or a name gets the approved refusal, with nothing sent" {
    cx formation_assign '{"seat_id":32,"assignment":"Test it","role":"Lead","coordination":true}'
    [ "$CX_ERR" = "true" ]; _says "$MMRY_CF_ASSIGN_WORK_ONLY"; _nothing_sent
    cx formation_assign '{"seat_id":32,"name":"Dana","coordination":true}'
    [ "$CX_ERR" = "true" ]; _says "$MMRY_CF_ASSIGN_WORK_ONLY"; _nothing_sent
}

@test "32011 route: progress with coordination reports for the Team's seat, or the seat given; Free is refused there" {
    cf_reply PUT "$C/seats/31/progress" 200 '{"progress":"Done","teamName":"MMRY 1.42"}'
    cx formation_progress '{"state":"Done","note":"plugin shipped","coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    [ "$(_body PUT "$C/seats/31/progress" | jq -r '.progress, .note' | tr -d '\r' | tr '\n' ' ')" = "Done plugin shipped " ]
    _no_team_write
    : > "$STUB/log"
    cf_reply PUT "$C/seats/32/progress" 200 '{"progress":"Blocked","teamName":"Portal team"}'
    cx formation_progress '{"state":"Blocked","seat_id":32,"coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    _requests | grep -q "^PUT $C/seats/32/progress$" || { _requests; return 1; }
    : > "$STUB/log"
    cx formation_progress '{"state":"Free","coordination":true}'
    [ "$CX_ERR" = "true" ]; _says "$MMRY_CF_NO_FREE"; _nothing_sent
}

@test "32011 route: a note, an assignment or an objective that reads as the flag never switches which Formation" {
    local field
    for field in note assignment objective name; do
        : > "$STUB/log"
        case "$field" in
            note)       cx formation_progress '{"state":"Done","note":"--coordination"}' ;;
            assignment) cx formation_assign '{"member_id":12,"assignment":"--coordination"}' ;;
            objective)  cx formation_start '{"objective":"--coordination"}' ;;
            name)       cx formation_start '{"objective":"Ship it","name":"--coordination"}' ;;
        esac
        [ "$CX_ERR" = "true" ] || { echo "$field: $output"; return 1; }
        # cmo-mmry W19k, word for word (wording-32011-cmo.md), the field's name filled in.
        [ "$output" = "Nothing was done: $field cannot be the text --coordination." ] || { echo "$field: $output"; return 1; }
        _nothing_sent
    done
    # A message is never read as the flag, so it is sent as written, to the Team.
    cf_reply POST "$T/transmissions" 201 '{"stored":1}'
    cx formation_say '{"message":"--coordination"}'
    [ "$(_body POST "$T/transmissions" | jq -r .content | tr -d '\r')" = "--coordination" ]
}

@test "32011 route: roster, status and report read the Team without coordination, and the Coordination Formation with it" {
    cf_reply GET "$C" 200 "{\"formation\":{\"id\":160,\"objective\":\"January launch\",\"status\":\"Active\"},\"members\":[],\"seats\":[${SEAT32}]}"
    cf_reply GET "$C/close-out" 200 '{"record":"CLOSE-OUT RECORD: seat 32 Portal team"}'
    cx formation_roster '{"coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"GET $C" ] || { _requests; return 1; }
    _says "$MMRY_CF_ROSTER_HEAD" 160 "January launch"
    : > "$STUB/log"
    cx formation_status '{"coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    _says "$MMRY_CF_STATUS" 145 31 160 "January launch"
    : > "$STUB/log"
    cx formation_report '{"coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    _requests | grep -q "^GET $C/close-out$" || { _requests; return 1; }
    : > "$STUB/log"
    cx formation_roster '{}'
    ! _requests | grep -q "^GET $C" || { _requests; return 1; }
}

@test "32011 route: debrief with coordination closes out the Coordination Formation, says R2-5 first, and leaves the Team alone" {
    cf_reply POST "$C/debrief" 200 '{"closeOut":{"record":"CLOSE-OUT RECORD: January launch"}}'
    cx formation_debrief '{"summary":"Launched on time; the portal page slipped a day.","coordination":true}'
    [ "$CX_ERR" = "false" ] || { echo "$output"; return 1; }
    _requests | grep -q "^POST $C/debrief$" || { _requests; return 1; }
    _no_team_write
    [[ "$output" == "$MMRY_CF_DEBRIEF_SAVED_AS_TYPED"* ]] || { echo "$output"; return 1; }
    _says "$MMRY_CF_DEBRIEFED" 160
    [ "$(cf_state_line 1 | cut -d' ' -f1)" = "145" ]
}

@test "32011 route: debrief without coordination still closes out the Team" {
    cf_reply POST "$T/debrief" 200 '{"closeOut":{"record":"CLOSE-OUT RECORD"}}'
    cx formation_debrief '{"summary":"Done with the Team work for today."}'
    _requests | grep -q "^POST $T/debrief$" || { _requests; return 1; }
    ! _requests | grep -q "$C" || { _requests; return 1; }
}

@test "32011 route: the debrief tool's coordination help carries R2-5 word for word" {
    [ "$(_tool formation_debrief | jq -r '.inputSchema.properties.coordination.description' | tr -d '\r')" != "null" ]
    [[ "$(_tool formation_debrief | jq -r '.inputSchema.properties.coordination.description' | tr -d '\r')" == *"$MMRY_CF_DEBRIEF_SAVED_AS_TYPED"* ]] || { _tool formation_debrief; return 1; }
}

@test "32011 route: tools with no meaning at a Coordination Formation take no coordination argument" {
    local t
    for t in formation_join formation_leave formation_remove formation_queue_add formation_queue_list formation_queue_take \
             formation_queue_decline formation_queue_withdraw formation_queue_done formation_wait formation_wait_clear \
             formation_idle_limit formation_progress_limit formation_hold formation_resume formation_stop_agents \
             formation_hold_member formation_seat formation_unseat formation_waiting_limit \
             formation_claim formation_release formation_claims; do
        [ "$(_tool "$t" | jq -r '.inputSchema.properties | has("coordination")')" = "false" ] || { echo "$t"; return 1; }
    done
    for t in formation_start formation_say formation_assign formation_progress formation_roster formation_status formation_report formation_debrief; do
        [ "$(_tool "$t" | jq -r '.inputSchema.properties.coordination.type')" = "boolean" ] || { echo "$t"; return 1; }
    done
}

# =================================================================================================
# Requirement 4: every message a Codex lead receives names the Formation it came from
# =================================================================================================

@test "32011 label: on Codex, a Team line and a Coordination line each name their Formation, with the Codex way to answer" {
    cf_team  901 08:00:00 "team words"
    cf_table 1001 09:00:00 "table words"
    cf_check tool MMRY_HOST=codex MMRY_FORMATION_MODE=tool CODEX_SESSION_ID="$SID"
    local said; said="$(jq -r '.hookSpecificOutput.additionalContext // empty' <<< "$CF_RAW" 2>/dev/null | tr -d '\r')"
    [ -n "$said" ] || said="$CF_RAW"
    [[ "$said" == *'  [Team "MMRY 1.42" 145] [PM MMRY Lead (712)] team words'* ]] || { echo "$said"; return 1; }
    [[ "$said" == *'  [Coordination "January launch" 160] [Portal team, Dana (seat 32)] table words'* ]] || { echo "$said"; return 1; }
    [[ "$said" == *"$MMRY_CF_PEERS_CODEX"* ]] || { echo "$said"; return 1; }
    [[ "$said" != *"$MMRY_CF_PEERS_CLAUDE"* ]] || { echo "$said"; return 1; }
}

@test "32011 label: a Coordination line waiting at a Codex Stop is kept, and the lead's next message delivers it named" {
    # Codex's main-thread Stop is a one-shot check that shows nothing (#34678): what it finds is shown by
    # the next prompt or tool check. So the line must survive the Stop and arrive, labelled, next.
    cf_table 1001 09:00:00 "table words at stop"
    cf_check idle MMRY_HOST=codex CODEX_SESSION_ID="$SID"
    [[ "$CF_RAW" != *"table words at stop"* ]] || { echo "the Stop showed it: $CF_RAW"; return 1; }
    [ -z "$(cf_position)" ] || { echo "the Stop moved the position: $(cf_position)"; return 1; }
    cf_check prompt MMRY_HOST=codex CODEX_SESSION_ID="$SID"
    [[ "$output" == *'  [Coordination "January launch" 160] [Portal team, Dana (seat 32)] table words at stop'* ]] || { echo "$CF_RAW"; return 1; }
    [[ "$output" == *"$MMRY_CF_PEERS_CODEX"* ]] || { echo "$output"; return 1; }
    [ "$(cf_position)" = "160 2026-12-16T09:00:00 1001" ]
}

@test "32011 label: the skill tells the model to name the Formation whenever it relays a message" {
    local s; s="$(tr -d '\r' < "$SKILL")"
    [[ "$s" == *'[Coordination "'* ]] || { echo "the skill does not show the Coordination label"; return 1; }
    [[ "$s" == *'[Team "'* ]] || { echo "the skill does not show the Team label"; return 1; }
}
