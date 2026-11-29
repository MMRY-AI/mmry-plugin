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
