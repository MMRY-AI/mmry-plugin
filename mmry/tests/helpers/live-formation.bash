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
# WITHOUT THEM THE SPEC SKIPS, with the reason, and contacts nothing. That is the lead's instruction
# for these two files (31318 brief, 2026-12-05) and it differs from the J-011 specs, which fail.
# A SKIP IS NOT A PASS. The run that proves the journey sets MMRY_LIVE_REQUIRED=1, and a missing
# address or key then FAILS with the reason instead of skipping.
#
# ONE ACCOUNT, TWO WINDOWS. The lead and the member are two sessions of the same person, which is
# how one person runs a Formation across several windows. The lead's side is arranged with direct
# service calls. The member's side, which is the journey, runs the plugin's handlers and nothing else.
#
# NEVER A CREDENTIAL IN OUTPUT. The key is written only to the private config file the member's
# window reads, and to curl's header inside live_api. No helper echoes it.

# lf_gate - decides whether this run can go ahead. Prints nothing. Returns 0 to run, and otherwise
# writes the reason to "$BATS_FILE_TMPDIR/skip-reason" (or fails when MMRY_LIVE_REQUIRED=1).
lf_gate() {
    local reason=""
    if [[ -z "${MMRY_LIVE_API_URL:-}" ]]; then
        reason="MMRY_LIVE_API_URL is not set: this spec runs only against a service it is pointed at (Integration, never production)"
    elif [[ -z "${MMRY_INTEGRATION_API_KEY:-}" ]]; then
        reason="MMRY_INTEGRATION_API_KEY is not set: this spec needs a throwaway test account's key (never production)"
    fi
    if [[ -n "$reason" ]]; then
        if [[ "${MMRY_LIVE_REQUIRED:-}" == "1" ]]; then
            echo "$reason" >&2
            return 1
        fi
        printf '%s' "$reason" > "$BATS_FILE_TMPDIR/skip-reason"
        return 2
    fi
    # An address that is not Integration or loopback is refused outright, never skipped: pointing
    # this at production is a mistake to stop, not a run to wave through.
    live_service_url || return 1
    live_resolve_jq || return 1
    return 0
}

# lf_skip_unless_live - first line of every test.
lf_skip_unless_live() {
    if [[ -f "$BATS_FILE_TMPDIR/skip-reason" ]]; then
        skip "$(cat "$BATS_FILE_TMPDIR/skip-reason")"
    fi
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
