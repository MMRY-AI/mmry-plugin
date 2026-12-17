#!/usr/bin/env bats
# formation-rejoin.bats - a session that leaves a formation and joins it again keeps its seat and
# is shown what it missed, once (#32385, DD-146 in the API repository).
#
# The service gives a returning session its original roster entry back (the API repository's
# migration 073 and formation-rejoin.test.ts prove that half). This file proves the plugin's half:
#
#   requirement 1  the join output shows the returning member id, and says it is a return.
#   requirement 4  leaving keeps this session's delivery position for the formation it left, and a
#                  join of the SAME formation restores it, so the next poll asks from where it was
#                  rather than from the start and nothing shown before leaving is shown again; a
#                  join of a DIFFERENT formation starts from the start as it always did. A message
#                  the service marks sentWhileAway is rendered with the away marker, and one it does
#                  not is rendered without it.
#
# The network is a fake curl that answers like the service and records every request, so what the
# plugin SENDS (the since= position) is observed rather than inferred.

load '../helpers/test-helper'

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    BODIES="$TEST_TMPDIR/bodies"
    URLS="$TEST_TMPDIR/urls"
    mkdir -p "$BIN"
    : > "$BODIES"; : > "$URLS"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI. Records "METHOD URL" and every request body; answers like the service would.
out=""; method="GET"; url=""; prev=""; body=""
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -X) method="$arg" ;;
        --data-binary|-d|--data) if [[ "$arg" == @* ]]; then body="$(cat "${arg#@}")"; else body="$arg"; fi ;;
    esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s %s\n' "$method" "$url" >> "$FAKE_URL_LOG"
[[ -n "$body" ]] && printf '%s\n' "$body" >> "$FAKE_BODY_LOG"
returned='null'
[[ -n "${FAKE_RETURNED:-}" ]] && returned='"2026-10-19T10:00:00"'
# THE STATEFUL SERVICE (#32009, R-09 and R-10). Only when FAKE_SVC names a folder; every other test
# leaves it unset and gets exactly the answers below. $FAKE_SVC/member holds three lines: "member" or
# "away", when the latest absence began, and when the member came back. $FAKE_SVC/messages holds one
# message per line. A leave marks the absence, a join during one returns the seat, and the message
# read answers as usp_Mnemo_GetFormationTransmissions does: nothing to a caller that is not a current
# member, everything after the exclusive (since, sinceId) position, and sentWhileAway on a message
# sent inside the absence the member returned from (prod_046, Migration073Edits).
svc_state=""; svc_from=""; svc_back=""
if [[ -n "${FAKE_SVC:-}" ]]; then
    { IFS= read -r svc_state || true; IFS= read -r svc_from || true; IFS= read -r svc_back || true; } < "$FAKE_SVC/member"
    case "$method $url" in
        "POST "*/api/formations/leave) printf 'away\n%s\n\n' "$FAKE_NOW" > "$FAKE_SVC/member" ;;
        "POST "*/api/formations/*/join)
            if [[ "$svc_state" == away ]]; then
                printf 'member\n%s\n%s\n' "$svc_from" "$FAKE_NOW" > "$FAKE_SVC/member"
                returned='"'"$FAKE_NOW"'"'
            elif [[ "$svc_state" == removed ]]; then
                # R-12: the first membership ended for good; this join begins a new one, not a return.
                printf 'member\n\n\n' > "$FAKE_SVC/member"
            fi ;;
    esac
fi
code=200; resp='{}'
case "$method $url" in
    "POST "*/api/sessions) code=201; resp='' ;;
    "POST "*/api/formations/leave) resp='{"formationId":4242,"sessionId":"'"${FAKE_OWN_SID:-}"'","leftDate":"2026-10-19T09:00:00","formationStatus":"Active","memberCount":1,"activeMemberCount":1}' ;;
    "POST "*/api/formations/*/join)
        fid="${url%/join}"; fid="${fid##*/}"
        resp='{"formation":{"id":'"$fid"',"objective":"the rejoin job"},"members":[{"id":12,"sessionId":null,"role":"Lead","displayName":"The lead","leftDate":null,"returnedDate":null},{"id":31,"sessionId":"'"${FAKE_OWN_SID:-}"'","role":"Wingman","displayName":"Validator worker","leftDate":null,"returnedDate":'"$returned"'}]}' ;;
    "GET "*/transmissions/sent*) resp='{"formationId":4242,"member":true,"messages":[]}' ;;
    "GET "*/transmissions*) resp="${FAKE_TX:-[]}" ;;
esac
if [[ -n "${FAKE_SVC:-}" && "$method $url" == "GET "*/transmissions\?* ]]; then
    if [[ "$svc_state" == away || "$svc_state" == removed ]]; then
        resp='[]'
    else
        since=""; since_id=""; query="${url#*\?}"
        for kv in ${query//&/ }; do
            case "$kv" in
                since=*) since="${kv#since=}"; since="${since//%3A/:}" ;;
                sinceId=*) since_id="${kv#sinceId=}" ;;
            esac
        done
        # R-11: a message that names a formationId is served only by that formation's read.
        tx_fid="${url%%/transmissions*}"; tx_fid="${tx_fid##*/}"
        resp="$(jq -cs --arg s "$since" --arg i "$since_id" --arg af "$svc_from" --arg rt "$svc_back" --arg f "$tx_fid" '
            map(select((.formationId // ($f | tonumber)) == ($f | tonumber)))
            | map(select($s == "" or .sentDate > $s
                       or ($i != "" and .sentDate == $s and .transmissionID > ($i | tonumber))))
            | sort_by(.sentDate, .transmissionID)
            | map(.sentWhileAway = ($af != "" and $rt != "" and .sentDate >= $af and .sentDate < $rt))' "$FAKE_SVC/messages" | tr -d '\r')"
    fi
fi
# R-14 to R-16: the membership question (the watch renewal's and the sweep's) answers member false while
# this session is out of the formation, as the service does.
if [[ -n "${FAKE_SVC:-}" && "$method $url" == "GET "*/transmissions/sent* ]] && [[ "$svc_state" == away || "$svc_state" == removed ]]; then
    resp='{"formationId":4242,"member":false,"messages":[]}'
fi
[[ -n "$out" ]] && printf '%s' "$resp" > "$out"
printf '%s' "$code"
exit 0
FAKECURL
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH"
    export FAKE_URL_LOG="$URLS" FAKE_BODY_LOG="$BODIES"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    unset MMRY_HOST CODEX_HOME CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID FAKE_RETURNED
    export CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg"
    mkdir -p "$CLAUDE_CONFIG_DIR"
    SID="aaaa2222-rejoin-$$"
    export CLAUDE_CODE_SESSION_ID="$SID" FAKE_OWN_SID="$SID"
    HH="$PLUGIN_ROOT/hooks-handlers"
    bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    rm -f "$TEST_TMPDIR"/.mmry-away-* 2>/dev/null || true
}

teardown() {
    bash "$HH/formation-state.sh" clear "$SID" >/dev/null 2>&1 || true
    mmry_teardown_tmp "$TEST_TMPDIR"
}

_state() { bash "$HH/formation-state.sh" get "$SID"; }

# ---------------------------------------------------------------------------------------------
# Requirement 1: the join output shows the returning id
# ---------------------------------------------------------------------------------------------

@test "R-01 a first join says which member this session is, and does not call it a return" {
    run bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"You are member 31"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"back as member"* ]] || { echo "$output"; return 1; }
}

@test "R-02 a join that returned the seat says so, with the id the session had before" {
    run env FAKE_RETURNED=1 bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ "$output" == *"You are back as member 31"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"the id you had before"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"Validator worker"* ]] || { echo "$output"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Requirement 4: the delivery position survives leave and rejoin of the same formation
# ---------------------------------------------------------------------------------------------

@test "R-03 leave keeps the position, and a join of the same formation restores it" {
    bash "$HH/formation-state.sh" set 4242 "$SID"
    bash "$HH/formation-state.sh" seen "2026-10-19T01:00:00" "$SID"
    [ "$(_state)" = "4242 2026-10-19T01:00:00" ]

    run bash "$HH/formation-leave.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    # Delivery has stopped: the membership record is gone.
    [ -z "$(_state)" ] || { echo "state after leave: $(_state)"; return 1; }

    run bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_state)" = "4242 2026-10-19T01:00:00" ] || { echo "state after rejoin: [$(_state)]"; return 1; }
}

@test "R-04 a join of a different formation after leaving starts from the start" {
    bash "$HH/formation-state.sh" set 4242 "$SID"
    bash "$HH/formation-state.sh" seen "2026-10-19T01:00:00" "$SID"
    run bash "$HH/formation-leave.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }

    run bash "$HH/formation-join.sh" 4343
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(_state)" = "4343 " ] || { echo "state after joining another: [$(_state)]"; return 1; }
}

@test "R-05 the restored position is what the next poll asks from" {
    bash "$HH/formation-state.sh" set 4242 "$SID"
    bash "$HH/formation-state.sh" seen "2026-10-19T01:00:00" "$SID"
    run bash "$HH/formation-leave.sh"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    run bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }

    : > "$URLS"
    run env FAKE_TX='[]' bash "$HH/formation-check.sh"
    grep -q 'transmissions?sessionId=.*since=2026-10-19T01%3A00%3A00' "$URLS" || { cat "$URLS"; return 1; }
}

@test "R-06 a kept position is used once: a later leave with nothing seen keeps nothing" {
    bash "$HH/formation-state.sh" set 4242 "$SID"
    bash "$HH/formation-state.sh" seen "2026-10-19T01:00:00" "$SID"
    run bash "$HH/formation-leave.sh"
    run bash "$HH/formation-join.sh" 4242
    [ "$(_state)" = "4242 2026-10-19T01:00:00" ]
    # Leave again, having seen nothing new since the restore: the kept position is the same one.
    run bash "$HH/formation-leave.sh"
    run bash "$HH/formation-join.sh" 4343
    [ "$(_state)" = "4343 " ] || { echo "[$(_state)]"; return 1; }
    run bash "$HH/formation-leave.sh"
    run bash "$HH/formation-join.sh" 4242
    # The position belonged to 4242 and was dropped when 4343 was joined: nothing is restored now.
    [ "$(_state)" = "4242 " ] || { echo "[$(_state)]"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# Requirement 4: the away marker on a rendered message
# ---------------------------------------------------------------------------------------------

_deliver() {
    bash "$HH/formation-state.sh" set 4242 "$SID"
    run env FAKE_TX="$1" bash "$HH/formation-check.sh"
}

TX_AWAY='[{"transmissionID":1,"senderRole":"Lead","senderSessionID":null,"senderUserID":1,"senderMemberID":12,"senderName":"The lead","recipientMemberID":null,"sentWhileAway":true,"content":"said while you were out","sentDate":"2026-10-19T09:30:00"}]'
TX_NOW='[{"transmissionID":2,"senderRole":"Lead","senderSessionID":null,"senderUserID":1,"senderMemberID":12,"senderName":"The lead","recipientMemberID":null,"sentWhileAway":false,"content":"said now","sentDate":"2026-10-19T10:30:00"}]'
TX_OLD_SHAPE='[{"transmissionID":3,"senderRole":"Lead","senderSessionID":null,"senderUserID":1,"senderMemberID":12,"senderName":"The lead","recipientMemberID":null,"content":"older service","sentDate":"2026-10-19T10:31:00"}]'

@test "R-07 a message sent while this session was away carries the away marker and its guidance" {
    _deliver "$TX_AWAY"
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"[The lead (12)] SENT WHILE YOU WERE AWAY: said while you were out"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"while this session was out of the formation"* ]] || { echo "$output"; return 1; }
}

@test "R-08 a message sent while this session was present carries no marker, nor does an older service's shape" {
    _deliver "$TX_NOW"
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"[The lead (12)] said now"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"SENT WHILE YOU WERE AWAY"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"out of the formation"* ]] || { echo "$output"; return 1; }

    bash "$HH/formation-state.sh" clear "$SID"
    _deliver "$TX_OLD_SHAPE"
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"[The lead (12)] older service"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"SENT WHILE YOU WERE AWAY"* ]] || { echo "$output"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# #32009: join through the plugin, leave through the connector, join again through the plugin
# ---------------------------------------------------------------------------------------------
# Since #32009 a Codex session that the plugin registered can leave through the connector
# (mmry_formation_leave), and the service then releases the membership this session holds. That
# leave runs on the service only: formation-leave.sh never runs, so the local record stays as it was
# and no delivery position is kept for the return. The join therefore keeps the position of a record
# it finds for the same formation (round 4, the lead's ruling of 12/16). These cases prove what the
# returning session is then shown. The connector leave is stubbed: it changes the service's answer
# and nothing else. R-10 is the control, the same journey with the plugin's own leave.
#
# Seven messages from the lead: m1 to m3 shown before the leave, m4 and m5 sent while away, m6 and
# m7 sent after the return. No delete of any kind in these cases: the service's state is replaced by
# writing, never by removing a file.

_svc_start() {
    export FAKE_SVC="$TEST_TMPDIR/svc"
    mkdir -p "$FAKE_SVC"
    printf 'member\n\n\n' > "$FAKE_SVC/member"
    : > "$FAKE_SVC/messages"
}

# _say <id> <sentDate> <content> [formationId]: the lead sends a message to the whole formation. With
# no formationId the message is served by any formation's read, as every case before R-11 expects.
_say() {
    local f=""
    [[ -n "${4:-}" ]] && f='"formationId":'"$4"','
    printf '{%s"transmissionID":%s,"senderRole":"Lead","senderSessionID":null,"senderUserID":1,"senderMemberID":12,"senderName":"The lead","recipientMemberID":null,"content":"%s","sentDate":"%s"}\n' \
        "$f" "$1" "$3" "$2" >> "$FAKE_SVC/messages"
}

# The stubbed connector leave: the service releases this session's membership. Nothing local changes.
_connector_leave() { printf 'away\n%s\n\n' "$FAKE_NOW" > "$FAKE_SVC/member"; }

_poll() { run bash "$HH/formation-check.sh" </dev/null; }

# How many lines of the last output carry the tag $1, e.g. "(m1)".
_times() { printf '%s\n' "$output" | grep -c -F -- "$1" || true; }

# The line of the last output that carries the tag $1.
_line() { printf '%s\n' "$output" | grep -F -- "$1" || true; }

# R-14: one idle watch of two seconds that hears nothing and ends with the renewal's membership
# question, which the stubbed service answers member false. The record must be gone afterwards.
_renewal_says_not_member() {
    : > "$URLS"
    run env MMRY_FORMATION_MODE=idle MMRY_IDLE_POLL_SECONDS=2 MMRY_IDLE_POLL_INTERVAL=1 \
        bash "$HH/formation-check.sh" </dev/null
    grep -q '/transmissions/sent' "$URLS" || { echo "control: the renewal never asked: [$(cat "$URLS")]"; return 1; }
    [ -z "$(_state)" ] || { echo "control: the renewal left the record: [$(_state)]"; return 1; }
}

# R-15: the record goes stale, and another session's start runs the sweep, which asks the stubbed
# service and is told member false. The record must be gone afterwards.
_sweep_says_not_member() {
    local rec="$TEST_TMPDIR/.mmry-formation-$SID" t ts
    t=$(( $(date +%s) - 4 * 86400 ))
    ts="$(date -d "@${t}" +%Y%m%d%H%M.%S 2>/dev/null || date -r "$t" +%Y%m%d%H%M.%S)"
    touch -t "$ts" "$rec"
    : > "$URLS"
    run bash "$HH/session-init.sh" <<< '{"session_id":"cccc3333-later-start","hook_event_name":"SessionStart"}'
    grep -q "/transmissions/sent?sessionId=${SID}" "$URLS" || { echo "control: the sweep never asked: [$(cat "$URLS")]"; return 1; }
    [ -z "$(_state)" ] || { echo "control: the sweep left the record: [$(_state)]"; return 1; }
}

# The journey up to the poll after the return; $1 is the leave to use: "connector" or "plugin".
_journey() {
    _svc_start
    export FAKE_NOW="2026-10-19T09:00:00"
    run bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "first join: $output"; return 1; }

    _say 1 "2026-10-19T09:01:00" "said before the leave (m1)"
    _say 2 "2026-10-19T09:02:00" "said before the leave (m2)"
    _say 3 "2026-10-19T09:03:00" "said before the leave (m3)"
    _poll
    [ "$status" -eq 2 ] || { echo "first poll: status $status [$output]"; return 1; }
    FIRST_OUTPUT="$output"
    [ "$(_state)" = "4242 2026-10-19T09:03:00" ] || { echo "position after the first poll: [$(_state)]"; return 1; }

    export FAKE_NOW="2026-10-19T09:10:00"
    if [[ "$1" == connector ]]; then
        _connector_leave
    elif [[ "$1" == renewal ]]; then
        # R-14: the connector leave, then the watch renewal asks and is told member false.
        _connector_leave
        _renewal_says_not_member || return 1
    elif [[ "$1" == sweep ]]; then
        # R-15: the connector leave, then a later session start sweeps the record as not a member.
        _connector_leave
        _sweep_says_not_member || return 1
    elif [[ "$1" == removed ]]; then
        # R-12: the lead removed this member. The service ends the membership; nothing local changes.
        printf 'removed\n\n\n' > "$FAKE_SVC/member"
    elif [[ "$1" == plugin-new ]]; then
        # R-13: the plugin's own leave, and the membership it ended is not given back: the next join
        # begins a new one.
        run bash "$HH/formation-leave.sh"
        [ "$status" -eq 0 ] || { echo "plugin leave: $output"; return 1; }
        printf 'removed\n\n\n' > "$FAKE_SVC/member"
    else
        run bash "$HH/formation-leave.sh"
        [ "$status" -eq 0 ] || { echo "plugin leave: $output"; return 1; }
    fi
    STATE_AFTER_LEAVE="$(_state)"

    _say 4 "2026-10-19T09:11:00" "said while away (m4)"
    _say 5 "2026-10-19T09:12:00" "said while away (m5)"
    # A check while away. After the connector leave the hooks still poll, and the service answers a
    # caller that is not a member with nothing; after the plugin's leave nothing polls at all.
    _poll
    AWAY_OUTPUT="$output"
    STATE_WHILE_AWAY="$(_state)"

    export FAKE_NOW="2026-10-19T09:20:00"
    run bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "rejoin: $output"; return 1; }
    REJOIN_OUTPUT="$output"
    STATE_AFTER_REJOIN="$(_state)"

    _say 6 "2026-10-19T09:21:00" "said after the return (m6)"
    _say 7 "2026-10-19T09:22:00" "said after the return (m7)"
    : > "$URLS"
    _poll
    [ "$status" -eq 2 ] || { echo "poll after the return: status $status [$output]"; return 1; }
    RETURN_URL="$(grep 'transmissions?sessionId=' "$URLS" || true)"
}

@test "R-09 #32009 a rejoin after a connector leave skips nothing and repeats nothing" {
    _journey connector

    # NO MESSAGE IS SKIPPED: every message sent while away and after the return arrives, once.
    for m in m4 m5 m6 m7; do
        [ "$(_times "($m)")" -eq 1 ] || { echo "($m) arrived $(_times "($m)") times after the return: [$output]"; return 1; }
    done

    # NOTHING REPEATS: the three messages shown before the leave do not arrive again (before the fix
    # each arrived once more, unmarked, and the batch said 7 new).
    for m in m1 m2 m3; do
        [ "$(_times "($m)")" -eq 0 ] || { echo "($m) arrived again $(_times "($m)") times after the return: [$output]"; return 1; }
    done
    # #32011 merge: since #32010 the header carries the count only, and each line names its Formation.
    [[ "$output" == *"MMRY AI Formation Transmission (4 new)"* && "$output" == *"  [Formation 4242] "* ]] || { echo "[$output]"; return 1; }

    # The connector leave leaves the local record as it was, position included, and the check made
    # while away was answered with nothing and moved nothing.
    [ "$STATE_AFTER_LEAVE" = "4242 2026-10-19T09:03:00" ] || { echo "after the connector leave: [$STATE_AFTER_LEAVE]"; return 1; }
    [ "$STATE_WHILE_AWAY" = "4242 2026-10-19T09:03:00" ] || { echo "while away: [$STATE_WHILE_AWAY]"; return 1; }
    [[ "$AWAY_OUTPUT" != *"(m4)"* ]] || { echo "a message reached a session that was not a member: [$AWAY_OUTPUT]"; return 1; }
    # The rejoin keeps that record's position, because it is for the same formation (lead's ruling
    # 12/16 10:51 AM): before the fix the record was overwritten with "4242 " and the position lost.
    [ "$STATE_AFTER_REJOIN" = "4242 2026-10-19T09:03:00" ] || { echo "after the rejoin: [$STATE_AFTER_REJOIN]"; return 1; }
    [[ "$REJOIN_OUTPUT" == *"You are back as member 31"* ]] || { echo "$REJOIN_OUTPUT"; return 1; }
    # So the first poll after the return asks from where the session was, timestamp and id.
    [[ "$RETURN_URL" == *"since=2026-10-19T09%3A03%3A00&sinceId=3"* ]] || { echo "poll after the return asked: [$RETURN_URL]"; return 1; }

    # The messages sent while away are marked as such, and those sent after the return are not.
    for m in m4 m5; do
        [[ "$(_line "($m)")" == *"SENT WHILE YOU WERE AWAY: said while away ($m)"* ]] || { echo "[$output]"; return 1; }
    done
    for m in m6 m7; do
        [[ "$(_line "($m)")" != *"SENT WHILE YOU WERE AWAY"* ]] || { echo "[$output]"; return 1; }
    done
}

@test "R-10 #32009 control: the same journey with the plugin's own leave skips nothing and repeats nothing" {
    _journey plugin

    for m in m4 m5 m6 m7; do
        [ "$(_times "($m)")" -eq 1 ] || { echo "($m) arrived $(_times "($m)") times after the return: [$output]"; return 1; }
    done

    # The plugin's leave stops delivery here and keeps the position; the rejoin restores it.
    [ -z "$STATE_AFTER_LEAVE" ] || { echo "after the plugin leave: [$STATE_AFTER_LEAVE]"; return 1; }
    [ "$STATE_AFTER_REJOIN" = "4242 2026-10-19T09:03:00" ] || { echo "after the rejoin: [$STATE_AFTER_REJOIN]"; return 1; }
    [[ "$RETURN_URL" == *"since=2026-10-19T09%3A03%3A00&sinceId=3"* ]] || { echo "poll after the return asked: [$RETURN_URL]"; return 1; }

    for m in m1 m2 m3; do
        [ "$(_times "($m)")" -eq 0 ] || { echo "($m) repeated after the plugin leave: [$output]"; return 1; }
    done
    # #32011 merge: since #32010 the header carries the count only, and each line names its Formation.
    [[ "$output" == *"MMRY AI Formation Transmission (4 new)"* && "$output" == *"  [Formation 4242] "* ]] || { echo "[$output]"; return 1; }
    for m in m4 m5; do
        [[ "$(_line "($m)")" == *"SENT WHILE YOU WERE AWAY: said while away ($m)"* ]] || { echo "[$output]"; return 1; }
    done
    for m in m6 m7; do
        [[ "$(_line "($m)")" != *"SENT WHILE YOU WERE AWAY"* ]] || { echo "[$output]"; return 1; }
    done
}

@test "R-11 #32009 a join while holding a record for a DIFFERENT formation starts fresh and mixes nothing in" {
    _svc_start
    export FAKE_NOW="2026-10-19T09:00:00"
    run bash "$HH/formation-join.sh" 5151
    [ "$status" -eq 0 ] || { echo "join 5151: $output"; return 1; }

    # Formation 4242 has history from before this session's position in 5151, and 5151 has its own.
    _say 1 "2026-10-19T09:01:00" "said in 4242 (m1)" 4242
    _say 2 "2026-10-19T09:02:00" "said in 4242 (m2)" 4242
    _say 10 "2026-10-19T09:05:00" "said in 5151 (x1)" 5151
    _say 11 "2026-10-19T09:06:00" "said in 5151 (x2)" 5151
    _say 3 "2026-10-19T09:07:00" "said in 4242 (m3)" 4242
    _poll
    [ "$status" -eq 2 ] || { echo "poll in 5151: status $status [$output]"; return 1; }
    [ "$(_times "(x1)")" -eq 1 ] && [ "$(_times "(m1)")" -eq 0 ] || { echo "poll in 5151: [$output]"; return 1; }
    [ "$(_state)" = "5151 2026-10-19T09:06:00" ] || { echo "position in 5151: [$(_state)]"; return 1; }

    # Leave 5151 through the connector (the local record stays), and join 4242 as a new member.
    export FAKE_NOW="2026-10-19T09:10:00"
    _connector_leave
    printf 'member\n\n\n' > "$FAKE_SVC/member"
    run bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "join 4242: $output"; return 1; }

    # The position starts fresh: 5151's position is neither on the record nor kept for later.
    [ "$(_state)" = "4242 " ] || { echo "after joining 4242: [$(_state)]"; return 1; }
    ! compgen -G "$TEST_TMPDIR/.mmry-away-*" >/dev/null || { echo "a position was left kept: $(compgen -G "$TEST_TMPDIR/.mmry-away-*")"; return 1; }

    : > "$URLS"
    _poll
    [ "$status" -eq 2 ] || { echo "poll in 4242: status $status [$output]"; return 1; }
    RETURN_URL="$(grep 'transmissions?sessionId=' "$URLS" || true)"
    [[ "$RETURN_URL" == *"/formations/4242/transmissions?"* && "$RETURN_URL" != *"since="* ]] || { echo "poll in 4242 asked: [$RETURN_URL]"; return 1; }
    # Nothing of 4242 is skipped, including what was said before 5151's position, and nothing of 5151
    # is mixed in.
    for m in m1 m2 m3; do
        [ "$(_times "($m)")" -eq 1 ] || { echo "($m) arrived $(_times "($m)") times in 4242: [$output]"; return 1; }
    done
    for m in x1 x2; do
        [ "$(_times "($m)")" -eq 0 ] || { echo "($m) of 5151 arrived in 4242: [$output]"; return 1; }
    done
    # #32011 merge: since #32010 the header carries the count only, and each line names its Formation.
    [[ "$output" == *"MMRY AI Formation Transmission (3 new)"* && "$output" == *"  [Formation 4242] "* ]] || { echo "[$output]"; return 1; }
}

# The first membership ended and a new one began in the same formation: the service does not give the
# seat back, so the join is not a return and nothing is marked as sent while away.
_new_membership() {
    _journey "$1"

    # NO MESSAGE IS SKIPPED: what was said while out and after the new membership began arrives once.
    for m in m4 m5 m6 m7; do
        [ "$(_times "($m)")" -eq 1 ] || { echo "($m) arrived $(_times "($m)") times after the new join: [$output]"; return 1; }
    done
    # Measured: nothing shown in the first membership arrives again.
    for m in m1 m2 m3; do
        [ "$(_times "($m)")" -eq 0 ] || { echo "($m) arrived again $(_times "($m)") times after the new join: [$output]"; return 1; }
    done
    # #32011 merge: since #32010 the header carries the count only, and each line names its Formation.
    [[ "$output" == *"MMRY AI Formation Transmission (4 new)"* && "$output" == *"  [Formation 4242] "* ]] || { echo "[$output]"; return 1; }
    [[ "$AWAY_OUTPUT" != *"(m4)"* ]] || { echo "a message reached a session that was not a member: [$AWAY_OUTPUT]"; return 1; }
    [ "$STATE_AFTER_REJOIN" = "4242 2026-10-19T09:03:00" ] || { echo "after the new join: [$STATE_AFTER_REJOIN]"; return 1; }
    [[ "$RETURN_URL" == *"since=2026-10-19T09%3A03%3A00&sinceId=3"* ]] || { echo "poll after the new join asked: [$RETURN_URL]"; return 1; }
    # Measured: a new membership is not called a return, and the service marks nothing as sent while
    # away, so m4 and m5 arrive unmarked.
    [[ "$REJOIN_OUTPUT" == *"You are member 31"* && "$REJOIN_OUTPUT" != *"back as member"* ]] || { echo "$REJOIN_OUTPUT"; return 1; }
    [[ "$output" != *"SENT WHILE YOU WERE AWAY"* ]] || { echo "[$output]"; return 1; }
}

@test "R-12 #32009 removed, then joined again as a new member: nothing skipped, nothing repeated" {
    _new_membership removed
    # The removal ended the membership on the service only: the local record kept its position.
    [ "$STATE_AFTER_LEAVE" = "4242 2026-10-19T09:03:00" ] || { echo "after the removal: [$STATE_AFTER_LEAVE]"; return 1; }
}

@test "R-13 #32009 left with the plugin's own leave, then joined again as a new member: nothing skipped, nothing repeated" {
    _new_membership plugin-new
    [ -z "$STATE_AFTER_LEAVE" ] || { echo "after the plugin leave: [$STATE_AFTER_LEAVE]"; return 1; }
}

# Round 5 (brief 5, the lead's ruling 12/16 11:33 AM): the two paths that remove the local record
# when the service says not a member keep its position first, so the rejoin still resumes from it.
_after_removal() {
    _journey "$1"

    # NOTHING REPEATS: the three messages shown before the leave do not arrive again.
    for m in m1 m2 m3; do
        [ "$(_times "($m)")" -eq 0 ] || { echo "($m) arrived again $(_times "($m)") times after the return: [$output]"; return 1; }
    done
    # NO MESSAGE IS SKIPPED: every message sent while away and after the return arrives, once.
    for m in m4 m5 m6 m7; do
        [ "$(_times "($m)")" -eq 1 ] || { echo "($m) arrived $(_times "($m)") times after the return: [$output]"; return 1; }
    done
    # #32011 merge: since #32010 the header carries the count only, and each line names its Formation.
    [[ "$output" == *"MMRY AI Formation Transmission (4 new)"* && "$output" == *"  [Formation 4242] "* ]] || { echo "[$output]"; return 1; }
    # The record was removed, and the rejoin resumed from the position kept before the removal.
    [ -z "$STATE_AFTER_LEAVE" ] || { echo "after the removal: [$STATE_AFTER_LEAVE]"; return 1; }
    [ "$STATE_AFTER_REJOIN" = "4242 2026-10-19T09:03:00" ] || { echo "after the rejoin: [$STATE_AFTER_REJOIN]"; return 1; }
    [[ "$RETURN_URL" == *"since=2026-10-19T09%3A03%3A00&sinceId=3"* ]] || { echo "poll after the return asked: [$RETURN_URL]"; return 1; }
    # The kept position was used once.
    ! compgen -G "$TEST_TMPDIR/.mmry-away-*" >/dev/null || { echo "a kept position was left: $(compgen -G "$TEST_TMPDIR/.mmry-away-*")"; return 1; }
}

@test "R-14 #32009 connector leave, the watch renewal is told not a member, then rejoin: nothing skipped, nothing repeated" {
    _after_removal renewal
}

@test "R-15 #32009 connector leave, a later session start sweeps the record, then rejoin: nothing skipped, nothing repeated" {
    _after_removal sweep
}

@test "R-16 #32009 after the renewal removed the record, a DIFFERENT formation joined starts fresh" {
    _svc_start
    export FAKE_NOW="2026-10-19T09:00:00"
    run bash "$HH/formation-join.sh" 4242
    [ "$status" -eq 0 ] || { echo "first join: $output"; return 1; }
    _say 1 "2026-10-19T09:01:00" "said before the leave (m1)"
    _poll
    [ "$(_state)" = "4242 2026-10-19T09:01:00" ] || { echo "position after the first poll: [$(_state)]"; return 1; }
    export FAKE_NOW="2026-10-19T09:10:00"
    _connector_leave
    _renewal_says_not_member || return 1
    printf 'member\n\n\n' > "$FAKE_SVC/member"
    run bash "$HH/formation-join.sh" 4343
    [ "$status" -eq 0 ] || { echo "join 4343: $output"; return 1; }
    [ "$(_state)" = "4343 " ] || { echo "after joining 4343: [$(_state)]"; return 1; }
    ! compgen -G "$TEST_TMPDIR/.mmry-away-*" >/dev/null || { echo "a position was left kept: $(compgen -G "$TEST_TMPDIR/.mmry-away-*")"; return 1; }
}
