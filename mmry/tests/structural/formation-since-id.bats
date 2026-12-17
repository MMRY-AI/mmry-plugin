#!/usr/bin/env bats
# formation-since-id.bats - the poll boundary is the PAIR (sentDate, transmissionID) (#31288).
#
# THE DEFECT. The service orders a formation's messages by (SentDate, TransmissionID) and, since
# #31202 (prod_046, DD-80 in MMRY-AI/mmry), resumes a poll from that pair when the caller sends
# both since= and sinceId=. The plugin sent since= only. SentDate comes from SYSUTCDATETIME(), whose
# real granularity is about 0.30 ms, so two members speaking at once share one instant. A receiver
# that heard the first and polled back with that instant alone was served "strictly later", and the
# second message, at the same instant with a higher id, was never delivered. Nothing said so.
#
# WHAT THIS FILE PROVES, against a stand-in service that implements the documented boundary
# exactly (the procedure's WHERE clause, below) rather than answering the same body every time:
#   TC1  the poll sends since= AND sinceId=, both url-encoded, when the state carries both;
#   TC2  a state file written by an older plugin (two lines, or three with the shown ids of
#        #31721) polls with since= only, without an error, and gains the id from the next batch;
#   TC3  both halves of the boundary come from the LAST element of the batch, not from an
#        aggregate, including a batch whose last element does not hold the highest id;
#   R4   a member that keeps polling hears every message exactly once, two sharing one instant
#        included, on Claude Code and on Codex (J-019 on both);
#   and that leaving and rejoining the same formation keeps the pair (J-032, #32385).

setup() {
    HANDLERS="${BATS_TEST_DIRNAME}/../../hooks-handlers"
    export TMPDIR="${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}"
    export CLAUDE_SESSION_ID="bats-sinceid-$$"
    bash "${HANDLERS}/formation-state.sh" clear "$CLAUDE_SESSION_ID" || true
    MSGS="${BATS_TEST_TMPDIR}/service-messages.tsv"
    URLS="${BATS_TEST_TMPDIR}/service-urls.log"
    CHECK_HOST=()
    : > "$MSGS"
    : > "$URLS"
}

teardown() {
    bash "${HANDLERS}/formation-state.sh" clear "$CLAUDE_SESSION_ID" || true
}

_sid_safe() { printf '%s' "$CLAUDE_SESSION_ID" | tr -c 'A-Za-z0-9._-' '_'; }
_state_file() { printf '%s/.mmry-formation-%s' "$TMPDIR" "$(_sid_safe)"; }
# Line N of the state file, exactly. bats' $lines drops empty lines, and line 3 is often empty.
_line() { sed -n "${1}p" "$(_state_file)"; }

# A STAND-IN FOR THE SERVICE'S READ. It serves the rows of $FAKE_MSGS (id <TAB> sentDate <TAB>
# content, kept in (sentDate, id) order by the test) through the boundary usp_Mnemo_GetFormation
# Transmissions applies since prod_046:
#     @Since IS NULL OR CreatedDate > @Since OR (@SinceID IS NOT NULL AND CreatedDate = @Since AND ID > @SinceID)
# The fixtures use one fixed timestamp format, so a string comparison orders them as the service's
# datetime2 comparison would. Every request URL is appended to $FAKE_URLS. With FAKE_ORDER=asis the
# rows are served in file order whatever they hold, for the TC3 batches that test what the plugin
# reads off the last element.
_service_dir() {
    local dir="${BATS_TEST_TMPDIR}/fake-service"
    mkdir -p "$dir"
    cat > "${dir}/curl" <<'FAKECURL'
#!/usr/bin/env bash
out=""; prev=""; url=""
for arg in "$@"; do
    [[ "$prev" == "-o" ]] && out="$arg"
    case "$arg" in http*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s\n' "$url" >> "${FAKE_URLS:?}"
_q() {
    local v="" kv
    local IFS='&'
    for kv in ${url#*\?}; do
        [[ "${kv%%=*}" == "$1" ]] && v="${kv#*=}"
    done
    v="${v//+/ }"
    printf '%b' "${v//%/\\x}"
}
since="$(_q since)"; since_id="$(_q sinceId)"
body="["; sep=""
if [[ "$url" == */transmissions\?* ]]; then
    while IFS=$'\t' read -r id sent content; do
        [[ -n "$id" ]] || continue
        if [[ -n "$since" && "${FAKE_ORDER:-}" != "asis" ]]; then
            if [[ "$sent" > "$since" ]]; then :
            elif [[ -n "$since_id" && "$sent" == "$since" ]] && (( id > since_id )); then :
            else continue; fi
        fi
        body+="${sep}{\"transmissionID\":${id},\"senderRole\":\"Wingman\",\"senderSessionID\":\"other-session\",\"senderUserID\":7,\"content\":\"${content}\",\"sentDate\":\"${sent}\"}"
        sep=","
    done < "${FAKE_MSGS:?}"
fi
body+="]"
[[ -n "$out" ]] && printf '%s' "$body" > "$out"
printf '%s' "200"
exit 0
FAKECURL
    chmod +x "${dir}/curl"
    printf '%s' "$dir"
}

# One check, as the after-tool hook makes it on Claude Code. Output and status land in $output and
# $status as with `run`.
# CHECK_HOST, when set, replaces the Claude Code credential environment (the Codex test sets it).
_check() {
    local bin; bin="$(_service_dir)"
    if (( ${#CHECK_HOST[@]} > 0 )); then
        run env "${CHECK_HOST[@]}" PATH="${bin}:${PATH}" FAKE_MSGS="$MSGS" FAKE_URLS="$URLS" \
            MMRY_NO_SELF_UPDATE=1 "$@" bash "${HANDLERS}/formation-check.sh"
        return 0
    fi
    run env PATH="${bin}:${PATH}" FAKE_MSGS="$MSGS" FAKE_URLS="$URLS" \
        MMRY_AUTH_METHOD=apikey MMRY_API_KEY=fake-key MMRY_API_URL="http://fake.invalid" \
        MMRY_NO_SELF_UPDATE=1 "$@" bash "${HANDLERS}/formation-check.sh"
}

_add() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$MSGS"; }

_last_url() { tail -n 1 "$URLS"; }

# ---------------------------------------------------------------------------------------------
# TC1. Both halves of the position go out, url-encoded.
# ---------------------------------------------------------------------------------------------

@test "31288 TC1: the poll sends since and sinceId, both url-encoded, when the state carries both" {
    printf '%s\n' 4242 "2026-12-02T10:00:00.1234567Z" "" 4711 > "$(_state_file)"

    _check MMRY_FORMATION_MODE=tool
    [ "$status" -eq 0 ]

    run _last_url
    [[ "$output" == *"/api/formations/4242/transmissions?sessionId="* ]] || return 1
    [[ "$output" == *"&since=2026-12-02T10%3A00%3A00.1234567Z&sinceId=4711"* ]] || return 1
    # Nothing unencoded leaks through: the colons of the timestamp are reserved in a query string.
    [[ "$output" != *"since=2026-12-02T10:00"* ]]
}

@test "31288 TC1: the client adds sinceId only beside since, and only as a whole number" {
    local bin; bin="$(_service_dir)"
    # A number with no timestamp names no position, and anything that is not a whole number is not
    # an id: neither is sent. The fourth call is the ordinary pair.
    run env PATH="${bin}:${PATH}" FAKE_MSGS="$MSGS" FAKE_URLS="$URLS" \
        MMRY_AUTH_METHOD=apikey MMRY_API_KEY=fake-key MMRY_API_URL="http://fake.invalid" MMRY_NO_SELF_UPDATE=1 \
        bash -c 'source "$1/mmry-client.sh" >/dev/null 2>&1
                 mmry_get_formation_transmissions 7 sid-a "" "" "" "" 55
                 mmry_get_formation_transmissions 7 sid-a "2026-12-02T10:00:00Z" "" "" "" "5&x=1"
                 mmry_get_formation_transmissions 7 sid-a "2026-12-02T10:00:00Z" "" "" "" ""
                 mmry_get_formation_transmissions 7 sid-a "2026-12-02T10:00:00Z" "3,4" "1" "1" 99' _ "$HANDLERS"
    [ "$status" -eq 0 ]
    run cat "$URLS"
    [ "${#lines[@]}" -eq 4 ] || { printf '%s\n' "${lines[@]}"; return 1; }
    [[ "${lines[0]}" != *"sinceId"* ]] || return 1
    [[ "${lines[1]}" != *"sinceId"* && "${lines[1]}" != *"x=1"* ]] || return 1
    [[ "${lines[2]}" != *"sinceId"* ]] || return 1
    # The pair sits together, the markers stay last (tool=1 then idle=1, as #34089 and #34678 pin).
    [[ "${lines[3]}" == *"&since=2026-12-02T10%3A00%3A00Z&sinceId=99&shownIds=3,4&tool=1&idle=1" ]]
}

# ---------------------------------------------------------------------------------------------
# TC2. A state file written by an older plugin.
# ---------------------------------------------------------------------------------------------

@test "31288 TC2: an old two-line state file polls with since only, without an error" {
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" > "$(_state_file)"

    _check MMRY_FORMATION_MODE=tool
    [ "$status" -eq 0 ]
    [ -z "$output" ] || return 1

    run _last_url
    [[ "$output" == *"&since=2026-12-02T10%3A00%3A00Z"* ]] || return 1
    [[ "$output" != *"sinceId"* ]]
}

@test "31288 TC2: an old three-line state file (shown ids, #31721) polls with since only and still reports the shown ids" {
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" "31,32" > "$(_state_file)"

    _check MMRY_FORMATION_MODE=tool
    [ "$status" -eq 0 ]
    [ -z "$output" ] || return 1

    run _last_url
    [[ "$output" == *"&since=2026-12-02T10%3A00%3A00Z&shownIds=31,32"* ]] || return 1
    [[ "$output" != *"sinceId"* ]] || return 1
    # The service answered, so the reports are no longer owed; the position is unchanged.
    run cat "$(_state_file)"
    [ "${lines[0]}" = 4242 ] || return 1
    [ "${lines[1]}" = "2026-12-02T10:00:00Z" ] || return 1
    [ "${#lines[@]}" -eq 2 ]
}

@test "31288 TC2: an old state file behaves as today until the first new batch, which brings the id" {
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" "31" > "$(_state_file)"
    _add 50 "2026-12-02T10:00:05.0000000Z" "first-after-upgrade"

    _check
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"first-after-upgrade"* ]] || return 1
    run _last_url
    [[ "$output" != *"sinceId"* ]] || return 1

    # The batch replaced the position with the pair, and the next poll carries both halves.
    _check
    [ "$status" -eq 0 ] || return 1
    [ -z "$output" ] || return 1
    run _last_url
    [[ "$output" == *"&since=2026-12-02T10%3A00%3A05.0000000Z&sinceId=50"* ]]
}

@test "31288 TC2: the id line never changes what lines 1 to 3 mean to the reader" {
    # formation-state.sh get still prints "formationId lastSeen", whatever follows on the file.
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" "31,32" 77 > "$(_state_file)"
    run bash "${HANDLERS}/formation-state.sh" get "$CLAUDE_SESSION_ID"
    [ "$status" -eq 0 ]
    [ "$output" = "4242 2026-12-02T10:00:00Z" ] || return 1

    # Sourced, the three existing values read as they always did, and the id beside them.
    run bash -c 'source "$1/formation-state.sh"; mmry_formation_state_read "$2"
                 printf "%s|%s|%s|%s\n" "$MMRY_FS_FORMATION" "$MMRY_FS_LAST_SEEN" "$MMRY_FS_SHOWN" "$MMRY_FS_LAST_SEEN_ID"' \
        _ "$HANDLERS" "$CLAUDE_SESSION_ID"
    [ "$output" = "4242|2026-12-02T10:00:00Z|31,32|77" ]
}

@test "31288 TC2: an id never outlives the timestamp it was paired with" {
    # A writer that records a NEW timestamp without an id - the `seen` command, or an older plugin's
    # check - leaves a timestamp alone. Pairing the new instant with the old id would name a
    # position the session never reached.
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" "" 77 > "$(_state_file)"
    bash "${HANDLERS}/formation-state.sh" seen "2026-12-02T11:00:00Z" "$CLAUDE_SESSION_ID"
    run cat "$(_state_file)"
    [ "${#lines[@]}" -eq 2 ] || { printf '%s\n' "${lines[@]}"; return 1; }
    [ "${lines[1]}" = "2026-12-02T11:00:00Z" ] || return 1

    # The same timestamp written back (the refresh every check makes) keeps the pair whole.
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" "" 77 > "$(_state_file)"
    bash -c 'source "$1/formation-state.sh"; mmry_formation_state_refresh "$2"' _ "$HANDLERS" "$CLAUDE_SESSION_ID"
    run cat "$(_state_file)"
    [ "${lines[1]}" = "2026-12-02T10:00:00Z" ] || return 1
    [ "$(_line 4)" = 77 ]
}

@test "31288 TC2: a malformed id line is ignored, never sent" {
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" "" "12;rm -rf x" > "$(_state_file)"
    _check MMRY_FORMATION_MODE=tool
    [ "$status" -eq 0 ]
    run _last_url
    [[ "$output" == *"&since=2026-12-02T10%3A00%3A00Z"* ]] || return 1
    [[ "$output" != *"sinceId"* ]]
}

# ---------------------------------------------------------------------------------------------
# TC3. The position is the LAST element's pair.
# ---------------------------------------------------------------------------------------------

@test "31288 TC3: the boundary is the last element's sentDate and id, not the highest id in the batch" {
    printf '%s\n' 4242 > "$(_state_file)"
    # In (sentDate, id) order, as the service returns it: the last element (T2, 10) does not hold the
    # highest id. A max-id boundary would name (T2, 12), a position the batch never reached.
    _add 9  "2026-12-02T10:00:01.0000000Z" "m9"
    _add 12 "2026-12-02T10:00:01.0000000Z" "m12"
    _add 10 "2026-12-02T10:00:02.0000000Z" "m10"

    _check
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }
    [[ "$output" == *"(3 new)"* ]] || return 1  # #32010: each line names its Formation, not the header

    run cat "$(_state_file)"
    [ "${lines[1]}" = "2026-12-02T10:00:02.0000000Z" ] || return 1
    [ "$(_line 4)" = 10 ] || { printf '%s\n' "${lines[@]}"; return 1; }

    _check
    run _last_url
    [[ "$output" == *"&since=2026-12-02T10%3A00%3A02.0000000Z&sinceId=10"* ]]
}

@test "31288 TC3: the timestamp half is the last element's too, not the largest string in the batch" {
    printf '%s\n' 4242 > "$(_state_file)"
    # The service's order is the authority. Here it serves a value with no fraction before one with a
    # fraction; as text "...00Z" sorts after "...00.5Z", so a max() over the strings would pick the
    # FIRST element's instant and the FIRST element's id would follow it. The last element is (.5Z, 4).
    _add 9 "2026-12-02T10:00:00Z"   "whole-second"
    _add 4 "2026-12-02T10:00:00.5Z" "half-second"

    _check FAKE_ORDER=asis
    [ "$status" -eq 2 ] || { echo "$output"; return 1; }

    run cat "$(_state_file)"
    [ "${lines[1]}" = "2026-12-02T10:00:00.5Z" ] || { printf '%s\n' "${lines[@]}"; return 1; }
    [ "$(_line 4)" = 4 ]
}

@test "31288 TC3: a batch from a service that sends no id keeps the timestamp alone" {
    # An older service: sentDate only. The position is the last element's instant and no id is
    # invented, so the next poll is the since-only poll it has always been.
    printf '%s\n' 4242 > "$(_state_file)"
    local bin; bin="${BATS_TEST_TMPDIR}/noid-bin"
    mkdir -p "$bin"
    cat > "${bin}/curl" <<'NOID'
#!/usr/bin/env bash
out=""; prev=""
for arg in "$@"; do [[ "$prev" == "-o" ]] && out="$arg"; prev="$arg"; done
printf '%s' '[{"senderRole":"lead","senderSessionID":"o","content":"no id here","sentDate":"2026-12-02T10:00:03Z"}]' > "$out"
printf '200'
NOID
    chmod +x "${bin}/curl"
    run env PATH="${bin}:${PATH}" MMRY_AUTH_METHOD=apikey MMRY_API_KEY=fake-key MMRY_API_URL="http://fake.invalid" \
        MMRY_NO_SELF_UPDATE=1 bash "${HANDLERS}/formation-check.sh"
    [ "$status" -eq 2 ] || return 1
    run cat "$(_state_file)"
    [ "${#lines[@]}" -eq 2 ] || { printf '%s\n' "${lines[@]}"; return 1; }
    [ "${lines[1]}" = "2026-12-02T10:00:03Z" ]
}

# ---------------------------------------------------------------------------------------------
# REQUIREMENT 4. Every message exactly once, two sharing one instant included.
# ---------------------------------------------------------------------------------------------

# The race the ticket exists for, replayed in order: member A's message is stored and delivered; then
# member B's, stamped at the SAME instant with a higher id, becomes visible; the receiver polls again.
_same_instant_journey() {
    printf '%s\n' 4242 > "$(_state_file)"
    _add 101 "2026-12-02T10:00:07.1234567Z" "from-member-A"

    _check "$@"
    [ "$status" -eq "$WANT_DELIVERED" ] || { echo "first check: status $status: $output"; return 1; }
    [[ "$output" == *"from-member-A"* ]] || { echo "first check did not deliver A: $output"; return 1; }
    [[ "$output" != *"from-member-B"* ]] || return 1

    _add 102 "2026-12-02T10:00:07.1234567Z" "from-member-B"
    _check "$@"
    [ "$status" -eq "$WANT_DELIVERED" ] || { echo "second check: status $status: $output"; return 1; }
    [[ "$output" == *"from-member-B"* ]] || { echo "B, sent at the same instant as A, was never delivered: $output"; return 1; }
    [[ "$output" != *"from-member-A"* ]] || { echo "A was delivered twice: $output"; return 1; }

    # And nothing more, ever: a third and fourth check are silent.
    _check "$@"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "third check repeated something: $output"; return 1; }
    _check "$@"
    [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "31288 R4 (J-019 Claude Code): two messages at one instant are each heard exactly once" {
    WANT_DELIVERED=2
    _same_instant_journey
}

@test "31288 R4 (J-019 Codex): two messages at one instant are each heard exactly once" {
    # Codex runs the same handler under MMRY_HOST=codex; its after-tool check answers with
    # additionalContext on exit 0 rather than a wake (codex-formation-delivery.bats).
    local home="${BATS_TEST_TMPDIR}/codex-home"
    mkdir -p "$home/.codex/mmry"
    printf '%s' '{"apiUrl":"http://fake.invalid","authMethod":"apikey","apiKey":"codex-key"}' > "$home/.codex/mmry-config.json"
    WANT_DELIVERED=0
    CHECK_HOST=(-u MMRY_API_KEY -u MMRY_API_URL -u MMRY_CONFIG_FILE -u CLAUDE_PLUGIN_ROOT -u CLAUDE_CODE_SESSION_ID
        HOME="$home" CODEX_HOME="$home/.codex" MMRY_HOST=codex CODEX_SESSION_ID="$CLAUDE_SESSION_ID")
    _same_instant_journey MMRY_FORMATION_MODE=tool
}

@test "31288 R4: the idle watch hears the second same-instant message and stops" {
    printf '%s\n' 4242 > "$(_state_file)"
    _add 201 "2026-12-02T10:00:09.0000000Z" "idle-A"
    _check
    [ "$status" -eq 2 ] || return 1

    _add 202 "2026-12-02T10:00:09.0000000Z" "idle-B"
    _check MMRY_FORMATION_MODE=idle MMRY_IDLE_POLL_SECONDS=2 MMRY_IDLE_POLL_INTERVAL=1
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ "$output" == *"idle-B"* ]] || return 1
    [[ "$output" != *"idle-A"* ]]
}

# ---------------------------------------------------------------------------------------------
# J-032: leave and rejoin the same formation keeps the whole position (#32385).
# ---------------------------------------------------------------------------------------------

@test "31288 J-032: leave then rejoin the same formation restores the timestamp and the id" {
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" "" 88 > "$(_state_file)"
    bash "${HANDLERS}/formation-state.sh" keep "$CLAUDE_SESSION_ID"
    bash "${HANDLERS}/formation-state.sh" clear "$CLAUDE_SESSION_ID"
    bash "${HANDLERS}/formation-state.sh" set 4242 "$CLAUDE_SESSION_ID"
    bash "${HANDLERS}/formation-state.sh" resume 4242 "$CLAUDE_SESSION_ID"

    run cat "$(_state_file)"
    [ "${lines[0]}" = 4242 ] || return 1
    [ "${lines[1]}" = "2026-12-02T10:00:00Z" ] || return 1
    [ "$(_line 4)" = 88 ] || { printf '%s\n' "${lines[@]}"; return 1; }

    _check MMRY_FORMATION_MODE=tool
    run _last_url
    [[ "$output" == *"&since=2026-12-02T10%3A00%3A00Z&sinceId=88"* ]]
}

@test "31288 J-032: a position kept by an older plugin (no id) still resumes as a timestamp" {
    mkdir -p "$TMPDIR"
    printf '%s\n' 4242 "2026-12-02T10:00:00Z" > "${TMPDIR}/.mmry-away-$(_sid_safe)"
    bash "${HANDLERS}/formation-state.sh" set 4242 "$CLAUDE_SESSION_ID"
    bash "${HANDLERS}/formation-state.sh" resume 4242 "$CLAUDE_SESSION_ID"
    run cat "$(_state_file)"
    [ "${#lines[@]}" -eq 2 ] || { printf '%s\n' "${lines[@]}"; return 1; }
    [ "${lines[1]}" = "2026-12-02T10:00:00Z" ]
}
