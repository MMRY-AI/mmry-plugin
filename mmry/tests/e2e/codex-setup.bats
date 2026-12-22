#!/usr/bin/env bats
# codex-setup.bats — the installer, RUN, on both hosts (#31245 requirement 3).
#
# WHY THIS FILE EXISTS RATHER THAN MORE UNIT TESTS. The first attempt at covering this asserted
# against a helper that reproduced mmry-setup.sh's host-resolution preamble. That helper passed
# happily while the real script was broken, because a replica of the code under test is not the
# code under test. These tests execute mmry-setup.sh itself, through the same mocked
# device-authorization flow tests/e2e/setup-join.bats uses, and then look at where the credential
# file actually landed on disk.
#
# The defect they exist to prevent, found on 2026-09-15: session-init.sh copies this script into
# ~/.codex/mmry/setup/, docs/codex.md tells a Codex customer to run it from there with no
# arguments, and the script defaulted MMRY_HOST to "claude" before consulting the resolver. The one
# command a new Codex customer runs wrote the credential into a directory belonging to a product
# they may not even have installed.

load '../helpers/test-helper'
load '../helpers/mock-config'

setup() {
    setup_mock_curl
    export MMRY_NO_BROWSER=1
    export HOME="$TEST_TMPDIR/fakehome"
    mkdir -p "$HOME"

    # mmry-setup.sh resolves its jq from the vendored binaries rather than the machine's.
    export MMRY_JQ_VENDOR_DIR="$PLUGIN_ROOT/vendor/jq"

    # No real sleeping, and no real browser.
    local mock_dir="$TEST_TMPDIR/mock-bin"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$mock_dir/sleep"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$mock_dir/open"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$mock_dir/xdg-open"
    chmod +x "$mock_dir/sleep" "$mock_dir/open" "$mock_dir/xdg-open"

    # The environment must carry nothing that could answer the host question for the script.
    unset MMRY_HOST CODEX_HOME MMRY_CONFIG_FILE || true
}

# Stage the plugin exactly as session-init.sh does for one host, and return the setup script path.
_stage() {
    local state_dir="$1"
    mkdir -p "$state_dir/setup" "$state_dir/hooks-handlers"
    cp "$PLUGIN_ROOT/setup/mmry-setup.sh" "$state_dir/setup/"
    cp "$PLUGIN_ROOT"/hooks-handlers/*.sh "$state_dir/hooks-handlers/"
    cp -r "$PLUGIN_ROOT/vendor" "$state_dir/" 2>/dev/null || true
    printf '%s/setup/mmry-setup.sh' "$state_dir"
}

# ---------------------------------------------------------------------------------------------

@test "req3 codex: running the published command with NO arguments writes ~/.codex/mmry-config.json" {
    local script
    script="$(_stage "$HOME/.codex/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [ -f "$HOME/.codex/mmry-config.json" ]
}

@test "req3 codex: and it does NOT write a Claude credential as a side effect" {
    # The half that matters on a machine with both products: a Codex setup must not overwrite the
    # customer's existing Claude credential, nor invent one where there was none.
    local script
    script="$(_stage "$HOME/.codex/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [ ! -f "$HOME/.claude/mmry-config.json" ]
}

@test "req3 codex: it does not write Claude Code's settings.json either" {
    # That file is Claude Code's permission configuration. Editing it during a Codex install would
    # silently change an unrelated product's behaviour.
    local script
    script="$(_stage "$HOME/.codex/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [ ! -f "$HOME/.claude/settings.json" ]
}

@test "req4 control: the same command from a Claude install still writes ~/.claude/mmry-config.json" {
    # Without this control the three tests above are satisfied by any change that sends every host
    # to the Codex directory.
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [ -f "$HOME/.claude/mmry-config.json" ]
    [ ! -f "$HOME/.codex/mmry-config.json" ]
}

@test "req4 control: a Claude install still writes Claude Code's settings.json permissions" {
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [ -f "$HOME/.claude/settings.json" ]
    grep -q 'save-memory.sh' "$HOME/.claude/settings.json"
}

@test "codex: --host codex from a Claude-staged copy still targets the Codex directory" {
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host codex

    [ "$status" -eq 0 ]
    [ -f "$HOME/.codex/mmry-config.json" ]
}

@test "req3 codex: the closing instructions name Codex and do not tell the customer to type a command" {
    local script
    script="$(_stage "$HOME/.codex/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [[ "$output" == *"Restart Codex"* ]] || return 1
    [[ "$output" == *"Trust all and continue"* ]] || return 1
    [[ "$output" != *"/mmry:help"* ]]
}

@test "req4 control: a Claude install still closes by pointing at /mmry:help" {
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [[ "$output" == *"Restart Claude Code"* ]] || return 1
    [[ "$output" == *"/mmry:help"* ]]
}

# ---------------------------------------------------------------------------------------------
# THE CREDENTIAL-CHECK OPT-OUT LIVES FOR ONE LINE, NOT FOR THE WHOLE RUN (#31245 QA round 3)
#
# mmry-setup.sh has to be able to run before a credential exists - it is the program that creates
# one - so it turns off lib-jq.sh's refusal while it sources the resolver. Round 2 did that with
# `export`, which handed the override to every process the script spawns for the rest of the run,
# including the installers it calls at the end. An opt-out that outlives its reason is a hole
# nobody is looking at.
#
# This observes a REAL child process rather than reading the source: curl is spawned by the
# device-authorization flow, and the wrapper below records whether the variable reached it.
# ---------------------------------------------------------------------------------------------

@test "codex: the setup opt-out does not leak into the processes setup spawns" {
    local real_curl; real_curl="$(command -v curl)"
    local spy="$TEST_TMPDIR/spy-bin"
    mkdir -p "$spy"
    cat > "$spy/curl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\${MMRY_ALLOW_NO_CREDENTIAL:-<unset>}" >> "$TEST_TMPDIR/child-env.log"
exec "$real_curl" "\$@"
EOF
    chmod +x "$spy/curl"

    local script; script="$(_stage "$HOME/.codex/mmry")"
    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$spy:$PATH" \
        bash "$script"
    [ "$status" -eq 0 ]

    # The spy must actually have run, or this test proves nothing.
    [ -s "$TEST_TMPDIR/child-env.log" ] || { echo "no child process was observed"; return 1; }
    run grep -c '^1$' "$TEST_TMPDIR/child-env.log"
    [ "$output" -eq 0 ] || {
        echo "the credential-check opt-out was inherited by $output spawned process(es)"
        return 1
    }
}

# ---------------------------------------------------------------------------------------------
# --host IS VALIDATED, BECAUSE THE FALLBACK FOR AN UNRECOGNISED VALUE WAS ANOTHER PRODUCT'S
# ACCOUNT FILE (#31245 QA round 4).
#
# mmry_host() maps anything that is not exactly "codex" to "claude", and --host was handed
# straight to it. So the capitalisation a customer reading prose would naturally type wrote the
# Codex credential into ${HOME}/.claude/mmry-config.json and said nothing at all about it.
#
# These four assert the two halves separately: a case variant is HONOURED (it is unambiguous),
# and a value that is neither host is REFUSED rather than defaulted.

@test "codex: --host Codex - the capitalisation a customer types - targets the CODEX directory" {
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host Codex

    [ "$status" -eq 0 ]
    [ -f "$HOME/.codex/mmry-config.json" ]
}

@test "codex: and --host Codex writes NO credential into the other product's account file" {
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host Codex

    [ "$status" -eq 0 ]
    # THIS IS THE ASSERTION THE DEFECT FAILED. Before the fix this file existed and held the
    # credential the customer meant for Codex.
    [ ! -f "$HOME/.claude/mmry-config.json" ]
}

@test "codex: an unrecognised --host is REFUSED, not quietly resolved to claude" {
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host codx

    [ "$status" -eq 1 ]
    [[ "$output" == *"Unrecognised --host value: codx"* ]]
}

@test "codex: and a refused --host writes no credential anywhere at all" {
    local script
    script="$(_stage "$HOME/.claude/mmry")"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host codx

    [ ! -f "$HOME/.claude/mmry-config.json" ]
    [ ! -f "$HOME/.codex/mmry-config.json" ]
}

# ---------------------------------------------------------------------------------------------
# COMPANY SIGN-IN ON THE PASSWORD PATH (#36147).
#
# The login route refuses a password for some accounts with HTTP 401 and the code
# company_sign_in_required. Setup then prints one sentence and writes nothing, on Codex as on
# Claude Code. The code decides it: a 401 without the code is still a wrong email or password.

COMPANY_SIGN_IN_LINE="Run setup again without --email and --password. In your browser, log in with your company's Google or Microsoft account."

# Make the mocked login route answer HTTP $1 with body $2 (the files helpers/mock-curl.sh reads).
_mock_login() {
    echo "$1" > "$TEST_TMPDIR/mock-override-login-code"
    echo "$2" > "$TEST_TMPDIR/mock-override-login-body"
}

@test "#36147 codex: a login refused for company sign-in prints the browser sentence exactly and writes nothing" {
    local script
    script="$(_stage "$HOME/.codex/mmry")"
    _mock_login 401 "{\"error\":\"Use your company's Google or Microsoft account to log in.\",\"code\":\"company_sign_in_required\"}"

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host codex --email "user@testcorp.com" --password "SecurePass1!" \
        --api-url "http://localhost:5291"

    [ "$status" -ne 0 ]
    # The sentence is a whole line of the output, with nothing before or after it.
    printf '%s\n' "$output" | grep -Fxq -- "$COMPANY_SIGN_IN_LINE"
    [[ "$output" != *"Invalid email or password"* ]] || return 1
    [[ "$output" != *"Login failed"* ]] || return 1
    [ ! -e "$HOME/.codex/mmry-config.json" ]
    [ ! -e "$HOME/.claude/mmry-config.json" ]
    [ ! -e "$HOME/.claude/settings.json" ]
    # The login was asked, and nothing after it: no key request, no browser authorization.
    grep -q 'POST.*auth/login' "$TEST_TMPDIR/curl-log.txt"
    if grep -q -e 'auth/apikey' -e 'auth/device' "$TEST_TMPDIR/curl-log.txt"; then return 1; fi
}

@test "#36147 codex: a 401 without the code still prints the wrong-password message and writes nothing" {
    local script
    script="$(_stage "$HOME/.codex/mmry")"
    _mock_login 401 '{"error":"Invalid email or password."}'

    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host codex --email "wrong@testcorp.com" --password "WrongPass1!" \
        --api-url "http://localhost:5291"

    [ "$status" -eq 1 ]
    printf '%s\n' "$output" | grep -Fxq -- "Error: Invalid email or password."
    [[ "$output" != *"$COMPANY_SIGN_IN_LINE"* ]] || return 1
    [ ! -e "$HOME/.codex/mmry-config.json" ]
    [ ! -e "$HOME/.claude/mmry-config.json" ]
}

# ---------------------------------------------------------------------------------------------
# THE CREDENTIAL FILE IS NOT WORLD-READABLE (#31245 QA round 4).
#
# mmry-config.json holds a long-lived API key that can read and write every memory on the
# account. It was created with whatever umask the caller happened to have - commonly 022, which
# is world-readable - and nothing ever narrowed it.
#
# TWO TESTS, BECAUSE ONE OF THEM CANNOT RUN EVERYWHERE AND SAYING SO IS THE POINT. Git Bash on
# Windows does not implement POSIX modes: chmod 600 there is a no-op and stat reports 644
# regardless, which was confirmed on this machine before these were written. So the mode is
# asserted where it is observable and SKIPPED where it is not, and the ORDER - private before
# the secret is written - is asserted from the source, where it is checkable everywhere.

@test "codex: the credential file is created private BEFORE the key is written into it" {
    # A SOURCE-ORDER CHECK, deliberately. Setting the mode after writing leaves a window in
    # which the key is on disk world-readable, and a window is all a credential leak needs.
    # This is checkable on every platform; the mode itself is not.
    local f="$PLUGIN_ROOT/setup/mmry-setup.sh"
    local create_line chmod_line write_line
    # The three steps, in the order they must happen: create empty, narrow the mode, THEN write
    # the key. Anchored on the jq invocation rather than on a redirect, because the empty-file
    # creation is a redirect to the same path and would otherwise match first.
    create_line="$(grep -n ': > "$CONFIG_FILE"' "$f" | head -1 | cut -d: -f1)"
    chmod_line="$(grep -n 'chmod 600 "$CONFIG_FILE"' "$f" | head -1 | cut -d: -f1)"
    write_line="$(grep -n 'MMRY_JQ" -n --arg url' "$f" | head -1 | cut -d: -f1)"

    # SAMPLE SIZE: an extraction that found nothing must fail, not compare empty strings.
    [[ "$create_line" =~ ^[0-9]+$ ]] || return 1
    [[ "$chmod_line" =~ ^[0-9]+$ ]] || return 1
    [[ "$write_line" =~ ^[0-9]+$ ]] || return 1
    (( create_line < chmod_line )) || return 1
    (( chmod_line < write_line ))
}

@test "codex: and the written credential really is mode 600 where the platform has modes" {
    # Establish that this filesystem honours modes AT ALL before asserting anything about them.
    # Without this the test passes vacuously on Windows, reporting success for a guarantee the
    # platform never provided.
    local probe="$TEST_TMPDIR/modeprobe"
    : > "$probe"
    chmod 600 "$probe"
    local probemode
    probemode="$(stat -c %a "$probe" 2>/dev/null || stat -f %Lp "$probe" 2>/dev/null)"
    [[ "$probemode" == "600" ]] || skip "this filesystem does not implement POSIX modes (probe reported ${probemode:-unknown})"

    local script
    script="$(_stage "$HOME/.codex/mmry")"
    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script"

    [ "$status" -eq 0 ]
    [ -f "$HOME/.codex/mmry-config.json" ]
    local mode
    mode="$(stat -c %a "$HOME/.codex/mmry-config.json" 2>/dev/null || stat -f %Lp "$HOME/.codex/mmry-config.json" 2>/dev/null)"
    [[ "$mode" == "600" ]]
}

# ---------------------------------------------------------------------------------------------
# J-010@codex: THE DEVICE FLOW'S REFUSALS, CODEX READY AFTER SETUP, AND APPROVAL AFTER A GOOGLE OR
# MICROSOFT SIGN-IN (#36145, LD 144; cases from v1.44/spans/j010-spec-coverage-seat2.md).
# ---------------------------------------------------------------------------------------------

# Setup for Codex, from the copy session-init.sh stages under ~/.codex, with --host codex.
_j010_codex_setup() {
    local script; script="$(_stage "$HOME/.codex/mmry")"
    run env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE -u MMRY_API_URL -u MMRY_API_KEY HOME="$HOME" \
        MMRY_NO_BROWSER=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH" \
        bash "$script" --host codex "$@"
}

# Per-endpoint mock answers (the files helpers/mock-curl.sh reads).
_j010_mock() {
    echo "$2" > "$TEST_TMPDIR/mock-override-$1-code"
    echo "$3" > "$TEST_TMPDIR/mock-override-$1-body"
}

# A refusal writes no credential for either product.
_j010_nothing_written() {
    [[ ! -e "$HOME/.codex/mmry-config.json" ]] || { echo "a Codex credential was written"; return 1; }
    [[ ! -e "$HOME/.claude/mmry-config.json" ]] || { echo "a Claude credential was written"; return 1; }
}

# Case 3, mirroring setup-join's device-auth refusals (the code request failed, expired, the status
# check failed, always pending, authorized with no key) under --host codex.
@test "J-010 codex case 3: a failed device-code request is refused and writes no ~/.codex/mmry-config.json" {
    _j010_mock device 500 '{"error":"Internal server error"}'
    _j010_codex_setup --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]] || return 1
    [[ "$output" == *"Could not start device authorization"* ]] || { echo "$output"; return 1; }
    _j010_nothing_written || return 1
}

@test "J-010 codex case 3: an expired code is refused and writes no ~/.codex/mmry-config.json" {
    _j010_mock device-status 200 '{"status":"expired","apiKey":null}'
    _j010_codex_setup --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]] || return 1
    [[ "$output" == *"Device code expired"* ]] || { echo "$output"; return 1; }
    _j010_nothing_written || return 1
}

@test "J-010 codex case 3: a failed status check is refused and writes no ~/.codex/mmry-config.json" {
    _j010_mock device-status 500 '{"error":"Server error"}'
    _j010_codex_setup --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]] || return 1
    [[ "$output" == *"Status check failed"* ]] || { echo "$output"; return 1; }
    _j010_nothing_written || return 1
}

@test "J-010 codex case 3: a code that stays pending times out and writes no ~/.codex/mmry-config.json" {
    _j010_mock device 200 '{"deviceCode":"TIMEOUT-TEST","verificationUrl":"https://mmryai.com/authorize","expiresIn":4,"interval":2}'
    _j010_mock device-status 200 '{"status":"pending","apiKey":null}'
    _j010_codex_setup --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]] || return 1
    [[ "$output" == *"Authorization timed out"* ]] || { echo "$output"; return 1; }
    _j010_nothing_written || return 1
}

@test "J-010 codex case 3: authorized with no key is refused and writes no ~/.codex/mmry-config.json" {
    # Both spellings: no field (setup-join's test), and the explicit null the API writes when the key
    # was already collected (AuthService.cs line 231; Program.cs sets no null-ignore condition).
    local body
    for body in '{"status":"authorized"}' '{"status":"authorized","apiKey":null}'; do
        rm -f "$HOME/.codex/mmry-config.json" "$HOME/.claude/mmry-config.json"
        _j010_mock device-status 200 "$body"
        _j010_codex_setup --api-url "http://localhost:5291"
        [[ "$status" -ne 0 ]] || { echo "$body: $output"; return 1; }
        [[ "$output" == *"Authorization succeeded but no API key returned"* ]] || { echo "$body: $output"; return 1; }
        _j010_nothing_written || return 1
    done
}

# Case 2 on Codex. A Codex host with no MMRY credential: the first session start offers setup, in the
# hook's JSON additionalContext, and loads nothing. On Codex the offer comes from session-start.sh's
# "THIS HOST HAS NO CREDENTIAL" gate (the _mmry_emit_setup_message call before the client is sourced),
# not from the later empty-MMRY_API_KEY check, which Codex never reaches. The sentence is read from
# setup_msg, not typed here.
@test "J-010 codex case 2: before setup, the first Codex session offers setup and loads nothing" {
    local handlers="$HOME/.codex/mmry/hooks-handlers"
    _stage "$HOME/.codex/mmry" > /dev/null
    [[ ! -e "$HOME/.codex/mmry-config.json" ]] || return 1
    [[ ! -e "$HOME/.claude/mmry-config.json" ]] || return 1
    local clean=(env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE -u MMRY_API_URL -u MMRY_API_KEY
        -u MMRY_AUTH_METHOD -u CLAUDE_PLUGIN_ROOT -u CLAUDE_SESSION_ID HOME="$HOME"
        MMRY_NO_SELF_UPDATE=1 MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH")
    printf '{"session_id":"j010-codex-before","hook_event_name":"SessionStart","source":"startup","cwd":"%s"}' \
        "$TEST_TMPDIR" > "$TEST_TMPDIR/j010-codex-payload.json"
    run "${clean[@]}" sh "$handlers/codex-hook.sh" session-start < "$TEST_TMPDIR/j010-codex-payload.json"
    [[ "$status" -eq 0 ]] || return 1
    local ctx first_sentence
    ctx="$(printf '%s\n' "$output" | grep '^{' | tail -1 | jq -r '.hookSpecificOutput.additionalContext // empty')"
    first_sentence="$(sed -n 's/^    setup_msg="\([^.]*\.\).*/\1/p' "$PLUGIN_ROOT/hooks-handlers/session-start.sh" | head -1)"
    [[ -n "$first_sentence" ]] || { echo "no setup_msg sentence read from session-start.sh"; return 1; }
    [[ "$ctx" == *"$first_sentence"* ]] || { echo "$output"; return 1; }
    [[ "$ctx" == *"bash ~/.codex/mmry/setup/mmry-setup.sh"* ]] || { echo "$ctx"; return 1; }
    [[ "$ctx" == *"Restart Codex"* ]] || { echo "$ctx"; return 1; }
    [[ "$ctx" != *"MMRY AI loaded"* ]] || return 1
    if [[ -f "$TEST_TMPDIR/curl-log.txt" ]] && grep -q 'memories/startup' "$TEST_TMPDIR/curl-log.txt"; then return 1; fi
    [[ ! -e "$HOME/.claude/mmry-config.json" ]] || return 1
}

# Case 4. The tools Codex is offered, read from mcp-server.sh's own list rather than a number written
# here: the assignment is evaluated in a child bash, so the shell quoting inside it is honoured.
_j010_expected_tools() {
    bash -c "$(sed -n "/^MMRY_MCP_TOOLS='\[/,/^\]'\$/p" "$PLUGIN_ROOT/hooks-handlers/mcp-server.sh")"'
printf "%s" "$MMRY_MCP_TOOLS"' | jq -c '[.[].name] | sort'
}

@test "J-010 codex case 4: after setup, the Codex session start loads memories from the Codex credential, and Codex is offered every MMRY tool" {
    _j010_codex_setup --api-url "http://j010-codex-ready:5291"
    [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
    [[ -f "$HOME/.codex/mmry-config.json" ]] || return 1
    [[ ! -e "$HOME/.claude/mmry-config.json" ]] || return 1
    local handlers="$HOME/.codex/mmry/hooks-handlers"
    local clean=(env -u MMRY_HOST -u CODEX_HOME -u MMRY_CONFIG_FILE -u MMRY_API_URL -u MMRY_API_KEY
        -u MMRY_AUTH_METHOD -u CLAUDE_PLUGIN_ROOT -u CLAUDE_SESSION_ID HOME="$HOME"
        MMRY_JQ_VENDOR_DIR="$MMRY_JQ_VENDOR_DIR" PATH="$PATH")

    # The session start, through the Codex hook entry point (codex-hook.sh, started by sh as
    # hooks/codex-hooks.json starts it), with the payload Codex gives it.
    printf '{"session_id":"j010-codex-1","hook_event_name":"SessionStart","source":"startup","cwd":"%s"}' \
        "$TEST_TMPDIR" > "$TEST_TMPDIR/j010-codex-payload.json"
    run "${clean[@]}" sh "$handlers/codex-hook.sh" session-start < "$TEST_TMPDIR/j010-codex-payload.json"
    [[ "$status" -eq 0 ]] || return 1
    local ctx
    ctx="$(printf '%s\n' "$output" | grep '^{' | tail -1 | jq -r '.hookSpecificOutput.additionalContext // empty')"
    [[ "$ctx" == *"MMRY AI loaded 1 memories. Read them now: "* ]] || { echo "$output"; return 1; }
    [[ "$ctx" != *"needs to be set up"* ]] || return 1
    # Asked of the server written into the Codex credential, so that is the file the start read.
    grep -q '^GET http://j010-codex-ready:5291/api/memories/startup' "$TEST_TMPDIR/curl-log.txt" || return 1

    # The MCP server Codex starts (mcp/mmry-mcp hands over to codex-hook.sh mcp-server): its tool list,
    # and its memory_load tool, which is the session start run for this conversation.
    local expected served loaded
    expected="$(_j010_expected_tools)"
    [[ "$(jq 'length' <<< "$expected")" -gt 0 ]] || { echo "no tools read from mcp-server.sh"; return 1; }
    # The server stops a handler that outlives MMRY_MCP_HANDLER_TIMEOUT with a watcher that sleeps.
    # This spec's sleep is a no-op (setup's polling), which would stop memory_load the moment it
    # began, so the server gets the real sleep, each one's pid recorded and stopped at the end.
    mkdir -p "$TEST_TMPDIR/mcp-bin"
    printf '#!/bin/sh\necho $$ >> "%s/j010-sleep-pids"\nexec /bin/sleep "$@"\n' "$TEST_TMPDIR" > "$TEST_TMPDIR/mcp-bin/sleep"
    chmod +x "$TEST_TMPDIR/mcp-bin/sleep"
    run "${clean[@]}" PATH="$TEST_TMPDIR/mcp-bin:$PATH" MMRY_MCP_HANDLER_TIMEOUT=30 \
        sh "$handlers/codex-hook.sh" mcp-server <<'MCP'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"codex","version":"test"}}}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"memory_load","arguments":{},"_meta":{"sessionId":"j010-codex-2"}}}
MCP
    local p
    for p in $(cat "$TEST_TMPDIR/j010-sleep-pids" 2>/dev/null); do kill "$p" 2>/dev/null || true; done
    [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
    served="$(printf '%s\n' "$output" | jq -c 'select(.id == 2) | [.result.tools[].name] | sort')"
    [[ "$served" == "$expected" ]] || { echo "served:   $served"; echo "expected: $expected"; return 1; }
    loaded="$(printf '%s\n' "$output" | jq -r 'select(.id == 3) | .result.content[0].text // empty')"
    # A reload asks for the "reload" moment, for which the mock's one Foundation memory is not chosen,
    # so the count is the account's, not asserted here. What matters: it loaded, with no setup offered,
    # from the server in the Codex credential (a second startup request, after the session start's).
    [[ "$loaded" =~ MMRY\ AI\ loaded\ [0-9]+\ memories\.\ Read\ them\ now:\  ]] || { echo "$output"; return 1; }
    [[ "$loaded" != *"needs to be set up"* ]] || return 1
    [[ "$(printf '%s\n' "$output" | jq -r 'select(.id == 3) | .result.isError')" == "false" ]] || return 1
    [[ "$(grep -c '^GET http://j010-codex-ready:5291/api/memories/startup' "$TEST_TMPDIR/curl-log.txt")" -ge 2 ]] || return 1
}

# Case 5 on Codex. See setup-join.bats for the API's answer and the lines it is read from: the
# authorized answer has no provider-specific field, so the test varies what the API does vary (the
# key, and the pending answers while the approver signs in at Google or Microsoft).
J010_KEY_PASSWORD="5d41402abc4b2a76b9719d911017c592aa6f1c3c1bce4a9e9f6b3e1d0a2c4e60"
J010_KEY_GOOGLE="9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
J010_KEY_MICROSOFT="e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

@test "J-010 codex case 5: a code approved after a Google or Microsoft sign-in stores that approver's key in ~/.codex, and setup is indifferent to how they signed in" {
    local approver key shape first_shape=""
    for approver in password google microsoft; do
        case "$approver" in
            password) key="$J010_KEY_PASSWORD" ;;
            google) key="$J010_KEY_GOOGLE" ;;
            microsoft) key="$J010_KEY_MICROSOFT" ;;
        esac
        rm -f "$HOME/.codex/mmry-config.json" "$TEST_TMPDIR/mock-device-status-answers.served"
        {
            printf '200 {"status":"pending","apiKey":null}\n'
            printf '200 {"status":"pending","apiKey":null}\n'
            printf '200 {"status":"authorized","apiKey":"%s"}\n' "$key"
        } > "$TEST_TMPDIR/mock-device-status-answers"

        _j010_codex_setup --api-url "http://localhost:5291"
        [[ "$status" -eq 0 ]] || { echo "$approver: $output"; return 1; }
        [[ "$(cat "$TEST_TMPDIR/mock-device-status-answers.served" 2>/dev/null)" == "3" ]] || { echo "$approver: polls served: $(cat "$TEST_TMPDIR/mock-device-status-answers.served" 2>/dev/null)"; return 1; }
        [[ "$(jq -r '.apiKey' "$HOME/.codex/mmry-config.json")" == "$key" ]] || { echo "$approver: stored $(jq -r '.apiKey' "$HOME/.codex/mmry-config.json")"; return 1; }
        shape="$(jq -S -c 'del(.apiKey)' "$HOME/.codex/mmry-config.json")"
        [[ "$shape" == '{"apiUrl":"http://localhost:5291","authMethod":"apikey"}' ]] || { echo "$approver: $shape"; return 1; }
        [[ -z "$first_shape" || "$shape" == "$first_shape" ]] || return 1
        first_shape="$shape"
        [[ ! -e "$HOME/.claude/mmry-config.json" ]] || return 1
    done
}
