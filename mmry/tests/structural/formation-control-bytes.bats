#!/usr/bin/env bats
# Formation notices and messages carry no terminal control byte, on Claude Code and on Codex (#34563).
#
# A name, assignment or message a member typed reaches the reader's terminal through formation-check.sh
# (both hosts; Codex has no separate message path) and a server sentence through the progress-limit and
# idle-limit commands. A raw ESC, BEL, CR or C1 byte there can hide or rewrite another line on the
# reader's screen. The one shared rule is mmry_text_clean in MMRY_JQ_NAME_DEFS (mmry-client.sh), with
# mmry_text_clean_line for one-line shortened text. 34646 extends that same def with the Unicode format
# and direction ranges; T4 is the test it extends.
#
#   T1   R1  Claude Code stderr: od shows no 1b, 07 or 0d byte and no c2 85.
#   T1b  R1  Codex additionalContext: none of those code points.
#   T1c  R1  the waiting notice's person line (systemMessage) on Claude Code: none of them.
#   T2   R2  a 600-character multi-byte server sentence with a C1 byte is cut to whole characters
#            (valid UTF-8, 500 characters, no C2 80 to C2 9F), through progress-limit and idle-limit.
#   T3   R3  every line of a 4-line CRLF notice is shown, whole and in order, under an intact header
#            and guidance.
#   T4   the three scripts keep no cleaner of their own and use the shared one.

HOSTILE='\u001b[2K\u0007\r\u0085'

setup() {
    HANDLERS="${BATS_TEST_DIRNAME}/../../hooks-handlers"
    export TMPDIR="${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}"
    export MMRY_CONFIG_FILE="${BATS_TEST_TMPDIR}/no-such-config.json"
    SID="bats-ctlbytes-$$"
    bash "${HANDLERS}/formation-state.sh" clear "$SID" || true
}

teardown() {
    bash "${HANDLERS}/formation-state.sh" clear "$SID" || true
}

# The fake transport: no network; every call answered with FAKE_BODY and FAKE_CODE.
_fake_curl_dir() {
    local dir="${BATS_TEST_TMPDIR}/fake-bin"
    mkdir -p "$dir"
    cat > "${dir}/curl" <<'FAKECURL'
#!/usr/bin/env bash
out=""; prev=""
for arg in "$@"; do
    [[ "$prev" == "-o" ]] && out="$arg"
    prev="$arg"
done
[[ -n "$out" ]] && printf '%s' "${FAKE_BODY:-}" > "$out"
printf '%s' "${FAKE_CODE:-200}"
exit 0
FAKECURL
    chmod +x "${dir}/curl"
    printf '%s' "$dir"
}

# One message check on host $1 (claude|codex) answered with $2, in the tool mode. The check's own
# clock is set far back (as in formation-waiting-line.bats) so its deadline is never the outcome.
_check() {
    local host="$1" body="$2" bin; bin="$(_fake_curl_dir)"
    bash "${HANDLERS}/formation-state.sh" set 4242 "$SID"
    if [[ "$host" == "codex" ]]; then
        PATH="${bin}:${PATH}" FAKE_CODE=200 FAKE_BODY="$body" MMRY_HOST=codex MMRY_FORMATION_MODE=tool \
            CLAUDE_CODE_SESSION_ID="$SID" CLAUDE_SESSION_ID="$SID" CODEX_SESSION_ID="$SID" \
            MMRY_AUTH_METHOD=apikey MMRY_API_KEY=fake-key MMRY_API_URL="http://fake.invalid" \
            run env SECONDS=-100000 bash "${HANDLERS}/formation-check.sh"
    else
        PATH="${bin}:${PATH}" FAKE_CODE=200 FAKE_BODY="$body" MMRY_FORMATION_MODE=tool \
            CLAUDE_CODE_SESSION_ID="$SID" CLAUDE_SESSION_ID="$SID" \
            MMRY_AUTH_METHOD=apikey MMRY_API_KEY=fake-key MMRY_API_URL="http://fake.invalid" \
            run env -u MMRY_HOST SECONDS=-100000 bash "${HANDLERS}/formation-check.sh"
    fi
}

# A system notice directed at this window, and member messages, each carrying ESC [2K, BEL, CR and U+0085.
_notice()  { printf '{"transmissionID":901,"senderRole":null,"senderSessionID":null,"senderUserID":null,"recipientMemberID":3,"content":"%s","sentDate":"2026-11-28T10:00:00"}' "$1"; }
_message() { printf '{"transmissionID":902,"senderRole":"Wingman","senderSessionID":"other","senderUserID":3,"senderMemberID":40,"senderName":"Seat C","recipientMemberID":null,"content":"%s","sentDate":"2026-11-28T10:01:00"}' "$1"; }
_noname()  { printf '{"transmissionID":903,"senderRole":"%s","senderSessionID":"other","senderUserID":3,"senderMemberID":41,"recipientMemberID":null,"content":"%s","sentDate":"2026-11-28T10:02:00"}' "$1" "$2"; }
HOSTILE_POLL="[$(_notice "assign: port the ${HOSTILE}validator now"),$(_message "please ${HOSTILE}look at the build"),$(_noname "Wing${HOSTILE}man" "role ${HOSTILE}text")]"

# The hex bytes of $1 on one line, each byte with a space either side.
_hex() { printf '%s' "$1" | od -An -tx1 | tr '\n' ' ' | tr -s ' '; printf ' '; }
# Counts the control code points (ESC, BEL, CR, U+0085) in the string jq program $1 selects.
_ctl_count() { printf '%s' "$output" | jq "$1"' | explode | map(select(. == 27 or . == 7 or . == 13 or . == 133)) | length'; }

@test "T1 R1: on Claude Code the stderr text carries no ESC, BEL, CR or C1 byte" {
    _check claude "$HOSTILE_POLL"
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ "$output" == *"port the"*"validator now"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"please "*"look at the build"* ]] || { echo "$output"; return 1; }
    [[ "$output" == *"role "*"text"* ]] || { echo "$output"; return 1; }
    local hex; hex="$(_hex "$output")"
    [[ "$hex" != *" 1b "* ]] || { echo "ESC found: $hex"; return 1; }
    [[ "$hex" != *" 07 "* ]] || { echo "BEL found: $hex"; return 1; }
    [[ "$hex" != *" 0d "* ]] || { echo "CR found: $hex"; return 1; }
    [[ "$hex" != *" c2 85 "* ]] || { echo "C1 (U+0085) found: $hex"; return 1; }
}

@test "T1b R1: on Codex the additionalContext carries none of them" {
    _check codex "$HOSTILE_POLL"
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    local ctx; ctx="$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')"
    [[ "$ctx" == *"validator now"* && "$ctx" == *"look at the build"* && "$ctx" == *"role "*"text"* ]] || { echo "$output"; return 1; }
    [ "$(_ctl_count '.hookSpecificOutput.additionalContext')" = "0" ] || { echo "$output"; return 1; }
}

@test "T1c R1: the waiting notice's person line on Claude Code carries none of them" {
    local first="WAITING ON APPROVAL. Member 31 >>> Se${HOSTILE}at B <<< (Claude Code) has been waiting since 09:41 UTC for approval to run git."
    _check claude "[$(_notice "${first}\r\nAsk the person at that window to answer the prompt.")]"
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    local sys; sys="$(printf '%s' "$output" | jq -r '.systemMessage // "<none>"')"
    [[ "$sys" == "MMRY AI Formation: Se"*"at B (Claude Code) is waiting for approval to run git."* ]] || { echo "person line: $sys"; return 1; }
    [ "$(_ctl_count '.systemMessage')" = "0" ] || { echo "$output"; return 1; }
    [ "$(_ctl_count '.hookSpecificOutput.additionalContext')" = "0" ] || { echo "$output"; return 1; }
}

# ---- T2: a long multi-byte server sentence is cut to whole characters --------------------------------

# Runs limit script $1 against a fake 400 whose error is 600 three-byte characters with a C1 in it.
_limit_400() {
    local script="$1" bin; bin="$(_fake_curl_dir)"
    local long; long="$(printf '%0300d' 0 | sed 's/0/語/g')\\u0085$(printf '%0300d' 0 | sed 's/0/語/g')"
    bash "${HANDLERS}/formation-state.sh" set 4242 "$SID"
    PATH="${bin}:${PATH}" FAKE_CODE=400 FAKE_BODY="{\"error\":\"${long}\"}" \
        CLAUDE_CODE_SESSION_ID="$SID" CLAUDE_SESSION_ID="$SID" \
        MMRY_AUTH_METHOD=apikey MMRY_API_KEY=fake-key MMRY_API_URL="http://fake.invalid" \
        run env -u MMRY_HOST bash "${HANDLERS}/${script}" 20
}

_assert_whole_chars() {
    [ "$status" -eq 1 ] || { echo "status $status: $output"; return 1; }
    # Valid UTF-8 means jq reads it back byte for byte: jq turns any broken sequence into U+FFFD,
    # so a split character changes the bytes. Portable to Linux, macOS and Git Bash; macOS CI's
    # iconv refused valid UTF-8 here (run 46224188716, 500 whole characters).
    [ "$(printf '%s' "$output" | jq -Rrsj . | od -An -tx1)" = "$(printf '%s' "$output" | od -An -tx1)" ] \
        || { echo "not valid UTF-8: $(_hex "$output")"; return 1; }
    local n; n="$(printf '%s' "$output" | jq -Rrs 'length')"
    [ "$n" -eq 500 ] || { echo "length $n"; return 1; }
    local hex; hex="$(_hex "$output")"
    [[ ! "$hex" =~ \ c2\ [89][0-9a-f]\  ]] || { echo "C1 found: $hex"; return 1; }
}

@test "T2 R2: progress-limit cuts a 600-character multi-byte refusal to 500 whole characters, C1 removed" {
    _limit_400 formation-progress-limit.sh
    _assert_whole_chars
}

@test "T2 R2: idle-limit cuts it the same way" {
    _limit_400 formation-idle-limit.sh
    _assert_whole_chars
}

# ---- T3: every line of a multi-line notice is shown, in order --------------------------------------

@test "T3 R3: every line of a 4-line CRLF notice is shown whole and in order, under an intact header and guidance" {
    # Line two carries a lone CR (not before a newline). The CRLF fold cannot remove it on any
    # platform, so only the cleaner can, and this test refuses on Linux and Windows alike with the
    # cleaner removed (lead 439 ruling, 2026-11-28; a CR before a newline alone refused on Windows only).
    _check claude "[$(_notice 'IDLE MEMBERS. Line one of four.\r\n  member 12: line two\r of four\r\n  member 14: line three of four\r\nLine four of four.')]"
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    local want=("  [Formation 4242] [MMRY] DIRECTED TO YOU: IDLE MEMBERS. Line one of four." "  member 12: line two of four" \
                "  member 14: line three of four" "Line four of four.")
    local got=() line
    while IFS= read -r line || [[ -n "$line" ]]; do got+=("$line"); done <<< "$output"
    [[ "${got[0]}" == "MMRY AI Formation Transmission ("* ]] || { echo "header: [${got[0]}]"; return 1; }
    local i=0 j=0
    while (( i < ${#got[@]} && j < ${#want[@]} )); do
        [[ "${got[$i]}" == "${want[$j]}" ]] && j=$((j + 1))
        i=$((i + 1))
    done
    (( j == ${#want[@]} )) || { echo "line $((j + 1)) missing or out of order: [${want[$j]}]"; printf '%s' "$output" | od -c | head -30; return 1; }
    [[ "$output" == *"A line marked [MMRY] came from the memory system itself"* ]] || { echo "$output"; return 1; }
}

# ---- T4: one shared cleaner ---------------------------------------------------------------------------

@test "T4: the shared cleaner is defined once, and the three scripts use it and keep none of their own" {
    grep -q 'def mmry_text_clean:' "${HANDLERS}/mmry-client.sh"
    grep -q '^mmry_text_clean_line()' "${HANDLERS}/mmry-client.sh"
    local f
    for f in formation-check.sh formation-progress-limit.sh formation-idle-limit.sh; do
        ! grep -nE 'def clean:|^[[:space:]]*clean\(\)' "${HANDLERS}/$f" || { echo "$f keeps its own cleaner"; return 1; }
        grep -q 'mmry_text_clean' "${HANDLERS}/$f" || { echo "$f does not use mmry_text_clean"; return 1; }
    done
    grep -q 'mmry_text_clean_line "\$1" 500' "${HANDLERS}/formation-progress-limit.sh"
    grep -q 'mmry_text_clean_line "\$1" 500' "${HANDLERS}/formation-idle-limit.sh"
}
