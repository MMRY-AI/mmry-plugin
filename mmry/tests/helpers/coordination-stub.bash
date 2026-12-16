#!/usr/bin/env bash
# coordination-stub.bash - a stand-in for the service's Coordination Formation routes (#32010).
#
# The shapes are the ones in contract-32005.md version 1.1. The stub HONOURS the positions it is sent
# (since and sinceId for the Team, tableId, tableSince and tableSinceId for the Coordination
# Formation), so "nothing was repeated and nothing was lost" is a fact about what the plugin asked
# for, not about a stub that answers the same every time. Nothing here touches the network.
#
#   145  the session's own Team            160  the Coordination Formation it sits at (seat 31)

CF_TEAM=145
CF_TABLE=160
CF_SEAT=31

cf_setup() {
    HANDLERS="${HANDLERS:-${BATS_TEST_DIRNAME}/../../hooks-handlers}"
    export TMPDIR="${BATS_TEST_TMPDIR}/tmp"
    mkdir -p "$TMPDIR"
    export MMRY_CONFIG_FILE="${BATS_TEST_TMPDIR}/no-such-config.json"
    SID="bats-coord-$$-${BATS_TEST_NUMBER:-0}"
    STUB="${BATS_TEST_TMPDIR}/stub"
    mkdir -p "$STUB/bin"
    printf '[]' > "$STUB/team.json"
    printf '[]' > "$STUB/table.json"
    printf '%s' "$CF_TABLE" > "$STUB/seated"
    : > "$STUB/log"
    : > "$STUB/bodies"
    : > "$STUB/replies"
    _cf_write_curl
    CF_ENV=(PATH="$STUB/bin:$PATH" STUB="$STUB" CLAUDE_SESSION_ID="$SID" CLAUDE_CODE_SESSION_ID="$SID"
            MMRY_AUTH_METHOD=apikey MMRY_API_KEY=fake-key MMRY_API_URL="http://fake.invalid" MMRY_NO_SELF_UPDATE=1)
    bash "${HANDLERS}/formation-state.sh" set "$CF_TEAM" "$SID"
}

_cf_write_curl() {
    cat > "$STUB/bin/curl" <<'FAKECURL'
#!/usr/bin/env bash
out=""; prev=""; url=""; method="GET"; body=""
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -X) method="$arg" ;;
        --data-binary) body="$(cat "${arg#@}")" ;;
    esac
    case "$arg" in http*) url="$arg" ;; esac
    prev="$arg"
done
path="${url#http://fake.invalid}"
printf '%s %s\n' "$method" "$path" >> "$STUB/log"
printf '%s %s %s\n' "$method" "${path%%\?*}" "$body" >> "$STUB/bodies"
_q() {
    local v="" kv IFS='&'
    for kv in ${url#*\?}; do [[ "${kv%%=*}" == "$1" ]] && v="${kv#*=}"; done
    printf '%b' "${v//%/\\x}"
}
answer() { printf '%s' "$2" > "$out"; printf '%s' "$1"; exit 0; }

# A reply set by the test: METHOD <TAB> bare path <TAB> status <TAB> file holding the body.
while IFS=$'\t' read -r m p c f; do
    if [[ "$m" == "$method" && "$p" == "${path%%\?*}" ]]; then answer "$c" "$(cat "$f")"; fi
done < "$STUB/replies"

case "$method ${path%%\?*}" in
    "GET /api/formations/145/transmissions")
        seated="$(cat "$STUB/seated")"
        answer 200 "$(jq -c -n --slurpfile team "$STUB/team.json" --slurpfile table "$STUB/table.json" \
            --arg s "$(_q since)" --arg si "$(_q sinceId)" --arg wt "$(_q withTable)" --arg seated "$seated" \
            --arg tid "$(_q tableId)" --arg ts "$(_q tableSince)" --arg tsi "$(_q tableSinceId)" '
            def after($s; $i): .sentDate > $s or ($i != "" and .sentDate == $s and .transmissionID > ($i | tonumber));
            def bare: del(.formationType, .formationName, .senderSeatID, .senderTeamName, .recipientSeatID);
            ($team[0] | map(select($s == "" or after($s; $si)))) as $a
            | (if $wt == "1" and $seated != "" then $table[0] else [] end
               | map(select($tid != $seated or $ts == "" or after($ts; $tsi)))) as $c
            | (if $wt == "1" then $a else ($a | map(bare)) end) + $c')" ;;
    "POST /api/sessions"*) answer 200 '{}' ;;
esac
answer 404 '{"error":"Resource not found"}'
FAKECURL
    chmod +x "$STUB/bin/curl"
}

# cf_reply METHOD PATH STATUS BODY
cf_reply() {
    local f; f="$STUB/reply-$(wc -l < "$STUB/replies" | tr -d ' ')-$RANDOM"
    printf '%s' "$4" > "$f"
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$f" >> "$STUB/replies"
}

# cf_team_answer ROLE [COORDINATION_ID SEAT_ID]   the answer to GET the Team, where this session is member 713
cf_team_answer() {
    local seated=""
    [[ -z "${2:-}" ]] || seated=",\"seatedInFormationId\":$2,\"seatedInFormationName\":\"January launch\",\"seatId\":$3"
    cf_reply GET "/api/formations/$CF_TEAM" 200 "{\"formation\":{\"id\":$CF_TEAM,\"objective\":\"MMRY 1.42\",\"formationType\":\"Team\",\"seatCount\":0${seated}},\"members\":[{\"id\":712,\"role\":\"Lead\",\"leftDate\":null},{\"id\":713,\"role\":\"$1\",\"sessionId\":\"$SID\",\"leftDate\":null}],\"seats\":[]}"
}

# cf_team ID HH:MM:SS CONTENT [JQ changes]      a Team line, from the lead, to everyone
cf_team() {
    jq -c --argjson id "$1" --arg t "2026-12-16T$2" --arg c "$3" \
        ". + [{transmissionID:\$id, formationID:145, formationType:\"Team\", formationName:\"MMRY 1.42\",
               senderRole:\"Lead\", senderSessionID:null, senderUserID:7, senderMemberID:712,
               senderName:\"PM MMRY Lead\", recipientMemberID:null, recipientSeatID:null,
               senderSeatID:null, senderTeamName:null, content:\$c, sentDate:\$t} ${4:+| $4}]" \
        "$STUB/team.json" > "$STUB/t.new" && mv "$STUB/t.new" "$STUB/team.json"
}

# cf_table ID HH:MM:SS CONTENT [JQ changes]     a line at the Coordination Formation, to everyone
cf_table() {
    jq -c --argjson id "$1" --arg t "2026-12-16T$2" --arg c "$3" \
        ". + [{transmissionID:\$id, formationID:160, formationType:\"Coordination\", formationName:\"January launch\",
               senderRole:\"Lead\", senderSessionID:null, senderUserID:9, senderMemberID:null,
               senderName:\"Dana\", senderSeatID:32, senderTeamName:\"Portal team\",
               recipientMemberID:null, recipientSeatID:null, content:\$c, sentDate:\$t} ${4:+| $4}]" \
        "$STUB/table.json" > "$STUB/t.new" && mv "$STUB/t.new" "$STUB/table.json"
}

# cf_check MODE [VAR=value ...]   one check through the real handler, with the payload the host sends.
# $output is what was shown: stderr for tool, idle and rearm, additionalContext for prompt and start.
cf_check() {
    local mode="$1" payload; shift
    case "$mode" in
        tool)   payload='{"session_id":"'$SID'","hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{}}' ;;
        prompt) payload='{"session_id":"'$SID'","hook_event_name":"UserPromptSubmit","prompt":"hello"}' ;;
        start)  payload='{"session_id":"'$SID'","hook_event_name":"SessionStart","source":"startup"}' ;;
        idle)   payload='{"session_id":"'$SID'","hook_event_name":"Stop"}' ;;
        rearm)  payload='{"session_id":"'$SID'","hook_event_name":"SessionStart","source":"compact"}' ;;
    esac
    local -a clock=(SECONDS=-100000)
    case "$mode" in idle|rearm) clock=(MMRY_IDLE_POLL_SECONDS=1 MMRY_IDLE_POLL_INTERVAL=1 MMRY_FORMATION_LISTEN_MINUTES=off) ;; esac
    printf '%s' "$payload" > "$STUB/payload"
    run env -u MMRY_HOST "${CF_ENV[@]}" "${clock[@]}" "$@" bash -c 'bash "$1/formation-check.sh" < "$2" 2>&1' _ "$HANDLERS" "$STUB/payload"
    CF_RAW="$output"
    case "$mode" in
        prompt|start) [[ -z "$output" ]] || output="$(jq -r '.hookSpecificOutput.additionalContext' <<< "$output" | tr -d '\r')" ;;
    esac
}

# cf_run SCRIPT [args...]   one command, as the session runs it.
cf_run() {
    local s="$1"; shift
    run env -u MMRY_HOST "${CF_ENV[@]}" bash "${HANDLERS}/formation-${s}.sh" "$@"
}

cf_state_line() { sed -n "${1}p" "${TMPDIR}/.mmry-formation-${SID}"; }
cf_position()   { cat "${TMPDIR}/.mmry-table-${SID}" 2>/dev/null; }
cf_last_poll()  { grep 'GET /api/formations/145/transmissions?' "$STUB/log" | tail -1; }
cf_calls()      { grep -c . "$STUB/log" || true; }
