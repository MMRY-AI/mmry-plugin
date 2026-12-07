#!/usr/bin/env bash
# live-formation.bash - shared plumbing for the live Formation member journey specs (#31318).
#
# integration/formation-member-live.bats (J-019@claude-code) and integration/codex-formation-live.bats
# (J-019@codex) prove one journey on two hosts: a member joins a Formation, receives a message
# directed to it, and sends one, all through the plugin's own handlers signed in with the person's
# API key, against a real service. This file holds what both need. It builds on live-journey.bash
# (the service calls, the bundled jq, the guard that keeps a run off production).
#
# WHAT A RUN NEEDS.
#   MMRY_LIVE_API_URL          the service to run against. Integration, or a loopback stand-in.
#                              THERE IS NO DEFAULT HERE: a run that names no address contacts nothing.
#   MMRY_INTEGRATION_API_KEY   a throwaway test account's key (never production). The account needs
#                              the Formation upgrade, or every Formation route answers 403.
#
# WITHOUT THEM THE SPEC FAILS, with the reason, and contacts nothing. A journey spec never skips,
# as the J-011 specs never skip (release lead 439, 2026-12-05): a run without its environment is a
# failed run, never a quiet one.
#
# ONE ACCOUNT, TWO WINDOWS. The lead and the member are two sessions of the same person, which is
# how one person runs a Formation across several windows. The lead's side is arranged with direct
# service calls. The member's side, which is the journey, runs the plugin's handlers and nothing else.
#
# NEVER A CREDENTIAL IN OUTPUT. The key is written only to the private config file the member's
# window reads, and to curl's header inside live_api. No helper echoes it.
#
# ALSO HERE: THE SAME-INSTANT ROUNDS (#31288, merged from plugin develop 0525584c).
# The two specs in integration/ run BOTH journeys from one setup_file; the 31318 functions
# (lf_gate .. lf_stand_down) and the 31288 functions (lf_require .. lf_close) share no names.
#
# integration/formation-member-live.bats (J-019 on Claude Code) and
# integration/codex-formation-live.bats (J-019 on Codex) prove one journey on two hosts against the
# real service: members of one formation speak, and a member that keeps checking hears every
# message exactly once. This file holds what both need, and what later Formation journey specs
# (31318, 34523, 33240) are meant to reuse: the guard that keeps them off production, one Formation
# with a lead, members and receivers, each a separate session of the SAME account driven through the
# plugin's own scripts, the same-instant rounds, and the close-out.
#
# WHAT A RUN NEEDS, AND WHAT HAPPENS WITHOUT IT. A missing key, a production URL or an account with
# no Formation upgrade FAILS the spec with the reason. It is never skipped.
#
#   MMRY_INTEGRATION_API_KEY    the throwaway test account's key (the CI integration job's name)
#   MMRY_LIVE_API_URL           optional for lf_require (default https://integration.mmryai.com), but
#                               the two J-019 specs also run lf_gate, which requires it. Only
#                               Integration and a loopback stand-in are accepted (live-journey.bash).
#   MMRY_LIVE_31288_ROUNDS      optional; the most same-instant rounds to try (default 40)
#   MMRY_LIVE_31288_RECEIVERS   optional; how many receiving sessions check in parallel (default 3)
#   MMRY_LIVE_31288_DROP_SINCE_ID=1
#                               THE RED RUN. The receivers' requests have &sinceId= removed on the
#                               way out, which is the plugin before #31288. A run that split a
#                               same-instant pair must then fail on "heard exactly once".
#   MMRY_LIVE_31318_REMOVE_MEMBER=1
#                               THE 31318 RED RUN (TC5). The two J-019 specs remove the member's
#                               roster entry, as the lead, between the directed send and the
#                               member's check, so "a message directed to the member reaches its
#                               session" must fail. Inert unless set.
#
# NEVER A CREDENTIAL IN OUTPUT. The key reaches the sessions only through the private config file a
# customer's setup writes, inside this run's own HOME; nothing here echoes it.

# shellcheck source=/dev/null
source "${BATS_TEST_DIRNAME}/../helpers/live-journey.bash"

# ---- #31318: the member journey ----

# lf_gate - decides whether this run can go ahead. Returns 0 to run, and otherwise
# prints the reason to stderr and returns 1, so setup_file fails and every test fails with it.
lf_gate() {
    local reason=""
    if [[ -z "${MMRY_LIVE_API_URL:-}" ]]; then
        reason="MMRY_LIVE_API_URL is not set: this spec runs only against a service it is pointed at (Integration, never production)"
    elif [[ -z "${MMRY_INTEGRATION_API_KEY:-}" ]]; then
        reason="MMRY_INTEGRATION_API_KEY is not set: this spec needs a throwaway test account's key (never production)"
    fi
    if [[ -n "$reason" ]]; then
        echo "$reason" >&2
        return 1
    fi
    # An address that is not Integration or loopback is refused outright, never skipped: pointing
    # this at production is a mistake to stop, not a run to wave through.
    live_service_url || return 1
    live_resolve_jq || return 1
    return 0
}

# lf_nonce - unique per run, so a message from an earlier run can never satisfy this one.
lf_nonce() {
    printf 'j019-%s-%s-%s' "$(date +%Y%m%d%H%M%S)" "$$" "${RANDOM}${RANDOM}"
}

# lf_call METHOD PATH [BODY] - one service call as the test account. Sets LF_CODE and LF_BODY.
lf_call() {
    local resp
    resp="$(live_api "$1" "$2" "$MMRY_INTEGRATION_API_KEY" "${3:-}")"
    LF_CODE="${resp##*$'\n'}"
    LF_BODY="${resp%$'\n'*}"
}

# lf_lead_opens STATE CLIENT - the lead's window: registers its session and starts a Formation.
# Saves lead-session, formation-id and lead-member-id under STATE.
lf_lead_opens() {
    local state="$1" client="$2" lead body fid
    lead="$(lf_nonce)-lead"
    lead="${lead:0:50}"
    printf '%s' "$lead" > "$state/lead-session"

    body="$("$LIVE_JQ" -cn --arg s "$lead" --arg c "$client" '{sessionId:$s,clientName:$c}')"
    lf_call POST /api/sessions "$body"
    [[ "$LF_CODE" == "201" ]] || { echo "registering the lead's session returned HTTP ${LF_CODE}" >&2; return 1; }

    body="$("$LIVE_JQ" -cn --arg s "$lead" --arg o "J-019 live proof ${lead} (#31318)" '{sessionId:$s,objective:$o}')"
    lf_call POST /api/formations "$body"
    if [[ "$LF_CODE" == "403" ]]; then
        echo "starting a Formation returned HTTP 403: the test account needs the Formation upgrade" >&2
        return 1
    fi
    [[ "$LF_CODE" == "201" ]] || { echo "starting the Formation returned HTTP ${LF_CODE}" >&2; return 1; }
    fid="$(printf '%s' "$LF_BODY" | "$LIVE_JQ" -r '.id // .formation.id // empty')"
    [[ "$fid" =~ ^[0-9]+$ ]] || { echo "starting the Formation returned no id" >&2; return 1; }
    printf '%s' "$fid" > "$state/formation-id"
}

# lf_roster_ids STATE - reads the roster as the lead and saves lead-member-id and member-id (the
# one live entry that is not the lead). Fails unless there is exactly one of each.
lf_roster_ids() {
    local state="$1" fid lead lead_id member_ids
    fid="$(cat "$state/formation-id")"; lead="$(cat "$state/lead-session")"
    lf_call GET "/api/formations/${fid}?sessionId=${lead}"
    [[ "$LF_CODE" == "200" ]] || { echo "the lead's roster read returned HTTP ${LF_CODE}" >&2; return 1; }
    lead_id="$(printf '%s' "$LF_BODY" | "$LIVE_JQ" -r '[.members[] | select(.leftDate == null and (.role | ascii_downcase) == "lead") | .id] | if length == 1 then .[0] else empty end')"
    member_ids="$(printf '%s' "$LF_BODY" | "$LIVE_JQ" -r '[.members[] | select(.leftDate == null and (.role | ascii_downcase) != "lead") | .id] | if length == 1 then .[0] else empty end')"
    [[ -n "$lead_id" && -n "$member_ids" ]] || { echo "the roster does not hold exactly one lead and one member" >&2; return 1; }
    printf '%s' "$lead_id" > "$state/lead-member-id"
    printf '%s' "$member_ids" > "$state/member-id"
}

# lf_lead_says STATE TEXT [RECIPIENT_MEMBER_ID] - the lead sends a message; directed when a member is named.
lf_lead_says() {
    local state="$1" text="$2" to="${3:-}" fid lead body
    fid="$(cat "$state/formation-id")"; lead="$(cat "$state/lead-session")"
    if [[ -n "$to" ]]; then
        body="$("$LIVE_JQ" -cn --arg s "$lead" --arg c "$text" --argjson t "$to" '{sessionId:$s,content:$c,recipientMemberId:$t}')"
    else
        body="$("$LIVE_JQ" -cn --arg s "$lead" --arg c "$text" '{sessionId:$s,content:$c}')"
    fi
    lf_call POST "/api/formations/${fid}/transmissions" "$body"
    [[ "$LF_CODE" == "201" ]] || { echo "the lead's message returned HTTP ${LF_CODE}" >&2; return 1; }
}

# lf_lead_hears STATE - everything the lead's session is served, as JSON, in LF_BODY.
lf_lead_hears() {
    local state="$1" fid lead
    fid="$(cat "$state/formation-id")"; lead="$(cat "$state/lead-session")"
    lf_call GET "/api/formations/${fid}/transmissions?sessionId=${lead}"
    [[ "$LF_CODE" == "200" ]] || { echo "the lead's message check returned HTTP ${LF_CODE}" >&2; return 1; }
}

# lf_stand_down STATE - best effort; a Formation left open on a throwaway account is harmless.
lf_stand_down() {
    local state="$1"
    [[ -f "$state/formation-id" ]] || return 0
    live_api DELETE "/api/formations/$(cat "$state/formation-id")" "$MMRY_INTEGRATION_API_KEY" >/dev/null 2>&1 || true
}

# ---- #31288: the same-instant rounds ----

# lf_require - jq, an allowed service URL and the account key, or fail with the reason.
lf_require() {
    live_resolve_jq || return 1
    live_service_url || return 1
    if [[ -z "${MMRY_INTEGRATION_API_KEY:-}" ]]; then
        echo "MMRY_INTEGRATION_API_KEY is not set: the live Formation spec needs the throwaway test account's key (never production)" >&2
        return 1
    fi
    export LIVE_JQ LIVE_URL
}

# lf_isolate DIR - this run's own HOME, temp folder and config. Nothing of the machine's is written.
lf_isolate() {
    local S="$1"
    mkdir -p "$S/home" "$S/tmp" "$S/state" "$S/bin"
    export HOME="$S/home" TMPDIR="$S/tmp" TEMP="$S/tmp" TMP="$S/tmp" MMRY_TMPDIR="$S/tmp"
    unset MMRY_HOST CLAUDE_PLUGIN_ROOT CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID CODEX_SESSION_ID MMRY_CONFIG_FILE
    unset MMRY_API_URL MMRY_API_KEY MMRY_AUTH_METHOD
    export MMRY_NO_SELF_UPDATE=1
    live_write_config "$HOME/.claude/mmry-config.json" "$MMRY_INTEGRATION_API_KEY"
    LF_STATE="$S/state"
    export LF_STATE
}

# lf_sid ROLE - a session id unique to this run. The service accepts letters, digits and dashes.
lf_sid() {
    printf 'l31288-%s-%s' "$1" "$LF_NONCE"
}

# lf_cc SID SCRIPT ARGS... - run a plugin script as the Claude Code session SID.
lf_cc() {
    local sid="$1" script="$2"; shift 2
    CLAUDE_SESSION_ID="$sid" live_timeout 120 bash "${PLUGIN_ROOT}/hooks-handlers/${script}" "$@"
}

# lf_receiver_curl_dir - a curl for the RECEIVERS only. It records each formation poll's URL and the
# body the service answered, one line each, in $LF_POLL_LOG, then hands the request to the real curl
# unchanged, except on the red run, where &sinceId=<n> is taken off the URL first.
lf_receiver_curl_dir() {
    local dir="${LF_STATE}/receiver-bin" real
    real="$(command -v curl)"
    mkdir -p "$dir"
    cat > "${dir}/curl" <<SHIM
#!/usr/bin/env bash
real="${real}"
args=() out="" prev="" poll=0
for a in "\$@"; do
    case "\$a" in
        http*/api/formations/*/transmissions\?*)
            poll=1
            if [[ "\${MMRY_LIVE_31288_DROP_SINCE_ID:-}" == "1" ]]; then
                a="\$(printf '%s' "\$a" | sed -E 's/&sinceId=[0-9]+//')"
            fi
            printf 'URL %s\n' "\${a#*\?}" >> "\${LF_POLL_LOG:?}"
            ;;
    esac
    [[ "\$prev" == "-o" ]] && out="\$a"
    args+=("\$a"); prev="\$a"
done
"\$real" "\${args[@]}"
rc=\$?
if (( poll )) && [[ -n "\$out" && -f "\$out" ]]; then
    { printf 'BODY '; tr -d '\r\n' < "\$out"; printf '\n'; } >> "\${LF_POLL_LOG:?}"
fi
exit \$rc
SHIM
    chmod +x "${dir}/curl"
    printf '%s' "$dir"
}

# lf_start_formation - the lead starts it; two senders and the receivers join. Sets LF_FID, LF_LEAD,
# LF_S1, LF_S2 and LF_RECEIVERS (space-separated). Fails with the service's own sentence when the
# account has no Formation upgrade.
lf_start_formation() {
    LF_NONCE="${LF_NONCE:-$(date +%H%M%S)$$${RANDOM}}"
    LF_LEAD="$(lf_sid lead)"; LF_S1="$(lf_sid s1)"; LF_S2="$(lf_sid s2)"
    local out n="${MMRY_LIVE_31288_RECEIVERS:-3}" i
    [[ "$n" =~ ^[1-9]$ ]] || n=3
    out="$(lf_cc "$LF_LEAD" formation-start.sh "Live proof #31288 ${LF_NONCE}: same-instant messages arrive" 2>&1)" || {
        echo "formation-start.sh failed for the lead: ${out}" >&2; return 1; }
    LF_FID="$(sed -n '1p' "${TMPDIR}/.mmry-formation-${LF_LEAD}" 2>/dev/null | tr -d '\r')"
    [[ "$LF_FID" =~ ^[0-9]+$ ]] || { echo "no formation id recorded for the lead; formation-start.sh said: ${out}" >&2; return 1; }
    printf '%s' "$LF_FID" > "$LF_STATE/fid"
    for s in "$LF_S1" "$LF_S2"; do
        out="$(lf_cc "$s" formation-join.sh "$LF_FID" --name "sender ${s##*-s}" 2>&1)" || {
            echo "formation-join.sh failed for a sender: ${out}" >&2; return 1; }
    done
    LF_RECEIVERS=""
    for (( i = 1; i <= n; i++ )); do
        LF_RECEIVERS="${LF_RECEIVERS:+$LF_RECEIVERS }$(lf_sid "r${i}")"
    done
    export LF_FID LF_LEAD LF_S1 LF_S2 LF_RECEIVERS LF_NONCE
}

# lf_join_receivers JOIN_FN CHECK_FN - each receiver joins through JOIN_FN SID (the host's own way
# of running formation-join.sh), then checks once through CHECK_FN SID. Joining shows a session what
# was said before it joined, so that first check takes it out of the way and the rounds below count
# only their own messages.
lf_join_receivers() {
    local join_fn="$1" check_fn="$2" r out
    for r in $LF_RECEIVERS; do
        out="$("$join_fn" "$r" 2>&1)" || { echo "formation-join.sh failed for a receiver: ${out}" >&2; return 1; }
    done
    for r in $LF_RECEIVERS; do
        LF_POLL_LOG="$LF_STATE/polls-join-${r}" "$check_fn" "$r" >/dev/null 2>&1 || true
    done
}

# lf_list_all - every message of the formation as the LEAD hears it, from the start: one line each,
# "<transmissionID> <sentDate> <content>". The lead is a member and is not a sender in the rounds.
lf_list_all() {
    local resp code
    resp="$(live_api GET "/api/formations/${LF_FID}/transmissions?sessionId=${LF_LEAD}" "$MMRY_INTEGRATION_API_KEY")"
    code="${resp##*$'\n'}"
    [[ "$code" == "200" ]] || { echo "the lead's full read returned HTTP ${code}" >&2; return 1; }
    printf '%s' "${resp%$'\n'*}" | "$LIVE_JQ" -r '.[] | "\(.transmissionID) \(.sentDate) \(.content // "" | gsub("[\r\n]"; " "))"' | tr -d '\r'
}

# lf_rounds RECEIVE_FN - the same-instant rounds. RECEIVE_FN SID runs one check for receiver SID and
# prints what it delivered. Each round: every receiver checks in a loop; both senders, released
# together, say a marker unique to the round; the receivers keep checking a few seconds more. After
# the round the lead's full read says whether the two markers share an instant, and the receivers'
# poll log says whether a batch held one of them without the other (a SPLIT, the case the defect
# lost). Stops at the first round with a split same-instant pair once MMRY_LIVE_31288_MIN_SPLITS
# (default 1) have been seen, or after MMRY_LIVE_31288_ROUNDS rounds.
#
# Writes, in $LF_STATE: heard-<marker> per receiver (how often it was shown), pairs (the round's ids
# and instants), splits, rounds.
lf_rounds() {
    local fn="$1" max="${MMRY_LIVE_31288_ROUNDS:-40}" want="${MMRY_LIVE_31288_MIN_SPLITS:-1}"
    [[ "$max" =~ ^[0-9]+$ ]] || max=40
    [[ "$want" =~ ^[0-9]+$ ]] || want=1
    : > "$LF_STATE/pairs"; : > "$LF_STATE/splits"; : > "$LF_STATE/markers"
    local k=0 splits=0 r m1 m2 pids line all a b ia ib da db
    while (( k < max && splits < want )); do
        k=$(( k + 1 ))
        m1="mk31288-${LF_NONCE}-r${k}-s1"; m2="mk31288-${LF_NONCE}-r${k}-s2"
        printf '%s\n%s\n' "$m1" "$m2" >> "$LF_STATE/markers"
        rm -f "$LF_STATE/go" "$LF_STATE/stop"
        pids=()
        for r in $LF_RECEIVERS; do
            ( while [[ ! -f "$LF_STATE/stop" ]]; do
                  LF_POLL_LOG="$LF_STATE/polls-${r}" "$fn" "$r" >> "$LF_STATE/out-${r}" 2>&1 || true
              done ) 3>&- &
            pids+=("$!")
        done
        ( while [[ ! -f "$LF_STATE/go" ]]; do sleep 0.01; done
          lf_cc "$LF_S1" formation-say.sh "$m1" > "$LF_STATE/say-s1" 2>&1 ) 3>&- &
        local p1=$!
        ( while [[ ! -f "$LF_STATE/go" ]]; do sleep 0.01; done
          lf_cc "$LF_S2" formation-say.sh "$m2" > "$LF_STATE/say-s2" 2>&1 ) 3>&- &
        local p2=$!
        sleep 1
        : > "$LF_STATE/go"
        wait "$p1" || { echo "sender 1 could not send in round ${k}: $(cat "$LF_STATE/say-s1")" >&2; : > "$LF_STATE/stop"; wait "${pids[@]}" 2>/dev/null; return 1; }
        wait "$p2" || { echo "sender 2 could not send in round ${k}: $(cat "$LF_STATE/say-s2")" >&2; : > "$LF_STATE/stop"; wait "${pids[@]}" 2>/dev/null; return 1; }
        sleep "${MMRY_LIVE_31288_SETTLE:-4}"
        : > "$LF_STATE/stop"
        wait "${pids[@]}" 2>/dev/null || true
        # One more check each, after the senders are long done, so a message still owed is collected.
        for r in $LF_RECEIVERS; do
            LF_POLL_LOG="$LF_STATE/polls-${r}" "$fn" "$r" >> "$LF_STATE/out-${r}" 2>&1 || true
        done

        all="$(lf_list_all)" || return 1
        a="$(printf '%s\n' "$all" | grep -F " ${m1}" | head -1)"
        b="$(printf '%s\n' "$all" | grep -F " ${m2}" | head -1)"
        [[ -n "$a" && -n "$b" ]] || { echo "round ${k}: the lead's read does not hold both markers" >&2; return 1; }
        ia="${a%% *}"; ib="${b%% *}"
        da="${a#* }"; da="${da%% *}"; db="${b#* }"; db="${db%% *}"
        printf '%s %s %s %s %s\n' "$k" "$ia" "$da" "$ib" "$db" >> "$LF_STATE/pairs"
        if [[ "$da" == "$db" ]]; then
            for r in $LF_RECEIVERS; do
                # A batch that held one of the pair and not the other.
                if grep '^BODY ' "$LF_STATE/polls-${r}" 2>/dev/null | awk -v x="$m1" -v y="$m2" \
                    '(index($0, x) > 0) != (index($0, y) > 0) { f = 1 } END { exit !f }'; then
                    printf '%s %s\n' "$k" "$r" >> "$LF_STATE/splits"
                    splits=$(( splits + 1 ))
                fi
            done
        fi
    done
    printf '%s' "$k" > "$LF_STATE/rounds"
}

# lf_heard_count SID MARKER - how many times receiver SID was shown MARKER.
lf_heard_count() {
    local n
    n="$(grep -oF -- "$2" "$LF_STATE/out-$1" 2>/dev/null | wc -l | tr -d ' ')"
    printf '%s' "${n:-0}"
}

# lf_stop_background - nothing this file started outlives the spec: the stop file ends every
# receiver loop at its next turn, and any process still running is waited for.
lf_stop_background() {
    [[ -n "${LF_STATE:-}" ]] || return 0
    : > "$LF_STATE/stop" 2>/dev/null || true
    : > "$LF_STATE/go" 2>/dev/null || true
    wait 2>/dev/null || true
}

# lf_close - the lead closes the formation out; every session's record goes with this run's TMPDIR.
lf_close() {
    [[ -n "${LF_LEAD:-}" && -n "${LF_FID:-}" ]] || return 0
    lf_cc "$LF_LEAD" formation-debrief.sh "Live proof #31288 finished. Nothing to keep." >/dev/null 2>&1 || true
}
