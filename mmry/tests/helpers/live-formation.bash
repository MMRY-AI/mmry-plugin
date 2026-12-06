#!/usr/bin/env bash
# live-formation.bash - shared plumbing for the live Formation journey specs (#31288).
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
#   MMRY_LIVE_API_URL           optional; default https://integration.mmryai.com. Only Integration
#                               and a loopback stand-in are accepted (live-journey.bash).
#   MMRY_LIVE_31288_ROUNDS      optional; the most same-instant rounds to try (default 40)
#   MMRY_LIVE_31288_RECEIVERS   optional; how many receiving sessions check in parallel (default 3)
#   MMRY_LIVE_31288_DROP_SINCE_ID=1
#                               THE RED RUN. The receivers' requests have &sinceId= removed on the
#                               way out, which is the plugin before #31288. A run that split a
#                               same-instant pair must then fail on "heard exactly once".
#
# NEVER A CREDENTIAL IN OUTPUT. The key reaches the sessions only through the private config file a
# customer's setup writes, inside this run's own HOME; nothing here echoes it.

# shellcheck source=/dev/null
source "${BATS_TEST_DIRNAME}/../helpers/live-journey.bash"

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
