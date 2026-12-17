#!/usr/bin/env bats
# coordination-commands.bats - which Formation each command acts on (#32010, DD-235).
#
# A command acts on the Team. With --coordination it acts on the Coordination Formation the Team holds
# a seat in, and when that cannot be resolved it stops with nothing sent: it never falls back to the
# Team. So every test here reads the stub's request log, not only the words printed.

load '../helpers/coordination-stub'

setup() {
    cf_setup
    cf_team_answer Lead 160 31
    # The wording file switches on nounset and pipefail; those two go back off. errexit stays ON: bats
    # fails a test only through it, so without it no line of a test below could ever fail.
    source "${HANDLERS}/lib-wording-32010.sh"; set +u +o pipefail
    C=/api/formations/160
    T=/api/formations/145
    SEAT='{"seatId":31,"coordinationFormationId":160,"coordinationName":"January launch","teamFormationId":145,"teamName":"MMRY 1.42","leftDate":null,"isLive":true,"assignment":"Build the plugin","progress":"Assigned"}'
    SEAT32='{"seatId":32,"coordinationFormationId":160,"coordinationName":"January launch","teamFormationId":150,"teamName":"Portal team","leftDate":null,"isLive":true,"assignment":"Build the page","progress":"Assigned"}'
}

# Every request sent, one per line, without the query string.
_requests() { sed -E 's/\?.*//' "$STUB/log"; }
# Nothing but the resolver's one read of the Team was sent.
_only_the_read() { [ "$(_requests)" = "GET $T" ] || { echo "sent:"; _requests; return 1; }; }
_body() { grep -F "$1 $2 " "$STUB/bodies" | tail -1 | sed -E 's/^[^ ]+ [^ ]+ //'; }
_says() { local t="$1"; shift; local want; printf -v want "$t" "$@"; [[ "$output" == *"$want"* ]] || { echo "wanted: $want"; echo "got: $output"; return 1; }; }
_no_team_write() { ! _requests | grep -E "^(POST|PUT|DELETE) $T" || return 1; }

# ---- say ------------------------------------------------------------------------------------------

@test "32010 say: with no flag the message goes to the Team, and the Coordination Formation is not asked about" {
    cf_reply POST "$T/transmissions" 201 '{"stored":1}'
    cf_run say "hello"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "POST $T/transmissions" ] || { _requests; return 1; }
    [[ "$output" == "Sent to formation 145."* ]]
}

@test "32010 say: with the flag the message goes to the Coordination Formation" {
    cf_reply POST "$C/transmissions" 201 '{"stored":1}'
    cf_run say "hello" --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"POST $C/transmissions" ] || { _requests; return 1; }
    _says "$MMRY_CF_SAID_ALL" 160
    [ "$(_body POST "$C/transmissions" | jq -r '.content, .sessionId, has("recipientSeatId"), has("recipientMemberId")' | tr -d '\r' | tr '\n' ' ')" = "hello $SID false false " ]
}

@test "32010 say: a number with the flag is a seat, sent as recipientSeatId and never as a member" {
    cf_reply POST "$C/transmissions" 201 '{"stored":1,"recipientSeatId":32}'
    cf_run say "hello" 32 --coordination --confirm
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    _says "$MMRY_CF_SAID_SEAT" 32 160
    [ "$(_body POST "$C/transmissions" | jq -c '[.recipientSeatId, has("recipientMemberId")]' | tr -d '\r')" = "[32,false]" ]
}

@test "32010 say: a message that is exactly the flag's text is still a message to the Team" {
    cf_reply POST "$T/transmissions" 201 '{"stored":1}'
    cf_run say "--coordination"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_body POST "$T/transmissions" | jq -r .content | tr -d '\r')" = "--coordination" ]
}

@test "32010 say: a recipient that is not a seat id is refused before anything is sent" {
    cf_run say "hello" dana --coordination
    [ "$status" -eq 1 ]
    _says "$MMRY_CF_SEAT_ID" "/mmry:formation roster --coordination"
    [ -z "$(_requests)" ] || { _requests; return 1; }
}

@test "32010 say: the service's refusal is printed as sent, and nothing went to the Team" {
    cf_reply POST "$C/transmissions" 400 '{"message":"That Team no longer holds its seat, so a message addressed to it would reach nobody.","stored":0,"code":"seat_ended"}'
    cf_run say "hello" 32 --coordination
    [ "$status" -eq 1 ]
    [ "$output" = "That Team no longer holds its seat, so a message addressed to it would reach nobody." ] || { echo "$output"; return 1; }
    _no_team_write
}

@test "32010 say: a 2xx that recorded nothing, and no answer at all, are never reported as sent" {
    cf_reply POST "$C/transmissions" 201 '{"stored":0}'
    cf_run say "hello" --coordination
    [ "$status" -eq 1 ]
    [[ "$output" != "Sent"* ]] || { echo "$output"; return 1; }
    : > "$STUB/replies"
    cf_team_answer Lead 160 31
    cf_reply POST "$C/transmissions" 502 '<html>'
    cf_run say "hello" --coordination
    [ "$status" -eq 1 ]
    _says "$MMRY_CF_NOT_CONFIRMED" 502
}

# ---- assign ---------------------------------------------------------------------------------------

@test "32010 assign: with no flag it changes a Team member; with the flag a seat at the Coordination Formation" {
    cf_reply PUT "$T/members/12" 200 '{"id":12,"role":"Wingman","assignment":"Build it"}'
    cf_run assign 12 "Build it"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "PUT $T/members/12" ] || { _requests; return 1; }

    : > "$STUB/log"
    cf_reply GET "$C" 200 "{\"formation\":{\"id\":160,\"objective\":\"January launch\"},\"members\":[],\"seats\":[${SEAT32}]}"
    cf_reply PUT "$C/seats/32" 200 "$(jq -c '.assignment = "Test it"' <<< "$SEAT32")"
    cf_run assign 32 "Test it" --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    _no_team_write
    _says "$MMRY_CF_ASSIGNED" 32 " (Portal team)" 160 "Test it"
    _says "$MMRY_CF_ASSIGNED_TOLD"
    [ "$(_body PUT "$C/seats/32" | jq -c . | tr -d '\r')" = "{\"sessionId\":\"$SID\",\"assignment\":\"Test it\"}" ]
}

@test "32010 assign: the same work again is not reported as having been told to anybody" {
    cf_reply GET "$C" 200 "{\"formation\":{\"id\":160},\"members\":[],\"seats\":[${SEAT32}]}"
    cf_reply PUT "$C/seats/32" 200 "$SEAT32"
    cf_run assign 32 "Build the page" --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    _says "$MMRY_CF_ASSIGNED" 32 " (Portal team)" 160 "Build the page"
    [[ "$output" != *"$MMRY_CF_ASSIGNED_TOLD"* ]] || { echo "$output"; return 1; }
    # Nor when what it held before could not be read.
    : > "$STUB/replies"; cf_team_answer Lead 160 31
    cf_reply PUT "$C/seats/32" 200 "$SEAT32"
    cf_run assign 32 "Build the page" --coordination
    [ "$status" -eq 0 ]
    [[ "$output" != *"$MMRY_CF_ASSIGNED_TOLD"* ]] || { echo "$output"; return 1; }
}

@test "32010 assign: a role, a name, no work or a bad seat id is refused before anything is sent" {
    local -a try
    for try in '32|work|Lead' '32|--name|Dana' '32|work|--name|Dana' '32' ; do
        IFS='|' read -r -a args <<< "$try"
        cf_run assign "${args[@]}" --coordination
        [ "$status" -eq 1 ] || { echo "[$try] $output"; return 1; }
        _says "$MMRY_CF_ASSIGN_WORK_ONLY" || { echo "[$try]"; return 1; }
    done
    cf_run assign Portal "work" --coordination
    [ "$status" -eq 1 ]
    _says "$MMRY_CF_SEAT_ID" "/mmry:formation roster --coordination"
    [ -z "$(_requests)" ] || { _requests; return 1; }
}

# ---- progress -------------------------------------------------------------------------------------

@test "32010 progress: with no flag it reports this member's work, with its number, to the Team" {
    cf_reply PUT "$T/members/713/progress" 200 "{\"id\":713,\"role\":\"Lead\",\"progress\":\"Blocked\",\"sessionId\":\"$SID\"}"
    cf_run progress Blocked "waiting"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"PUT $T/members/713/progress" ] || { _requests; return 1; }
}

@test "32010 progress: with the flag it reports the Team's own seat, and never sends the Team's work number" {
    # The number of the work this session holds in its Team, as the delivery check records it.
    bash -c 'source "$1/formation-state.sh"; mmry_formation_work_save 145 713 7 "$2"' _ "$HANDLERS" "$SID"
    [ "$(bash "${HANDLERS}/formation-state.sh" work "$SID" | tr -d '\r')" = "145 713 7" ]
    cf_reply PUT "$C/seats/31/progress" 200 "$(jq -c '.progress = "Done"' <<< "$SEAT")"
    cf_run progress Done "all of it" --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"PUT $C/seats/31/progress" ] || { _requests; return 1; }
    _says "$MMRY_CF_PROGRESS" 31 " (MMRY 1.42)" 160 Done
    [ "$(_body PUT "$C/seats/31/progress" | jq -c . | tr -d '\r')" = "{\"sessionId\":\"$SID\",\"progress\":\"Done\",\"note\":\"all of it\"}" ]
    # And the number it holds for its Team is still there.
    [ "$(bash "${HANDLERS}/formation-state.sh" work "$SID" | tr -d '\r')" = "145 713 7" ]
}

@test "32010 progress: a seat id first reports for that seat" {
    cf_reply PUT "$C/seats/32/progress" 200 "$(jq -c '.progress = "Blocked"' <<< "$SEAT32")"
    cf_run progress 32 Blocked --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    _says "$MMRY_CF_PROGRESS" 32 " (Portal team)" 160 Blocked
}

@test "32010 progress: Free and --work are refused before anything is sent" {
    cf_run progress free --coordination
    [ "$status" -eq 1 ]; _says "$MMRY_CF_NO_FREE"
    cf_run progress Free "note" --coordination
    [ "$status" -eq 1 ]; _says "$MMRY_CF_NO_FREE"
    cf_run progress Done --work 3 --coordination
    [ "$status" -eq 1 ]; _says "$MMRY_CF_TEAM_ONLY"
    [ -z "$(_requests)" ] || { _requests; return 1; }
}

# ---- claim ----------------------------------------------------------------------------------------

@test "32010 claim: with no flag the area is declared in the Team; with the flag at the Coordination Formation" {
    cf_reply POST "$T/claims" 201 '{"claimId":4,"isNew":true,"overlaps":[]}'
    cf_run claim src/Billing mmry
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "POST $T/claims" ] || { _requests; return 1; }

    : > "$STUB/log"
    cf_reply POST "$C/claims" 201 '{"claimId":5,"seatId":31,"isNew":true,"overlaps":[]}'
    cf_run claim src/Billing mmry --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_requests)" = "GET $T"$'\n'"POST $C/claims" ] || { _requests; return 1; }
    _says "$MMRY_CF_CLAIMED" mmry src/Billing 160
    _says "$MMRY_CF_CLAIM_CLEAR"
}

@test "32010 claim: an overlap names the other Team's seat and its area; an area declared again says nobody was told" {
    cf_reply POST "$C/claims" 200 '{"claimId":5,"seatId":31,"isNew":false,"overlaps":[{"otherSeatId":32,"otherRepository":"mmry","otherPathPrefix":"src"}]}'
    cf_run claim src/Billing mmry --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    _says "$MMRY_CF_CLAIMED_ALREADY" mmry src/Billing 160
    _says "$MMRY_CF_CLAIM_OVERLAP"
    [[ "$output" == *$'\n''  seat 32  mmry :: src' ]] || { echo "$output"; return 1; }
}

@test "32010 claim: the list and a release act on the Coordination Formation" {
    cf_reply GET "$C/claims" 200 '[{"claimId":5,"seatId":31,"repository":"mmry","pathPrefix":"src/Billing"}]'
    cf_run claim --list --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    _says "$MMRY_CF_CLAIMS_HEAD" 160
    [[ "$output" == *$'\n''  5  seat 31  mmry :: src/Billing' ]] || { echo "$output"; return 1; }

    cf_reply DELETE "$C/claims/5" 200 '{}'
    cf_run claim --release 5 --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    _says "$MMRY_CF_CLAIM_RELEASED" 5 160
    cf_run claim --release five --coordination
    [ "$status" -eq 1 ]; _says "$MMRY_CF_CLAIM_ID" "/mmry:formation claim --list --coordination"
    _no_team_write

    : > "$STUB/replies"; cf_team_answer Lead 160 31
    cf_reply GET "$C/claims" 200 '[]'
    cf_run claim --list --coordination
    _says "$MMRY_CF_CLAIMS_NONE" 160
}

# ---- report, roster, status, debrief -------------------------------------------------------------

@test "32010 report: with no flag the Team's record; with the flag the Coordination Formation's; an id and the flag together are refused" {
    cf_reply GET "$T/close-out" 200 '{"record":"The Team record"}'
    cf_reply GET "$C/close-out" 200 '{"record":"The Coordination record\nsecond line"}'
    cf_run report
    [ "$output" = "The Team record" ] || { echo "$output"; return 1; }
    cf_run report --coordination
    [ "$status" -eq 0 ]
    [ "$output" = $'The Coordination record\nsecond line' ] || { echo "$output"; return 1; }
    cf_run report 160 --coordination
    [ "$status" -eq 1 ]; [ "$output" = "$MMRY_CF_ID_OR_FLAG" ] || { echo "$output"; return 1; }
}

# The privacy ruling (32005\lead-rulings-3-privacy.md 1, 2, 4, 5, 7; wording rows 50 and 51): no email on this
# roster, ever, not even one the service sends for the creator. The stand-in puts one in every place it can.
@test "32010 roster: the Teams with a seat, their leads, and the Teams whose seat has ended" {
    local old; old="$(jq -c '.seatId = 30 | .teamFormationId = 140 | .teamName = "Old team" | .leftDate = "2026-12-15T00:00:00" | .assignment = null | .progress = null
        | .releasedBy = "creator" | .releasedByEmail = "released@example.com"' <<< "$SEAT")"
    local s31; s31="$(jq -c '.seatedByEmail = "seatedby@example.com" | .releasedByEmail = "own@example.com" | .email = "seat@example.com"' <<< "$SEAT")"
    cf_reply GET "$C" 200 "{\"formation\":{\"id\":160,\"objective\":\"January launch\",\"formationType\":\"Coordination\",
            \"createdBy\":{\"displayName\":\"Eric\",\"email\":\"creator@example.com\"},\"createdByEmail\":\"creator2@example.com\",\"email\":\"formation@example.com\"},
        \"members\":[{\"id\":713,\"seatId\":31,\"displayName\":\"PM MMRY Lead\",\"email\":\"lead@example.com\",\"role\":\"Lead\",\"leftDate\":null,\"assignment\":\"inner work\",\"progress\":\"Accepted\"},
                     {\"id\":801,\"seatId\":32,\"displayName\":null,\"email\":\"dana@example.com\",\"role\":\"Lead\",\"leftDate\":null}],
        \"seats\":[$SEAT32,$s31,$old], \"email\":\"top@example.com\"}"
    cf_run roster --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" != *"@"* ]] || { echo "an email was printed:"; echo "$output"; return 1; }
    [[ "$output" != *"inner work"* ]] || { echo "a lead's own Team work was printed"; return 1; }
    local want; printf -v want '%s\n' "Coordination Formation 160: January launch" \
        "Started by Eric, who can see this roster and close out the Coordination Formation even when their Team has no seat in it." \
        "" "$MMRY_CF_ROSTER_SEATS" \
        "  31  MMRY 1.42 (Formation 145)  - Build the plugin  [not started]" "      PM MMRY Lead" \
        "  32  Portal team (Formation 150)  - Build the page  [not started]" "      Lead of Portal team" \
        "$MMRY_CF_ROSTER_LEFT" "  30  Old team (Formation 140)" "" \
        "To send a message to one Team, run /mmry:formation say \"...\" --to <seatId> --coordination. Leave out the seat id to send it to every Team there."
    [ "$output" = "${want%$'\n'}" ] || { diff <(printf '%s' "$want") <(printf '%s\n' "$output"); return 1; }

    # The creator with no display name has its own sentence; with no createdBy at all, nothing is said.
    local nameless; nameless="$(jq -c '.formation.createdBy = {"displayName":null}' <<< "$(cat "$(tail -1 "$STUB/replies" | cut -f4)")")"
    : > "$STUB/replies"; cf_team_answer Lead 160 31
    cf_reply GET "$C" 200 "$nameless"
    cf_run roster --coordination
    [[ "$output" == *$'\n'"Started by a person with no display name, who can see this roster and close out the Coordination Formation even when their Team has no seat in it."$'\n'* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"@"* ]] || { echo "$output"; return 1; }
    : > "$STUB/replies"; cf_team_answer Lead 160 31
    cf_reply GET "$C" 200 "$(jq -c 'del(.formation.createdBy)' <<< "$nameless")"
    cf_run roster --coordination
    [[ "$output" != *"Started by"* && "$output" != *"@"* ]] || { echo "$output"; return 1; }

    # --to is what a person types on Claude Code, as in the Team's roster. Codex takes no flags, so it is
    # told neither of them.
    CF_ENV+=(MMRY_HOST=codex)
    run env "${CF_ENV[@]}" bash "${HANDLERS}/formation-roster.sh" --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"Teams with a seat:"* && "$output" != *"--to"* && "$output" != *"--coordination"* ]] || { echo "$output"; return 1; }
}

@test "32010 status: with the flag, the seat and where it is, from one request" {
    cf_run status --coordination
    [ "$status" -eq 0 ]
    _says "$MMRY_CF_STATUS" 145 31 160 "January launch"
    _only_the_read
}

@test "32010 debrief: with the flag the Coordination Formation is closed out and the session stays in its Team" {
    printf '%s\n' "160 2026-12-16T09:00:00 1001" > "${TMPDIR}/.mmry-table-${SID}"
    cf_reply POST "$C/debrief" 200 '{"closeOut":{"record":"Who did what"}}'
    cf_run debrief "Everything we set out to do was done." --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    # Run 4: the close-out sentence (R2-5) comes first; the account still comes before the confirmation.
    [[ "$output" == "$MMRY_CF_DEBRIEF_SAVED_AS_TYPED"$'\n'"Who did what"* ]] || { echo "$output"; return 1; }
    _says "$MMRY_CF_DEBRIEFED" 160
    _no_team_write
    [ "$(cf_state_line 1)" = "145" ]
    [ -z "$(cf_position)" ]
}

@test "32010 debrief: one already closed says so, a refusal is printed, and neither touches the Team" {
    cf_reply POST "$C/debrief" 409 '{"error":"That formation is not active."}'
    cf_run debrief "Everything we set out to do was done." --coordination
    [ "$status" -eq 1 ]; _says "$MMRY_CF_DEBRIEF_CLOSED" 160
    : > "$STUB/replies"; cf_team_answer Lead 160 31
    cf_reply POST "$C/debrief" 403 '{"error":"Only a seated lead may close it out.","code":"x"}'
    cf_run debrief "Everything we set out to do was done." --coordination
    # Run 4: the close-out sentence was said before the summary left; the refusal follows it as sent.
    [ "$status" -eq 1 ]; [ "$output" = "$MMRY_CF_DEBRIEF_SAVED_AS_TYPED"$'\n'"Only a seated lead may close it out." ] || { echo "$output"; return 1; }
    [ "$(cf_state_line 1)" = "145" ]
    _no_team_write
}

# ---- Run 4: the closer is told the summary is saved as typed (contract 1.7 section 9; 32005 R2-5) ---

# Written out here, not read from the wording file, so a change to either is caught: byte for byte.
R25='The summary you write is saved, exactly as you type it, in the close-out record, and everyone who can read that record will see it. Leave out anything private, such as email addresses.'

# Runs one command with what it prints going to a file, and a curl in front of the stand-in that notes,
# for every request, how many bytes the command had printed by then. $STUB/at-send: "<bytes> <METHOD> <path>".
_run_noting_sends() {
    # Only the first time: moving again would put this wrapper in the stand-in's place, and it would call itself.
    [[ -e "$STUB/bin/curl-stand-in" ]] || mv "$STUB/bin/curl" "$STUB/bin/curl-stand-in"
    printf '%s\n' '#!/usr/bin/env bash' \
        'm=GET; u=""; p=""; for a in "$@"; do [[ "$p" == -X ]] && m="$a"; case "$a" in http*) u="${a#http://fake.invalid}" ;; esac; p="$a"; done' \
        'printf "%s %s %s\n" "$(wc -c < "$STUB/out" | tr -d " ")" "$m" "${u%%\?*}" >> "$STUB/at-send"' \
        '"$STUB/bin/curl-stand-in" "$@"' > "$STUB/bin/curl"
    chmod +x "$STUB/bin/curl"
    : > "$STUB/out"; : > "$STUB/at-send"
    local s="$1"; shift
    run env -u MMRY_HOST "${CF_ENV[@]}" bash -c 'bash "$1/formation-$2.sh" "${@:3}" > "$STUB/out" 2>&1' _ "$HANDLERS" "$s" "$@"
    output="$(cat "$STUB/out")"
}

@test "32010 debrief: with the flag the closer is told, before the summary is sent, that it is saved as typed for every reader" {
    cf_reply POST "$C/debrief" 200 '{"closeOut":{"record":"Who did what"}}'
    _run_noting_sends debrief "Everything we set out to do was done." --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    # The sentence is the first line, exactly, and nothing else is on it.
    [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$R25" ] || { echo "first line: $(printf '%s\n' "$output" | sed -n 1p)"; return 1; }
    [ "$(grep -cF "$R25" "$STUB/out")" -eq 1 ] || { echo "said more than once"; return 1; }
    # It was printed by the time the summary went: the close-out request saw it already written.
    local at; at="$(grep " POST $C/debrief$" "$STUB/at-send" | cut -d' ' -f1)"
    [[ -n "$at" ]] || { echo "no close-out was sent"; cat "$STUB/at-send"; return 1; }
    (( at >= ${#R25} )) || { echo "the close-out was sent when $at bytes had been printed"; cat "$STUB/at-send"; return 1; }
    _says "$MMRY_CF_DEBRIEFED" 160

    # A refusal from the service still comes after the sentence, which was said before the summary left.
    : > "$STUB/replies"; cf_team_answer Lead 160 31
    cf_reply POST "$C/debrief" 403 '{"error":"Only a seated lead may close it out.","code":"x"}'
    _run_noting_sends debrief "Everything we set out to do was done." --coordination
    [ "$status" -eq 1 ]
    [ "$output" = "$R25"$'\n'"Only a seated lead may close it out." ] || { echo "$output"; return 1; }
}

@test "32010 debrief: a Team's own debrief does not say it" {
    cf_reply POST "$T/debrief" 200 '{"status":"Debriefed","closeOut":{"record":"The Team record"}}'
    cf_run debrief "Everything we set out to do was done."
    [[ "$(_requests)" == *"POST $T/debrief"* ]] || { echo "the Team was not closed out:"; _requests; echo "$output"; return 1; }
    [[ "$output" != *"exactly as you type it"* && "$output" != *"Leave out anything private"* ]] || { echo "$output"; return 1; }
}

@test "32010 debrief: the help for debrief --coordination says it, word for word, and the Team's debrief line does not" {
    local help="${HANDLERS}/../commands/help.md" page="${HANDLERS}/../commands/formation.md"
    grep -qF -- "- \`/mmry:formation debrief \"summary\" --coordination\`: $R25" "$help" || { echo "help.md has no debrief --coordination line with the sentence"; return 1; }
    ! grep -F -- '- `/mmry:formation debrief "summary"` closes' "$help" | grep -qF "$R25" || { echo "the Team's debrief line says it"; return 1; }
    # The command page: in the Coordination Formation section, and not in the Team's own debrief section.
    awk '/^## Coordination Formations/{on=1} /^## What Not To Do/{on=0} on' "$page" | tr '\n' ' ' | grep -qF "$R25" \
        || { echo "formation.md's Coordination Formations section does not say it"; return 1; }
    ! awk '/^### debrief$/{on=1; next} on && /^##/{exit} on' "$page" | tr '\n' ' ' | grep -qF "$R25" \
        || { echo "the Team's debrief section says it"; return 1; }
}

# ---- Run 4: a closed Coordination Formation is read as its saved record (contract 1.7 and 1.8, section 9)
# The stand-in answers as section 9 says, and as the 32005 build answers it (FormationTablePrivacy.RecordOnly):
# the objective and dates, per seat the seat id, Team name, assignment, outcome and dates. No members, no
# progress or note, the creator's name null, no creatorId, projectId or taskId.
CLOSED='{"formation":{"id":160,"objective":"January launch","status":"Debriefed","createdDate":"2026-12-10T09:00:00","debriefedDate":"2026-12-16T12:00:00","dissolvedDate":null,"memberCount":0,"activeMemberCount":0,"formationType":"Coordination","seatCount":0,"createdBy":{"displayName":null}},
    "members":[],
    "seats":[{"seatId":32,"teamName":"Portal team","seatedDate":"2026-12-11T09:00:00","leftDate":"2026-12-16T12:00:00","assignment":null,"outcome":"No assignment"},
             {"seatId":31,"teamName":"MMRY 1.42","seatedDate":"2026-12-10T09:00:00","leftDate":"2026-12-16T12:00:00","assignment":"Build the plugin","outcome":"Done"}]}'

@test "32010 roster: a closed Coordination Formation prints its saved record's seats, says nobody is seated, and prints no ? and no empty line" {
    cf_reply GET "$C" 200 "$CLOSED"
    cf_run roster --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    local want; printf -v want '%s\n' "Coordination Formation 160: January launch" \
        "$MMRY_CF_ROSTER_LEFT" \
        "  31  MMRY 1.42  - Build the plugin  [Done]" \
        "  32  Portal team  [No assignment]"
    [ "$output" = "${want%$'\n'}" ] || { diff <(printf '%s' "$want") <(printf '%s\n' "$output"); return 1; }
    [[ "$output" != *"?"* ]] || { echo "a ? was printed"; return 1; }
    ! printf '%s\n' "$output" | grep -qE '^[[:space:]]*$' || { echo "an empty line was printed"; return 1; }
    # Nothing false about who is seated or who can act there now.
    [[ "$output" != *"$MMRY_CF_ROSTER_SEATS"* ]] || { echo "said there are Teams with a seat"; return 1; }
    [[ "$output" != *"Started by"* && "$output" != *"Lead of"* && "$output" != *"To send a message"* ]] || { echo "$output"; return 1; }
}

@test "32010 roster: a seat with no team Formation id, assignment or progress prints no ? on an open Coordination Formation either" {
    cf_reply GET "$C" 200 '{"formation":{"id":160,"objective":"January launch","status":"Active","formationType":"Coordination"},"members":[],"seats":[{"seatId":31,"teamName":"MMRY 1.42","leftDate":null}]}'
    cf_run roster --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *$'\n'"  31  MMRY 1.42"$'\n'* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"?"* ]] || { echo "$output"; return 1; }
}

@test "32010 report: a closed Coordination Formation prints the saved record as sent, with no ? and nothing added" {
    local rec=$'Coordination Formation 160: January launch\nClosed out 2026-12-16.\n  Seat 31, MMRY 1.42: Build the plugin. outcome: Done\n  Seat 32, Portal team: outcome: never given anything to do.'
    cf_reply GET "$C/close-out" 200 "$(jq -c -n --arg r "$rec" '{record:$r, members:[], seats:[{seatId:31,teamFormationId:0,teamName:"MMRY 1.42",assignment:"Build the plugin",outcome:"Done",reported:true,reportedDate:null,note:null,seatedDate:"2026-12-10T09:00:00",leftDate:"2026-12-16T12:00:00"}]}')"
    cf_run report --coordination
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$output" = "$rec" ] || { diff <(printf '%s\n' "$rec") <(printf '%s\n' "$output"); return 1; }
    [[ "$output" != *"?"* ]] || { echo "$output"; return 1; }
}

# ---- When the Coordination Formation cannot be resolved -------------------------------------------

# Each command, with everything it needs to be sent, through one way of not resolving.
_each_flagged() {
    local want="$1" line; shift
    local -a lines=('say|hello' 'say|hello|32' 'assign|32|work' 'progress|Done' 'progress|32|Done' 'claim|src|mmry' 'claim|--list'
                    'claim|--release|5' 'report' 'roster' 'status' 'debrief|Everything we set out to do was done.')
    for line in "${lines[@]}"; do
        : > "$STUB/log"
        local -a args=(); IFS='|' read -r -a args <<< "$line"
        cf_run "${args[@]}" --coordination
        [ "$status" -eq 1 ] || { echo "[$line] exit $status: $output"; return 1; }
        [ "$output" = "$want" ] || { echo "[$line] wanted: $want"; echo "got: $output"; return 1; }
        _only_the_read || { echo "[$line]"; return 1; }
    done
}

@test "32010 unresolved: the Team holds no seat, and no command sends anything" {
    : > "$STUB/replies"; cf_team_answer Lead
    local want; printf -v want "$MMRY_CF_NO_SEAT" "/mmry:formation seat <id>" '/mmry:formation start "what it is for" --coordination'
    _each_flagged "$want"
}

@test "32010 unresolved: a Wingman is told only a lead takes part there, and no command sends anything" {
    : > "$STUB/replies"; cf_team_answer Wingman 160 31
    _each_flagged "$MMRY_CF_NOT_LEAD"
}

@test "32010 unresolved: the Team could not be read, and no command sends anything" {
    : > "$STUB/replies"; cf_reply GET "$T" 503 '<html>'
    local want; printf -v want "$MMRY_CF_UNREAD" 503
    _each_flagged "$want"
}

@test "32010 unresolved: an answer that cannot be read is not taken for a seat" {
    : > "$STUB/replies"; cf_reply GET "$T" 200 'not json'
    cf_run say "hello" --coordination
    [ "$status" -eq 1 ]; _says "$MMRY_CF_UNREAD" 200
    _only_the_read
}

@test "32010 unresolved: a lead who has since left its Team is not a live lead" {
    : > "$STUB/replies"
    cf_reply GET "$T" 200 "{\"formation\":{\"id\":145,\"formationType\":\"Team\",\"seatedInFormationId\":160,\"seatId\":31},\"members\":[{\"id\":713,\"role\":\"Lead\",\"sessionId\":\"$SID\",\"leftDate\":\"2026-12-16T00:00:00\"},{\"id\":712,\"role\":\"Lead\",\"leftDate\":null}]}"
    cf_run say "hello" --coordination
    [ "$status" -eq 1 ]; [ "$output" = "$MMRY_CF_NOT_LEAD" ] || { echo "$output"; return 1; }
    _only_the_read
}

@test "32010 unresolved: a session in no Formation is told a Team comes first, and nothing is asked" {
    bash "${HANDLERS}/formation-state.sh" clear "$SID"
    cf_run say "hello" --coordination
    [ "$status" -eq 1 ]; _says "$MMRY_CF_SEAT_NO_TEAM" '/mmry:formation start "what the formation is for"'
    [ -z "$(_requests)" ] || { _requests; return 1; }
}

# ---- Commands with no meaning there ----------------------------------------------------------------

@test "32010 refused: remove, queue, hold, resume, stop-agents, wait and the limits refuse the flag and send nothing" {
    local line
    for line in 'remove|12' 'queue|add|some work' 'queue|list' 'queue|take|3' 'hold|hold' 'hold|hold|12' 'hold|resume' 'hold|stop-agents' \
                'wait|an answer' 'wait|clear|3' 'idle-limit' 'idle-limit|10' 'progress-limit|10'; do
        local -a args=(); IFS='|' read -r -a args <<< "$line"
        cf_run "${args[@]}" --coordination
        [ "$status" -eq 1 ] || { echo "[$line] $output"; return 1; }
        [ "$output" = "$MMRY_CF_TEAM_ONLY" ] || { echo "[$line] $output"; return 1; }
    done
    [ -z "$(_requests)" ] || { _requests; return 1; }
    # A hold asked for with the flag paused nothing here.
    [ ! -e "${TMPDIR}/.mmry-hold-${SID}" ]
}

@test "32010 refused: leave with the flag leaves nothing, and names the command that gives up the seat" {
    cf_run leave --coordination
    [ "$status" -eq 1 ]
    [ "$output" = "A Team does not leave a Coordination Formation. It gives up its seat with /mmry:formation unseat. Nothing was changed." ] || { echo "$output"; return 1; }
    [ -z "$(_requests)" ] || { _requests; return 1; }
    [ "$(cf_state_line 1)" = "145" ]
}

# ---- list -------------------------------------------------------------------------------------------

@test "32010 list: each line says which kind it is, and how a Coordination Formation is entered" {
    cf_reply GET /api/formations/active 200 '[{"id":145,"name":"MMRY 1.42","formationType":"Team"},{"id":160,"name":"January launch","formationType":"Coordination"}]'
    cf_run list
    [ "$status" -eq 0 ]
    # jq on Windows ends its lines with CR LF; the words are what is tested here.
    output="${output//$'\r'/}"
    [[ "$output" == '  145  MMRY 1.42  [Team]'$'\n''  160  January launch  [Coordination]'$'\n'* ]] || { echo "$output"; return 1; }
    _says "$MMRY_CF_LIST_NOTE" "/mmry:formation seat <id>"
    # With no Coordination Formation, or an older service, nothing is said about one.
    : > "$STUB/replies"
    cf_reply GET /api/formations/active 200 '[{"id":145,"name":"MMRY 1.42"}]'
    cf_run list
    output="${output//$'\r'/}"
    [ "$output" = $'  145  MMRY 1.42\nThe list shows each Formation\'s id, name and type (Team or Coordination Formation). Join one to see its members and messages.' ] || { echo "$output"; return 1; }
}
