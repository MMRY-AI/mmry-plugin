#!/usr/bin/env bats
# session-machine-name.bats - session registration sends this computer's name, cleaned to one line (#34434, DD-217).
#
# 34434 tells the person which member window to wake when directed work sits unread: its assistant, its
# MACHINE and its member name. MMRY stored no machine name, so the plugin sends the computer's name when it
# registers a session (POST /api/sessions, field machineName) and the API keeps it on dbo.Session.
#
# Every caller (session-start.sh twice, formation-start.sh, formation-join.sh) registers through
# mmry_register_session, so these tests hold that one function to the rule:
#   - the computer's name is sent as machineName: COMPUTERNAME (Windows) first, then HOSTNAME, then the
#     hostname program;
#   - it is cleaned by the shared rule (#34563): control bytes go, a line break becomes a space, the ends
#     are trimmed, and it is cut to at most 64 characters, so only a clean one-line name ever leaves;
#   - with no name to be had, or nothing printable left, no machineName is sent and the session still
#     registers exactly as before (the name is optional).
# The body is captured by replacing _mmry_request, so nothing reaches a network.

load '../helpers/test-helper'

setup() {
    export MMRY_API_KEY="test-key"
    export MMRY_AUTH_METHOD="apikey"
    export MMRY_API_URL="http://localhost:5291"
    source "$PLUGIN_ROOT/hooks-handlers/mmry-client.sh"
    SENT_METHOD="" SENT_PATH="" SENT_BODY=""
    _mmry_request() { SENT_METHOD="$1"; SENT_PATH="$2"; SENT_BODY="${3:-}"; return 0; }
}

# Prints the machineName the captured body carries, or the word ABSENT when it has none.
_sent_machine_name() {
    printf '%s' "$SENT_BODY" | "$MMRY_JQ" -r 'if has("machineName") then .machineName else "ABSENT" end'
}

@test "session register: sends the computer's name as machineName" {
    COMPUTERNAME="EB-LAPTOP-07"
    HOSTNAME="EB-LAPTOP-07"
    mmry_register_session "sess-1" "claude-code" "/c/work" ""
    [[ "$SENT_METHOD" == "POST" && "$SENT_PATH" == "/api/sessions" ]] || { echo "request: $SENT_METHOD $SENT_PATH"; return 1; }
    local name; name="$(_sent_machine_name)"
    [[ "$name" == "EB-LAPTOP-07" ]] || { echo "body: $SENT_BODY"; return 1; }
}

@test "session register: the rest of the body is unchanged beside machineName" {
    COMPUTERNAME="EB-LAPTOP-07"
    HOSTNAME="EB-LAPTOP-07"
    mmry_register_session "sess-1" "codex" "/c/work" "42"
    local rest
    rest="$(printf '%s' "$SENT_BODY" | "$MMRY_JQ" -c '{sessionId, clientName, workingDirectory, projectId}')"
    [[ "$rest" == '{"sessionId":"sess-1","clientName":"codex","workingDirectory":"/c/work","projectId":42}' ]] \
        || { echo "body: $SENT_BODY"; return 1; }
    [[ "$(_sent_machine_name)" == "EB-LAPTOP-07" ]] || { echo "body: $SENT_BODY"; return 1; }
}

@test "session register: COMPUTERNAME is preferred to HOSTNAME" {
    COMPUTERNAME="WIN-NAME"
    HOSTNAME="other-name"
    mmry_register_session "sess-1" "claude-code" "" ""
    [[ "$(_sent_machine_name)" == "WIN-NAME" ]] || { echo "body: $SENT_BODY"; return 1; }
}

@test "session register: HOSTNAME is used when COMPUTERNAME is not set" {
    unset COMPUTERNAME
    HOSTNAME="mac-mini"
    mmry_register_session "sess-1" "claude-code" "" ""
    [[ "$(_sent_machine_name)" == "mac-mini" ]] || { echo "body: $SENT_BODY"; return 1; }
}

@test "session register: control bytes are removed and the name is trimmed to one line" {
    COMPUTERNAME=$'EB-LAPTOP\a\e\x7f\r\n'
    HOSTNAME="$COMPUTERNAME"
    mmry_register_session "sess-1" "claude-code" "" ""
    local name; name="$(_sent_machine_name)"
    [[ "$name" == "EB-LAPTOP" ]] || { echo "sent: [$name] body: $SENT_BODY"; return 1; }
}

@test "session register: a line break inside the name becomes a space, never a second line" {
    COMPUTERNAME=$'EB\nLAPTOP'
    HOSTNAME="$COMPUTERNAME"
    mmry_register_session "sess-1" "claude-code" "" ""
    local name; name="$(_sent_machine_name)"
    [[ "$name" == "EB LAPTOP" ]] || { echo "sent: [$name] body: $SENT_BODY"; return 1; }
}

@test "session register: no sent name carries any control byte (C0, DEL or C1)" {
    COMPUTERNAME=$'A\x01B\x1fC\x7fD'$'\xc2\x85''E'$'\xc2\x9b''F'
    HOSTNAME="$COMPUTERNAME"
    mmry_register_session "sess-1" "claude-code" "" ""
    local name; name="$(_sent_machine_name)"
    [[ "$name" != "ABSENT" ]] || { echo "no machineName sent: $SENT_BODY"; return 1; }
    local codes
    codes="$(printf '%s' "$SENT_BODY" | "$MMRY_JQ" -r '.machineName | explode | map(select(. < 32 or (. >= 127 and . <= 159))) | length')"
    [[ "$codes" == "0" && "$name" == "ABCDEF" ]] || { echo "control codes left: $codes; sent: [$name]"; return 1; }
}

@test "session register: a long name is cut to at most 64 whole characters" {
    COMPUTERNAME="$(printf 'a%.0s' {1..100})"
    HOSTNAME="$COMPUTERNAME"
    mmry_register_session "sess-1" "claude-code" "" ""
    local len
    len="$(printf '%s' "$SENT_BODY" | "$MMRY_JQ" -r 'if has("machineName") then (.machineName | length) else -1 end')"
    [[ "$len" -ge 1 && "$len" -le 64 ]] || { echo "length $len; body: $SENT_BODY"; return 1; }
}

@test "session register: with no name to be had, no machineName is sent and the session still registers" {
    unset COMPUTERNAME
    HOSTNAME=""
    hostname() { :; }
    uname() { :; }
    mmry_register_session "sess-1" "claude-code" "/c/work" ""
    [[ "$SENT_PATH" == "/api/sessions" ]] || { echo "request: $SENT_METHOD $SENT_PATH"; return 1; }
    [[ "$(printf '%s' "$SENT_BODY" | "$MMRY_JQ" -r '.sessionId')" == "sess-1" ]] || { echo "body: $SENT_BODY"; return 1; }
    [[ "$(_sent_machine_name)" == "ABSENT" ]] || { echo "body: $SENT_BODY"; return 1; }
}

@test "session register: a name with nothing printable left is not sent" {
    COMPUTERNAME=$'\a\e\r\n'
    HOSTNAME="$COMPUTERNAME"
    hostname() { :; }
    uname() { :; }
    mmry_register_session "sess-1" "claude-code" "" ""
    [[ "$(_sent_machine_name)" == "ABSENT" ]] || { echo "body: $SENT_BODY"; return 1; }
}

# ---------------------------------------------------------------------------------------------
# #35718: AN ORDINARY NAME COSTS NO PROCESS, AND NO NAME CHANGES BY A BYTE
# ---------------------------------------------------------------------------------------------
# The cleaning above is two jq runs, ten processes on Windows at every Codex session start, and most
# computer names need none of it. The name sent must still be the one it always was, so the cleaning as
# #34434 wrote it is kept here, frozen, and every name below is compared with it.
_frozen_machine_name() {
    local raw="${COMPUTERNAME:-}" name=""
    [[ -n "$raw" ]] || raw="${HOSTNAME:-}"
    [[ -n "$raw" ]] || return 0
    name="$(mmry_text_clean_line "$raw" 4000)"
    name="${name#"${name%%[! ]*}"}"
    name="${name%"${name##*[! ]}"}"
    [[ -n "$name" ]] || return 0
    name="$(mmry_text_clean_line "$name" 64)"
    name="${name%"${name##*[! ]}"}"
    printf '%s' "$name"
}

_same_name_as_before() {
    local want
    COMPUTERNAME="$1"; HOSTNAME="the-other-name"
    want="$(_frozen_machine_name)"
    mmry_register_session "sess-1" "codex" "/c/work" ""
    local want_body='{"sessionId":"sess-1","clientName":"codex","workingDirectory":"/c/work"'
    [[ -n "$want" ]] && want_body+=",\"machineName\":\"$(_mmry_json_escape "$want")\""
    want_body+='}'
    [[ "$SENT_BODY" == "$want_body" ]] || {
        printf 'name:  %q\nwant:  %q\nsent:  %q\n' "$1" "$want_body" "$SENT_BODY"; return 1; }
}

@test "session register (#35718): every name, odd ones included, is sent exactly as the cleaning sends it" {
    local n a63 a64
    a64="$(printf 'a%.0s' {1..64})"; a63="${a64%a}"
    local -a names=(
        "RICODEV13" "eb-laptop_07.local" "-" "7" "Bob's PC" 'The "Big" PC' 'back\slash\n' '$HOME `x` $(x) %PATH% & | <>'
        "  two  spaces  " "     " "~tilde!" "a/b:c*d?[e]{f}" "@file" "-n" "-e x"
        "José" "MÜLLER-PC" "Ерик-ПК" "東京オフィス" "PC 💻 desk" "💻" $'e\xcc\x81-combining' $'\xc2\xa0nbsp\xc2\xa0'
        $'zero\xe2\x80\x8bwidth' $'bad\xff\xfebyte' $'cut\xc3' $'tab\tname' $'line\nbreak' $'cr\r\nlf' $'\x7fdel' $'\x01\x02' $'esc\e[31m'
        "$a63" "$a64" "${a64}b" "${a64}${a64}" "${a63} b" "${a63}  " " ${a64}" "  ${a63} bcd"
        "${a63%a}é" "${a63%a}é " "${a63%aaa}💻" "${a63%aa}💻" "${a63%a}💻" "${a63}é" "${a63}💻" "${a63}éé" "${a64}é" "$(printf 'x%.0s' {1..3999}) y" "$(printf ' %.0s' {1..3999})ab" "$(printf ' %.0s' {1..4100})ab"
    )
    for n in "${names[@]}"; do _same_name_as_before "$n"; done
}

@test "session register (#35718): an empty COMPUTERNAME still falls back to HOSTNAME, and both empty sends none" {
    COMPUTERNAME="" HOSTNAME="mac mini"
    mmry_register_session "s" "codex" "" ""
    [[ "$SENT_BODY" == '{"sessionId":"s","clientName":"codex","machineName":"mac mini"}' ]] || { echo "body: $SENT_BODY"; return 1; }
    COMPUTERNAME="" HOSTNAME=""
    mmry_register_session "s" "codex" "" ""
    [[ "$SENT_BODY" == '{"sessionId":"s","clientName":"codex"}' ]] || { echo "body: $SENT_BODY"; return 1; }
}

@test "session register (#35718): with no jq to clean it, no name is sent, as before" {
    COMPUTERNAME="RICODEV13" HOSTNAME="RICODEV13" MMRY_JQ=""
    mmry_register_session "s" "codex" "" ""
    [[ "$SENT_BODY" == '{"sessionId":"s","clientName":"codex"}' ]] || { echo "body: $SENT_BODY"; return 1; }
}

@test "session register (#35718): a short accented name is cleaned by one jq, not two" {
    printf '#!/usr/bin/env bash\necho run >> "%s/jq-runs"\nexec "%s" "$@"\n' "$TEST_TMPDIR" "$(command -v "$MMRY_JQ")" > "$TEST_TMPDIR/jq-seen"
    chmod +x "$TEST_TMPDIR/jq-seen"
    MMRY_JQ="$TEST_TMPDIR/jq-seen" COMPUTERNAME="JOSÉ PC"
    mmry_register_session "s" "codex" "" ""
    [[ "$SENT_BODY" == '{"sessionId":"s","clientName":"codex","machineName":"JOSÉ PC"}' ]] || { echo "body: $SENT_BODY"; return 1; }
    [[ "$(grep -c run "$TEST_TMPDIR/jq-runs")" == 1 ]] || { echo "jq runs: $(grep -c run "$TEST_TMPDIR/jq-runs")"; return 1; }
}

@test "session register (#35718): the body of an ordinary name is built with no process at all" {
    # Both are looked for: a jq run leaves a file, and a command that runs in any subshell has another
    # BASHPID. bash 3.2 (macOS) has no BASHPID, so there only jq is looked for; Windows is where it counts.
    # In a subshell of its own, because bats has a DEBUG trap of its own.
    printf '#!/usr/bin/env bash\n: > "%s/jq-ran"\n' "$TEST_TMPDIR" > "$TEST_TMPDIR/jq-seen"
    chmod +x "$TEST_TMPDIR/jq-seen"
    (
        set +e
        MMRY_JQ="$TEST_TMPDIR/jq-seen"; bad=0; me="${BASHPID:-}"
        set -T
        trap '[[ "${BASHPID:-}" == "$me" ]] || : > "$TEST_TMPDIR/forked"' DEBUG
        for n in "RICODEV13" "Bob's PC" " spaced " "a234567890123456789012345678901234567890123456789012345678901234567890"; do
            COMPUTERNAME="$n"
            mmry_register_session "sess-1" "codex" "/c/work dir" "42"
            [[ -e "$TEST_TMPDIR/forked" ]] && { bad=1; echo "registering [$n] started a subshell"; }
            [[ -e "$TEST_TMPDIR/jq-ran" ]] && { bad=1; echo "registering [$n] ran jq"; }
            [[ "$bad" == 0 ]] || break
        done
        trap - DEBUG
        exit "$bad"
    )
}
