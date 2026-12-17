#!/usr/bin/env bats
# Formation in-session delivery (#31012).
#
# Split from formation-delivery.bats (#32010) when that file passed the 64000-byte limit that
# test-file-size.bats sets for Windows bats. These tests moved unchanged: the transmissions query
# encoding, the two delivery docs checks, and the Codex and Claude Code session identity cases.
# setup and teardown are the same as the parent file's.
#
# The governing property is that this hook runs after EVERY tool call in EVERY session, so its
# failure modes matter more than its happy path. These tests are mostly about silence: the hook
# must never speak unless there is something to say, and must never fail a session.

setup() {
    HANDLERS="${BATS_TEST_DIRNAME}/../../hooks-handlers"
    export TMPDIR="${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}"
    export CLAUDE_SESSION_ID="bats-formation-$$"
    bash "${HANDLERS}/formation-state.sh" clear "$CLAUDE_SESSION_ID" || true

    # The one well-formed transmission the transport tests share. Whether the hook speaks has to
    # turn on the response and on the tools available, never on a different fixture per test.
    VALID_TRANSMISSION='[{"senderRole":"lead","senderSessionID":"other-session","content":"Heads up: I am touching FormationService.cs","sentDate":"2026-08-30T12:00:00"}]'
}

teardown() {
    bash "${HANDLERS}/formation-state.sh" clear "$CLAUDE_SESSION_ID" || true
}

@test "client: the transmissions query encodes both parameters, as its siblings do" {
    # An ISO timestamp's colons are reserved in a query string, and the session id is not ours to
    # assume the shape of. The claims endpoints already encoded; this one did not.
    local body="${BATS_TEST_TMPDIR}/transmissions.sh"
    sed -n '/^mmry_get_formation_transmissions()/,/^}/p' "${HANDLERS}/mmry-client.sh" > "$body"
    [ -s "$body" ]
    # Since #31976 through the variable form, which starts no process: each value is encoded into
    # _MMRY_URLENC on the line that uses it. unit/url-encoding-equivalence.bats checks the URL itself.
    run grep -c '_mmry_urlencode_v "$session_id"; local path=.*sessionId=${_MMRY_URLENC}' "$body"
    [ "$output" -eq 1 ]
    run grep -c '_mmry_urlencode_v "$since"' "$body"
    [ "$output" -eq 1 ]
    run grep -c 'since=${_MMRY_URLENC}' "$body"
    [ "$output" -eq 1 ]
}

@test "docs: the count of delivery moments matches the number listed" {
    local doc="${BATS_TEST_DIRNAME}/../../commands/formation.md"
    run grep -c "are four moments a member receives" "$doc"
    [ "$output" -eq 1 ]
    run grep -c "are three moments a member receives" "$doc"
    [ "$output" -eq 0 ]
    # And the list really does have a fourth item, so the wording cannot be corrected by editing
    # the number alone.
    run grep -c "^4\. \*\*" "$doc"
    [ "$output" -eq 1 ]
    run grep -c "^5\. \*\*" "$doc"
    [ "$output" -eq 0 ]
}

@test "docs: the Claude Code version idle delivery needs is stated where support will look" {
    # asyncRewake is the whole mechanism and it arrived in Claude Code 2.1.64: 2.1.63 does not
    # carry the field in its hook-config schema at all. An older client drops the setting silently
    # rather than reporting it, so without this stated somewhere a reader finds, a support
    # conversation diagnoses an out-of-date client as a plugin fault.
    local doc="${BATS_TEST_DIRNAME}/../../commands/formation.md"
    run grep -c "2\.1\.64" "$doc"
    [ "$output" -ge 1 ]
    run grep -qi "claude --version" "$doc"
    [ "$status" -eq 0 ]
    run grep -c "2\.1\.64" "${HANDLERS}/formation-check.sh"
    [ "$output" -ge 1 ]
}

@test "identity: a Codex session that inherits a Claude id does not adopt it" {
    # THE CONFIDENTIALITY CASE (#31245 QA round 7). formation-check.sh resolved the session id
    # through CLAUDE_SESSION_ID then CLAUDE_CODE_SESSION_ID and never consulted CODEX_SESSION_ID,
    # and formation-state.sh had its own divergent chain that preferred the Claude variables too.
    #
    # Launch Codex from a shell that already exports a Claude session id, which is exactly what
    # happens when one assistant starts another, and the Codex session polls as the LAUNCHING
    # session: it can consume directed messages addressed to somebody else. QA confirmed delivery
    # itself was fine on a real machine, because Codex puts the id in the hook payload, so this is
    # the case that survives once the payload is absent or unreadable.
    #
    # The state file is the visible consequence: its name is the identity this session believes it
    # has.
    local state_dir="${TMPDIR:-/tmp}"
    local codex_sid="qa7-codex-own-$$"
    local claude_sid="qa7-inherited-claude-$$"

    rm -f "${state_dir}/.mmry-formation-${codex_sid}" "${state_dir}/.mmry-formation-${claude_sid}"

    run env MMRY_HOST=codex \
        CODEX_SESSION_ID="$codex_sid" \
        CLAUDE_SESSION_ID="$claude_sid" \
        CLAUDE_CODE_SESSION_ID="$claude_sid" \
        TMPDIR="$state_dir" \
        bash "${HANDLERS}/formation-state.sh" set 4242
    [ "$status" -eq 0 ]

    [[ -f "${state_dir}/.mmry-formation-${codex_sid}" ]] || {
        echo "the Codex session did not record state under its own id"
        return 1
    }
    [[ ! -f "${state_dir}/.mmry-formation-${claude_sid}" ]] || {
        echo "the Codex session wrote state under the INHERITED Claude id, which is another"
        echo "session's identity: it would poll as them and can consume their directed messages"
        return 1
    }
    rm -f "${state_dir}/.mmry-formation-${codex_sid}"
}

@test "identity: and on Claude Code a stray Codex id does not displace the real one" {
    # The mirror image, so the fix cannot be "always prefer Codex".
    local state_dir="${TMPDIR:-/tmp}"
    local claude_sid="qa7-claude-own-$$"
    local codex_sid="qa7-stray-codex-$$"

    rm -f "${state_dir}/.mmry-formation-${claude_sid}" "${state_dir}/.mmry-formation-${codex_sid}"

    # setup() exports CLAUDE_SESSION_ID for every test in this file, and on Claude Code
    # that is the FIRST variable in the precedence chain, so it has to go or it answers
    # instead of the one this test is about.
    run env -u MMRY_HOST -u CLAUDE_SESSION_ID \
        CLAUDE_CODE_SESSION_ID="$claude_sid" \
        CODEX_SESSION_ID="$codex_sid" \
        TMPDIR="$state_dir" \
        bash "${HANDLERS}/formation-state.sh" set 4242
    [ "$status" -eq 0 ]

    [[ -f "${state_dir}/.mmry-formation-${claude_sid}" ]] || {
        echo "the Claude Code session did not record state under its own id"
        return 1
    }
    [[ ! -f "${state_dir}/.mmry-formation-${codex_sid}" ]] || {
        echo "a stray CODEX_SESSION_ID displaced the Claude Code identity"
        return 1
    }
    rm -f "${state_dir}/.mmry-formation-${claude_sid}"
}
