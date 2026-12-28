#!/usr/bin/env bash
# mmry-setup.sh — Interactive MMRY AI plugin setup
# Uses browser-based device authorization by default.
# Credential fallback (--email + --password) for CI/automation.
#
# Usage:
#   bash mmry-setup.sh
#   bash mmry-setup.sh --email user@acme.com --password "Pass1234!"
#   bash mmry-setup.sh --api-url http://localhost:5291
#   bash mmry-setup.sh --host codex
#
# #31245: --host names the assistant being set up. It defaults to claude, so an existing customer
# running this script with no arguments gets byte-for-byte what they got before: the credential in
# ~/.claude/mmry-config.json, the Claude Code settings permissions written, and the Claude Code
# plugin install path taken. --host codex changes where the credential goes and skips the two steps
# that are Claude Code's alone.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Defaults
API_URL="https://mmryai.com"
EMAIL=""
PASSWORD=""
# INITIALISED, SO THAT ONLY THE FLAG CAN SET IT (#31245 QA round 6).
#
# MMRY_HOST_ARG was only ever assigned by `--host`, and then read as "${MMRY_HOST_ARG:-}". An
# exported MMRY_HOST_ARG in the customer's environment was therefore honoured exactly as though
# the flag had been typed, from a variable nothing documents and nobody would think to look at.
# The allowlist below still constrains the VALUE, so the blast radius is small - but it is the
# same shape as the case-folding defect this script already carries a fix for: a value arriving
# from somewhere nobody expected, deciding which product's account file gets the credential.
# Clearing it here means the flag is the only way in.
MMRY_HOST_ARG=""

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --join)        shift ;;  # accepted for backwards compatibility, no-op
        --email)       EMAIL="$2"; shift 2 ;;
        --password)    PASSWORD="$2"; shift 2 ;;
        --api-url)     API_URL="$2"; shift 2 ;;
        --host)        MMRY_HOST_ARG="$2"; shift 2 ;;
        --help|-h)
            echo "Usage:"
            echo "  Setup (browser):     bash mmry-setup.sh"
            echo "  Setup (CI/automation): bash mmry-setup.sh --email EMAIL --password PASS"
            echo "                       For company sign-in, omit --email and --password and log in through your browser."
            echo "  Options:             [--api-url URL] [--host claude|codex]"
            exit 0 ;;
        *) echo "Unknown argument: $1"; exit 1 ;;
    esac
done

# Resolve the host BEFORE anything writes a path.
#
# MMRY_HOST IS DELIBERATELY NOT DEFAULTED HERE. Forcing it to "claude" before sourcing the resolver
# is a bug, and it shipped in the first draft of this task: session-init.sh copies this script into
# ~/.codex/mmry/setup/, the published Codex instructions tell a customer to run it from there with
# no arguments, and a forced default made it write the credential to ~/.claude/mmry-config.json.
# Silently, on the one command a new Codex customer runs.
#
# Leaving it unset lets lib-host.sh answer from this script's own install location, which is right
# for both hosts: a copy under ~/.claude resolves to claude, a copy under a Codex home resolves to
# codex, and an explicit --host still outranks both.
#
# BUT AN EXPLICIT VALUE IS VALIDATED, AND AN UNRECOGNISED ONE IS REFUSED (#31245 QA round 4).
#
# The previous version handed --host straight to the resolver, where mmry_host() maps anything
# that is not exactly "codex" to "claude". So `--host Codex` - the capitalisation a customer
# reading prose would naturally type - wrote the Codex credential into
# ${HOME}/.claude/mmry-config.json, the OTHER product's account file, and said nothing. So did
# `--host codx`, and `--host CODEX`.
#
# An ABSENT --host and an UNRECOGNISED one are not the same question and must not get the same
# answer. Absent means "work it out from where I am installed", which the resolver does well.
# Unrecognised means the customer stated an intent this script could not honour, and the only
# safe response to that is to stop, because every alternative writes a credential somewhere the
# customer did not ask for.
#
# Case is folded rather than rejected: "Codex" and "CODEX" are not ambiguous, they are the same
# instruction in different shift states, and refusing them would be pedantry. A value that is
# neither host after folding is refused by name.
if [[ -n "${MMRY_HOST_ARG:-}" ]]; then
    case "$(printf '%s' "$MMRY_HOST_ARG" | tr '[:upper:]' '[:lower:]')" in
        claude) MMRY_HOST="claude" ;;
        codex)  MMRY_HOST="codex" ;;
        *)
            echo "Unrecognised --host value: ${MMRY_HOST_ARG}" >&2
            echo "  --host takes 'claude' or 'codex'." >&2
            echo "  Refusing to continue: guessing here writes your credential into the wrong" >&2
            echo "  product's account file." >&2
            exit 1 ;;
    esac
fi
[[ -n "${MMRY_HOST:-}" ]] && export MMRY_HOST
# shellcheck source=/dev/null
source "${PLUGIN_ROOT}/hooks-handlers/lib-host.sh"

# Check dependencies
if ! command -v curl &>/dev/null; then
    echo "Error: curl is required. Install it and try again."
    exit 1
fi

# jq is required for setup; it ships bundled with the plugin (#30624). Resolve a
# usable one (system or bundled) and stop with a clear message if none works.
# THIS SCRIPT IS THE ONE THAT CREATES THE CREDENTIAL, so it is the one program that must be able
# to run before one exists. lib-jq.sh refuses on Codex when the host's own credential file is
# absent, to stop the client borrowing the other product's account (#31245 QA round 2); without
# this opt-out that refusal would make setup impossible to run, which is the opposite of the fix.
#
# IT IS NOT EXPORTED, AND IT IS UNSET AS SOON AS IT HAS DONE ITS JOB (#31245 QA round 3). The only
# consumer is lib-jq.sh, which is SOURCED into this same shell on the next line, so a plain shell
# variable reaches it. Exporting it handed a credential-check override to every process this script
# spawns afterwards - including the installers at the end of it - for the rest of the run, which is
# a much longer life than the one line of work it exists for.
MMRY_ALLOW_NO_CREDENTIAL=1
source "${PLUGIN_ROOT}/hooks-handlers/lib-jq.sh"
unset MMRY_ALLOW_NO_CREDENTIAL
if ! mmry_resolve_jq; then
    mmry_jq_unavailable_message
    exit 1
fi

# Helper: extract a JSON string or numeric value with the resolved jq.
json_value() {
    local json="$1" key="$2"
    printf '%s' "$json" | "$MMRY_JQ" -r ".${key} // empty"
}

json_number() {
    local json="$1" key="$2"
    printf '%s' "$json" | "$MMRY_JQ" -r ".${key} // empty"
}

# Helper: escape a string for safe JSON embedding (handles \, ", newlines)
json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"   # \ → \\
    s="${s//\"/\\\"}"   # " → \"
    s="${s//$'\n'/\\n}"  # newline → \n
    s="${s//$'\r'/}"     # strip CR
    printf '%s' "$s"
}

# Helper: open a URL in the user's default browser.
#
# Layered approach (#29765) — tries multiple openers in priority order and stops
# on first success. Stdout and stderr from each attempt are suppressed so the
# setup output stays clean on success. The URL is always displayed in a visually
# distinct block by the caller regardless of whether auto-open succeeded.
open_browser() {
    local url="$1"

    # Test/CI escape hatch: never launch a real browser when MMRY_NO_BROWSER is set.
    # The device-auth e2e tests mock curl but previously still reached this function,
    # which opened real tabs against the live authorize page during a local test run.
    # Returning non-zero keeps the caller's "open the URL yourself" path, which is the
    # correct unattended behavior.
    if [[ -n "${MMRY_NO_BROWSER:-}" ]]; then
        return 1
    fi

    local kernel
    kernel="$(uname -s 2>/dev/null || echo unknown)"

    # WSL detection — /proc/version contains "Microsoft" or "WSL".
    local is_wsl=0
    if [[ -r /proc/version ]] && grep -qiE 'microsoft|wsl' /proc/version 2>/dev/null; then
        is_wsl=1
    fi

    _try() {
        # Run a candidate opener with stdout+stderr suppressed; return its exit code.
        "$@" >/dev/null 2>&1
    }

    if [[ "$is_wsl" -eq 1 ]]; then
        # WSL: prefer PowerShell, then wslview, then cmd.exe.
        _try powershell.exe -NoProfile -Command "Start-Process '$url'" && return 0
        _try wslview "$url" && return 0
        _try cmd.exe /c start "" "$url" && return 0
        return 1
    fi

    case "$kernel" in
        Darwin*)
            _try open "$url" && return 0
            return 1
            ;;
        Linux*)
            _try xdg-open "$url" && return 0
            _try gio open "$url" && return 0
            return 1
            ;;
        MINGW*|MSYS*|CYGWIN*)
            # Git Bash, MSYS2, Cygwin: prefer PowerShell, then explorer, then cmd, then rundll32.
            _try powershell.exe -NoProfile -Command "Start-Process '$url'" && return 0
            _try explorer.exe "$url" && return 0
            _try cmd.exe /c start "" "$url" && return 0
            _try rundll32.exe url.dll,FileProtocolHandler "$url" && return 0
            return 1
            ;;
    esac
    return 1
}

# Helper: print the authorization URL in a visually distinct block (#29765).
# Always called regardless of whether auto-open succeeded so users on hidden
# terminals or scrolled-past output can still find the URL.
print_url_block() {
    local url="$1"
    echo ""
    echo "─────────────────────────────────────────────────────────────"
    echo "  Open this URL in your browser to authorize:"
    echo ""
    echo "    $url"
    echo ""
    echo "─────────────────────────────────────────────────────────────"
    echo ""
}

# A REQUEST THAT REACHES NOTHING IS NAMED, NOT FATAL TO THE SCRIPT (#31245, Mac live run 2026-10-04).
#
# Every request below is `VAR=$(curl ...)`, and this script runs under set -euo pipefail, so when
# curl could not connect the script ended right there with curl's own status, before the HTTP
# checks that would have said why. Asked to run setup inside the Codex desktop app, whose default
# sandbox has no network, the customer saw "Requesting authorization..." and an exit status of 6,
# and nothing else. The same was true on released master.
#
# So each request captures curl's status instead, and a failed one ends here: what happened, the
# likely reason, and the one thing that works, which is running the same command in a terminal
# where no assistant sandbox applies. Exit 1, like every other setup error. Nothing has been
# written at any point this can be reached from.
_mmry_setup_unreachable() {
    local rc="$1" what="$2" why host="${API_URL#*://}"
    host="${host%%/*}"
    case "$rc" in
        6)  why="the name ${host} could not be resolved" ;;
        7)  why="the connection was refused" ;;
        28) why="the connection timed out" ;;
        35|60|77) why="a secure connection could not be established" ;;
        *)  why="curl stopped with status ${rc}" ;;
    esac
    echo ""
    echo "Error: could not reach MMRY AI at ${API_URL} while ${what}: ${why}."
    echo "Nothing was set up and nothing was written."
    echo ""
    echo "If an assistant ran this for you, its sandbox may not allow network access."
    echo "Run the same command yourself in a terminal:"
    echo "  $(mmry_host_setup_hint)"
    # On Codex the assistant can ask for that access instead (#31245 A'). Setup also writes the
    # credential file, which sits beside the mmry folder rather than inside it.
    if [[ "$(mmry_host)" == "codex" ]] && declare -F mmry_host_codex_access_hint >/dev/null 2>&1; then
        echo ""
        mmry_host_codex_access_hint "$(mmry_host_config_file)"
    fi
    exit 1
}

echo ""
echo "=== MMRY AI Setup ==="
echo ""

if [[ -n "$EMAIL" && -n "$PASSWORD" ]]; then
    # --- Credential fallback (CI/automation) ---
    echo "Authenticating..."
    echo ""

    echo "Logging in..."
    LOGIN_BODY="{\"email\":\"$(json_escape "$EMAIL")\",\"password\":\"$(json_escape "$PASSWORD")\"}"

    LOGIN_TMP="$(mktemp)"
    _rc=0
    LOGIN_CODE=$(curl -s -o "$LOGIN_TMP" -w '%{http_code}' \
        --connect-timeout 10 --max-time 25 \
        -X POST "${API_URL}/api/auth/login" \
        -H "Content-Type: application/json" \
        -d "$LOGIN_BODY") || _rc=$?
    if (( _rc != 0 )); then rm -f "$LOGIN_TMP"; _mmry_setup_unreachable "$_rc" "signing in"; fi

    LOGIN_RESP="$(cat "$LOGIN_TMP")"
    rm -f "$LOGIN_TMP"

    if [[ "$LOGIN_CODE" == "401" ]]; then
        # #36147: an account that requires company sign-in refuses every password with this code.
        # The code decides, never the English sentence; a body that is not JSON has no code.
        LOGIN_REFUSAL_CODE="$(printf '%s' "$LOGIN_RESP" | "$MMRY_JQ" -r '.code? // empty' 2>/dev/null || true)"
        if [[ "$LOGIN_REFUSAL_CODE" == "company_sign_in_required" ]]; then
            echo "Run setup again without --email and --password. In your browser, log in with your company's Google or Microsoft account."
            exit 1
        fi
        echo "Error: Invalid email or password."
        exit 1
    elif [[ "$LOGIN_CODE" != "200" ]]; then
        echo "Error: Login failed (HTTP ${LOGIN_CODE})."
        echo "$LOGIN_RESP"
        exit 1
    fi

    echo "  Logged in successfully."
    TOKEN="$(json_value "$LOGIN_RESP" "token")"

    if [[ -z "$TOKEN" ]]; then
        echo "Error: No token in response."
        exit 1
    fi

    echo "Generating API key..."
    MACHINE_LABEL="$(hostname 2>/dev/null || echo "unknown")"
    KEY_BODY="{\"label\":\"${MACHINE_LABEL}\"}"

    KEY_TMP="$(mktemp)"
    _rc=0
    KEY_CODE=$(curl -s -o "$KEY_TMP" -w '%{http_code}' \
        --connect-timeout 10 --max-time 25 \
        -X POST "${API_URL}/api/auth/apikey" \
        -H "Authorization: Bearer ${TOKEN}" \
        -H "Content-Type: application/json" \
        -d "$KEY_BODY") || _rc=$?
    if (( _rc != 0 )); then rm -f "$KEY_TMP"; _mmry_setup_unreachable "$_rc" "creating this machine's API key"; fi

    KEY_RESP="$(cat "$KEY_TMP")"
    rm -f "$KEY_TMP"

    if [[ "$KEY_CODE" != "201" ]]; then
        echo "Error: API key generation failed (HTTP ${KEY_CODE})."
        echo "$KEY_RESP"
        exit 1
    fi

    API_KEY="$(json_value "$KEY_RESP" "apiKey")"
    if [[ -z "$API_KEY" ]]; then
        echo "Error: No API key in response."
        exit 1
    fi
    echo "  API key generated."

else
    # --- Device authorization flow (default) ---
    if [[ -n "$EMAIL" || -n "$PASSWORD" ]]; then
        echo "Note: Both --email and --password are required for credential mode. Using browser authorization."
        echo ""
    fi

    echo "Setting up MMRY AI..."
    echo ""

    # Step 1: Request device code
    echo "Requesting authorization..."
    DEVICE_TMP="$(mktemp)"
    _rc=0
    DEVICE_CODE_HTTP=$(curl -s -o "$DEVICE_TMP" -w '%{http_code}' \
        --connect-timeout 10 --max-time 25 \
        -X POST "${API_URL}/api/auth/device") || _rc=$?
    if (( _rc != 0 )); then rm -f "$DEVICE_TMP"; _mmry_setup_unreachable "$_rc" "requesting authorization"; fi

    DEVICE_RESP="$(cat "$DEVICE_TMP")"
    rm -f "$DEVICE_TMP"

    if [[ "$DEVICE_CODE_HTTP" != "200" ]]; then
        echo "Error: Could not start device authorization (HTTP ${DEVICE_CODE_HTTP})."
        echo "$DEVICE_RESP"
        exit 1
    fi

    DEVICE_CODE="$(json_value "$DEVICE_RESP" "deviceCode")"
    VERIFICATION_URL="$(json_value "$DEVICE_RESP" "verificationUrl")"
    EXPIRES_IN="$(json_number "$DEVICE_RESP" "expiresIn")"
    POLL_INTERVAL="$(json_number "$DEVICE_RESP" "interval")"

    # Defaults if server doesn't return them
    EXPIRES_IN="${EXPIRES_IN:-600}"
    POLL_INTERVAL="${POLL_INTERVAL:-2}"

    if [[ -z "$DEVICE_CODE" || -z "$VERIFICATION_URL" ]]; then
        echo "Error: Invalid device authorization response."
        exit 1
    fi

    # Step 2: Open browser (#29765 — URL is always shown in a distinct block,
    # auto-open is best-effort, and the polling loop emits periodic status so
    # the script never looks hung).
    AUTHORIZE_URL="${VERIFICATION_URL}?code=${DEVICE_CODE}"
    print_url_block "$AUTHORIZE_URL"
    if open_browser "$AUTHORIZE_URL"; then
        echo "Your browser should open shortly. If it does not, paste the URL above."
    else
        echo "Could not auto-open your browser. Paste the URL above to continue."
    fi
    echo ""
    echo "Waiting for authorization (expires in $((EXPIRES_IN / 60)) minutes)..."

    # Step 3: Poll for authorization
    ELAPSED=0
    NEXT_STATUS_AT=30   # emit a 'still waiting' line every 30 elapsed seconds
    POLL_FAILURES=0     # consecutive polls that reached nothing (#31245)
    while (( ELAPSED < EXPIRES_IN )); do
        sleep "$POLL_INTERVAL"
        ELAPSED=$(( ELAPSED + POLL_INTERVAL ))

        # #29765 — periodic status so the script never appears hung.
        if (( ELAPSED >= NEXT_STATUS_AT )); then
            mins=$(( ELAPSED / 60 ))
            secs=$(( ELAPSED % 60 ))
            echo "  Still waiting for authorization... (${mins}m ${secs}s elapsed)"
            NEXT_STATUS_AT=$(( ELAPSED + 30 ))
        fi

        STATUS_TMP="$(mktemp)"
        _rc=0
        STATUS_CODE=$(curl -s -o "$STATUS_TMP" -w '%{http_code}' \
            --connect-timeout 10 --max-time 15 \
            "${API_URL}/api/auth/device/${DEVICE_CODE}/status") || _rc=$?
        if (( _rc != 0 )); then
            # A customer may be signing in for minutes; one dropped poll should not undo that.
            rm -f "$STATUS_TMP"
            POLL_FAILURES=$(( POLL_FAILURES + 1 ))
            (( POLL_FAILURES < 3 )) && continue
            _mmry_setup_unreachable "$_rc" "waiting for you to authorize in the browser"
        fi
        POLL_FAILURES=0

        STATUS_RESP="$(cat "$STATUS_TMP")"
        rm -f "$STATUS_TMP"

        if [[ "$STATUS_CODE" == "429" ]]; then
            # Rate limited - back off
            sleep "$POLL_INTERVAL"
            ELAPSED=$(( ELAPSED + POLL_INTERVAL ))
            continue
        fi

        if [[ "$STATUS_CODE" != "200" ]]; then
            echo "Error: Status check failed (HTTP ${STATUS_CODE})."
            echo "$STATUS_RESP"
            exit 1
        fi

        DEVICE_STATUS="$(json_value "$STATUS_RESP" "status")"

        if [[ "$DEVICE_STATUS" == "authorized" ]]; then
            API_KEY="$(json_value "$STATUS_RESP" "apiKey")"
            if [[ -z "$API_KEY" ]]; then
                echo "Error: Authorization succeeded but no API key returned."
                exit 1
            fi
            echo "  Authorized!"
            break
        elif [[ "$DEVICE_STATUS" == "expired" ]]; then
            echo "Error: Device code expired. Please run setup again."
            exit 1
        fi
        # status == "pending" - keep polling
    done

    if (( ELAPSED >= EXPIRES_IN )) && [[ -z "${API_KEY:-}" ]]; then
        echo "Error: Authorization timed out. Please run setup again."
        exit 1
    fi
fi

# --- Write config and configure plugin ---

# Write config file. On Claude Code these two lines resolve to ${HOME}/.claude and
# ${HOME}/.claude/mmry-config.json, which is what they were literally before #31245.
CONFIG_DIR="$(mmry_host_config_dir)"
CONFIG_FILE="$(mmry_host_config_file)"

mkdir -p "$CONFIG_DIR"

# THE FILE IS CREATED PRIVATE BEFORE THE KEY GOES INTO IT (#31245 QA round 4).
#
# This file holds a long-lived API key that can read and write every memory on the account.
# It was created with whatever the invoking umask happened to be - commonly 022, which is
# world-readable - and nothing ever narrowed it. On a shared or multi-user machine that is the
# credential readable by every account on the box.
#
# ORDER MATTERS. The permissions are set on an EMPTY file first, so there is no instant at which
# the key exists on disk while the file is still world-readable. Doing it afterwards leaves a
# window, and a window is all a credential leak needs.
#
# BEST EFFORT, NEVER FATAL. Windows filesystems under Git Bash do not implement POSIX modes and
# chmod is a no-op there; failing setup over that would break the platform this plugin is most
# used on, to no benefit. The write below is what must succeed.
: > "$CONFIG_FILE" 2>/dev/null || true
chmod 600 "$CONFIG_FILE" 2>/dev/null || true

"$MMRY_JQ" -n --arg url "$API_URL" --arg key "$API_KEY" '{
    apiUrl: $url,
    authMethod: "apikey",
    apiKey: $key
}' > "$CONFIG_FILE"

echo "  Config written to ${CONFIG_FILE}"

# Auto-approve MMRY AI scripts in Claude Code settings.
#
# CLAUDE CODE ONLY, AND DELIBERATELY SO (#31245). This block writes a Claude Code settings file in
# Claude Code's own permission schema. Codex has no equivalent: it gates a hook through the startup
# trust review (codex-rs/tui/src/startup_hooks_review.rs), which is a prompt the customer answers
# and which nothing here can pre-answer. Writing this file during a Codex setup would silently
# modify the customer's Claude Code configuration on a run that has nothing to do with Claude Code.
if [[ "$(mmry_host)" == "claude" ]]; then
SETTINGS_FILE="$(mmry_host_config_dir)/settings.json"
MMRY_PERMISSIONS=(
    "Bash(*save-memory.sh*)"
    "Bash(*deactivate-memory.sh*)"
    "Bash(*search-memories.sh*)"
    "Bash(*list-groups.sh*)"
    "Bash(*submit-feedback.sh*)"
    "Bash(*mmry-client.sh*)"
)

# Create settings file if it doesn't exist
if [[ ! -f "$SETTINGS_FILE" ]]; then
    echo '{}' > "$SETTINGS_FILE"
fi

# Build jq filter to add permissions
JQ_FILTER='.permissions //= {} | .permissions.allow //= []'
for perm in "${MMRY_PERMISSIONS[@]}"; do
    JQ_FILTER+=" | if (.permissions.allow | index(\"${perm}\")) then . else .permissions.allow += [\"${perm}\"] end"
done

"$MMRY_JQ" "$JQ_FILTER" "$SETTINGS_FILE" > "${SETTINGS_FILE}.tmp" \
    && mv "${SETTINGS_FILE}.tmp" "$SETTINGS_FILE"
echo "  Script permissions configured."
fi

# Install plugin (skip for marketplace/stable installs — already handled by the host).
#
# On Codex this whole block is skipped: the plugin arrives through "codex plugin add", the hooks
# are declared by .codex-plugin/plugin.json, and install.sh / install.ps1 write Claude Code's
# settings.json. There is nothing here for Codex to do, and plenty for it to break.
SCRIPT_DIR_RESOLVED="$(cd "$SCRIPT_DIR" && pwd)"
if [[ "$(mmry_host)" == "codex" ]]; then
    echo "  Plugin installed by Codex; nothing further to install."
elif [[ "$SCRIPT_DIR_RESOLVED" == *"/.claude/plugins/cache/"* || "$SCRIPT_DIR_RESOLVED" == *"/.claude/mmry/"* ]]; then
    echo "  Plugin already installed via marketplace."
else
    echo "Installing plugin..."
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*)
            # Windows: delegate to PowerShell script (no bash dependency for install)
            if [[ -f "${SCRIPT_DIR}/install.ps1" ]]; then
                powershell.exe -ExecutionPolicy Bypass -File "${SCRIPT_DIR}/install.ps1" 2>/dev/null
                echo "  Plugin installed."
            else
                echo "  Error: install.ps1 not found."
                exit 1
            fi
            ;;
        *)
            # macOS/Linux: use bash install script
            if [[ -f "${SCRIPT_DIR}/install.sh" ]]; then
                bash "${SCRIPT_DIR}/install.sh" 2>/dev/null
                echo "  Plugin installed."
            else
                echo "  Error: install.sh not found."
                exit 1
            fi
            ;;
    esac

    # Clear stale cache (local installs only)
    CACHE_DIR="${HOME}/.claude/plugins/cache/internal-plugins/mmry"
    if [[ -d "$CACHE_DIR" ]]; then
        rm -rf "${CACHE_DIR:?}"
        echo "  Plugin cache cleared."
    fi
fi

echo ""
echo "=== You're all set ==="
echo ""
echo "MMRY AI will remember your decisions, conventions, and context across every"
echo "session. You don't need to do anything special — it works in the background."
echo ""
echo "Restart $(mmry_host_label) to get started."
echo ""
if [[ "$(mmry_host)" == "codex" ]]; then
    # #31245: there is no slash command to type on Codex. Telling a Codex customer to type
    # /mmry:help is telling them to do something the platform does not support - it converts a
    # plugin's commands into skills the model chooses, so nothing is typed.
    echo "There are no slash commands to type on Codex. Just ask in plain words:"
    echo "  \"remember this\", \"what do you know about X\", \"make that private\"."
    echo ""
    # Trust is given in the CLI's hook review (#31245). The desktop app's hook settings page can
    # hang on "Loading hooks..." (Mac app 26.1007.30912, Windows apps 26.1007.9446 and 26.1013.4894,
    # 2026-10-16/17), yet the hooks run there once trusted in the CLI, because both read config.toml
    # in the Codex home (#31790). So the desktop app is pointed at the CLI review, never at its own
    # settings page. On Windows the app's sandbox will not start Git Bash (0xC0000142), so memory
    # operations there go through the mmry_plugin tools (#31743), not scripts.
    # tests/structural/codex-desktop-trust-claim.bats pins this wording.
    echo "One more step the first time: Codex runs MMRY's hooks only once you trust them."
    echo "  - Codex CLI: it asks when it starts. Choose \"Trust all and continue\"."
    echo "  - Codex desktop app: trust them in the Codex CLI review. In our testing, hooks trusted there also ran in the desktop app."
    echo "Until they are trusted, MMRY appears installed and does nothing."
    echo "MMRY has been tested in the Codex command-line tool, and in the Codex desktop app on a Mac and on Windows."
    echo "The desktop app's hook settings page can stay on \"Loading hooks...\"; that does not stop MMRY working."
    echo ""
    # A URL that exists TODAY. mmryai.com has no /docs/codex page yet, and printing one would be
    # the v1.18 failure again: an announcement promising something a customer cannot reach.
    echo "What is and is not available on Codex:"
    echo "  https://github.com/MMRY-AI/mmry-plugin/blob/master/docs/codex.md"
else
    echo "Anytime you need help, type: /mmry:help"
fi
