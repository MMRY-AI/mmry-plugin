#!/usr/bin/env bats
# setup-join.bats — End-to-end tests for joining an existing organization.
# Tests both device authorization (default) and credential fallback paths.

load '../helpers/test-helper'
load '../helpers/mock-config'

SETUP_SCRIPT=""

setup() {
    setup_mock_curl

    # Never launch a real browser from a test run. curl is mocked, but open_browser
    # is not: without this the device-auth tests opened real tabs against the live
    # authorize page. mmry-setup.sh honors MMRY_NO_BROWSER and falls back to telling
    # the user to open the URL themselves.
    export MMRY_NO_BROWSER=1

    # Isolate HOME so setup doesn't touch real config
    export HOME="$TEST_TMPDIR/fakehome"
    mkdir -p "$HOME/.claude"

    # Copy setup script to a marketplace-like path so it skips install.sh
    # (the script checks if its path contains /.claude/mmry/)
    mkdir -p "$HOME/.claude/mmry/setup"
    cp "$PLUGIN_ROOT/setup/mmry-setup.sh" "$HOME/.claude/mmry/setup/"
    chmod +x "$HOME/.claude/mmry/setup/mmry-setup.sh"
    SETUP_SCRIPT="$HOME/.claude/mmry/setup/mmry-setup.sh"

    # mmry-setup.sh resolves jq via hooks-handlers/lib-jq.sh (#30624) and its host via
    # hooks-handlers/lib-host.sh (#31245); mirror both into the isolated plugin and point the
    # resolver at the real vendored jq binaries.
    #
    # WHY THIS LIST IS ITSELF CHECKED. The tree here is a curated copy, not the whole plugin, so a
    # new dependency in mmry-setup.sh is invisible to it until the script dies on a missing file.
    # That is precisely what happened when lib-host.sh was introduced: all 31 tests in this file
    # failed at once with "No such file or directory". structural/codex-manifest.bats asserts that
    # every hooks-handlers library mmry-setup.sh sources is copied here, so the next addition fails
    # on a sentence that explains itself rather than on a path.
    mkdir -p "$HOME/.claude/mmry/hooks-handlers"
    cp "$PLUGIN_ROOT/hooks-handlers/lib-jq.sh" "$HOME/.claude/mmry/hooks-handlers/"
    cp "$PLUGIN_ROOT/hooks-handlers/lib-host.sh" "$HOME/.claude/mmry/hooks-handlers/"
    export MMRY_JQ_VENDOR_DIR="$PLUGIN_ROOT/vendor/jq"

    # Mock sleep (no-op) to prevent polling delays in device auth tests
    local mock_dir="$TEST_TMPDIR/mock-bin"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$mock_dir/sleep"
    chmod +x "$mock_dir/sleep"

    # Mock browser openers (no-op) to prevent actual browser opening
    printf '#!/usr/bin/env bash\nexit 0\n' > "$mock_dir/open"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$mock_dir/xdg-open"
    chmod +x "$mock_dir/open" "$mock_dir/xdg-open"
}

# Helper to set per-endpoint mock overrides
_mock_endpoint() {
    local endpoint="$1" code="$2" body="${3:-}"
    echo "$code" > "$TEST_TMPDIR/mock-override-${endpoint}-code"
    echo "$body" > "$TEST_TMPDIR/mock-override-${endpoint}-body"
}

# ══════════════════════════════════════════════
# Device Authorization (default join path)
# ══════════════════════════════════════════════

@test "join: device auth succeeds with --join only" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Authorized!"* ]]
    [[ "$output" == *"You're all set"* ]]
}

@test "join: device auth creates config with poll API key" {
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291" 2>&1

    local config="$HOME/.claude/mmry-config.json"
    [[ -f "$config" ]]
    grep -q '"apiKey"' "$config"
    grep -q 'mock-device-auth-key-xyz789' "$config"
}

@test "join: device auth calls correct endpoints" {
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291" 2>&1

    grep -q 'POST.*auth/device' "$TEST_TMPDIR/curl-log.txt"
    grep -q 'GET.*auth/device/.*/status' "$TEST_TMPDIR/curl-log.txt"
    # Should NOT call login or register
    ! grep -q 'auth/login' "$TEST_TMPDIR/curl-log.txt"
    ! grep -q 'auth/register' "$TEST_TMPDIR/curl-log.txt"
}

@test "join: device auth shows browser URL" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291"
    [[ "$output" == *"mmryai.com/authorize?code=TESTCODE"* ]]
}

@test "join: device auth does not call apikey endpoint" {
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291" 2>&1

    ! grep -q 'auth/apikey' "$TEST_TMPDIR/curl-log.txt"
}

@test "join: device auth config has correct API URL" {
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291" 2>&1

    local config="$HOME/.claude/mmry-config.json"
    grep -q 'localhost:5291' "$config"
}

@test "join: device auth config has authMethod = apikey" {
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291" 2>&1

    local config="$HOME/.claude/mmry-config.json"
    grep -q '"authMethod"' "$config"
    grep -q 'apikey' "$config"
}

@test "join: device auth fails when device code request fails" {
    _mock_endpoint "device" "500" '{"error":"Internal server error"}'
    run bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Could not start device authorization"* ]]
}

@test "join: device auth fails when code expires" {
    _mock_endpoint "device-status" "200" '{"status":"expired"}'
    run bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Device code expired"* ]]
}

@test "join: device auth fails when status check returns error" {
    _mock_endpoint "device-status" "500" '{"error":"Server error"}'
    run bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Status check failed"* ]]
}

@test "join: partial credentials (email only) falls back to device auth" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Both --email and --password are required"* ]]
    [[ "$output" == *"Authorized!"* ]]
}

@test "join: partial credentials (password only) falls back to device auth" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Both --email and --password are required"* ]]
    [[ "$output" == *"Authorized!"* ]]
}

# ══════════════════════════════════════════════
# Credential Fallback (--email + --password)
# ══════════════════════════════════════════════

@test "join: credential fallback succeeds with email and password" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Logged in successfully"* ]]
    [[ "$output" == *"API key generated"* ]]
    [[ "$output" == *"You're all set"* ]]
}

@test "join: credential fallback creates config file with API key" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291" 2>&1

    local config="$HOME/.claude/mmry-config.json"
    [[ -f "$config" ]]
    grep -q '"apiKey"' "$config"
    grep -q 'mock-generated-key-abc123' "$config"
}

@test "join: credential fallback config has correct API URL" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291" 2>&1

    local config="$HOME/.claude/mmry-config.json"
    grep -q 'localhost:5291' "$config"
}

@test "join: credential fallback config has authMethod = apikey" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291" 2>&1

    local config="$HOME/.claude/mmry-config.json"
    grep -q '"authMethod"' "$config"
    grep -q 'apikey' "$config"
}

@test "join: credential fallback creates settings.json with script permissions" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291" 2>&1

    local settings="$HOME/.claude/settings.json"
    [[ -f "$settings" ]]
    grep -q 'save-memory.sh' "$settings"
    grep -q 'deactivate-memory.sh' "$settings"
    grep -q 'search-memories.sh' "$settings"
    grep -q 'mmry-client.sh' "$settings"
}

@test "32640 req2: setup writes no permission for the two removed handlers" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291" 2>&1

    local settings="$HOME/.claude/settings.json" n
    grep -q 'save-memory.sh' "$settings"
    for n in "rein""force-memory.sh" "li""nk-memories.sh"; do
        ! grep -q "$n" "$settings" || { echo "setup wrote a permission for $n"; return 1; }
    done
}

@test "join: credential fallback calls login API then apikey API" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291" 2>&1

    grep -q 'POST.*auth/login' "$TEST_TMPDIR/curl-log.txt"
    grep -q 'POST.*auth/apikey' "$TEST_TMPDIR/curl-log.txt"
    # Should NOT call register or device
    ! grep -q 'auth/register' "$TEST_TMPDIR/curl-log.txt"
    ! grep -q 'auth/device' "$TEST_TMPDIR/curl-log.txt"
}

@test "join: credential fallback login is called before apikey generation" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291" 2>&1

    local login_line
    login_line="$(grep -n 'auth/login' "$TEST_TMPDIR/curl-log.txt" | head -1 | cut -d: -f1)"
    local apikey_line
    apikey_line="$(grep -n 'auth/apikey' "$TEST_TMPDIR/curl-log.txt" | head -1 | cut -d: -f1)"
    (( login_line < apikey_line ))
}

@test "join: credential fallback fails on invalid credentials (401)" {
    _mock_endpoint "login" "401" '{"error":"Invalid credentials"}'
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "wrong@testcorp.com" \
        --password "WrongPass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Invalid email or password"* ]]
}

# ── Company sign-in (#36147) ──
# The login route refuses a password for some accounts with HTTP 401 and the code
# company_sign_in_required. Setup then prints one sentence, the same on every run, and writes
# nothing. The code decides it: a 401 without the code is still a wrong email or password.
COMPANY_SIGN_IN_LINE="Run setup again without --email and --password. In your browser, log in with your company's Google or Microsoft account."
COMPANY_SIGN_IN_HELP="For company sign-in, omit --email and --password and log in through your browser."
COMPANY_SIGN_IN_BODY="{\"error\":\"Use your company's Google or Microsoft account to log in.\",\"code\":\"company_sign_in_required\"}"

@test "#36147 join: a login refused for company sign-in prints the browser sentence exactly and exits non-zero" {
    _mock_endpoint "login" "401" "$COMPANY_SIGN_IN_BODY"
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]] || return 1
    # The sentence is a whole line of the output, with nothing before or after it.
    printf '%s\n' "$output" | grep -Fxq -- "$COMPANY_SIGN_IN_LINE"
    [[ "$output" != *"Invalid email or password"* ]] || return 1
    [[ "$output" != *"Login failed"* ]] || return 1
    [[ "$output" != *"Logged in successfully"* ]]
}

@test "#36147 join: a login refused for company sign-in writes no config, key or settings file" {
    _mock_endpoint "login" "401" "$COMPANY_SIGN_IN_BODY"
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]] || return 1
    [[ ! -e "$HOME/.claude/mmry-config.json" ]] || return 1
    [[ ! -e "$HOME/.claude/settings.json" ]] || return 1
    [[ ! -e "$HOME/.codex/mmry-config.json" ]] || return 1
    # The login was asked once, and nothing after it: no key request, no browser authorization.
    grep -q 'POST.*auth/login' "$TEST_TMPDIR/curl-log.txt"
    if grep -q -e 'auth/apikey' -e 'auth/device' "$TEST_TMPDIR/curl-log.txt"; then return 1; fi
}

@test "#36147 join: a 401 without the code still prints the wrong-password message, whatever its sentence says" {
    # The company sentence with no code: the code decides, never the English text.
    _mock_endpoint "login" "401" "{\"error\":\"Use your company's Google or Microsoft account to log in.\"}"
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "wrong@testcorp.com" \
        --password "WrongPass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 1 ]] || return 1
    printf '%s\n' "$output" | grep -Fxq -- "Error: Invalid email or password."
    [[ "$output" != *"$COMPANY_SIGN_IN_LINE"* ]] || return 1
    [[ ! -e "$HOME/.claude/mmry-config.json" ]]
}

@test "#36147 join: a 401 carrying another code still prints the wrong-password message" {
    _mock_endpoint "login" "401" '{"error":"Invalid credentials","code":"invalid_credentials"}'
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "wrong@testcorp.com" \
        --password "WrongPass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 1 ]] || return 1
    printf '%s\n' "$output" | grep -Fxq -- "Error: Invalid email or password."
    [[ "$output" != *"$COMPANY_SIGN_IN_LINE"* ]]
}

@test "#36147 join: a 401 whose body is not JSON still prints the wrong-password message" {
    # Reading the code must never be what stops the script: an empty or HTML answer has no code.
    _mock_endpoint "login" "401" '<html>Unauthorized</html>'
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "wrong@testcorp.com" \
        --password "WrongPass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 1 ]] || return 1
    printf '%s\n' "$output" | grep -Fxq -- "Error: Invalid email or password."
    [[ "$output" != *"$COMPANY_SIGN_IN_LINE"* ]]
}

@test "#36147 setup: --help says how to set up with company sign-in, beside the password options" {
    run bash "$SETUP_SCRIPT" --help
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *"$COMPANY_SIGN_IN_HELP"* ]] || return 1
    # Beside the options it is about: the line straight after the --email and --password usage line.
    local after
    after="$(printf '%s\n' "$output" | grep -A1 -F -- '--email EMAIL --password PASS' | tail -1)"
    [[ "$after" == *"$COMPANY_SIGN_IN_HELP" ]]
}

@test "join: credential fallback fails on server error (500)" {
    _mock_endpoint "login" "500" '{"error":"Internal server error"}'
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Login failed"* ]]
}

@test "join: credential fallback fails when API key generation fails" {
    _mock_endpoint "apikey" "500" '{"error":"Could not generate key"}'
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"API key generation failed"* ]]
}

@test "join: does NOT show first-session guidance" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$output" != *"first session"* ]]
}

# ══════════════════════════════════════════════
# Edge Cases
# ══════════════════════════════════════════════

@test "join: credential fallback handles special characters in email" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user+test@test-corp.com" \
        --password "SecurePass1!" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 0 ]]
    grep -q 'POST.*auth/login' "$TEST_TMPDIR/curl-log.txt"
}

@test "join: credential fallback handles special characters in password" {
    run bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password 'P@$$w0rd!#%^&*' \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 0 ]]
}

@test "join: custom --api-url is used in device auth API calls" {
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://custom-server:9999" 2>&1

    grep -q 'custom-server:9999' "$TEST_TMPDIR/curl-log.txt"
}

@test "join: custom --api-url is used in credential fallback API calls" {
    bash "$SETUP_SCRIPT" \
        --join \
        --email "user@testcorp.com" \
        --password "SecurePass1!" \
        --api-url "http://custom-server:9999" 2>&1

    grep -q 'custom-server:9999' "$TEST_TMPDIR/curl-log.txt"
}

@test "join: config file written to ~/.claude/mmry-config.json" {
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://localhost:5291" 2>&1

    [[ -f "$HOME/.claude/mmry-config.json" ]]
}

@test "setup: device auth works without --join flag" {
    run bash "$SETUP_SCRIPT" \
        --api-url "http://localhost:5291"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Authorized!"* ]]
    [[ "$output" == *"You're all set"* ]]
    grep -q 'POST.*auth/device' "$TEST_TMPDIR/curl-log.txt"
}

@test "setup: --help does not mention register or organization creation" {
    run bash "$SETUP_SCRIPT" --help
    [[ "$status" -eq 0 ]]
    [[ "$output" != *"Register"* ]]
    [[ "$output" != *"new org"* ]]
    [[ "$output" != *"--name"* ]]
    [[ "$output" != *"--first-name"* ]]
    [[ "$output" != *"--last-name"* ]]
}

@test "setup: device auth times out when server always returns pending" {
    # Return a short expiresIn (4 seconds) with interval of 2 so it loops twice then times out
    _mock_endpoint "device" "200" '{"deviceCode":"TIMEOUT-TEST","verificationUrl":"https://mmryai.com/authorize","expiresIn":4,"interval":2}'
    _mock_endpoint "device-status" "200" '{"status":"pending"}'
    run bash "$SETUP_SCRIPT" \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Authorization timed out"* ]]
}

@test "setup: device auth fails when authorized but no API key returned" {
    _mock_endpoint "device-status" "200" '{"status":"authorized"}'
    run bash "$SETUP_SCRIPT" \
        --api-url "http://localhost:5291"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Authorization succeeded but no API key returned"* ]]
}

@test "join: re-running setup overwrites previous config" {
    # First setup (device auth)
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://server-one:5291" 2>&1

    # Second setup with different URL
    bash "$SETUP_SCRIPT" \
        --join \
        --api-url "http://server-two:5291" 2>&1

    local config="$HOME/.claude/mmry-config.json"
    grep -q 'server-two' "$config"
    ! grep -q 'server-one' "$config"
}

# ══════════════════════════════════════════════
# J-010@claude-code: the session before and after setup, and approval after a Google or
# Microsoft sign-in (#36145, LD 144; cases from v1.44/spans/j010-spec-coverage-seat2.md)
# ══════════════════════════════════════════════

# The hook payload Claude Code gives SessionStart, in a file, for a session started in $TEST_TMPDIR.
_j010_payload() {
    printf '{"session_id":"%s","hook_event_name":"SessionStart","source":"startup","cwd":"%s"}' \
        "$1" "$TEST_TMPDIR" > "$TEST_TMPDIR/j010-payload.json"
}

# The Claude Code session start, run from the handlers installed beside the setup script (where
# session-init.sh puts them), with nothing in the environment that could stand in for the config
# setup wrote. Sets $output and $status; J010_CONTEXT is the additionalContext the model is given.
_j010_claude_session_start() {
    cp -R "$PLUGIN_ROOT/hooks-handlers/." "$HOME/.claude/mmry/hooks-handlers/"
    _j010_payload "$1"
    run env -u MMRY_CONFIG_FILE -u MMRY_API_URL -u MMRY_API_KEY -u MMRY_AUTH_METHOD \
        -u MMRY_HOST -u CODEX_HOME -u CLAUDE_PLUGIN_ROOT \
        HOME="$HOME" CLAUDE_SESSION_ID="$1" MMRY_NO_SELF_UPDATE=1 \
        bash "$HOME/.claude/mmry/hooks-handlers/session-start.sh" < "$TEST_TMPDIR/j010-payload.json"
    J010_CONTEXT="$(printf '%s\n' "$output" | grep '^{' | tail -1 | jq -r '.hookSpecificOutput.additionalContext // empty')"
}

@test "J-010 claude case 1: after setup, the next session loads memories with the config setup wrote, and offers no setup" {
    run bash "$SETUP_SCRIPT" --join --api-url "http://j010-after-setup:5291"
    [[ "$status" -eq 0 ]] || return 1
    [[ -f "$HOME/.claude/mmry-config.json" ]] || return 1

    _j010_claude_session_start "j010-claude-after"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$J010_CONTEXT" == *"MMRY AI loaded 1 memories. Read them now: "* ]] || { echo "$output"; return 1; }
    [[ "$J010_CONTEXT" != *"needs to be set up"* ]] || return 1
    [[ "$J010_CONTEXT" != *"mmry-setup.sh"* ]] || return 1
    # The memories were asked of the server setup was given, so the config setup wrote is the one read.
    grep -q '^GET http://j010-after-setup:5291/api/memories/startup' "$TEST_TMPDIR/curl-log.txt" || return 1
    # And the file the model is told to read holds the account's memory.
    local mem_file="${J010_CONTEXT#*Read them now: }"
    mem_file="${mem_file%%$'\n'*}"
    [[ -f "$mem_file" ]] || { echo "no memories file at: $mem_file"; return 1; }
    grep -q 'Test content' "$mem_file" || return 1
}

@test "J-010 claude case 2: before setup, the first session offers setup and loads nothing" {
    [[ ! -e "$HOME/.claude/mmry-config.json" ]] || return 1

    _j010_claude_session_start "j010-claude-before"
    [[ "$status" -eq 0 ]] || return 1
    # The sentence is read from session-start.sh's setup_msg (its first line, up to the first full
    # stop), never typed here, so rewording the product's message cannot leave this test asserting a copy.
    local first_sentence
    first_sentence="$(sed -n 's/^    setup_msg="\([^.]*\.\).*/\1/p' "$PLUGIN_ROOT/hooks-handlers/session-start.sh" | head -1)"
    [[ -n "$first_sentence" ]] || { echo "no setup_msg sentence read from session-start.sh"; return 1; }
    [[ "$J010_CONTEXT" == *"$first_sentence"* ]] || { echo "$output"; return 1; }
    [[ "$J010_CONTEXT" == *"bash ~/.claude/mmry/setup/mmry-setup.sh"* ]] || return 1
    [[ "$J010_CONTEXT" == *"Restart Claude Code"* ]] || return 1
    [[ "$J010_CONTEXT" != *"MMRY AI loaded"* ]] || return 1
    if [[ -f "$TEST_TMPDIR/curl-log.txt" ]] && grep -q 'memories/startup' "$TEST_TMPDIR/curl-log.txt"; then return 1; fi
}

# APPROVAL AFTER A GOOGLE OR MICROSOFT SIGN-IN (case 5).
#
# What the API answers. GET /api/auth/device/{code}/status returns DeviceCodeStatusResponse
# (MMRY-AI/mmry src/Mnemo.Api/Models/Responses/DeviceCodeResponses.cs lines 9 to 11: Status and an
# optional ApiKey, nothing else), built in AuthService.GetDeviceCodeStatusAsync
# (src/Mnemo.Api/Services/AuthService.cs line 227 when authorized, 237 while pending; origin/36146/fix-r3
# at 0bcb6f74, where 36145's change leaves both files unchanged). The approval itself is
# AuthorizeDeviceCodeAsync (same file, lines 240 to 280), which takes only the signed-in user and a
# label, whichever way that user signed in. So the authorized answer carries NO provider-specific
# field: a Google, Microsoft or password approver all get {"status":"authorized","apiKey":"<key>"}.
#
# What the API does vary: the key (Convert.ToHexStringLower of 32 random bytes, line 262: 64
# lowercase hex characters, a new one per approval) and how many pending answers come first, since a
# sign-in at Google or Microsoft takes longer than a password. Nulls are written ("apiKey":null on a
# pending answer): Program.cs sets no ignore condition. The mock answers that sequence, one line per
# poll, and the test proves setup stores each approver's key and writes the same config otherwise.
_j010_approval() {
    # $1 the approver's key. Two pending polls while the approver signs in, then the approval.
    rm -f "$TEST_TMPDIR/mock-device-status-answers.served"
    {
        printf '200 {"status":"pending","apiKey":null}\n'
        printf '200 {"status":"pending","apiKey":null}\n'
        printf '200 {"status":"authorized","apiKey":"%s"}\n' "$1"
    } > "$TEST_TMPDIR/mock-device-status-answers"
}

J010_KEY_PASSWORD="5d41402abc4b2a76b9719d911017c592aa6f1c3c1bce4a9e9f6b3e1d0a2c4e60"
J010_KEY_GOOGLE="9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
J010_KEY_MICROSOFT="e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

@test "J-010 claude case 5: a code approved after a Google or Microsoft sign-in stores that approver's key, and setup is indifferent to how they signed in" {
    local approver key shape first_shape=""
    for approver in password google microsoft; do
        case "$approver" in
            password) key="$J010_KEY_PASSWORD" ;;
            google) key="$J010_KEY_GOOGLE" ;;
            microsoft) key="$J010_KEY_MICROSOFT" ;;
        esac
        rm -f "$HOME/.claude/mmry-config.json"
        _j010_approval "$key"

        run bash "$SETUP_SCRIPT" --join --api-url "http://localhost:5291"
        [[ "$status" -eq 0 ]] || { echo "$approver: $output"; return 1; }
        [[ "$output" == *"Authorized!"* ]] || return 1
        # Every answer was asked for: two pending, then the approval, and no poll after it.
        [[ "$(cat "$TEST_TMPDIR/mock-device-status-answers.served" 2>/dev/null)" == "3" ]] || { echo "$approver: polls served: $(cat "$TEST_TMPDIR/mock-device-status-answers.served" 2>/dev/null)"; return 1; }
        # The key stored is this approver's, whole.
        [[ "$(jq -r '.apiKey' "$HOME/.claude/mmry-config.json")" == "$key" ]] || { echo "$approver: stored $(jq -r '.apiKey' "$HOME/.claude/mmry-config.json")"; return 1; }
        # Everything else in the config is the same, whoever approved and however they signed in.
        shape="$(jq -S -c 'del(.apiKey)' "$HOME/.claude/mmry-config.json")"
        [[ "$shape" == '{"apiUrl":"http://localhost:5291","authMethod":"apikey"}' ]] || { echo "$approver: $shape"; return 1; }
        [[ -z "$first_shape" || "$shape" == "$first_shape" ]] || return 1
        first_shape="$shape"
    done
}
