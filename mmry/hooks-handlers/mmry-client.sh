#!/usr/bin/env bash
# mmry-client.sh — MMRY AI REST API client library (bash+curl)
# Source this file to access all MMRY AI API functions.
# Version: tracked in .claude-plugin/plugin.json, not here. This line said 2.2.0 while the
# plugin shipped 2.8.0 (#31104 QA), which is what a hardcoded second copy of a version does.

# THE CALLER'S SHELL OPTIONS ARE PUT BACK AT THE END OF THIS FILE (#34252). The repository convention
# (file-integrity.bats) runs this file under set -euo pipefail, and until #34252 it left all three on in
# the shell that sourced it. SKILL.md tells a customer's assistant to source this file for a custom call
# and then read $MMRY_HTTP_CODE and $MMRY_RESPONSE; with errexit left on, a refused call (any non-2xx)
# ended that shell at the call, so the reason the server gave was never read. The Journey Catalog writer
# reported "an empty reply" for a save the API had refused in plain words (feedback 84). Every handler in
# this directory sets -euo pipefail itself before sourcing, so for them nothing changes; a caller that
# did not ask for errexit no longer gets it. lib-foundation-key.sh does the same (foundation-isolation.bats).
_mmry_client_caller_opts="$-"
_mmry_client_caller_pipefail=0
[[ -o pipefail ]] && _mmry_client_caller_pipefail=1

set -euo pipefail

# Resolve a usable jq (system or bundled) before anything parses JSON. #30624.
# jq is guaranteed by setup; on an unsupported platform MMRY_JQ is empty and
# jq-dependent steps are skipped (entry-point handlers fail fast with a message).
#
# The directory comes from BASH_SOURCE without a fork (#31746). It was `$(cd "$(dirname ...)" && pwd)`,
# two processes paid by every handler that sources this file, the per-prompt formation check among
# them. Sourcing a sibling needs a path, not an absolute one; hook-guard.sh explains the idiom.
# DEFINITIONS ONLY, ON REQUEST (#31893). The per-prompt Foundation hook needs the set verifier below and
# nothing that starts a process: resolving jq costs a `jq --version` and loading the config a jq parse,
# five processes on Windows, which under load is five seconds of a 20-second hook. With
# MMRY_CLIENT_DEFINE_ONLY=1 this file defines its functions and its defaults and starts nothing; jq is
# not resolved and the config is not loaded, so a caller that sets it may call only functions that
# need neither. Every other caller is unchanged.
_mmry_client_dir="${BASH_SOURCE[0]%/*}"
[[ "$_mmry_client_dir" == "${BASH_SOURCE[0]}" ]] && _mmry_client_dir="."
# Kept past the unset below, for the Formation upgrade refusal's call to formation-state.sh (#34285).
_MMRY_CLIENT_HANDLERS="$_mmry_client_dir"
# THE ACCOUNT-AND-SERVER KEY THE FOUNDATION COPY IS NAMED BY (#32889). Functions only, no process, so
# it is loaded for every caller, the definitions-only one included: the set verifier below needs it.
# shellcheck source=/dev/null
source "${_mmry_client_dir}/lib-foundation-key.sh"
if [[ "${MMRY_CLIENT_DEFINE_ONLY:-}" != "1" ]]; then
source "${_mmry_client_dir}/lib-jq.sh"
# ON CODEX, jq IS PROVED BY THE QUESTION THE FOUNDATION WRITER ASKS ANYWAY (#33062 fix round 7). The
# writer runs jq once to learn whether it writes carriage returns; that answer is also proof that jq
# runs, parses and prints, which is more than `jq --version` proves. So on Codex the likely jq
# (mmry_jq_candidate, no process) is asked that question here, once, and the writer reuses the answer
# (_MMRY_JQ_CR): one jq on Windows instead of two, 0.5 to 1.5 s of the session start's budget there,
# measured. A candidate that does not answer goes to mmry_resolve_jq, the old way. Claude Code unchanged.
_mmry_jq_codex_probe() {
    local cand probe
    mmry_jq_candidate || return 1
    cand="${_MMRY_JQ_CANDIDATE:-}"
    [[ -n "$cand" ]] || return 1
    probe="$("$cand" -j . <<<'"x\ny"' 2>/dev/null)" || return 1
    [[ "$probe" == x$'\n'y || "$probe" == x$'\r\n'y ]] || return 1
    MMRY_JQ="$cand"; export MMRY_JQ; _MMRY_JQ_VERIFIED="$cand"
    _MMRY_JQ_CR_FOR="$cand"; _MMRY_JQ_CR=0
    [[ "$probe" == *$'\r'* ]] && _MMRY_JQ_CR=1
    return 0
}
if [[ "${_MMRY_HOST_V:-}" == "codex" ]] && ! [[ -n "${MMRY_JQ:-}" && "${_MMRY_JQ_VERIFIED:-}" == "$MMRY_JQ" ]]; then
    _mmry_jq_codex_probe || mmry_resolve_jq || true
else
    mmry_resolve_jq || true
fi
fi
unset _mmry_client_dir

# ============================================================================
# 1. CONFIG LOADING
# ============================================================================

MMRY_API_URL="${MMRY_API_URL:-}"
MMRY_API_KEY="${MMRY_API_KEY:-}"
MMRY_AUTH_METHOD="${MMRY_AUTH_METHOD:-}"

# #30579 Foundation re-injection (UserPromptSubmit hook) settings.
# foundationReinject: "true"/"false" — restate Foundation memories every prompt (default true).
# foundationReinjectTokenCap: NO LONGER CAPS ANYTHING (#31411). Still parsed, so an existing
# config does not break and so config-loading.bats can keep using it as a key/value shear
# canary, but the re-injection handler deliberately does not honour it: there must be no
# size at which the product silently overrules what the customer wrote.
MMRY_FOUNDATION_REINJECT="${MMRY_FOUNDATION_REINJECT:-}"
MMRY_FOUNDATION_TOKEN_CAP="${MMRY_FOUNDATION_TOKEN_CAP:-}"
# foundationRefreshSeconds: re-fetch the Foundation cache mid-session at most this often so
# admin-added Foundation memories propagate without a Claude restart. 0 = session-start only.
MMRY_FOUNDATION_REFRESH_SECONDS="${MMRY_FOUNDATION_REFRESH_SECONDS:-}"
# formationListenMinutes (#31850): how long a formation member keeps listening while idle - whole
# minutes, "off" or "unlimited". Read here, interpreted in formation-check.sh, whose
# MMRY_FORMATION_LISTEN_DEFAULT_MINUTES is the one default: nothing is defaulted here.
MMRY_FORMATION_LISTEN_MINUTES="${MMRY_FORMATION_LISTEN_MINUTES:-}"

# Temp directory — cross-platform
MMRY_TMPDIR="${TMPDIR:-/tmp}"
# EVERY FILE THIS CLIENT AND ITS HANDLERS WRITE IS OWNER-ONLY (#33652, DD-182): the memories file
# SessionStart tells the model to read, the Foundation set, the session, stored and moment markers,
# the by-reference copy, the request bodies. On a machine where several people share one temp folder
# the invoking umask (commonly 022) let every other user read a customer's memories and directives.
# Set here, where every handler sources it, before any of them writes. A builtin: no process.
umask 077

# HTTP response globals
MMRY_HTTP_CODE=""
MMRY_RESPONSE=""
# Set by mmry_process_context — the server's short ack message (Bug #8 / #29950)
MMRY_PROCESS_MESSAGE=""

# Default API URL
_MMRY_DEFAULT_URL="https://mmryai.com"

# URL-encode $1 into _MMRY_URLENC, IN THIS SHELL (#31976). The same ten characters, in the same
# order, as the sed program this replaced (`printf | sed`, its output taken by command substitution,
# which also dropped trailing newlines). That was two processes per value, and the per-prompt
# formation check encodes two values: on a loaded Windows machine 1 to 2 s of its 15 s budget,
# measured. % goes first, so a %XX written by a later step is never encoded again. Each pattern is
# escaped rather than quoted so bash 3.2, the macOS bash, reads it the same way; no replacement
# contains & or \, so bash 5.2's patsub_replacement cannot alter one. unit/urlencode.bats holds this
# to the sed program, character for character.
_mmry_urlencode_v() {
    local s="$1"
    s=${s//\%/%25}
    s=${s//\ /%20}
    s=${s//\:/%3A}
    s=${s//\\/%5C}
    s=${s//\#/%23}
    s=${s//\?/%3F}
    s=${s//\&/%26}
    s=${s//\=/%3D}
    s=${s//\+/%2B}
    s=${s//\@/%40}
    while [[ "$s" == *$'\n' ]]; do s="${s%$'\n'}"; done
    _MMRY_URLENC="$s"
}

# The printing form, for callers that take the value by command substitution.
_mmry_urlencode() {
    _mmry_urlencode_v "$1"
    printf '%s' "$_MMRY_URLENC"
}

# THE OTHER PRODUCT'S CREDENTIAL IS NEVER A FALLBACK ON CODEX (#31245 TC6).
#
# ~/.claude/mmry-config.json is the Claude Code credential. On Codex, lib-host.sh points
# MMRY_CONFIG_FILE at the Codex home and refuses when that file is missing, but two doors stay
# open past the refusal by design: MMRY_ALLOW_NO_CREDENTIAL=1 (mmry-setup.sh, which runs before a
# Codex credential exists) and a key given in the environment. Through either, a missing Codex
# file fell through to this one, and Codex setup on a machine that also runs Claude Code loaded
# the Claude account's key. tests/unit/codex-claude-config-isolation.bats plants a sentinel there.
#
# MMRY_HOST is the answer, and reading it costs no process. codex-hook.sh exports it for every
# hook. For anything else, lib-host.sh sets it in this shell when it is sourced and can tell it is
# on Codex: the .mmry-host marker beside the running copy (the state directory), or for a copy in a
# plugin cache the marker of the home that cache belongs to (#33062 fix round 4; until then a second
# marker in the plugin root, which broke Codex's hook trust), a script inside an exported CODEX_HOME,
# or a script under a .codex directory. A copy outside all of these is not recognised as Codex. The resolver keys on MMRY_HOST alone (_mmry_host_resolve), so asking it as well added
# nothing. The mutation
# harness proved that: a mutant that dropped the resolver branch survived every test, because no
# reachable state tells the two apart.
_mmry_claude_config_fallback_ok() {
    [[ "${MMRY_HOST:-}" != "codex" ]]
}

mmry_load_config() {
    # Idempotent per process (#31434). Every entry-point handler sources this file - which
    # runs mmry_load_config once at AUTO-INIT - and then calls mmry_load_config again. That
    # second call re-parsed the same file for no benefit. On the UserPromptSubmit path that
    # duplicate parse was a large fraction of a 5 s hook budget, so a loaded machine lost the
    # whole Foundation block. Parse once; a caller that genuinely needs a re-read (none ship
    # today) sets MMRY_CONFIG_RELOAD=1. Deliberately NOT exported: a child process is a new
    # process and must load its own config.
    if [[ "${_MMRY_CONFIG_LOADED:-}" == "1" && "${MMRY_CONFIG_RELOAD:-}" != "1" ]]; then
        return 0
    fi

    # Discovery order: $MMRY_CONFIG_FILE → plugin root → ~/.claude/
    local config_file=""
    local plugin_root="${CLAUDE_PLUGIN_ROOT:-}"

    if [[ -n "${MMRY_CONFIG_FILE:-}" && -f "${MMRY_CONFIG_FILE}" ]]; then
        config_file="$MMRY_CONFIG_FILE"
    elif [[ -n "$plugin_root" && -f "${plugin_root}/mmry-config.json" ]]; then
        config_file="${plugin_root}/mmry-config.json"
    elif _mmry_claude_config_fallback_ok && [[ -f "${HOME}/.claude/mmry-config.json" ]]; then
        config_file="${HOME}/.claude/mmry-config.json"
    fi

    if [[ -n "$config_file" ]]; then
        # Parse config with the resolved jq (system or bundled). No regex
        # fallback: the slow, brittle grep/sed path was the #30608 silent-save
        # bug site and is removed now that jq is guaranteed by setup (#30624).
        #
        # ONE jq process for all six fields (#31434). This was six `cat | jq` pipelines,
        # i.e. six process spawns per load. Measured on Windows Git Bash a load cost about
        # 380 ms of which nearly all was spawn overhead, and the config was loaded twice per
        # hook firing. jq reads the file directly, so the `cat` and the pipe go too.
        #
        # NUL-DELIMITED, not newline-delimited (#31434 QA). The first cut of this parse
        # emitted one field per LINE and read them with plain `read`. A value containing a
        # newline then produced more lines than fields, every later field SHEARED up by one,
        # and the shear was silent: measured on the six-key config below, apiKey "line-one\n5"
        # gave reinject="5", cap="true" and foundationRefreshSeconds="1500" - a value that
        # passes the `^[0-9]+$` guard downstream and quietly turns a daily background refresh
        # into one every 25 minutes. A wrong-but-plausible number that clears its own
        # validation is the exact failure shape this ticket exists to remove, so it is not
        # acceptable to ship it inside the fix for it.
        #
        # WHAT NUL DOES AND DOES NOT GUARANTEE (corrected #31434 QA - the first version of
        # this comment claimed NUL "cannot appear in a JSON string value that jq will emit as
        # raw text, so it is the only delimiter no value can forge". That is false, and it was
        # the load-bearing justification for the whole scheme, so it is stated accurately here
        # rather than left as a claim nobody could rely on.
        #
        # JSON permits the escape \u0000 inside a string. jq parses it, and `-j` writes the
        # raw byte. Reproduced against this exact parse: a config whose apiKey is
        # "k<U+0000>EXTRA" yields reinject="EXTRA", cap="true" and foundationRefreshSeconds=
        # "1500" - the same shear, and the same wrong-but-numeric refresh value that clears
        # its own ^[0-9]+$ guard downstream, that moving off newlines was meant to remove.
        #
        # So the honest bound is narrower than "impossible", and it is a bound of REACH, not
        # of encoding: no MMRY code path writes a NUL into a config value - setup writes the
        # apiKey from the server's response and the Foundation keys are numbers and booleans -
        # so producing one takes a hand-authored or hostile config file. That makes NUL a
        # strictly better delimiter than newline, which ordinary values really do contain,
        # without making it unforgeable. Closing the remaining gap (rejecting or stripping
        # NUL from values before they are delimited) is tracked separately; it is not folded
        # in here because a delimiter change is its own change with its own evidence.
        #
        # Every field is terminated (not separated), so the sixth read sees its delimiter too
        # and the count is unambiguous.
        #
        # This also removes the trailing-CR strip the line-based form needed: jq.exe on
        # Windows opens stdout in TEXT mode and turns each emitted LF into CRLF, but with
        # `-j` there are no LFs between fields for it to touch. The one residue, stated
        # rather than hidden: a value that itself contains a newline still gains a CR on
        # Windows. Nothing shears, the field stays whole, and none of the six config keys
        # is a multi-line value in practice - but it is not lossless there.
        #
        # Fields are emitted in a FIXED order and an absent field is an empty string, so the
        # reads below must not be reordered without reordering the jq array to match.
        if [[ -n "${MMRY_JQ:-}" ]]; then
            local _cfg_url="" _cfg_auth="" _cfg_key=""
            local _cfg_reinject="" _cfg_cap="" _cfg_refresh="" _cfg_listen=""
            # `{ read; ... } < <(...)` rather than mapfile: macOS ships bash 3.2, which has
            # no mapfile but does have `read -d`.
            # Each read is `|| true` twice over: `read -d ''` returns non-zero at EOF even
            # when it assigned a value, and on malformed JSON jq emits nothing at all. This
            # file runs under `set -e`, so without the guard a bad config would kill the
            # sourcing shell mid-hook instead of falling back to defaults.
            {
                IFS= read -r -d '' _cfg_url || true
                IFS= read -r -d '' _cfg_auth || true
                IFS= read -r -d '' _cfg_key || true
                IFS= read -r -d '' _cfg_reinject || true
                IFS= read -r -d '' _cfg_cap || true
                IFS= read -r -d '' _cfg_refresh || true
                IFS= read -r -d '' _cfg_listen || true
            } < <("$MMRY_JQ" -j '
                    [ .apiUrl, .authMethod, .apiKey,
                      .foundationReinject, .foundationReinjectTokenCap, .foundationRefreshSeconds,
                      .formationListenMinutes ]
                    | map(if . == null then "" else tostring end)
                    | map(. + "\u0000")
                    | .[]
                ' "$config_file" 2>/dev/null)

            [[ -z "$MMRY_API_URL" && -n "$_cfg_url" ]] && MMRY_API_URL="$_cfg_url" || true
            [[ -z "$MMRY_AUTH_METHOD" && -n "$_cfg_auth" ]] && MMRY_AUTH_METHOD="$_cfg_auth" || true
            [[ -z "$MMRY_API_KEY" && -n "$_cfg_key" ]] && MMRY_API_KEY="$_cfg_key" || true
            [[ -z "${MMRY_FOUNDATION_REINJECT:-}" && -n "$_cfg_reinject" ]] && MMRY_FOUNDATION_REINJECT="$_cfg_reinject" || true
            [[ -z "${MMRY_FOUNDATION_TOKEN_CAP:-}" && -n "$_cfg_cap" ]] && MMRY_FOUNDATION_TOKEN_CAP="$_cfg_cap" || true
            [[ -z "${MMRY_FOUNDATION_REFRESH_SECONDS:-}" && -n "$_cfg_refresh" ]] && MMRY_FOUNDATION_REFRESH_SECONDS="$_cfg_refresh" || true
            [[ -z "${MMRY_FORMATION_LISTEN_MINUTES:-}" && -n "$_cfg_listen" ]] && MMRY_FORMATION_LISTEN_MINUTES="$_cfg_listen" || true
        fi
    fi

    # WHETHER A SERVER ADDRESS WAS GIVEN AT ALL, recorded before the default replaces an empty one
    # (#32915). The key library (lib-foundation-key.sh, mmry_foundation_identity_known_v) reads
    # MMRY_API_URL after this and would otherwise take the default for an address the session was
    # configured with; a session given none cannot name whose startup memories it would load.
    _MMRY_CFG_URL_GIVEN=0
    [[ -n "$MMRY_API_URL" ]] && _MMRY_CFG_URL_GIVEN=1
    # Apply defaults
    MMRY_API_URL="${MMRY_API_URL:-$_MMRY_DEFAULT_URL}"
    MMRY_FOUNDATION_REINJECT="${MMRY_FOUNDATION_REINJECT:-true}"
    MMRY_FOUNDATION_TOKEN_CAP="${MMRY_FOUNDATION_TOKEN_CAP:-1500}"
    MMRY_FOUNDATION_REFRESH_SECONDS="${MMRY_FOUNDATION_REFRESH_SECONDS:-86400}"

    # Auto-detect auth method if not set
    if [[ -z "$MMRY_AUTH_METHOD" && -n "$MMRY_API_KEY" ]]; then
        MMRY_AUTH_METHOD="apikey"
    fi

    _MMRY_CONFIG_LOADED=1
}

# ============================================================================
# 3. FOUNDATION CACHE (#30579)
# ============================================================================

_mmry_mtime() {
    # Epoch mtime of a file, cross-platform. Echoes 0 if missing.
    if stat --version &>/dev/null 2>&1; then
        stat -c %Y "$1" 2>/dev/null || echo 0
    else
        stat -f %m "$1" 2>/dev/null || echo 0
    fi
}

# THE FOUNDATION SET IS ONE FILE: A RECORD LINE, THE SET, A TRAILER (#31597).
#
# WHY A RECORD AT ALL (#31583). On 2026-09-18 this cache held four bytes - the literal "- x" - while
# the account held twelve Foundation directives. Every turn for roughly six hours was produced by an
# assistant that had been handed that stub and told it was the account's authoritative guidance.
# Nothing warned, because the only precondition the reader checked was that the file was not empty.
# The writer now records what it wrote, and the reader refuses a copy that is not byte-for-byte what
# its record describes. It does not prove who wrote it: the file is plain text in a directory
# anything can write, so a program that rewrites record and set together is accepted. The claim is
# consistency, not provenance (corrected after #31583 QA round 5, matching the README).
#
# WHY ONE FILE (#31597). The record used to be a second file, the manifest, beside the set. Each
# landed by its own rename, so a reader between the two renames saw a new record against an old set
# and refused a healthy one, and that turn ran with no directives and no warning that mattered: QA
# measured 225 refusals in 2,808 reads during a refresh, 8 percent. Two files cannot be renamed as
# one act. The record is now the first line of the same file, so one rename replaces both.
#
# ONE FILE IS NOT ENOUGH ON ITS OWN. A reader that opens the file more than once during one check
# can still straddle a replacement, and an attempt measured 46 refusals in 177 reads for exactly that
# reason. So the reader below takes ONE copy into memory and answers every question, and hands back
# the set itself, from that copy. The per-prompt hook used to verify the file and then read it again
# to deliver it, so a replacement between the two delivered bytes that had never been checked.
#
# A NEW NAME, mmry-foundation-set.md. Plugin 2.9.1 writes mmry-foundation.md with no record at all.
# Sharing that name let a 2.9.1 session's daily refresh rewrite the file underneath this version's
# record, which then refused it as damaged until its own next write. Each version keeps its own file
# now, so they cannot interfere, and a file written by an earlier version is never read here.
#
# A NAME PER ACCOUNT AND SERVER, mmry-foundation-set.<key>.md (#32889). One machine-wide name let a
# Codex session on the Integration test account rewrite the file under a production Claude Code
# session, which then injected the other account's one directive and reported it VERIFIED. The key
# is hashed from the API URL and the API key this session is configured with (lib-foundation-key.sh),
# so two sessions share a file only when they are one account on one server, and the record line
# carries the same key so a copy under the wrong name is refused rather than injected ("foreign").
# The unkeyed mmry-foundation-set.md and mmry-foundation.session an older plugin left are never read.
#
# THE LAYOUT, exactly:
#   mmry-foundation v3 entries=<n> bytes=<b> cksum=<c> acct=<key>\n
#   <the set: b bytes, POSIX cksum c, one "- topic: content" line per memory>
#   END OF FOUNDATION SET                       (no newline after it)
# The trailer exists because the single read uses $(<file), which drops trailing newlines; with the
# trailer last, no byte the check needs is ever at the end.
#
# WHAT IS RECORDED, and why each field earns its place:
#   entries - the number of Foundation memories, counted by jq from the RESPONSE, not by grepping
#             the file. Content can itself contain lines beginning "- ", so a line count is not a
#             memory count: measured on the account above, 15 such lines for 12 memories.
#   bytes   - the exact byte length of the set.
#   cksum   - POSIX cksum of the set's bytes. Length alone is not validity: a same-length
#             substitution passes a byte count and fails a customer.
#
# COST, measured. One process to verify: cksum over the set held in memory. cksum is POSIX and
# present everywhere this plugin runs; sha256sum is absent on macOS.
MMRY_FND_TRAILER='END OF FOUNDATION SET'

mmry_foundation_set_path() {
    # Usage: mmry_foundation_set_path [dir]   -> <dir>/mmry-foundation-set.<account key>.md (#32889)
    mmry_foundation_set_name_v "${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}"
    printf '%s' "$_MMRY_FND_SET_NAME"
}

# The session marker, named by the same key (#32889): SessionStart writes the session id here and the
# no-session-id fallbacks read it, so one account's start never replaces another account's token.
mmry_foundation_session_path() {
    # Usage: mmry_foundation_session_path [dir]   -> <dir>/mmry-foundation.session.<account key>
    mmry_foundation_session_name_v "${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}"
    printf '%s' "$_MMRY_FND_SESSION_NAME"
}

# ONE verification, used by BOTH readers (#31583 QA round one).
#
# The record regex, the entries=0 check and the checksum comparison were once implemented twice
# verbatim, in userpromptsubmit-foundation.sh and foundation-status.sh, and the duplication produced
# two customer-facing contradictions in two rounds. There is one routine, and both callers format
# their own words from its verdict.
#
# CONTRACT (#31597). mmry_read_foundation_set reads the file ONCE and sets three globals:
#   MMRY_FND_VERDICT  one line:
#                       "ok <entries> <bytes> <cksum>"  rc 0, verified, deliver it; the cksum
#                                                       names this version of the set
#                       "absent" or "empty"             rc 1, nothing to deliver, nothing wrong
#                       "<state>|<customer prose>"      rc 3, refuse
#   MMRY_FND_SET      on rc 0 only: the verified set, less the one newline the writer puts after the
#                     last directive (#31597 r2: a directive's own trailing newlines are kept). A NUL
#                     the service sent is held here as byte 0xFF, see mmry_write_foundation_cache;
#                     every delivery turns it back.
#   MMRY_FND_SETID    on rc 0 only: the set's checksum, which names this version of the set
# Call it directly, never inside $( ): a command substitution is a subshell, and the set would be
# lost with it. mmry_verify_foundation_cache is the same check for a caller that needs only the
# verdict, and keeps the echo-and-return contract it always had.
#
# The STATE token on a refusal exists so a caller can label the condition without matching on
# prose. foundation-status.sh prints a one-word state to the customer, and matching that out of a
# sentence would break the moment the sentence was reworded.
#
# Exit code 2 is not used, so a caller cannot confuse "refused" with a shell error.
# WHOSE SESSION DOES THIS TEMP DIRECTORY BELONG TO (#31583 QA round 4, finding 4c).
#
# SessionStart writes the current session's id here and clears the delivery record beside it.
# Both the per-prompt hook and /mmry:foundation-status need the same answer, so it is asked
# once, here. Two copies of a Foundation question is exactly what round 2 found drifting in
# the verifier, and round 4 found drifting again in the off-switch.
#
# Returns 0 and echoes the token when one is recorded, 1 and echoes nothing otherwise. An
# absent token is not an error: it means nothing has claimed this directory, and every caller
# must then fail SAFE, which for a warning means staying quiet.
mmry_foundation_session_token() {
    local dir="${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}"
    local f t=""
    mmry_foundation_session_name_v "$dir"; f="$_MMRY_FND_SESSION_NAME"
    # Regular files only (#31583 QA round 5): a FIFO put in place of either file blocked the
    # read, and with it every prompt, until the 10-second deadline.
    [[ -f "$f" && -r "$f" ]] && { t="$(<"$f")" 2>/dev/null || t=""; }
    printf '%s' "$t"
    [[ -n "$t" ]]
}

# Did THIS session record a verified delivery? The record carries the id of the session that
# wrote it, so a record left behind by an earlier session on the same machine answers no.
#
# That distinction is the whole of finding 4c. Without it, a brand new session whose fetch
# failed was told its directives had disappeared, on every prompt, when it had never had any.
#
#   0  this session delivered at least once
#   1  it did not, or the record belongs to someone else, or nothing is recorded
# THE SESSION KEY THESE RECORDS ARE FILED UNDER (#31583 QA round 6, R4(c)).
#
# The token above means "the most recent SessionStart in this temp directory", not "this session",
# so with two sessions running, one could be told about the other's delivery. The per-prompt hook
# now reads the real session id from its own payload (session_id is the first field Claude Code
# sends) and the status command has CLAUDE_CODE_SESSION_ID, so the delivery record, the per-part
# outcomes and the in-flight markers are named by the session they belong to. The token remains
# the fallback for a caller that has no session id, which is exactly the old behaviour.
#
# Only characters that are safe in a file name are accepted; anything else is no session id at all.
# Not a dot (#31411 QA round 3, F7): records are named <name>.<session id>.<part>, so "abc.2" would
# name session abc's part-2 record.
mmry_foundation_sid() {
    local sid="${1:-}"
    [[ "$sid" =~ ^[A-Za-z0-9_-]{1,100}$ ]] || sid=""
    printf '%s' "$sid"
}

# The value a record is stamped with: the session id when there is one, else the token.
mmry_foundation_session_key() {
    local dir="${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}" sid
    sid="$(mmry_foundation_sid "${2:-}")"
    if [[ -n "$sid" ]]; then printf '%s' "$sid"; return 0; fi
    mmry_foundation_session_token "$dir"
}

# Where this session's delivery record lives: mmry-foundation.status.<account key>.<session id>, and
# with no id mmry-foundation.status.<account key>.none (#32915, QA round 1, requirement 2; #33363).
# It was the bare mmry-foundation.status with no id, one name for every id-less session on the
# machine whatever its account, and the id alone with one, which two accounts share when a session
# is resumed under the second. The per-prompt hook spells the same name from the same routine.
mmry_foundation_record_path() {
    local dir="${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}" sid
    sid="$(mmry_foundation_sid "${2:-}")"
    mmry_foundation_session_part_v "$sid"
    printf '%s/mmry-foundation.status.%s' "$dir" "$_MMRY_FND_SESSION_PART"
}

# Where part $3 (1 to 6, default 1) of this session's outcome record lives, named the same way:
# mmry-foundation.outcome.<session part>[.<part number>]. Spelled here for the status command; the
# per-prompt hook writes the same names.
mmry_foundation_outcome_path() {
    local dir="${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}" sid part="${3:-1}"
    sid="$(mmry_foundation_sid "${2:-}")"
    mmry_foundation_session_part_v "$sid"
    printf '%s/mmry-foundation.outcome.%s' "$dir" "$_MMRY_FND_SESSION_PART"
    [[ "$part" =~ ^[0-9]+$ ]] && (( part > 1 )) && printf '.%s' "$part"
    return 0
}

# Did THIS session record a verified delivery? The record is named by the session and stamped with
# its key, so a record left by another session, concurrent or earlier, answers no.
#
#   0  this session delivered at least once
#   1  it did not, or the record belongs to someone else, or nothing is recorded
mmry_foundation_delivered_this_session() {
    local dir="${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}" sid="${2:-}"
    local rec key rec_line rec_tok
    rec="$(mmry_foundation_record_path "$dir" "$sid")"
    [[ -f "$rec" && -r "$rec" ]] || return 1
    key="$(mmry_foundation_session_key "$dir" "$sid")" || return 1
    [[ -n "$key" ]] || return 1
    rec_line="$(<"$rec")" 2>/dev/null || return 1
    rec_tok="${rec_line%% *}"
    [[ -n "$rec_tok" && "$rec_tok" == "$key" ]]
}

# The delivery record with its stamp removed, for printing to a customer.
mmry_foundation_delivery_detail() {
    local dir="${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}" sid="${2:-}" rec line=""
    rec="$(mmry_foundation_record_path "$dir" "$sid")"
    [[ -f "$rec" && -r "$rec" ]] && { line="$(<"$rec")" 2>/dev/null || line=""; }
    printf '%s' "${line#* }"
}

# A SET WAS STORED FOR THIS SESSION (#31597).
#
# With two files, a set deleted after it was written left its manifest behind, and the manifest was
# the evidence that something was missing: the customer was told "the manifest records N Foundation
# directives but the cache holding them is missing", on the next prompt, whether or not the set had
# been delivered yet. With the record inside the set file, deleting the file deletes the evidence,
# and a set removed before its first delivery in a session would have been silent. So SessionStart
# leaves this marker after it stores a set, holding the number of directives, and a missing set is
# reported in the words it always was. It is named by the session, like the delivery record, so a
# marker left by another session never makes this one claim a loss. The writer leaves it itself, on
# its success path, since #31597 r2: a set stored by the per-prompt refresh needs it as much as one
# stored by SessionStart.
mmry_foundation_stored_path() {
    local dir="${1:-${MMRY_TMPDIR:-${TMPDIR:-/tmp}}}" key
    key="$(mmry_foundation_session_key "$dir" "${2:-}")" || return 1
    [[ -n "$key" ]] || return 1
    # The token "unknown" carries the account key in front (#32915, QA round 1, requirement 2): the
    # per-prompt hook reads this marker under the same name (its _FND_KEY), and two accounts with no
    # session id used to share mmry-foundation.stored.unknown.
    mmry_foundation_session_part_v "$key"
    printf '%s/mmry-foundation.stored.%s' "$dir" "$_MMRY_FND_SESSION_PART"
}

# Usage: mmry_foundation_mark_stored <dir> <sid> <entries>
mmry_foundation_mark_stored() {
    local p
    p="$(mmry_foundation_stored_path "$1" "$2")" || return 1
    [[ "$3" =~ ^[0-9]+$ ]] || return 1
    # Written in place, so never through a link or into another user's file (#33652).
    mmry_foundation_writable_name "$p" || return 1
    printf '%s' "$3" > "$p" 2>/dev/null
}

# Echoes the number of directives stored for this session and returns 0, or returns 1 when no set
# was stored for it. Only digits are believed: the marker sits in a shared temp directory.
mmry_foundation_stored_entries() {
    local p n=""
    p="$(mmry_foundation_stored_path "$1" "$2")" || return 1
    [[ -f "$p" && -r "$p" ]] || return 1
    n="$(<"$p")" 2>/dev/null || return 1
    [[ "$n" =~ ^[0-9]{1,9}$ ]] || return 1
    printf '%s' "$n"
}

# ONE OPEN OF THE SET FILE, into the caller's local "raw" (bash scope is dynamic, so no copy is
# made). Its own function so the three-try retry below can be tested by making it fail on purpose
# (#31597 r2, TC6): a real rename window cannot be summoned on demand.
_mmry_fnd_open() {
    [[ -f "$1" && -r "$1" ]] && raw="$(<"$1")" 2>/dev/null
}

mmry_read_foundation_set() {
    # Usage: mmry_read_foundation_set <set-file>     (call directly, never inside $( ))
    # Sets MMRY_FND_VERDICT and, on success, MMRY_FND_SET. See the contract above.
    local cache="$1"
    MMRY_FND_VERDICT=""
    MMRY_FND_SET=""
    MMRY_FND_SETID=""
    # The file exactly as read, on rc 0 only (#31893): the per-prompt hook keeps it beside the parts it
    # prepared and serves them only while the file still reads the same.
    MMRY_FND_RAW=""

    # THE ONE READ (#31597). Every answer below comes from this copy and nothing reopens the file,
    # so a replacement that lands while this runs either happened before the read, and the new set
    # is checked whole, or after it, and the old set is checked whole. $(<file) rather than
    # read -d '': measured on this Windows host, read -d '' took 2,226 ms on a 1 MB set because it
    # reads a byte at a time, and $(<file) took 58 ms. $(<file) drops trailing newlines, which is
    # why the writer ends the file with a trailer line: nothing the check needs comes last.
    #
    # AN OPEN THAT FAILS DURING A REPLACEMENT IS RETRIED (#31597, measured on Windows). Git Bash
    # replaces a file by rename, and an open that lands inside that rename can fail with "No such
    # file or directory" even though the file is never absent to an existence test: 1 failed read in
    # 3,000 against a file being renamed over continuously, 0 of 3,000 existence tests failing. A
    # failed open is therefore tried again before it means anything. The retry rereads the WHOLE
    # file, so it is still one copy that every answer below comes from. A file that is really
    # absent costs three existence tests and no process. Regular files only: a FIFO put in its
    # place blocked the read, and every prompt with it, until the deadline (#31583 QA round 5).
    local raw="" _try _got=0
    for _try in 1 2 3; do
        if _mmry_fnd_open "$cache"; then
            _got=1
            break
        fi
    done
    if (( _got == 0 )); then
        if [[ ! -e "$cache" ]]; then
            MMRY_FND_VERDICT="absent"
            return 1
        fi
        MMRY_FND_VERDICT='unreadable|the cached directives could not be read for verification'
        return 3
    fi

    # Bytes, not characters, from here on: the record counts bytes, and byte-wise pattern work
    # avoids the multibyte rescans that cost seconds on large sets (#31411 QA, performance).
    local LC_ALL=C
    local re='^mmry-foundation v3 entries=([0-9]+) bytes=([0-9]+) cksum=([0-9]+) acct=([0-9a-f]{16})$'
    local header="${raw%%$'\n'*}" body="" exp_entries exp_bytes exp_cksum exp_acct
    # THE RECORD IS THE FIRST LINE, AND ITS ABSENCE IS A REFUSAL. The state token and the words
    # are the ones the separate manifest file had, because to the customer it is the same fault:
    # what was stored cannot be shown to be the account's own. A file of plain directives with no
    # record - the four-byte "- x" stub of 2026-09-18 - lands here.
    if [[ "$header" == "$raw" || ! "$header" =~ $re ]]; then
        MMRY_FND_VERDICT='bad-manifest|the manifest describing the cached directives is unreadable, so they cannot be shown to be the account'"'"'s own'
        return 3
    fi
    exp_entries="${BASH_REMATCH[1]}"; exp_bytes="${BASH_REMATCH[2]}"; exp_cksum="${BASH_REMATCH[3]}"; exp_acct="${BASH_REMATCH[4]}"
    # THE RECORD NAMES THE ACCOUNT AND SERVER IT WAS STORED FOR, AND IT MUST BE THIS ONE (#32889). The
    # file is already named by that key, so this is reached only by a copy put under the wrong name, a
    # key collision, or a reader whose own key is computed differently: in every case the set cannot be
    # shown to be this account's, and it is refused before a byte of it is believed.
    mmry_foundation_account_key_v
    if [[ "$exp_acct" != "$_MMRY_FND_ACCT" ]]; then
        MMRY_FND_VERDICT='foreign|the stored directives belong to a different account or server than the one this session is configured for, so they are not this account'"'"'s own'
        return 3
    fi
    body="${raw#*$'\n'}"
    # The trailer is removed when it is there. When it is not, the body is left as read and the
    # byte count below decides: a set cut short loses its trailer and fails on length.
    [[ "$body" == *"$MMRY_FND_TRAILER" ]] && body="${body%"$MMRY_FND_TRAILER"}"

    # A genuinely empty set is valid, and an entries=0 claim is still a claim about the set.
    if (( exp_entries == 0 )); then
        if [[ -n "$body" ]]; then
            MMRY_FND_VERDICT='inconsistent|the manifest records no directives at all, but the cached file holds directives, so the two do not describe the same set'
            return 3
        fi
        MMRY_FND_VERDICT="empty"
        return 1
    fi

    local act_bytes=${#body}
    if [[ "$act_bytes" != "$exp_bytes" ]]; then
        MMRY_FND_VERDICT="$(printf 'size|the cached directives are %s bytes but the manifest records %s, so the file is not the set that was stored' "$act_bytes" "$exp_bytes")"
        return 3
    fi

    local act_cksum act_count
    # WITHIN A TIME LIMIT WHEN THE CALLER GIVES ONE (#31893). The per-prompt hook verifies in its own
    # process, with no worker to kill, so it passes the seconds it has left in MMRY_FND_CKSUM_SECS and a
    # cksum that has not answered by then is a verdict of its own, "slow", rc 4, never a wait past the
    # hook's limit. The cksum is left to finish on its own; it holds none of the caller's descriptors
    # beyond its pipe, so nothing that reads the hook waits for it. Without the variable, unchanged.
    #
    # THE CLOCK DECIDES A TIMEOUT, NOT THE STATUS (#31893 QA round 2, as lib-hookread.sh does). bash 4
    # and later report a read -t that ran out of time with a status above 128; the bash 3.2 macOS ships
    # returns 1, the same as a read that found nothing. Trusting the status alone made a slow check on a
    # Mac "unreadable", a refusal, and the person was shown a notice with a false cause. So a read that
    # failed once the time given has passed is a timeout, whatever its status.
    #
    # ONE PROCESS FOR THE CHECK, NOT THREE (#31893 QA round 2). The set ends in the writer's newline, so
    # a here-string, which adds one, gives cksum exactly the same bytes as printf '%s' did, and cksum
    # replaces the subshell instead of being one end of a pipeline beside a forked printf. A set that does
    # not end in a newline takes the pipeline, as before. On a loaded Windows machine each process saved
    # is a second or more of the prompt's 20.
    if [[ "${MMRY_FND_CKSUM_SECS:-}" =~ ^[1-9][0-9]*$ ]]; then
        local _ck_rc=0 _ck_t0=$SECONDS
        if [[ "$body" == *$'\n' ]]; then
            read -r -t "$MMRY_FND_CKSUM_SECS" act_cksum act_count < <(exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; exec cksum 2>/dev/null <<<"${body%$'\n'}") || _ck_rc=$?
        else
            read -r -t "$MMRY_FND_CKSUM_SECS" act_cksum act_count < <(exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-; printf '%s' "$body" | cksum 2>/dev/null) || _ck_rc=$?
        fi
        if (( _ck_rc > 128 )) || { (( _ck_rc != 0 )) && (( SECONDS - _ck_t0 >= MMRY_FND_CKSUM_SECS )); }; then
            MMRY_FND_VERDICT='slow|the cached directives could not be checked in the time this prompt allows'
            return 4
        fi
    else
        read -r act_cksum act_count < <(printf '%s' "$body" | cksum 2>/dev/null)
    fi
    if [[ ! "$act_cksum" =~ ^[0-9]+$ ]]; then
        MMRY_FND_VERDICT='unreadable|the cached directives could not be read for verification'
        return 3
    fi
    if [[ "$act_cksum" != "$exp_cksum" ]]; then
        MMRY_FND_VERDICT='contents|the cached directives are the right length but their contents do not match the stored set'
        return 3
    fi

    # Verified bytes that are nothing but whitespace. The record agrees with the set and the set
    # says nothing, so injecting it would frame a blank as the account's guidance. A search for one
    # character, not a rewrite of the whole set (#31411 QA, performance).
    if [[ ! "$body" =~ [^[:space:]] ]]; then
        MMRY_FND_VERDICT='blank|the cached directives verified but contain no readable text'
        return 3
    fi

    # ONE NEWLINE REMOVED, THE WRITER'S OWN (#31597 r2, TC5). jq ends every directive with a
    # newline, so the set ends with one the service never sent, and that one is removed. Any before
    # it belong to the last directive and are kept: this used to remove trailing newlines in a loop,
    # as $(<file) did for the old cache, and a directive ending in two newlines arrived with none.
    # The account page's set-size count is unchanged by this: 5 characters of framing per memory,
    # less the final newline.
    body="${body%$'\n'}"
    MMRY_FND_SET="$body"
    MMRY_FND_SETID="$exp_cksum"
    MMRY_FND_RAW="$raw"
    # The checksum is the verdict's fourth field (#31411 QA round 2): the hook names the set's
    # version in every part and record, and the by-reference copy is checked against it.
    MMRY_FND_VERDICT="ok ${exp_entries} ${act_bytes} ${exp_cksum}"
    return 0
}

# The same check for a caller that needs only the verdict, with the contract it always had: echo
# the verdict line, return 0, 1 or 3. foundation-status.sh uses this.
mmry_verify_foundation_cache() {
    mmry_read_foundation_set "$1"
    local rc=$?
    printf '%s' "$MMRY_FND_VERDICT"
    return "$rc"
}

# THE ONE PREFIX BOTH WRITER PATHS READ A RESPONSE THROUGH (#33480). $m is the memories: the
# "memories" of a moment's answer, or the response itself when it is a bare array, as before #33480.
# An object without a "memories" array makes $m null, and iterating null fails the jq, so the write
# fails rather than store an empty set the service never sent. $rep is the service's own report.
_MMRY_FND_MOMENT_JQ='(if type == "object" then . else {memories: .} end) as $r
  | $r.memories as $m
  | "\($r.count // "-") \($r.characters // "-") \(if $r.overReportedSize == null then "-" else ($r.overReportedSize | tostring) end)" as $rep'

# THE SWITCH THAT STOPS THIS jq WRITING CARRIAGE RETURNS THE SERVICE DID NOT SEND, into _MMRY_JQB:
# "-b" for a jq that turns each newline it prints into CR LF (a native Windows jq), else empty. Asked
# once per process and kept. Taken out of mmry_write_foundation_cache (#33480) so the memories file a
# start or a reload writes is byte for byte what the service sent too: a memory's own newlines arrived
# in it as CR LF on Windows.
_mmry_jqb_v() {
    local probe
    if [[ -n "${_MMRY_JQB_FOR:-}" && "$_MMRY_JQB_FOR" == "$MMRY_JQ" ]]; then
        return 0
    fi
    _MMRY_JQB=""
    if [[ "${_MMRY_HOST_V:-}" == "codex" && "${_MMRY_JQ_CR_FOR:-}" == "$MMRY_JQ" ]]; then
        # Asked already, of this jq, when it was chosen (_mmry_jq_codex_probe above).
        probe=""
        [[ "${_MMRY_JQ_CR:-0}" == "1" ]] && probe=$'\r'
    elif [[ "${_MMRY_HOST_V:-}" == "codex" ]]; then
        probe="$("$MMRY_JQ" -j . <<<'"x\ny"' 2>/dev/null)"
    else
        probe="$(printf '%s' '"x\ny"' | "$MMRY_JQ" -j . 2>/dev/null)"
    fi
    [[ "$probe" == *$'\r'* ]] && _MMRY_JQB="-b"
    _MMRY_JQB_FOR="$MMRY_JQ"
    return 0
}

mmry_write_foundation_cache() {
    # Usage: mmry_write_foundation_cache <response-json> <set-file> [session-id]
    # Writes the Foundation-tier memories (topic + content) as ONE file: the record line, the set,
    # the trailer. The hook applies framing at inject time, so the set holds just the data.
    #
    # THE RESPONSE IS THE SERVICE'S ANSWER FOR ONE MOMENT (#33480, DD-172): the object
    # GET /api/memories/foundation?moment=every-message returns, whose "memories" are exactly the ones
    # the account chose to send with every message, in the account's order. They are written as they
    # came; nothing here chooses among them. A bare array (the shape this took before #33480) is still
    # read the same way. An object with no "memories" array fails the write and leaves the existing
    # file alone. The service's own report of the set (count, characters, over the reported size) is
    # left in MMRY_FND_MOMENT_REPORT as "<count> <characters> <true|false>", "-" for what it did not say.
    #
    # Returns 0 only when the new file is in place. On any failure the EXISTING file is left
    # exactly as it was.
    #
    # THE SESSION ID, when given, is the session the set is stored for: on success the writer leaves
    # the stored marker for it (#31597 r2, R3). Every writer comes here, SessionStart and the
    # per-prompt refresh alike, so a set stored by either and removed before its first delivery is
    # reported missing. Only SessionStart used to leave the marker, so a session whose own fetch
    # failed and whose set then arrived by refresh lost it in silence.
    local resp="$1" cache="$2" sid="${3:-}"
    local body tmp entries sum count

    [[ -n "${MMRY_JQ:-}" ]] || return 1

    # WRITE TO TEMPORARY FILES, NEVER STRAIGHT TO THE SET (#31583). A redirect at the final name
    # truncates the customer's good set before jq has said whether it has anything to put there.
    #
    # A NUL IS STORED AS BYTE 0xFF, AND DELIVERED AS A NUL (#31597 r2, TC5). bash cannot hold a NUL
    # in a variable, and the single read holds the set in one, so a NUL in the file would come up
    # short and the set would be refused on every prompt. Round 1 dropped NULs here, and QA counted
    # 16 bytes delivered for 17 sent. jq writes only valid UTF-8, and 0xFF is never part of valid
    # UTF-8, so a 0xFF in the stored set can only be a NUL the service sent. One-for-one, so the
    # record's byte count is the service's; every delivery turns it back
    # (mmry_foundation_restore_nul, and the JSON escape in the per-prompt hook).
    body="${cache}.body.$$"
    tmp="${cache}.new.$$"

    # NO CARRIAGE RETURNS THAT THE SERVICE DID NOT SEND (#31597). A native Windows jq writes in text
    # mode, so every newline it prints - the one after each memory and every one inside a memory -
    # arrived in the stored set as CR LF, and the assistant was handed characters the account never
    # wrote. jq's -b switches that off, but jq 1.6 and earlier on other platforms do not all accept
    # it, so it is used only when this jq is seen to convert: one probe, here, where the set is
    # written, never on the per-prompt path.
    local jqb=""
    _mmry_jqb_v
    jqb="$_MMRY_JQB"

    # ON CODEX, THE SAME FILE WITH FEWER PROCESSES (#33062 fix round 7). This writer runs inside Codex's
    # session start, before the memories are handed over, and below it is about twenty processes: on
    # Windows 3 to 5 s of the start's budget, measured. So on Codex: ONE jq gives the entry count and the
    # set (the count on the first line), into the temp file; the set is read back with the read builtin,
    # which holds it whole because tr has already turned every NUL into 0xFF; the temp file is rewritten
    # with the set alone for cksum, then with the record line, the set and the trailer, and renamed. No
    # cat, no second jq, no rm. Byte for byte the file the steps below write (unit test:
    # foundation-writer-codex.bats). Claude Code keeps the steps below.
    # The same jq also gives the response's own length, first, into MMRY_FND_RESPONSE_LENGTH: Codex's
    # session start reports it as the number of memories loaded, and would otherwise start a jq for it.
    if [[ "${_MMRY_HOST_V:-}" == "codex" ]]; then
        local set_text="" total="" report=""
        MMRY_FND_RESPONSE_LENGTH=""
        MMRY_FND_MOMENT_REPORT=""
        # #34281: and MMRY's built-in directive the answer carries, its version and its text on one line
        # each (MMRY_FND_DIRECTIVE_V and _T), in the same jq: no process for it on Codex's start.
        if ! "$MMRY_JQ" ${jqb:+"$jqb"} -r "${_MMRY_FND_MOMENT_JQ}"' | ($m | length | tostring), $rep, ($r.directive.version // "" | tostring), ($r.directive.text // "" | tostring | gsub("[[:cntrl:]]"; " ")), ([$m[] | select(.memoryTier == "Foundation")] | (length | tostring), (.[] | "- \(.topic): \(.content)"))' <<<"$resp" \
            | LC_ALL=C tr '\000' '\377' \
            > "$tmp" 2>/dev/null
        then
            rm -f "$tmp" 2>/dev/null
            return 1
        fi
        local dv="" dt=""
        { IFS= read -r total; IFS= read -r report; IFS= read -r dv; IFS= read -r dt; IFS= read -r entries; IFS= read -r -d '' set_text; } < "$tmp" 2>/dev/null || true
        total="${total%$'\r'}"
        report="${report%$'\r'}"
        MMRY_FND_DIRECTIVE_V="${dv%$'\r'}" MMRY_FND_DIRECTIVE_T="${dt%$'\r'}"
        entries="${entries%$'\r'}"
        [[ "$total" =~ ^[0-9]+$ && "$entries" =~ ^[0-9]+$ ]] || { rm -f "$tmp" 2>/dev/null; return 1; }
        MMRY_FND_RESPONSE_LENGTH="$total"
        MMRY_FND_MOMENT_REPORT="$report"
        printf '%s' "$set_text" > "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
        read -r sum count < <(cksum < "$tmp" 2>/dev/null)
        [[ "$sum" =~ ^[0-9]+$ && "$count" =~ ^[0-9]+$ ]] || { rm -f "$tmp" 2>/dev/null; return 1; }
        mmry_foundation_account_key_v
        if ! { printf 'mmry-foundation v3 entries=%s bytes=%s cksum=%s acct=%s\n' "$entries" "$count" "$sum" "$_MMRY_FND_ACCT" \
               && printf '%s' "$set_text" \
               && printf '%s' "$MMRY_FND_TRAILER"; } > "$tmp" 2>/dev/null
        then
            rm -f "$tmp" 2>/dev/null
            return 1
        fi
        mv -f "$tmp" "$cache" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
        MMRY_FND_WRITTEN_ENTRIES="$entries"
        # The stored marker, named as mmry_foundation_stored_path names it. With a valid session id the
        # name is written here without the three command substitutions; otherwise the shared function
        # decides, as before. THROUGH THE SESSION PART, NOT THE ID ITSELF (#32915, QA round 2, F-A):
        # the token "unknown", which SessionStart leaves for a session with no id, passes this regex,
        # and spelled as the id it made one bare mmry-foundation.stored.unknown for every Codex account
        # with no session id, while the per-prompt hook looked for the keyed name. The session part
        # routine is builtins only (<account key>.<id>, or <account key>.unknown; #33363 keyed the
        # real id too), so Codex's start pays no process for it.
        if [[ "$sid" =~ ^[A-Za-z0-9_-]{1,100}$ ]]; then
            mmry_foundation_session_part_v "$sid"
            mmry_foundation_writable_name "${cache%/*}/mmry-foundation.stored.${_MMRY_FND_SESSION_PART}" && printf '%s' "$entries" > "${cache%/*}/mmry-foundation.stored.${_MMRY_FND_SESSION_PART}" 2>/dev/null || true
        else
            mmry_foundation_mark_stored "${cache%/*}" "$sid" "$entries" || true
        fi
        return 0
    fi

    MMRY_FND_MOMENT_REPORT=""
    if ! printf '%s' "$resp" \
        | "$MMRY_JQ" ${jqb:+"$jqb"} -r "${_MMRY_FND_MOMENT_JQ}"' | [$m[] | select(.memoryTier == "Foundation")] | .[] | "- \(.topic): \(.content)"' \
        | LC_ALL=C tr '\000' '\377' \
        > "$body" 2>/dev/null
    then
        rm -f "$body" 2>/dev/null
        return 1
    fi

    # Count from the response, not from the file: content can itself hold lines beginning "- ".
    local report=""
    { IFS= read -r entries; IFS= read -r report; } < <(printf '%s' "$resp" | "$MMRY_JQ" -r "${_MMRY_FND_MOMENT_JQ}"' | ([$m[] | select(.memoryTier == "Foundation")] | length), $rep' 2>/dev/null)
    entries="${entries%$'\r'}"
    [[ "$entries" =~ ^[0-9]+$ ]] || { rm -f "$body" 2>/dev/null; return 1; }
    MMRY_FND_MOMENT_REPORT="${report%$'\r'}"

    read -r sum count < <(cksum < "$body" 2>/dev/null)
    [[ "$sum" =~ ^[0-9]+$ && "$count" =~ ^[0-9]+$ ]] || { rm -f "$body" 2>/dev/null; return 1; }

    # Stamped with the account-and-server key this writer is configured for (#32889), the same key the
    # file is named by, so a reader can tell whose set it holds without trusting the name.
    mmry_foundation_account_key_v
    if ! { printf 'mmry-foundation v3 entries=%s bytes=%s cksum=%s acct=%s\n' "$entries" "$count" "$sum" "$_MMRY_FND_ACCT" \
           && cat "$body" \
           && printf '%s' "$MMRY_FND_TRAILER"; } > "$tmp" 2>/dev/null
    then
        rm -f "$tmp" "$body" 2>/dev/null
        return 1
    fi
    rm -f "$body" 2>/dev/null

    # ONE RENAME REPLACES THE RECORD AND THE SET TOGETHER (#31597). The temp name is PID-scoped, so
    # two writers never share a half-written file, and whichever rename lands last wins whole. There
    # is no second file to arrive late.
    mv -f "$tmp" "$cache" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
    MMRY_FND_WRITTEN_ENTRIES="$entries"
    # The set is in place: record that it was stored for this session (R3, above). A marker that
    # cannot be written does not undo a stored set, so this cannot fail the write.
    mmry_foundation_mark_stored "${cache%/*}" "$sid" "$entries" || true
    return 0
}

# A NUL the service sent is held in the stored set as byte 0xFF (see mmry_write_foundation_cache).
# Writes $1 to stdout with each 0xFF turned back into a NUL, for a delivery that writes bytes rather
# than JSON. Costs a process only when the set holds one.
mmry_foundation_restore_nul() {
    local LC_ALL=C
    if [[ "$1" == *$'\xff'* ]]; then
        # NAMED ON THE COMMAND: the local above reaches a child only when LC_ALL was exported already,
        # which a Mac's Terminal does not do. Its tr then refuses 0xFF as no UTF-8 character.
        printf '%s' "$1" | LC_ALL=C tr '\377' '\000'
    else
        printf '%s' "$1"
    fi
}

mmry_refresh_foundation_cache() {
    # Usage: mmry_refresh_foundation_cache <working-dir> <cache-file> [session-id]
    # Re-fetches the memories sent with every message and rewrites the Foundation cache ONLY on a
    # successful fetch, so an offline/failed refresh never clobbers a good cache. Returns 0 on refresh.
    # Returns 0 only if the cache AND its manifest were actually rewritten (#31583). It
    # previously returned 0 whenever the FETCH succeeded, regardless of what the write did,
    # so a failed write was indistinguishable from a refreshed cache to every caller.
    # The working directory is no longer used (#33480): the every-message set is the account's, not
    # the directory's. It stays in the signature so every caller is unchanged.
    local cache="$2" sid="${3:-}"
    mmry_store_every_message_set "$cache" "$sid"
}

# MMRY'S BUILT-IN DIRECTIVE, KEPT AS THE SERVICE LAST GAVE IT (#34281).
#
# Usage: mmry_keep_foundation_directive <version> <text>
# The service sends one directive, the same for every account, in each Foundation moment's answer. It is
# kept in mmry-foundation-directive.<key> (lib-foundation-key.sh), "mmry-directive v1 version=N" then the
# text, apart from the account's set, and delivered from there at every moment (session-start.sh,
# foundation-directive.sh). Nothing here writes or changes the account's set.
#   - The same version and text as kept: nothing is written (no process on Codex's start).
#   - New words: written to a staging name and renamed into place, owner-only, never through a link or
#     into another user's file.
#   - An answer with no directive (a service from before #34281): the kept copy is removed, so nothing
#     is delivered that the service no longer says.
mmry_keep_foundation_directive() {
    local v="${1:-}" t="${2:-}" dir="${MMRY_TMPDIR:-${TMPDIR:-/tmp}}" f cur="" want
    mmry_foundation_directive_name_v "$dir"
    f="$_MMRY_FND_DIRECTIVE_NAME"
    [[ -n "$f" ]] || return 1
    if [[ ! "$v" =~ ^[0-9]{1,6}$ || -z "${t//[[:space:]]/}" ]]; then
        if [[ -e "$f" || -L "$f" ]]; then
            mmry_foundation_writable_name "$f" && rm -f "$f" 2>/dev/null
        fi
        return 0
    fi
    mmry_foundation_writable_name "$f" || return 1
    want="mmry-directive v1 version=${v}"$'\n'"${t}"
    [[ -f "$f" ]] && { IFS= read -r -d '' cur < "$f" 2>/dev/null || true; }
    [[ "$cur" == "$want" ]] && return 0
    ( umask 077; printf '%s' "$want" > "${f}.w.$$" ) 2>/dev/null || { rm -f "${f}.w.$$" 2>/dev/null; return 1; }
    mv -f "${f}.w.$$" "$f" 2>/dev/null || { rm -f "${f}.w.$$" 2>/dev/null; return 1; }
    return 0
}

# THE MEMORIES SENT WITH EVERY MESSAGE ARE ASKED OF THE SERVICE, NEVER CHOSEN HERE (#33480, DD-172).
#
# Usage: mmry_store_every_message_set <cache-file> [session-id]
# Asks GET /api/memories/foundation?moment=every-message and stores its memories as the set the
# per-prompt hook sends, through the one writer, so the record, the verification, the parts and the
# by-reference path are what they always were. Until #33480 this set was the Foundation memories of
# the startup response, so it held every Foundation memory; now it holds exactly the ones the
# account chose for every message. The plugin never filters a set it has cached: a failed request
# stores nothing, leaves the existing file alone and returns 1, and the caller says so.
#
# What the service said about the set is kept in the moment's report file (see
# mmry_foundation_note_moment). When none is chosen for every message, the service is asked once how
# many Foundation memories the account has, so the person can be told "none is chosen" rather than
# "you have none" (MMRY_FND_ACCOUNT_FOUNDATION, empty when it could not be learnt).
mmry_store_every_message_set() {
    local cache="$1" sid="${2:-}" total=""
    MMRY_FND_ACCOUNT_FOUNDATION=""
    MMRY_FND_DIRECTIVE_V="" MMRY_FND_DIRECTIVE_T=""
    mmry_get_foundation_moment every-message >/dev/null 2>&1 || return 1
    mmry_write_foundation_cache "$MMRY_RESPONSE" "$cache" "$sid" || return 1
    # #34281: MMRY's built-in directive, kept apart from the set just written. Codex's writer read it in
    # its own jq; here one jq reads it. Best effort: a directive that cannot be kept changes nothing
    # about the account's set.
    if [[ "${_MMRY_HOST_V:-}" != "codex" ]]; then
        { IFS= read -r MMRY_FND_DIRECTIVE_V; IFS= read -r MMRY_FND_DIRECTIVE_T; } < <("$MMRY_JQ" -r \
            '(if type == "object" then (.directive.version // "" | tostring), (.directive.text // "" | tostring | gsub("[[:cntrl:]]"; " ")) else "", "" end)' \
            <<<"$MMRY_RESPONSE" 2>/dev/null) || true
        MMRY_FND_DIRECTIVE_V="${MMRY_FND_DIRECTIVE_V%$'\r'}" MMRY_FND_DIRECTIVE_T="${MMRY_FND_DIRECTIVE_T%$'\r'}"
    fi
    mmry_keep_foundation_directive "$MMRY_FND_DIRECTIVE_V" "$MMRY_FND_DIRECTIVE_T" || true
    if [[ "${MMRY_FND_WRITTEN_ENTRIES:-}" == "0" ]] && mmry_get_foundation_overview >/dev/null 2>&1; then
        total="$("$MMRY_JQ" -r '.memories | length' <<<"$MMRY_RESPONSE" 2>/dev/null)"
        total="${total%$'\r'}"
        [[ "$total" =~ ^[0-9]+$ ]] && MMRY_FND_ACCOUNT_FOUNDATION="$total"
    fi
    mmry_foundation_note_moment every-message "${MMRY_FND_MOMENT_REPORT:-}" "$MMRY_FND_ACCOUNT_FOUNDATION"
    return 0
}

# Usage: mmry_foundation_note_moment <moment> "<count> <characters> <true|false>" [account foundation count]
# Writes the moment's report file, "count=N characters=C over=true|false foundation=T|-". One short line
# by one redirect, with no temp and rename: that would be a process on Codex's session start, and a
# reader that ever met half a line would find a field missing and say it does not know. Best effort: a
# report that cannot be written changes nothing about what is sent.
mmry_foundation_note_moment() {
    local moment="$1" rep="${2:-}" fnd="${3:-}" c="-" ch="-" ov="-" dir="${MMRY_TMPDIR:-${TMPDIR:-/tmp}}"
    read -r c ch ov <<<"$rep" || true
    [[ "$c" =~ ^[0-9]+$ ]] || c="-"
    [[ "$ch" =~ ^[0-9]+$ ]] || ch="-"
    [[ "$ov" == true || "$ov" == false ]] || ov="-"
    [[ "$fnd" =~ ^[0-9]+$ ]] || fnd="-"
    mmry_foundation_moment_report_name_v "$dir" "$moment"
    # Written in place, so never through a link or into another user's file (#33652).
    mmry_foundation_writable_name "$_MMRY_FND_MOMENT_REPORT_NAME" || return 0
    printf 'count=%s characters=%s over=%s foundation=%s\n' "$c" "$ch" "$ov" "$fnd" \
        > "$_MMRY_FND_MOMENT_REPORT_NAME" 2>/dev/null || true
    return 0
}

# ============================================================================
# 2. AUTHENTICATION
# ============================================================================

# THE SETUP COMMAND THIS CLIENT NAMES BELONGS TO THE HOST IT IS SERVING (#31245 QA round 6).
#
# Two messages in this file told every customer to "Run /mmry:setup": the one printed when there
# is no credential at all, and the one printed when the stored credential is rejected with a 401.
# Both are reachable on Codex - lib-host.sh's own header names the first of them as the defect it
# was written to fix - and Codex has no typed slash commands, so both handed a stuck customer a
# string that does nothing on their machine. Round 5 fixed the credential RESOLUTION underneath
# these messages and left the messages themselves.
#
# GUARDED, BECAUSE THIS CLIENT IS SOURCED FROM DIRECTORIES SOMEBODY ELSE ASSEMBLED. lib-jq.sh
# sources lib-host.sh and this file sources lib-jq.sh, so a real install always has the resolver -
# but hook-guard.sh documents why curated handler copies exist, and one lives in the test suite
# today. Without the resolver the literal is exactly what this file printed before #31245, which
# is the right floor for a message whose only job is to be followable.
_mmry_setup_ref() {
    if declare -F mmry_host_command_ref >/dev/null 2>&1; then
        mmry_host_command_ref setup && return 0
    fi
    printf '/mmry:setup'
}

# The header into _MMRY_AUTH_HEADER, in this shell, or return 1 (#31976). _mmry_request used to take
# the header by command substitution, a process before every request, and the per-prompt formation
# check makes one request before every prompt.
_mmry_auth_header_v() {
    _MMRY_AUTH_HEADER=""
    if [[ "$MMRY_AUTH_METHOD" == "apikey" && -n "$MMRY_API_KEY" ]]; then
        _MMRY_AUTH_HEADER="X-Api-Key: ${MMRY_API_KEY}"
        return 0
    fi
    return 1
}

_mmry_get_auth_header() {
    if _mmry_auth_header_v; then
        echo "$_MMRY_AUTH_HEADER"
        return 0
    fi

    MMRY_RESPONSE="No API key configured. Run $(_mmry_setup_ref) to configure your account."
    return 1
}

# ============================================================================
# 4. CORE HTTP
# ============================================================================

# A NEW, EMPTY FILE OF ONE'S OWN FOR A REQUEST, WITH NO PROCESS (#33480), into _MMRY_TMPF:
# <prefix>-<pid>-<random>. `$(mktemp)` was two processes on Windows for every request, and #33480 adds a
# request to Codex's session start, which is held to a process count (codex-start-budget.bats).
# noclobber refuses an existing regular file, and a link to one, and creates a new file with O_EXCL.
# It does NOT refuse an existing non-regular file: a FIFO, or a link to a device such as /dev/null, is
# opened and written through. So a name is used only if, after the create, it is a regular file and
# not a link: a regular file that was there first would have been refused, so this one is ours.
# Anything else at the name is left as it was and another number is tried. noclobber is set only for
# the one redirect, and left as the caller had it. If no name can be had, mktemp is used, as before.
_mmry_mktemp_v() {
    local base="$1" i f had_c=0
    case "$-" in *C*) had_c=1 ;; esac
    _MMRY_TMPF=""
    set -C
    for i in 1 2 3 4 5 6 7 8; do
        f="${base}-$$-${RANDOM}${RANDOM}"
        if { : > "$f"; } 2>/dev/null && [[ -f "$f" && ! -L "$f" ]]; then
            _MMRY_TMPF="$f"
            break
        fi
    done
    (( had_c == 1 )) || set +C
    [[ -n "$_MMRY_TMPF" ]] || _MMRY_TMPF="$(mktemp "${base}-XXXXXX")"
    return 0
}

# THE SESSION THIS REQUEST COMES FROM (#34828, DD-219), into _MMRY_SESSION_HEADER, with no process.
# The service's first limit is per session, so a runaway session is refused before it spends its
# person's allowance while the person's other sessions carry on. The id is chosen as mmry_session_id
# (lib-host.sh) chooses it: on Codex CODEX_SESSION_ID first, then CLAUDE_SESSION_ID, then
# CLAUDE_CODE_SESSION_ID, then CODEX_SESSION_ID. It is sent only when it is 1 to 128 characters of
# A-Z a-z 0-9 . _ -, so nothing can be smuggled into the request's headers; otherwise no header. It
# names the conversation only: neither a credential nor content.
_mmry_session_header_v() {
    _MMRY_SESSION_HEADER=""
    local sid=""
    if [[ "${MMRY_HOST:-}" == "codex" && -n "${CODEX_SESSION_ID:-}" ]]; then
        sid="$CODEX_SESSION_ID"
    elif [[ -n "${CLAUDE_SESSION_ID:-}" ]]; then
        sid="$CLAUDE_SESSION_ID"
    elif [[ -n "${CLAUDE_CODE_SESSION_ID:-}" ]]; then
        sid="$CLAUDE_CODE_SESSION_ID"
    elif [[ -n "${CODEX_SESSION_ID:-}" ]]; then
        sid="$CODEX_SESSION_ID"
    fi
    if [[ "$sid" =~ ^[A-Za-z0-9._-]{1,128}$ ]]; then
        _MMRY_SESSION_HEADER="X-MMRY-Session: ${sid}"
    fi
    return 0
}

# HOW LONG A 429 ASKS US TO WAIT (#34828), into _MMRY_RETRY_AFTER, with no process: the Retry-After
# header in whole seconds, else the body's retryAfterSeconds, else empty (an HTTP date, nothing, or
# not a number). Usage: _mmry_retry_after_v HEADER_FILE BODY
_mmry_retry_after_v() {
    _MMRY_RETRY_AFTER=""
    local line name value
    if [[ -f "$1" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            [[ "$line" == *:* ]] || continue
            name="${line%%:*}"
            # Header names are case-insensitive. Compared through a case pattern, not ${name,,},
            # which bash 3.2 (macOS's /bin/bash) does not have.
            case "$name" in
                [Rr][Ee][Tt][Rr][Yy]-[Aa][Ff][Tt][Ee][Rr]) ;;
                *) continue ;;
            esac
            value="${line#*:}"
            value="${value#"${value%%[![:space:]]*}"}"
            value="${value%"${value##*[![:space:]]}"}"
            [[ "$value" =~ ^[0-9]+$ ]] && _MMRY_RETRY_AFTER="$value"
        done < "$1"
    fi
    local body_re='"retryAfterSeconds"[[:space:]]*:[[:space:]]*([0-9]+)'
    if [[ -z "$_MMRY_RETRY_AFTER" && "$2" =~ $body_re ]]; then
        _MMRY_RETRY_AFTER="${BASH_REMATCH[1]}"
    fi
    return 0
}

# A FINISHED REQUEST'S TEMPORARY FILES ARE REMOVED, OR KEPT FOR ONE REMOVAL LATER (#35718). An rm is two
# processes on Windows, and Codex's session start makes two requests before it hands the memories over. So
# session-start.sh, on Codex only, sets _MMRY_REQ_FILES_HELD=1 and removes what is listed in _MMRY_REQ_FILES
# itself, with its own marker, in one rm after its output is closed (_mmry_tmpcheck_cleanup there). Every
# other caller removes them here, as before. Usage: _mmry_request_files_done FILE...
_MMRY_REQ_FILES=()
_mmry_request_files_done() {
    if [[ "${_MMRY_REQ_FILES_HELD:-0}" == "1" ]]; then
        local f
        for f in "$@"; do
            [[ -n "$f" ]] && _MMRY_REQ_FILES+=("$f")
        done
        return 0
    fi
    rm -f "$@"
}

_mmry_request() {
    # Usage: _mmry_request METHOD PATH [BODY]
    # Sets MMRY_HTTP_CODE and MMRY_RESPONSE globals
    # Returns 0 for 2xx, 1 otherwise
    local method="$1"
    local path="$2"
    local body="${3:-}"

    # In this shell (#31976). The failure answer is the one this function always gave: the message
    # _mmry_get_auth_header set was made inside a command substitution and never reached here.
    local auth_header
    _mmry_auth_header_v || {
        MMRY_HTTP_CODE="000"
        MMRY_RESPONSE="Authentication failed"
        return 1
    }
    auth_header="$_MMRY_AUTH_HEADER"

    # A CALLER MAY ASK FOR LESS TIME (#31746). 10 s to connect and 25 s in all is right for a command
    # the person ran and is waiting on. It is wrong inside a hook with a 10 or 15 second budget:
    # Claude Code kills the hook when the budget runs out, shows the person a timeout error, and
    # throws away whatever it had. formation-check.sh sets these two, below its budget, before it
    # asks the service anything. Unset, or not a positive whole number, means the defaults.
    local connect_timeout="${MMRY_HTTP_CONNECT_TIMEOUT:-10}" max_time="${MMRY_HTTP_MAX_TIME:-25}"
    [[ "$connect_timeout" =~ ^[1-9][0-9]*$ ]] || connect_timeout=10
    [[ "$max_time" =~ ^[1-9][0-9]*$ ]] || max_time=25

    local tmp_resp
    _mmry_mktemp_v "${MMRY_TMPDIR}/mmry-resp"; tmp_resp="$_MMRY_TMPF"

    # WAIT AS TOLD, ONCE (#34828, DD-219 point 6). On a 429 the response headers (curl -D) give
    # Retry-After; the body's retryAfterSeconds stands in when the header is not whole seconds. A wait
    # of 1 to MMRY_RETRY_AFTER_MAX seconds (default 10, for a command the person waits on;
    # formation-check lowers it to fit its hook budget, and 0 waits for nothing) is slept, then the
    # same request (method, path and body) is sent once more. A second 429 is returned as it is: one
    # retry per call, never a loop, so clients cannot become a retry storm. Only a 429 is retried.
    local retry_cap="${MMRY_RETRY_AFTER_MAX:-10}"
    [[ "$retry_cap" =~ ^[0-9]+$ ]] || retry_cap=10

    local tmp_hdr
    _mmry_mktemp_v "${MMRY_TMPDIR}/mmry-hdr"; tmp_hdr="$_MMRY_TMPF"

    local curl_args=(-s -o "$tmp_resp" -D "$tmp_hdr" -w '%{http_code}'
        --connect-timeout "$connect_timeout" --max-time "$max_time"
        -X "$method"
        -H "$auth_header"
        -H "Content-Type: application/json; charset=utf-8")
    _mmry_session_header_v
    [[ -n "$_MMRY_SESSION_HEADER" ]] && curl_args+=(-H "$_MMRY_SESSION_HEADER")

    local tmp_body=""
    if [[ -n "$body" ]]; then
        _mmry_mktemp_v "${MMRY_TMPDIR}/mmry-body"; tmp_body="$_MMRY_TMPF"
        printf '%s' "$body" > "$tmp_body"
        curl_args+=(--data-binary "@${tmp_body}")
    fi

    local http_code attempt
    for attempt in 1 2; do
        http_code=$(curl "${curl_args[@]}" "${MMRY_API_URL}${path}") || {
            _mmry_request_files_done "$tmp_resp" "$tmp_body" "$tmp_hdr"
            MMRY_HTTP_CODE="000"
            MMRY_RESPONSE="curl failed"
            return 1
        }

        # Read with the read builtin rather than $(cat), which was two processes (#31976). It keeps
        # what $(cat) kept, trailing newlines dropped; a response with no body, which curl may leave
        # as no file at all, reads as empty.
        MMRY_RESPONSE=""
        if [[ -f "$tmp_resp" ]]; then
            IFS= read -r -d '' MMRY_RESPONSE < "$tmp_resp" || true
        fi
        while [[ "$MMRY_RESPONSE" == *$'\n' ]]; do MMRY_RESPONSE="${MMRY_RESPONSE%$'\n'}"; done

        # Only a first 429 with a wait inside the cap is sent again (see WAIT AS TOLD, ONCE above).
        [[ "$http_code" == "429" && "$attempt" == "1" ]] || break
        _mmry_retry_after_v "$tmp_hdr" "$MMRY_RESPONSE"
        [[ -n "$_MMRY_RETRY_AFTER" && "${#_MMRY_RETRY_AFTER}" -le 6 ]] || break
        (( 10#$_MMRY_RETRY_AFTER >= 1 && 10#$_MMRY_RETRY_AFTER <= retry_cap )) || break
        sleep "$(( 10#$_MMRY_RETRY_AFTER ))"
        : > "$tmp_hdr"
    done
    _mmry_request_files_done "$tmp_resp" "$tmp_body" "$tmp_hdr"
    MMRY_HTTP_CODE="$http_code"
    # #34285: the Formation upgrade refusal, read once here for every Formation request.
    if [[ "$http_code" == "403" && "$path" == /api/formations* ]]; then _mmry_formation_upgrade_note; fi

    # 2xx = success
    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        return 0
    else
        return 1
    fi
}

# THE SERVER'S OWN WORDS, MADE SAFE TO PRINT (#33716). A 402 used to print this plugin's fixed
# "Credits exhausted" text whatever the server said, so a person whose credits were being renewed at
# that moment was told they had run out. The server's sentence is untrusted text that ends up on a
# terminal or in the assistant's context, so it is cleaned first:
#   - newline and tab become a space; every other control character goes, C0 (U+0000 to U+001F,
#     carriage return included), DEL (U+007F) and C1 (U+0080 to U+009F, CSI among them), whether it
#     arrived raw or as a JSON \u escape;
#   - leading and trailing spaces are trimmed;
#   - at most _MMRY_SERVER_TEXT_MAX (300) characters are kept, cut on a character boundary, and
#     "..." is added when anything was cut.
# BUILTINS ONLY, NO PROCESS: the 402 paths this serves (the client's error print, session-start's
# 402 answer) start none today, and on Windows each process is tens of milliseconds.
_MMRY_SERVER_TEXT_MAX=300
# The 32 C1 controls, U+0080 to U+009F, as UTF-8 (C2 80 to C2 9F). Compared as characters, because
# bash 3.2 (macOS's /bin/bash) answers printf '%d' "'c" with the character's FIRST BYTE, not its
# code point: there U+009B reads as 194 (C2), so a code-point range test alone lets a raw CSI through.
_MMRY_C1_CHARS=$'\xc2\x80\xc2\x81\xc2\x82\xc2\x83\xc2\x84\xc2\x85\xc2\x86\xc2\x87\xc2\x88\xc2\x89\xc2\x8a\xc2\x8b\xc2\x8c\xc2\x8d\xc2\x8e\xc2\x8f\xc2\x90\xc2\x91\xc2\x92\xc2\x93\xc2\x94\xc2\x95\xc2\x96\xc2\x97\xc2\x98\xc2\x99\xc2\x9a\xc2\x9b\xc2\x9c\xc2\x9d\xc2\x9e\xc2\x9f'

# Usage: _mmry_server_text_clean_v TEXT   (sets _MMRY_SERVER_TEXT; empty when nothing printable is left)
_mmry_server_text_clean_v() {
    local s="$1" out="" c n i=0 len kept=0 cut=0 utf8=0 u=$'\xc3\xa9' need j b
    # Whether this shell's locale counts UTF-8 characters (one unit per character) or bytes. In a
    # byte locale a character is a lead byte and its continuation bytes, and is kept or cut whole.
    [[ "${#u}" -eq 1 ]] && utf8=1
    # Bounded before it is walked, so a flood costs no more than a sentence; generous enough that
    # stripped controls cannot leave fewer than the cap behind.
    s="${s:0:$(( _MMRY_SERVER_TEXT_MAX * 8 ))}"
    len="${#s}"
    while (( i < len )); do
        c="${s:i:1}"
        printf -v n '%d' "'$c" 2>/dev/null || n=0
        (( n < 0 )) && n=$(( n + 256 ))
        if (( n == 10 || n == 9 )); then
            c=" "
        elif (( n < 32 || n == 127 )); then
            i=$(( i + 1 )); continue
        fi
        if (( utf8 )); then
            # A code point (bash 4 and later) or a lone stray byte in 128 to 159, or a whole C1
            # character matched as text (bash 3.2, where n is the lead byte C2 = 194).
            if (( n >= 128 && n <= 159 )); then i=$(( i + 1 )); continue; fi
            if (( n >= 128 )) && [[ "$_MMRY_C1_CHARS" == *"$c"* ]]; then i=$(( i + 1 )); continue; fi
            if (( kept >= _MMRY_SERVER_TEXT_MAX )); then cut=1; break; fi
            out+="$c"; kept=$(( kept + 1 )); i=$(( i + 1 ))
            continue
        fi
        # A byte locale. A continuation byte with no lead byte before it is not text: dropped.
        if (( n >= 128 && n < 192 )); then i=$(( i + 1 )); continue; fi
        need=1
        if (( n >= 240 && n < 248 )); then need=4
        elif (( n >= 224 )); then need=3
        elif (( n >= 192 )); then need=2
        fi
        (( n >= 248 )) && { i=$(( i + 1 )); continue; }
        # The whole sequence has to be there, or the lead byte is dropped.
        u="$c"; j=1
        while (( j < need )); do
            b="${s:i+j:1}"
            printf -v b '%d' "'$b" 2>/dev/null || b=0
            (( b < 0 )) && b=$(( b + 256 ))
            (( b >= 128 && b < 192 )) || break
            u+="${s:i+j:1}"; j=$(( j + 1 ))
        done
        if (( j < need )); then i=$(( i + 1 )); continue; fi
        # C1 controls in UTF-8 are C2 80 to C2 9F.
        if (( need == 2 && n == 194 )); then
            printf -v b '%d' "'${s:i+1:1}" 2>/dev/null || b=0
            (( b < 0 )) && b=$(( b + 256 ))
            if (( b < 160 )); then i=$(( i + 2 )); continue; fi
        fi
        if (( kept >= _MMRY_SERVER_TEXT_MAX )); then cut=1; break; fi
        out+="$u"; kept=$(( kept + 1 )); i=$(( i + need ))
    done
    while [[ "$out" == " "* ]]; do out="${out# }"; done
    while [[ "$out" == *" " ]]; do out="${out% }"; done
    (( cut )) && [[ -n "$out" ]] && out+="..."
    _MMRY_SERVER_TEXT="$out"
}

# The top-level "error" string of a JSON object response, decoded and cleaned, or empty when the
# body has none: empty, not JSON, no such field, or not a string. Builtins only (see above): a regex
# for the field and a loop for the JSON escapes, \uXXXX (surrogate pairs included) as UTF-8.
# Usage: _mmry_api_error_v [BODY]   (BODY defaults to MMRY_RESPONSE; sets _MMRY_API_ERROR)
_mmry_api_error_v() {
    local body="${1-${MMRY_RESPONSE:-}}" re raw out="" c hex cp lo o1 o2 o3 o4 ch
    _MMRY_API_ERROR=""
    # Only an object, and only the start of it: the server writes "error" first, and a body of any
    # size is then read no further than this.
    body="${body:0:16384}"
    while [[ "$body" == [[:space:]]* ]]; do body="${body#?}"; done
    [[ "$body" == "{"* ]] || return 0
    re='^\{[[:space:]]*("[^"]*"[[:space:]]*:[[:space:]]*("([^"\\]|\\.)*"|[^",{}]*)[[:space:]]*,[[:space:]]*)*"error"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
    [[ "$body" =~ $re ]] || return 0
    raw="${BASH_REMATCH[4]}"
    while [[ -n "$raw" ]]; do
        if [[ "$raw" != *\\* ]]; then out+="$raw"; break; fi
        out+="${raw%%\\*}"
        raw="${raw#*\\}"
        c="${raw:0:1}"; raw="${raw:1}"
        case "$c" in
            n) out+=$'\n' ;;
            t) out+=$'\t' ;;
            r|b|f) ;;
            u)
                hex="${raw:0:4}"
                [[ "$hex" =~ ^[0-9A-Fa-f]{4}$ ]] || { _MMRY_API_ERROR=""; return 0; }
                raw="${raw:4}"
                cp=$(( 16#$hex ))
                if (( cp >= 0xD800 && cp <= 0xDBFF )) && [[ "${raw:0:2}" == "\\u" && "${raw:2:4}" =~ ^[Dd][C-Fc-f][0-9A-Fa-f]{2}$ ]]; then
                    lo=$(( 16#${raw:2:4} )); raw="${raw:6}"
                    cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
                elif (( cp >= 0xD800 && cp <= 0xDFFF )); then
                    continue
                fi
                # Controls are left to the cleaner, which removes them; NUL cannot be held at all.
                (( cp == 0 )) && continue
                if (( cp < 0x80 )); then
                    printf -v o1 '%03o' "$cp"; printf -v ch '%b' "\\0$o1"
                elif (( cp < 0x800 )); then
                    printf -v o1 '%03o' $(( 0xC0 | (cp >> 6) )); printf -v o2 '%03o' $(( 0x80 | (cp & 0x3F) ))
                    printf -v ch '%b' "\\0$o1\\0$o2"
                elif (( cp < 0x10000 )); then
                    printf -v o1 '%03o' $(( 0xE0 | (cp >> 12) )); printf -v o2 '%03o' $(( 0x80 | ((cp >> 6) & 0x3F) ))
                    printf -v o3 '%03o' $(( 0x80 | (cp & 0x3F) ))
                    printf -v ch '%b' "\\0$o1\\0$o2\\0$o3"
                else
                    printf -v o1 '%03o' $(( 0xF0 | (cp >> 18) )); printf -v o2 '%03o' $(( 0x80 | ((cp >> 12) & 0x3F) ))
                    printf -v o3 '%03o' $(( 0x80 | ((cp >> 6) & 0x3F) )); printf -v o4 '%03o' $(( 0x80 | (cp & 0x3F) ))
                    printf -v ch '%b' "\\0$o1\\0$o2\\0$o3\\0$o4"
                fi
                out+="$ch" ;;
            *) out+="$c" ;;
        esac
    done
    _mmry_server_text_clean_v "$out"
    _MMRY_API_ERROR="$_MMRY_SERVER_TEXT"
}

_mmry_print_error() {
    # Format an API error for display. Handles 402 (credits exhausted) specially.
    # Usage: _mmry_print_error [context]
    #   context: optional label like "save" or "search"
    local context="${1:-request}"
    if [[ "$MMRY_HTTP_CODE" == "402" ]]; then
        # The server's own sentence when it sent one (#33716): it is what knows whether the credits
        # ran out or are being renewed right now. The fixed text only when it sent none.
        _mmry_api_error_v
        if [[ -n "$_MMRY_API_ERROR" ]]; then
            printf '%s\n' "$_MMRY_API_ERROR" >&2
            return 0
        fi
        echo "Credits exhausted. Your MMRY AI subscription has run out of API credits." >&2
        echo "Visit https://mmryai.com or contact your admin to add more credits." >&2
    elif [[ "$MMRY_HTTP_CODE" == "403" && "$context" == "search" ]]; then
        # #32107: a refused search is the service saying this account may not read memories right now
        # (an expired trial, a lapsed or cancelled plan). The server's own sentence when it sent one,
        # in place of the raw reply; otherwise the same plain words session-start uses for a refused
        # read (#31195), which name both causes rather than asserting one, and where to go.
        _mmry_api_error_v
        if [[ -n "$_MMRY_API_ERROR" ]]; then
            printf '%s\n' "$_MMRY_API_ERROR" >&2
        else
            echo "MMRY AI refused the search (HTTP 403): this account is not currently entitled to read its memories." >&2
            echo "The usual cause is an expired free trial or a lapsed subscription. Visit https://mmryai.com to check or restore your plan." >&2
        fi
    elif [[ "$MMRY_HTTP_CODE" == "401" ]]; then
        # #30321: the stored credential is present but invalid or expired. Warn clearly and
        # point to setup rather than a bare "Error (HTTP 401)". Kept after the 402 case so
        # credit-exhaustion messaging is not swallowed. The empty-key case (HTTP 000, whose
        # MMRY_RESPONSE is "No API key configured. Run /mmry:setup ...") stays in the generic
        # branch below and keeps its own setup direction.
        echo "MMRY AI: your saved credential is invalid or expired. Memories may not be saved or loaded." >&2
        echo "Run $(_mmry_setup_ref) to re-authenticate." >&2
    elif [[ "$MMRY_HTTP_CODE" == "503" \
          && "$MMRY_RESPONSE" =~ \"code\"[[:space:]]*:[[:space:]]*\"ai_processing_unavailable\" ]] \
          && _mmry_api_error_v && [[ -n "$_MMRY_API_ERROR" ]]; then
        # #34931 (API DD-220): the AI step could not process a save, so nothing was saved. The
        # server's own sentence, cleaned for the terminal, in place of a raw HTTP error. Any other
        # 503 falls through to the generic line below.
        printf '%s\n' "$_MMRY_API_ERROR" >&2
    else
        echo "Error (HTTP ${MMRY_HTTP_CODE}): ${MMRY_RESPONSE}" >&2
        # THE SANDBOX, NAMED WHERE THE ASSISTANT SEES IT (#31245 A'). A curl that reached nothing
        # on Codex is, in the desktop app's default sandbox, no network; say what to ask for.
        # "curl failed" only: HTTP 000 is also the no-credential case, which has its own words.
        # Claude Code prints exactly what it always has.
        if [[ "$MMRY_HTTP_CODE" == "000" && "$MMRY_RESPONSE" == "curl failed" ]] \
            && declare -F mmry_host_codex_access_hint >/dev/null 2>&1 \
            && [[ "$(mmry_host)" == "codex" ]]; then
            mmry_host_codex_access_hint >&2
        fi
    fi
}

# ============================================================================
# FORMATION UPGRADE REFUSAL (#34285, DD-199 in the API repository)
# ============================================================================
# The service answers every /api/formations route for an account without the Formation upgrade with
# HTTP 403, {"code": "formation_upgrade_required"} and one sentence for the person. Read here, once,
# for every Formation request this plugin makes, on Claude Code and Codex alike:
#   - the session's local Formation membership is cleared, so the idle watch and every hook find no
#     Formation and ask nothing more: nothing further is spent on Formation;
#   - a Formation COMMAND (it called mmry_formation_command) prints the server's sentence once, made
#     safe to print, and exits 1: no retry and no second message of its own;
#   - a hook is told (MMRY_FORMATION_UPGRADE_REFUSED and MMRY_FORMATION_UPGRADE_TEXT) and decides how
#     to say it in its own runtime. A hook names its session in MMRY_FORMATION_REFUSAL_SID, because its
#     session comes from the hook payload rather than the environment.
# Any other 403 is not this refusal and changes nothing here.
_MMRY_FORMATION_UPGRADE_SENTENCE="Formation is an upgrade this account does not have yet, and an account administrator can add it on the account page at mmryai.com/account."
MMRY_FORMATION_UPGRADE_REFUSED=""
MMRY_FORMATION_UPGRADE_TEXT=""

# A Formation command says it is one, so a refusal ends it with the sentence (hooks never call this).
mmry_formation_command() { _MMRY_FORMATION_COMMAND=1; }

# True when the last response is the upgrade refusal: 403 and the fixed code, never the text.
mmry_formation_upgrade_refused_response() {
    [[ "${MMRY_HTTP_CODE:-}" == "403" ]] || return 1
    local re='"code"[[:space:]]*:[[:space:]]*"formation_upgrade_required"'
    [[ "${MMRY_RESPONSE:-}" =~ $re ]]
}

_mmry_formation_upgrade_note() {
    mmry_formation_upgrade_refused_response || return 0
    MMRY_FORMATION_UPGRADE_REFUSED=1
    _mmry_api_error_v
    MMRY_FORMATION_UPGRADE_TEXT="${_MMRY_API_ERROR:-$_MMRY_FORMATION_UPGRADE_SENTENCE}"
    local sid
    # A helper's tool-work stamp (mmry_stamp_formation_tool_work, #34089 part 2) changes no local state at
    # all, a refusal included: the member's own next check meets the refusal and clears it there.
    [[ -n "${_MMRY_FORMATION_KEEP_STATE:-}" ]] || \
    for sid in "${MMRY_FORMATION_REFUSAL_SID:-}" "$(mmry_session_id 2>/dev/null || true)"; do
        [[ -n "$sid" ]] || continue
        bash "${_MMRY_CLIENT_HANDLERS:-.}/formation-state.sh" clear "$sid" >/dev/null 2>&1 || true
    done
    if [[ -n "${_MMRY_FORMATION_COMMAND:-}" ]]; then
        printf '%s\n' "$MMRY_FORMATION_UPGRADE_TEXT"
        exit 1
    fi
    return 0
}

# ============================================================================
# 5. JSON HELPERS
# ============================================================================

# Escape a string for JSON embedding, into _MMRY_JSON_ESC, IN THIS SHELL (#35718): on Windows a command
# substitution is a process, and registering a session escapes four values.
_mmry_json_escape_v() {
    local s="$1"
    s="${s//\\/\\\\}"       # backslash
    s="${s//\"/\\\"}"       # double quote
    s="${s//$'\n'/\\n}"     # newline
    s="${s//$'\r'/\\r}"     # carriage return
    s="${s//$'\t'/\\t}"     # tab
    s="${s//$'\x08'/\\b}"   # backspace
    s="${s//$'\x0c'/\\f}"   # form feed
    _MMRY_JSON_ESC="$s"
}

# The printing form, for callers that take the value by command substitution.
_mmry_json_escape() {
    _mmry_json_escape_v "$1"
    printf '%s' "$_MMRY_JSON_ESC"
}

_mmry_json_string() {
    # A value wrapped as a JSON STRING, escaping included. Needed because _mmry_build_json's
    # ordinary path would escape a value that is already JSON, and its # path would emit it raw -
    # and a field schema has to arrive as a STRING CONTAINING JSON, which is neither.
    printf '"%s"' "$(_mmry_json_escape "$1")"
}

_mmry_database_name() {
    # THE NAME OUT OF THE database BLOCK, AND NOT OUT OF THE WHOLE BODY.
    #
    # A whole-body grep for "name" reads the CUSTOMER'S OWN content: saving a JSON snippet that
    # happens to contain a name key would produce a SavedInDatabase line naming something that was
    # never a database, which is the exact lie the SavedInDatabase line exists to prevent (#31460 QA
    # round three, also-fix 5).
    #
    # So the search is SCOPED to the database object first. "database": inside the customer's content
    # is escaped by the encoder as \"database\", so the unescaped key this cuts on is the real one.
    # A missing block, an explicit null and a block with no name all answer nothing, which is what
    # the caller reports as "saved as ordinary text".
    #
    # This is the jq-less fallback. Where MMRY_JQ is resolved, callers read .database.name directly.
    local json="$1" tail block

    tail="${json#*\"database\":}"
    [[ "$tail" == "$json" ]] && return 0          # no database key at all
    tail="${tail#"${tail%%[![:space:]]*}"}"       # leading whitespace
    [[ "${tail:0:1}" != "{" ]] && return 0        # null, or not an object

    block="${tail%%\}*}"                          # up to the first close brace
    echo "$block" | { grep -o "\"name\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" || true; } \
        | sed "s/\"name\"[[:space:]]*:[[:space:]]*\"//" | sed 's/"$//' | head -1
}

_mmry_build_json_v() {
    # Build a JSON object from key-value pairs, into _MMRY_JSON, with no process (#35718)
    # Usage: _mmry_build_json_v key1 val1 key2 val2 ...
    # Prefix key with # for integer values (no quotes): #key val
    # Empty values are skipped
    local json="{"
    local first=true

    while [[ $# -ge 2 ]]; do
        local key="$1"
        local val="$2"
        shift 2

        # Skip empty values
        [[ -z "$val" ]] && continue || true

        if [[ "$first" == "true" ]]; then
            first=false
        else
            json+=","
        fi

        # Check for integer prefix
        if [[ "$key" == \#* ]]; then
            key="${key:1}"
            json+="\"${key}\":${val}"
        else
            _mmry_json_escape_v "$val"
            json+="\"${key}\":\"${_MMRY_JSON_ESC}\""
        fi
    done

    json+="}"
    _MMRY_JSON="$json"
}

# The printing form. Usage: _mmry_build_json key1 val1 key2 val2 ...
_mmry_build_json() {
    _mmry_build_json_v "$@"
    printf '%s' "$_MMRY_JSON"
}

# ============================================================================
# 6. API WRAPPERS
# ============================================================================

mmry_create_memory() {
    # Usage: mmry_create_memory TIER CATEGORY SCOPE TOPIC CONTENT [SOURCE] [TASK_ID] [WORKING_DIR] [PROJECT_ID] [SESSION_ID] [VISIBILITY] [PERMISSION_GROUP_ID] [SUPERSEDES_ID] [AGENT_NAME] [DATABASE_NAME] [ENTRY_FIELDS_JSON] [ENTRY_NAME]
    #
    # THE LAST THREE ARE THE STRUCTURED BLOCK (#31460, ported by #31827) and every one of them is
    # optional. They come AFTER the agent name (#30320) so no shipped caller's positions move. They
    # are a DECORATION on the save and can never refuse it: a database that does not exist, a
    # field the type does not declare, a value too wide for its column all cost the structure and
    # keep the words. So a caller that passes them wrongly still saves the user's memory, which
    # is what makes them safe to pass from an automatic path.
    local tier="$1" category="$2" scope="$3" topic="$4" content="$5"
    local source="${6:-}" task_id="${7:-}" working_dir="${8:-}"
    local project_id="${9:-}" session_id="${10:-}" visibility="${11:-}"
    local permission_group_id="${12:-}" supersedes_id="${13:-}"
    # #30320: the creating agent's name. Empty is omitted from the body, as every field here is.
    local agent_name="${14:-}"
    local database_name="${15:-}" entry_fields="${16:-}" entry_name="${17:-}"

    # Built separately and injected raw, because "fields" is an OBJECT keyed by the customer's
    # own field keys - invented by their assistant, different on every account - and there is no
    # fixed shape to build it from. _mmry_build_json's # prefix emits a value unquoted, which is
    # exactly what a nested JSON object needs.
    local structured=""
    if [[ -n "$database_name" || -n "$entry_fields" || -n "$entry_name" ]]; then
        structured="$(_mmry_build_json \
            "databaseName" "$database_name" \
            "entryKey" "$entry_name" \
            "#fields" "$entry_fields")"
    fi

    local body
    body="$(_mmry_build_json \
        "memoryTier" "$tier" \
        "category" "$category" \
        "scope" "$scope" \
        "topic" "$topic" \
        "content" "$content" \
        "source" "$source" \
        "taskDisplayID" "$task_id" \
        "workingDirectory" "$working_dir" \
        "#projectID" "$project_id" \
        "sessionID" "$session_id" \
        "visibility" "$visibility" \
        "#permissionGroupID" "$permission_group_id" \
        "#supersedesId" "$supersedes_id" \
        "agentName" "$agent_name" \
        "#structured" "$structured")"

    _mmry_request POST "/api/memories" "$body"
}


# ============================================================================
# 6b. DATABASES (#31460)
#
# WHY THESE EXIST AT ALL. A database is a shape the user's assistant designs for
# them - every migraine and what preceded it, every expense, every job application - so that
# "how many of these had X" becomes an answer rather than a guess. Until #31460 the whole
# capability was reachable from the MMRY connector (ChatGPT, Cursor, Claude Desktop, Codex) and
# from nowhere in Claude Code, which is the opposite of the way this product's surfaces usually
# arrive and would have made the shared memory stop being shared.
#
# EVERY ONE OF THEM IS A THIN WRAPPER OVER THE SAME ROUTES THE CONNECTOR CALLS. No rule is
# restated here: the administrator gate on an account-wide type, the schema validation, the
# entry-key normalisation and the savepoint that keeps a memory when its structure cannot be
# written all live in the procedures and are reached by calling them.
# ============================================================================

mmry_list_databases() {
    # Usage: mmry_list_databases [INCLUDE_RETIRED]
    # One row per database - never per version - with how many entries it holds.
    local include_retired="${1:-}"
    local path="/api/databases"
    [[ -n "$include_retired" ]] && path+="?includeRetired=${include_retired}" || true
    _mmry_request GET "$path"
}

mmry_get_database() {
    # Usage: mmry_get_database ID
    # One database in full, by ANY of its version ids, with every field the chain has ever
    # declared and which of them it has stopped collecting.
    _mmry_request GET "/api/databases/$1"
}

mmry_create_database() {
    # Usage: mmry_create_database NAME FIELDS_JSON [DESCRIPTION] [ENTRY_KEY_MODE] [IDENTITY_FIELD] [MATCH_HINTS] [VISIBILITY] [PERMISSION_GROUP_ID]
    #
    # FIELDS_JSON is a JSON ARRAY of field definitions and is passed through raw:
    #   [{"key":"severity","label":"Severity","type":"number"},
    #    {"key":"triggers","label":"Triggers","type":"list","of":"text"}]
    #
    # MATCH_HINTS are the user's own words for an example of this type. They are shown to the
    # assistant so it recognises a later example. The server also files a save as an entry of the
    # type when its words contain them AND the save has values for the type's fields (supplied, or
    # labelled lines); without values it stays an ordinary memory. Naming the type and giving
    # its fields is the reliable way.
    local name="$1" fields="$2" description="${3:-}" mode="${4:-append}"
    local identity="${5:-}" hints="${6:-}" visibility="${7:-Private}" group_id="${8:-}"

    local body
    body="$(_mmry_build_json \
        "name" "$name" \
        "#fieldSchema" "$(_mmry_json_string "$fields")" \
        "description" "$description" \
        "entryKeyMode" "$mode" \
        "identityFieldKey" "$identity" \
        "matchHints" "$hints" \
        "visibility" "$visibility" \
        "#permissionGroupId" "$group_id")"

    _mmry_request POST "/api/databases" "$body"
}

mmry_revise_database() {
    # Usage: mmry_revise_database ID FIELDS_JSON [NAME] [DESCRIPTION] [MATCH_HINTS]
    # A NEW VERSION, not an edit: everything already saved stays where it is and stays
    # readable, and the older entries simply have no value for a new field.
    local id="$1" fields="$2" name="${3:-}" description="${4:-}" hints="${5:-}"

    local body
    body="$(_mmry_build_json \
        "#fieldSchema" "$(_mmry_json_string "$fields")" \
        "name" "$name" \
        "description" "$description" \
        "matchHints" "$hints")"

    _mmry_request POST "/api/databases/${id}/versions" "$body"
}

mmry_rename_database() {
    # Usage: mmry_rename_database ID [NAME] [DESCRIPTION] [MATCH_HINTS]
    # Changes what a type is CALLED, what it is for, or the words that help the assistant choose it.
    # Touches no field and no entry. Omitted values are left alone rather than cleared.
    local body
    body="$(_mmry_build_json \
        "name" "${2:-}" \
        "description" "${3:-}" \
        "matchHints" "${4:-}")"
    _mmry_request PUT "/api/databases/$1" "$body"
}

mmry_retire_database() {
    # Usage: mmry_retire_database ID
    # NOTHING IS DELETED. Every entry it holds stays an ordinary memory, stays searchable and
    # stays in the user's export; the response says how many it still holds.
    _mmry_request POST "/api/databases/$1/retire"
}

mmry_reinstate_database() {
    # Usage: mmry_reinstate_database ID
    _mmry_request POST "/api/databases/$1/reinstate"
}

mmry_save_entry() {
    # Usage: mmry_save_entry DATABASE_ID CONTENT [FIELDS_JSON] [TOPIC] [SCOPE] [ENTRY_ID] [ENTRY_NAME]
    #
    # WHETHER THIS CREATES OR UPDATES IS NOT THE CALLER'S CHOICE and depends on what is already
    # stored, so read the outcome in the response: "structured.created" is a new entry,
    # "structured.updated" changed an existing one, and "text.degraded" means the words were saved
    # as an ordinary memory and the fields could not be stored.
    #
    # UNLIKE A SAVE, THIS ROUTE REFUSES. Here writing the entry IS the request, so a field the
    # type does not declare is a 400 naming the field rather than a silent fallback.
    local database_id="$1" content="$2" fields="${3:-}" topic="${4:-}"
    local scope="${5:-}" entry_id="${6:-}" entry_name="${7:-}"

    local body
    body="$(_mmry_build_json \
        "content" "$content" \
        "#fields" "$fields" \
        "topic" "$topic" \
        "scope" "$scope" \
        "#entryId" "$entry_id" \
        "entryKey" "$entry_name")"

    _mmry_request POST "/api/databases/${database_id}/entries" "$body"
}

mmry_save_entries() {
    # Usage: mmry_save_entries DATABASE_ID ENTRIES_JSON
    #
    # SEVERAL ENTRIES IN ONE REQUEST (#33317): POST /api/databases/{id}/entries/batch, the plugin's
    # front door to the connector's mmry_entry_save_batch (#32943), answered by the same server code.
    # ENTRIES_JSON is a JSON array of objects, each taking the connector's names (content, fields,
    # topic, scope, entryId, entryName, visibility, group, personal, questionId).
    #
    # Sent as a JSON STRING CONTAINING the array, as the connector carries it, so the server counts
    # exactly the characters the caller wrote and a malformed array reaches the server's own plain
    # refusal instead of failing to bind. The body travels in a file (see _mmry_request), so no
    # command-line limit applies to it.
    #
    # The reply lists every entry in the order sent: saved (with its outcome), "not saved" (with
    # the privacy question to put to the user), or refused (with its reason). A 400 means the batch
    # was refused whole and nothing was saved.
    local database_id="$1" entries="$2"
    local body
    body="{\"entries\":$(_mmry_json_string "$entries")}"
    _mmry_request POST "/api/databases/${database_id}/entries/batch" "$body"
}

mmry_get_entries() {
    # Usage: mmry_get_entries DATABASE_ID [FILTER_QUERY] [ORDER] [PAGE] [PAGE_SIZE] [ENTRY_CHARACTERS]
    #        [FIELDS] [NOTE]
    #
    # ENTRY_CHARACTERS (#33197 round 2) asks the API to hold the page's entries to that many
    # characters, whatever the page size, so the page fits the output limit of the tool that prints
    # it. The page comes back renumbered so the next page asked for continues exactly after it.
    #
    # FILTER_QUERY is already-encoded "field.<key>=<value>" pairs joined by &, which is the shape
    # the route takes: the keys are the CUSTOMER'S OWN field keys, unknown here and unknowable at
    # any layer above the account. Filters are ANDed and span EVERY VERSION of the type.
    #
    # #33198: FIELDS is a comma separated list of field keys; only those come back (a key the
    # database does not declare is refused, naming the declared ones). NOTE "false" leaves each
    # entry's note out. Both empty sends exactly the request this sent before.
    local database_id="$1" filters="${2:-}" order="${3:-}" page="${4:-}" page_size="${5:-}"
    local entry_characters="${6:-}" fields="${7:-}" include_note="${8:-}"

    local query=""
    [[ -n "$filters" ]] && query+="${filters}&" || true
    if [[ -n "$fields" ]]; then
        local encoded="" key
        local -a keys=()
        IFS=',' read -r -a keys <<< "$fields"
        for key in "${keys[@]}"; do
            # Trim the spaces a person or a model puts after a comma.
            key="${key#"${key%%[![:space:]]*}"}"
            key="${key%"${key##*[![:space:]]}"}"
            [[ -z "$key" ]] && continue
            encoded+="${encoded:+,}$(_mmry_urlencode "$key")"
        done
        [[ -n "$encoded" ]] && query+="fields=${encoded}&" || true
    fi
    [[ "$include_note" == "false" ]] && query+="includeNote=false&" || true
    [[ -n "$order" ]] && query+="order=$(_mmry_urlencode "$order")&" || true
    [[ -n "$page" ]] && query+="page=${page}&" || true
    [[ -n "$page_size" ]] && query+="pageSize=${page_size}&" || true
    [[ -n "$entry_characters" ]] && query+="entryCharacters=${entry_characters}&" || true
    query="${query%&}"

    local path="/api/databases/${database_id}/entries"
    [[ -n "$query" ]] && path+="?${query}" || true

    _mmry_request GET "$path"
}

mmry_get_entry_history() {
    # Usage: mmry_get_entry_history DATABASE_ID ENTRY_ID
    #
    # What an entry USED TO hold, and when each value changed (#31384, ported by #31827). Changes
    # come back oldest first, each naming the field, what it was, what it became and who changed
    # it, and the first ones are the values the entry was created with.
    #
    # EIGHT NAMES IN THE LIST ARE NOT FIELDS but reserved keys, each carrying a plain-English
    # label: the memory's own words, its topic, who can see it, its category, how long it lasts,
    # its entry name, the retired entry it replaces, and the moment it was retired. The first
    # two the customer can correct directly ('~content~' is the memory's own words and '~topic~'
    # is its topic).
    #
    # An entry on another account and an entry that does not exist answer identically.
    _mmry_request GET "/api/databases/$1/entries/$2/history"
}

mmry_get_memories() {
    # Usage: mmry_get_memories [WORKING_DIR] [SCOPE] [PROJECT_ID] [TIER] [STARTUP_MODE]
    local working_dir="${1:-}" scope="${2:-}" project_id="${3:-}"
    local tier="${4:-}" startup_mode="${5:-}"

    local query=""
    [[ -n "$working_dir" ]] && query+="workingDirectory=$(_mmry_urlencode "$working_dir")&" || true
    [[ -n "$scope" ]] && query+="scope=${scope}&" || true
    [[ -n "$project_id" ]] && query+="projectId=${project_id}&" || true
    [[ -n "$tier" ]] && query+="tier=${tier}&" || true
    [[ -n "$startup_mode" ]] && query+="startupMode=${startup_mode}&" || true

    # Remove trailing &
    query="${query%&}"
    local path="/api/memories"
    [[ -n "$query" ]] && path+="?${query}" || true

    _mmry_request GET "$path"
}

mmry_get_startup_memories() {
    # Usage: mmry_get_startup_memories [WORKING_DIR] [SCOPE] [PROJECT_ID] [FOUNDATION_MOMENT]
    # FOUNDATION_MOMENT (#33480, DD-172) narrows the startup set's Foundation memories to the ones the
    # account chose for that moment: conversation-start when a session starts, reload for the reload
    # command. The service does the choosing; nothing here filters what it returns.
    local working_dir="${1:-}" scope="${2:-}" project_id="${3:-}" moment="${4:-}"

    local query=""
    # Encoded in this shell (#35718): this runs before the memories are handed over.
    [[ -n "$working_dir" ]] && { _mmry_urlencode_v "$working_dir"; query+="workingDirectory=${_MMRY_URLENC}&"; } || true
    [[ -n "$scope" ]] && query+="scope=${scope}&" || true
    [[ -n "$project_id" ]] && query+="projectId=${project_id}&" || true
    [[ "$moment" =~ ^[a-z-]+$ ]] && query+="foundationMoment=${moment}&" || true
    query="${query%&}"

    local path="/api/memories/startup"
    [[ -n "$query" ]] && path+="?${query}" || true

    _mmry_request GET "$path"
}

# The Foundation memories the account chose for ONE moment (#33480): conversation-start,
# every-message, reload or before-shortening. Sets MMRY_RESPONSE to the service's answer,
# {moment, label, memories, count, characters, reportAboveCharacters, overReportedSize}.
mmry_get_foundation_moment() {
    [[ "${1:-}" =~ ^[a-z-]+$ ]] || { MMRY_HTTP_CODE="000"; MMRY_RESPONSE="no moment named"; return 1; }
    _mmry_request GET "/api/memories/foundation?moment=$1"
}

# The four moments, the moments chosen for each Foundation memory and each moment's size (#33480).
mmry_get_foundation_overview() {
    _mmry_request GET "/api/memories/foundation/moments"
}

mmry_get_memory_by_id() {
    # Usage: mmry_get_memory_by_id ID
    _mmry_request GET "/api/memories/$1"
}

# ============================================================================
# PERSPECTIVES (#36125, the service side is #36124 / DD-241 in MMRY-AI/mmry)
# ============================================================================
# A recalled memory (GET /api/memories, /search, /startup, /{id}) carries
#   "perspectives": {"label": "Perspectives", "synthesis": "..."}
# when it has a current synthesis. The key is LEFT OUT, not null, when there is none, and the service
# never sends it on a Foundation memory. Recall never waits for one: what comes back is shown.
#
# MMRY_PERSPECTIVES_JQ is a jq definition every recall printer starts its filter with.
# mmry_perspective, applied to one memory, gives the synthesis as one printable line, or "" when there
# is nothing to show: no key, a null or non-text synthesis, a blank one, or a Foundation memory (never
# shown beside Foundation, even if the service were to send it). Control characters and runs of
# white space become one space, so the server's text cannot break a line or reach the terminal as a
# control sequence. The label printed is this plugin's own word, "Perspectives", not the server's.
# shellcheck disable=SC2016  # the $ names are jq's
MMRY_PERSPECTIVES_JQ='def mmry_perspective:
    if (type == "object") and (.memoryTier != "Foundation") and ((.perspectives | type) == "object")
       and ((.perspectives.synthesis | type) == "string")
    then .perspectives.synthesis | gsub("[[:cntrl:][:space:]]+"; " ") | gsub("^ +| +$"; "")
    else "" end;
'

# A memory's full Perspectives, on request (#36125): GET /api/memories/{id}/perspectives. It only
# reads; it never starts work. 200 answers {memoryId, ready, label, synthesis, reflections:[{position,
# mindset, text}], generatedAt, message}; ready false has synthesis null, reflections [] and the
# service's sentence in message. ANY memory the caller cannot read is 404 with an EMPTY body, one
# answer for every cause, so the caller learns nothing about whether it exists.
mmry_get_memory_perspectives() {
    # Usage: mmry_get_memory_perspectives ID   (a positive whole number; the caller checks it)
    _mmry_request GET "/api/memories/$1/perspectives"
}

mmry_search_memories() {
    # Usage: mmry_search_memories KEYWORDS [SCOPE] [PROJECT_ID] [explain]
    # With "explain" a service that knows it answers {"memories":[...],"notes":[...]} (#32349); an older one ignores
    # it and answers the array. Without it the answer is always the array.
    local keywords="$1" scope="${2:-}" project_id="${3:-}"

    # URL-encode keywords
    local encoded_q
    encoded_q="$(printf '%s' "$keywords" | sed 's/ /%20/g; s/&/%26/g; s/=/%3D/g; s/?/%3F/g; s/#/%23/g')"

    local query="q=${encoded_q}"
    [[ -n "$scope" ]] && query+="&scope=${scope}" || true
    [[ -n "$project_id" ]] && query+="&projectId=${project_id}" || true
    [[ "${4:-}" == "explain" ]] && query+="&explain=true" || true

    _mmry_request GET "/api/memories/search?${query}"
}

mmry_deactivate_memory() {
    # Usage: mmry_deactivate_memory ID
    _mmry_request DELETE "/api/memories/$1"
}

mmry_get_related() {
    # Usage: mmry_get_related MEMORY_ID
    _mmry_request GET "/api/memories/$1/related"
}

# #34434 (DD-217): this computer's name, sent at registration so the lead's unread notice can say which
# window to wake. COMPUTERNAME (Windows), else HOSTNAME; cleaned by the shared rule (mmry_text_clean_line,
# #34563: control bytes go, a line break becomes a space), trimmed, and cut to at most 64 whole characters,
# the column's size. Prints nothing when there is no name or nothing printable is left, so no field is sent.
#
# A NAME OF PLAIN PRINTABLE ASCII IS CLEANED IN THIS SHELL (#35718). The two jq runs are ten processes on
# Windows, paid at every registration, and took Codex's session start past its ceiling of 50. On characters
# from space to ~ the shared rule changes nothing but the length, so trimming and cutting them here sends the
# same bytes. Anything else (an accent, an emoji, a control byte, more than 4000 characters) is cleaned by jq
# as before, and with no jq no name is sent, as before. unit/session-machine-name.bats compares the two.
# Usage: _mmry_machine_name_v   -> _MMRY_MACHINE_NAME
_mmry_plain_ascii() {
    local LC_ALL=C
    [[ "$1" != *[!\ -~]* ]]
}
_mmry_fits_bytes() {
    local LC_ALL=C
    (( ${#1} <= $2 ))
}
_mmry_machine_name_v() {
    local raw="${COMPUTERNAME:-}" name=""
    _MMRY_MACHINE_NAME=""
    [[ -n "$raw" ]] || raw="${HOSTNAME:-}"
    [[ -n "$raw" && -n "${MMRY_JQ:-}" ]] || return 0
    if (( ${#raw} <= 4000 )) && _mmry_plain_ascii "$raw"; then
        name="${raw#"${raw%%[! ]*}"}"
        name="${name:0:64}"
        _MMRY_MACHINE_NAME="${name%"${name##*[! ]}"}"
        return 0
    fi
    name="$(mmry_text_clean_line "$raw" 4000)"
    name="${name#"${name%%[! ]*}"}"
    name="${name%"${name##*[! ]}"}"
    [[ -n "$name" ]] || return 0
    # Cleaned text cleaned again is the same text, so the second pass only cuts, and 64 bytes or fewer can
    # never be over 64 UTF-16 units: an ordinary accented name needs one jq, not two (#35718).
    _mmry_fits_bytes "$name" 64 || name="$(mmry_text_clean_line "$name" 64)"
    _MMRY_MACHINE_NAME="${name%"${name##*[! ]}"}"
    return 0
}

mmry_register_session() {
    # Usage: mmry_register_session SESSION_ID CLIENT_NAME [WORKING_DIR] [PROJECT_ID]
    # Every caller (session-start.sh, formation-start.sh, formation-join.sh, on Claude Code and Codex alike)
    # registers here, so each sends machineName the same way (#34434).
    # Built in this shell (#35718): on Windows each command substitution here was a process.
    _mmry_machine_name_v
    _mmry_build_json_v \
        "sessionId" "$1" \
        "clientName" "$2" \
        "workingDirectory" "${3:-}" \
        "#projectId" "${4:-}" \
        "machineName" "$_MMRY_MACHINE_NAME"
    _mmry_request POST "/api/sessions" "$_MMRY_JSON"
}

mmry_get_active_sessions() {
    _mmry_request GET "/api/sessions/active"
}

# Poll a formation's shared messages since a moment (#31012). The server decides whether this
# caller may hear anything: it returns an empty list rather than an error for a non-member, so that
# a caller cannot tell an empty formation from one it cannot see. Do not turn that silence into an
# error message here.
# Join a formation with this session, and list or leave one (#31012 QA). Delivery was unreachable
# without these: the hook reads the formation from local state and nothing wrote it.
mmry_get_active_formations() {
    _mmry_request GET "/api/formations/active"
}

# One formation and its roster (#31045). This is how a sender learns the roster entry id to
# address a message to: the roster is the formation's own public identifier for each participation,
# and the alternative - naming somebody's session string - is not available to a sender and should
# not be, because a session string is secret-adjacent.
#
# The roster includes members who have left, carrying a leftDate, which is deliberate: the history
# is the point. A caller wanting only the current crew filters on it, and formation-roster.sh does.
#
# WHO IS ANSWERED (#31854, DD-198). The service shows one formation only to a session that is a
# current member of it, or to the person who started it, and membership is held per session, so the
# read names the calling session. Anyone else gets 404, the same answer as an id that does not
# exist. The session defaults to this session's own id, which is what every caller here means.
mmry_get_formation() {
    # Usage: mmry_get_formation FORMATION_ID [SESSION_ID]
    local formation_id="$1" session_id="${2:-}"
    [[ -n "$session_id" ]] || session_id="$(mmry_session_id)"
    _mmry_request GET "/api/formations/${formation_id}?sessionId=$(_mmry_urlencode "$session_id")"
}

mmry_join_formation() {
    # Usage: mmry_join_formation FORMATION_ID SESSION_ID [DISPLAY_NAME]
    # #31410: the member's readable name, omitted entirely when empty so the service stores none.
    local formation_id="$1" session_id="$2" display_name="${3:-}"
    local body
    body="$(_mmry_build_json "sessionId" "$session_id" "displayName" "$display_name")"
    _mmry_request POST "/api/formations/${formation_id}/join" "$body"
}

# Release this session's own place in whatever formation it is in (#31194).
#
# There is no formation id, and that is the point rather than an omission. A session has at most
# one membership it has not left, so the service resolves it from the caller's token and the named
# session. That also rescues a session whose local record of the formation is gone, which is every
# session stranded by the leave that used to be local to the plugin: it could not name the
# formation it was stuck in, so an id-carrying route would have left it stuck for good.
#
# Callers must distinguish the outcomes rather than treating any non-zero return as one failure.
# MMRY_HTTP_CODE 404 means the service holds no live membership for this session, which is a
# different thing to say than a refusal, and 000 is the only status that proves nothing was
# reached (#31195).
mmry_leave_formation() {
    # Usage: mmry_leave_formation SESSION_ID
    local session_id="$1"
    local body
    body="$(_mmry_build_json "sessionId" "$session_id")"
    _mmry_request POST "/api/formations/leave" "$body"
}

# Start a formation (#31104). Added alongside the send path for the same reason: without it a
# plugin user could only ever join a formation that something else had created, and nothing they
# have could create one. Requirement 2 of #31104 asks for a message to reach another session with no
# manual step, and calling the API by hand to start the formation is a manual step.
mmry_create_formation() {
    # Usage: mmry_create_formation "objective" SESSION_ID [TASK_ID] [DISPLAY_NAME] [FORMATION_TYPE]
    # #31410: the lead's readable name, omitted entirely when empty.
    # #32010: FORMATION_TYPE "Coordination" starts a Coordination Formation and seats this session's
    # Team in it (contract 1.5: the service never makes a Team here). Omitted when empty, so every other
    # start sends exactly the request it always did.
    local objective="$1" session_id="$2" task_id="${3:-}" display_name="${4:-}" formation_type="${5:-}"
    local body
    body="$(_mmry_build_json \
        "objective"   "$objective" \
        "sessionId"   "$session_id" \
        "taskId"      "$task_id" \
        "displayName" "$display_name" \
        "formationType" "$formation_type")"
    _mmry_request POST "/api/formations" "$body"
}

# ---- A Team's seat at a Coordination Formation (#32010, DD-235 in MMRY-AI/mmry) ----
#
# Every one of these takes a SEAT id, never a member id: a Coordination Formation has no members of its
# own. None of them changes anything in a Team's own Formation.
mmry_seat_formation_team() {
    # Usage: mmry_seat_formation_team COORDINATION_ID TEAM_ID SESSION_ID
    _mmry_request POST "/api/formations/$1/seats" "$(_mmry_build_json "#teamFormationId" "$2" "sessionId" "$3")"
}

mmry_release_formation_seat() {
    # Usage: mmry_release_formation_seat COORDINATION_ID SEAT_ID SESSION_ID
    _mmry_request DELETE "/api/formations/$1/seats/$2?sessionId=$(_mmry_urlencode "$3")"
}

mmry_assign_formation_seat() {
    # Usage: mmry_assign_formation_seat COORDINATION_ID SEAT_ID SESSION_ID ASSIGNMENT
    _mmry_request PUT "/api/formations/$1/seats/$2" "$(_mmry_build_json "sessionId" "$3" "assignment" "$4")"
}

mmry_update_formation_seat_progress() {
    # Usage: mmry_update_formation_seat_progress COORDINATION_ID SEAT_ID SESSION_ID PROGRESS [NOTE]
    _mmry_request PUT "/api/formations/$1/seats/$2/progress" \
        "$(_mmry_build_json "sessionId" "$3" "progress" "$4" "note" "${5:-}")"
}

mmry_send_formation_seat_transmission() {
    # Usage: mmry_send_formation_seat_transmission COORDINATION_ID SESSION_ID "message" [WORKING_DIR] [SEAT_ID]
    # With no SEAT_ID every Team seated there hears it. recipientMemberId is never sent: the service
    # refuses it there.
    _mmry_request POST "/api/formations/$1/transmissions" "$(_mmry_build_json \
        "sessionId" "$2" "content" "$3" "workingDirectory" "${4:-}" "#recipientSeatId" "${5:-}")"
    local rc=$?
    MMRY_TRANSMISSION_STORED=""
    if [[ -n "${MMRY_RESPONSE:-}" && -n "${MMRY_JQ:-}" ]]; then
        MMRY_TRANSMISSION_STORED="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.stored // empty' 2>/dev/null | tr -d '\r' || true)"
    fi
    return $rc
}

# The refusal a start or join gets when this session already holds a seat (HTTP 409), as one line
# (#32401). The service names the formation that holds the session and the step that releases it
# ("This session is still a member of formation 36 (...), which is still active. Leave formation 36
# to release the session, then start or join again."), and this prints that sentence followed by
# this host's own leave command. Before #32401 both handlers printed a fixed sentence naming
# nothing, after a close-out the formation in question was no longer listed anywhere, and the only
# way to learn which one it was was to run leave and read its answer (production feedback 41).
#
# A service older than #32401 names no formation; it gets the old sentence, word for word. The
# service's text is flattened to one line and stripped of control characters before it is printed,
# because it carries an objective a person typed.
#
# Usage: mmry_formation_held_refusal   (reads MMRY_RESPONSE; prints one line, no newline)
mmry_formation_held_refusal() {
    local said=""
    if [[ -n "${MMRY_JQ:-}" && -n "${MMRY_RESPONSE:-}" ]]; then
        said="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.error // empty' 2>/dev/null || true)"
    fi
    said="$(printf '%s' "$said" | tr '\r\n\t' '   ' | tr -d '\000-\037\177')"
    if [[ "$said" =~ formation\ [0-9]+ ]]; then
        printf '%s To leave it, run %s.' "$said" "$(mmry_host_formation_ref leave)"
    else
        printf 'This session already belongs to an active formation. Run %s first.' "$(mmry_host_formation_ref leave)"
    fi
}

# Close out a formation with the lead's summary (#31104). The server consolidates the summary into
# lasting memories and only records the transition if that actually happened; a failed
# consolidation returns 502 with the formation left Active (DD-70), so retrying is safe.
mmry_debrief_formation() {
    # Usage: mmry_debrief_formation FORMATION_ID "summary"
    local formation_id="$1" summary="$2"
    local body
    body="$(_mmry_build_json "context" "$summary")"
    _mmry_request POST "/api/formations/${formation_id}/debrief" "$body"
}

# Send a transmission to a formation (#31104). Until this existed the plugin could join a formation
# and listen, and had no way to speak, so nothing was ever delivered to anybody and the feature
# shipped inert in v1.21.
#
# It goes through the processing endpoint rather than a create-memory call because that is the ONLY
# write path the server binds a formation on: #31011 QA deliberately made a formation id on the
# public create-memory body bind nothing, so a caller cannot forge a binding. The hook type must be
# 'formation' and the id must travel with it; the server ignores a formation id on any other type.
#
# That endpoint is synchronous for this hook type as of #31104 and reports how many memories it
# stored, so a refusal (not a current member, formation closed out) is a real failure here rather
# than the 202 that used to come back either way.
mmry_send_formation_transmission() {
    # Usage: mmry_send_formation_transmission FORMATION_ID SESSION_ID "message" [WORKING_DIR]
    #            [RECIPIENT_MEMBER_ID] [CHECK_RECIPIENT true] [CONFIRMED true]
    #
    # #31122: this posts to the formation's own endpoint, not to memory processing. It used to go
    # to /api/memories/process with hookType "formation", which ran the message through AI
    # extraction on its way to the memory store. Verified against production on 2026-09-02: a
    # short message came back 502 with stored 0 and "No memories warranted saving from this
    # context", while a longer one from the same session stored fine. The server now refuses the
    # old path outright, so an un-updated plugin gets a 400 that names this route rather than
    # silently delivering nothing.
    #
    # #31045: an optional FIFTH argument names ONE roster entry to address the message to, and the
    # field is omitted entirely when it is empty. Omitting rather than sending null matters: an
    # absent recipient is what every message has been until now and is what the server reads as
    # "the whole formation", so an un-updated caller and an updated caller sending nothing produce
    # byte-identical requests.
    #
    # The roster entry, never a session string. A sender has no legitimate way to learn somebody
    # else's session id, and _mmry_build_json's "#" prefix sends this unquoted because it is a
    # number on the wire.
    #
    # #34466 (DD-205 in MMRY-AI/mmry): an optional SIXTH argument, "true", asks the service to check a
    # directed message against the roster (checkRecipient) and hold it, with a 409 carrying code
    # recipient_check and the approved warning, when its text mentions another member or another
    # member's task. An optional SEVENTH, "true", sends a held message anyway (confirmed). Each is sent
    # only when it is "true", as an unquoted boolean, so a caller passing neither, and a service older
    # than the check (which ignores both), produce exactly the request and the answer of today.
    local formation_id="$1" session_id="$2" message="$3" working_dir="${4:-}"
    local recipient_member_id="${5:-}" check_recipient="" confirmed=""
    [[ "${6:-}" == "true" ]] && check_recipient="true"
    [[ "${7:-}" == "true" ]] && confirmed="true"
    local body
    body="$(_mmry_build_json \
        "sessionId"          "$session_id" \
        "content"            "$message" \
        "workingDirectory"   "$working_dir" \
        "#recipientMemberId" "$recipient_member_id" \
        "#checkRecipient"    "$check_recipient" \
        "#confirmed"         "$confirmed")"

    _mmry_request POST "/api/formations/${formation_id}/transmissions" "$body"
    local rc=$?

    # Whether the message was actually recorded. The server returns stored 1 on a 201 and stored 0
    # with its reason on a refusal, so this stays the single signal the caller checks: zero means
    # nobody will receive it, whatever the accompanying message says.
    MMRY_TRANSMISSION_STORED=""
    if [[ -n "${MMRY_RESPONSE:-}" && -n "${MMRY_JQ:-}" ]]; then
        MMRY_TRANSMISSION_STORED="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.stored // empty' 2>/dev/null || true)"
    fi

    return $rc
}

# SHOWN_IDS (#31721) is a comma-separated list of the DIRECTED transmission ids this session has
# already printed. The service records each as read, which is how the sender learns it was seen, and
# it costs no request of its own: it rides on the poll the check was going to make anyway, so nothing
# is reported before the message has actually been shown. Only digits and commas are passed;
# anything else is dropped here rather than sent.
# Both values are encoded with the variable form, which starts no process: this runs before every
# prompt (#31976).
#
# SINCE_ID (#31288) is the other half of the position: the transmissionID of the last message the
# session heard, from the same element as SINCE. The service orders a formation's messages by
# (SentDate, TransmissionID) and resumes from that pair (#31202, DD-80 in MMRY-AI/mmry), because
# SentDate's real granularity is about 0.30 ms and two members speaking at once share one instant:
# from the instant alone, the second of them was never served. It is sent only beside SINCE, since
# an id without its instant names no position, and only as a whole number; it is the last argument
# so every existing caller is unchanged. The service reads it as an int, so a value past 2147483647
# is not sent: the request would be refused and the position would never advance.
#
# Four more arguments follow SINCE_ID (#32010): WITH_TABLE TABLE_ID TABLE_SINCE TABLE_SINCE_ID, below.
mmry_get_formation_transmissions() {
    # Usage: mmry_get_formation_transmissions FORMATION_ID SESSION_ID [SINCE_ISO8601] [SHOWN_IDS] [TOOL_MARKER] [IDLE_MARKER] [SINCE_ID]
    #
    # Both parameters are encoded, as its siblings on the claims endpoints already were. The
    # session id is not ours to assume the shape of, and "since" is an ISO timestamp whose colons
    # are reserved characters in a query string: an unencoded value is a request the server is
    # entitled to read differently from the one we meant to send (#31196 QA round 2).
    local formation_id="$1" session_id="$2" since="${3:-}" shown="${4:-}" tool_marker="${5:-}" idle_marker="${6:-}" since_id="${7:-}"
    _mmry_urlencode_v "$session_id"; local path="/api/formations/${formation_id}/transmissions?sessionId=${_MMRY_URLENC}"
    if [[ -n "$since" ]]; then
        _mmry_urlencode_v "$since"
        path="${path}&since=${_MMRY_URLENC}"
        if [[ "$since_id" =~ ^[0-9]{1,10}$ ]] && (( 10#$since_id <= 2147483647 )); then
            path="${path}&sinceId=${since_id}"
        fi
    fi
    shown="${shown//[!0-9,]/}"
    if [[ -n "${shown//,/}" ]]; then
        path="${path}&shownIds=${shown}"
    fi
    # WITH_TABLE "1" (#32010, DD-235 in MMRY-AI/mmry) asks for the lines of the Coordination Formation
    # this Team sits at too, after the Team's own, in the same request. A Team with no seat, and a
    # member that is not a lead, get the Team's lines alone, so the caller never has to know. The
    # position there is the three TABLE values together or nothing: an incomplete one names no position.
    if [[ "${8:-}" == "1" ]]; then
        path="${path}&withTable=1"
        if [[ "${9:-}" =~ ^[0-9]{1,10}$ && -n "${10:-}" && "${11:-}" =~ ^[0-9]{1,10}$ ]] && (( 10#${11} <= 2147483647 )); then
            _mmry_urlencode_v "${10}"
            path="${path}&tableId=${9}&tableSince=${_MMRY_URLENC}&tableSinceId=${11}"
        fi
    fi
    # TOOL_MARKER "1" (#34089, DD-203 in MMRY-AI/mmry) adds the marker last: the check made right after
    # this session did real work, which the service counts as progress on its assignment. Only the
    # after-tool check passes it (formation-check.sh); anything else sends the request as before.
    [[ "$tool_marker" == "1" ]] && path="${path}&tool=1"
    # IDLE_MARKER "1" (#34678 round 3, A2; DD-209 in MMRY-AI/mmry) adds idle=1 last: this check is the
    # member's own session idle, which the service needs before it offers queued work to a member whose
    # work runs in its helper. Only formation-check.sh's idle watch passes it, after the member's own Stop.
    [[ "$idle_marker" == "1" ]] && path="${path}&idle=1"
    _mmry_request GET "$path"
}

# A HELPER'S TOOL WORK, STAMPED AS THE MEMBER'S PROGRESS (#34089 part 2, DD-203 item 13 in MMRY-AI/mmry).
# POST /api/formations/{id}/tool-stamp?sessionId= answers 204 and does nothing but stamp the session's own
# live entry's tool work, throttled as the tool=1 marker is: no messages, nothing marked read, no queued
# work offered, no notice. formation-check.sh calls it for a dispatched helper's real tool call, with the
# MEMBER's session, and discards the answer. It touches no local state, a refusal included.
mmry_stamp_formation_tool_work() {
    # Usage: mmry_stamp_formation_tool_work FORMATION_ID SESSION_ID
    local formation_id="${1:-}" session_id="${2:-}"
    [[ "$formation_id" =~ ^[0-9]+$ && -n "$session_id" ]] || return 1
    _mmry_urlencode_v "$session_id"
    local _MMRY_FORMATION_KEEP_STATE=1
    _mmry_request POST "/api/formations/${formation_id}/tool-stamp?sessionId=${_MMRY_URLENC}" '{}'
}

mmry_get_formation_sent() {
    # Usage: mmry_get_formation_sent FORMATION_ID SESSION_ID [WITH_IDLE]
    #
    # The directed messages this session sent in the formation, newest first, each with whether its
    # recipient has been shown it (#31721). The answer also says whether the service still holds
    # this session in this formation ("member"), which is what the idle watch asks before it renews
    # itself: a member keeps listening for as long as it is in the formation, and no longer.
    #
    # WITH_IDLE "1" (#34432, DD-200 in MMRY-AI/mmry) asks for the lead's idle reminder too
    # (idleReminder, null for a member and when nobody is idle). Only the idle watch's renewal asks
    # for it; the roster and the state calls leave it off and get exactly the answer they always did.
    local formation_id="$1" session_id="$2" with_idle="${3:-}"
    _mmry_urlencode_v "$session_id"
    local path="/api/formations/${formation_id}/transmissions/sent?sessionId=${_MMRY_URLENC}"
    [[ "$with_idle" == "1" ]] && path="${path}&withIdle=1"
    _mmry_request GET "$path"
}


# ---- Leader-assigned targets and collision deconfliction (#31044) ----

mmry_update_formation_member() {
    # Usage: mmry_update_formation_member FORMATION_ID MEMBER_ID [ROLE] [ASSIGNMENT] [DISPLAY_NAME] [SESSION_ID]
    #
    # Set what ONE member of the formation is working on. The member is named by its ROSTER ENTRY
    # id from /mmry:formation roster, never by a session string: a session id is secret-adjacent
    # and a caller has no legitimate way to learn somebody else's.
    #
    # An OMITTED field is left alone rather than cleared, so a caller changing only the role
    # cannot silently wipe what somebody is working on. _mmry_build_json skips empty values, which
    # is exactly that behaviour: the field is not sent at all rather than sent as null.
    #
    # There is nothing here that says who is asking, deliberately. The caller's standing is
    # decided by the server from the roster, the formation and the account's roles, and a request
    # that could state its own authority would not be an authorisation check.
    #
    # #31410: DISPLAY_NAME renames the member, and SESSION_ID is THIS session's own id, sent only
    # with a name. It grants nothing by itself: the service lets a member with no other standing
    # rename only its own roster entry, matched on the caller's user AND this session.
    local formation_id="$1" member_id="$2" role="${3:-}" assignment="${4:-}"
    local display_name="${5:-}" session_id="${6:-}"
    [[ -n "$display_name" ]] || session_id=""
    local body
    body="$(_mmry_build_json \
        "role"        "$role" \
        "assignment"  "$assignment" \
        "displayName" "$display_name" \
        "sessionId"   "$session_id")"

    _mmry_request PUT "/api/formations/${formation_id}/members/${member_id}" "$body"
}

mmry_remove_formation_member() {
    # Usage: mmry_remove_formation_member FORMATION_ID MEMBER_ID
    #
    # Take ONE roster entry off the formation (#32270), for a member whose session has dropped and
    # so can no longer leave by itself. Named by ROSTER ENTRY, the id `say --to` and `assign` use,
    # so another window of the same person stays on.
    #
    # No body, and nothing that says who is asking. The lead, the person who started the formation
    # and an account administrator may do this; the server decides which the caller is from its own
    # tables, and a request that could state its own authority would not be an authorisation check.
    local formation_id="$1" member_id="$2"
    _mmry_request DELETE "/api/formations/${formation_id}/members/${member_id}"
}

# ---- #33849 (DD-193): the Formation work queue -------------------------------------------------
# The lead queues pieces of work; a member that becomes idle and ready is offered the next one that
# suits its host on its own next check, and takes or declines it. Who may do what is the server's
# decision (only the lead adds; a member takes or declines from its own session). Nothing here says
# who is asking.

mmry_set_formation_idle_limit() {
    # Usage: mmry_set_formation_idle_limit FORMATION_ID MINUTES|null
    #
    # #34432 (DD-200 in MMRY-AI/mmry). Set the Formation's idle limit, 1 to 1440 minutes, or "null" to
    # go back to the default of 5 (#34521, DD-202). The server decides who may (the lead, the person who created the
    # Formation, or an account administrator) and answers with cmo-mmry's sentence.
    local formation_id="$1" minutes="$2"
    [[ "$minutes" =~ ^([0-9]{1,6}|null)$ ]] || return 1
    _mmry_request PUT "/api/formations/${formation_id}/idle-limit" "{\"minutes\":${minutes}}"
}

mmry_set_formation_progress_limit() {
    # Usage: mmry_set_formation_progress_limit FORMATION_ID MINUTES|null
    #
    # #34089 (DD-203 in MMRY-AI/mmry). Set the Formation's progress limit, 5 to 1440 minutes, or "null"
    # to go back to the default of 5. The server checks the range and decides who may (the lead, the
    # person who created the Formation, or an account administrator), and answers with cmo-mmry's
    # sentence; formation-progress-limit.sh refuses out-of-range minutes before calling this.
    local formation_id="$1" minutes="$2"
    [[ "$minutes" =~ ^([0-9]{1,6}|null)$ ]] || return 1
    _mmry_request PUT "/api/formations/${formation_id}/progress-limit" "{\"minutes\":${minutes}}"
}

mmry_set_formation_waiting_limit() {
    # Usage: mmry_set_formation_waiting_limit FORMATION_ID SESSION_ID MINUTES|null
    #
    # #36175 (DD-256 in MMRY-AI/mmry). Set the Formation's waiting limit, 5 to 1440 minutes, or "null" to go
    # back to the default of 15: how long a member's work can wait (reported Blocked, waiting on the person, or
    # running only in its helper) before the lead is told. Only the lead, from its own session, may set it, so
    # the session goes with the request; the server decides (usp_Mnemo_SetFormationWorkWaitLimit) and answers
    # with cmo-mmry's sentence. formation-waiting-limit.sh refuses out-of-range minutes before calling this.
    local formation_id="$1" session_id="$2" minutes="$3"
    [[ "$minutes" =~ ^([0-9]{1,6}|null)$ ]] || return 1
    [[ -n "$session_id" ]] || return 1
    _mmry_request PUT "/api/formations/${formation_id}/waiting-limit" "{\"sessionId\":$(_mmry_json_string "$session_id"),\"minutes\":${minutes}}"
}

mmry_add_formation_queue_piece() {
    # Usage: mmry_add_formation_queue_piece FORMATION_ID SESSION_ID DESCRIPTION [HOST]
    local formation_id="$1" session_id="$2" description="$3" host="${4:-}"
    local body
    body="$(_mmry_build_json "sessionId" "$session_id" "description" "$description" "host" "$host")"
    _mmry_request POST "/api/formations/${formation_id}/queue" "$body"
}

mmry_get_formation_queue() {
    # Usage: mmry_get_formation_queue FORMATION_ID SESSION_ID
    local formation_id="$1" session_id="$2"
    _mmry_request GET "/api/formations/${formation_id}/queue?sessionId=$(_mmry_urlencode "$session_id")"
}

mmry_take_formation_queue_piece() {
    # Usage: mmry_take_formation_queue_piece FORMATION_ID SESSION_ID PIECE_ID
    local formation_id="$1" session_id="$2" piece_id="$3"
    _mmry_request POST "/api/formations/${formation_id}/queue/${piece_id}/take" "$(_mmry_build_json "sessionId" "$session_id")"
}

mmry_decline_formation_queue_piece() {
    # Usage: mmry_decline_formation_queue_piece FORMATION_ID SESSION_ID PIECE_ID
    local formation_id="$1" session_id="$2" piece_id="$3"
    _mmry_request POST "/api/formations/${formation_id}/queue/${piece_id}/decline" "$(_mmry_build_json "sessionId" "$session_id")"
}
# ---- end #33849 ---------------------------------------------------------------------------------

# #34680 (DD-210 in MMRY-AI/mmry). The lead, from its own session, withdraws a piece (a member holding it is
# told) or marks it done. The server decides who may; the body carries only the session.
mmry_withdraw_formation_queue_piece() {
    # Usage: mmry_withdraw_formation_queue_piece FORMATION_ID SESSION_ID PIECE_ID
    local formation_id="$1" session_id="$2" piece_id="$3"
    _mmry_request POST "/api/formations/${formation_id}/queue/${piece_id}/withdraw" "$(_mmry_build_json "sessionId" "$session_id")"
}

mmry_done_formation_queue_piece() {
    # Usage: mmry_done_formation_queue_piece FORMATION_ID SESSION_ID PIECE_ID
    local formation_id="$1" session_id="$2" piece_id="$3"
    _mmry_request POST "/api/formations/${formation_id}/queue/${piece_id}/done" "$(_mmry_build_json "sessionId" "$session_id")"
}

mmry_set_formation_member_helper() {
    # Usage: mmry_set_formation_member_helper FORMATION_ID MEMBER_ID SESSION_ID true|false
    #
    # #34678 (DD-209 in MMRY-AI/mmry). This member's current work is (true) or is no longer (false)
    # running in a helper agent. Only the member itself, from its own session, may say so; the server
    # decides that from its own tables and answers anybody else 403. formation-helper.sh calls this at
    # the first helper's start and the last helper's stop. It touches no local membership state, a
    # refusal included.
    local formation_id="${1:-}" member_id="${2:-}" session_id="${3:-}" running="${4:-}"
    [[ "$formation_id" =~ ^[0-9]+$ && "$member_id" =~ ^[0-9]+$ && -n "$session_id" ]] || return 1
    [[ "$running" == "true" || "$running" == "false" ]] || return 1
    local _MMRY_FORMATION_KEEP_STATE=1
    local body
    body="$(_mmry_build_json "sessionId" "$session_id")"
    body="${body%\}},\"running\":${running}}"
    _mmry_request PUT "/api/formations/${formation_id}/members/${member_id}/helper" "$body"
}

mmry_update_formation_member_progress() {
    # Usage: mmry_update_formation_member_progress FORMATION_ID MEMBER_ID SESSION_ID PROGRESS [NOTE] [WORK_NO]
    #
    # Record how the work on one member's assignment is going, or how it ended: Assigned, Accepted,
    # Done, Blocked or Abandoned. A member moves its OWN state; the lead, the person who started
    # the formation and an account administrator move anybody's, which is what lets abandoned work
    # be picked up rather than sitting in the record as somebody's last optimistic claim.
    #
    # The session id is what makes "own" mean this window rather than this person. Two windows of
    # one account are two participations with two assignments, and the server refuses one of them
    # reporting for the other.
    #
    # The list of states is NOT repeated here. It is held by a constraint in the database, and the
    # server answers a wrong value with a sentence naming the five, so a copy in this file would be
    # a second answer that can drift from the enforced one.
    #
    # The NOTE is optional and IS NEVER STORED. It rides in the message the lead receives and is
    # written to no column, so it cannot turn up later in the close-out record as though it were
    # part of the account.
    #
    # #34682: WORK_NO, when given, is the number of the work this report is for, sent as workNo. The
    # service refuses a report whose number is not the member's current work (409, progress_stale_work)
    # and applies one without a number as before. Anything but a whole number is not sent.
    local formation_id="$1" member_id="$2" session_id="$3" progress="$4" note="${5:-}" work_no="${6:-}"
    [[ "$work_no" =~ ^[0-9]{1,9}$ ]] || work_no=""
    local body
    body="$(_mmry_build_json         "sessionId" "$session_id"         "progress"  "$progress"         "note"      "$note"         "#workNo"   "$work_no")"

    _mmry_request PUT "/api/formations/${formation_id}/members/${member_id}/progress" "$body"
}

mmry_get_formation_close_out() {
    # Usage: mmry_get_formation_close_out FORMATION_ID [SESSION_ID]
    #
    # What each member was asked to do and how that ended. Every member is in it, including one
    # that reported nothing, which reads as unstarted rather than being left out: a record that
    # silently drops abandoned work reads as though everything went to plan.
    #
    # Readable while the formation is still running, not only after it is closed out.
    #
    # #31854 (DD-198): readable by a current member, through its own session, and by the person who
    # started the formation. Anyone else gets 404, so the read names the calling session.
    #
    # It carries assignments and states only. No message is in it, directed or otherwise.
    local formation_id="$1" session_id="${2:-}"
    [[ -n "$session_id" ]] || session_id="$(mmry_session_id)"
    _mmry_request GET "/api/formations/${formation_id}/close-out?sessionId=$(_mmry_urlencode "$session_id")"
}

mmry_add_formation_claim() {
    # Usage: mmry_add_formation_claim FORMATION_ID SESSION_ID REPOSITORY PATH_PREFIX
    #
    # Declare the area this session is about to work. If it overlaps an area another member has
    # already declared, BOTH of them are warned by the server before this returns, each by a
    # message directed at them and nobody else.
    #
    # Two structured values, declared on purpose. What a session is working on in prose is NOT
    # what is compared: the server never matches the free-text assignment, because guessing from
    # prose whether two people are in each other's way produces warnings that are wrong, and a
    # coordination feature that cries wolf is ignored on the day it is right.
    local formation_id="$1" session_id="$2" repository="$3" path_prefix="$4"
    local body
    body="$(_mmry_build_json \
        "sessionId"  "$session_id" \
        "repository" "$repository" \
        "pathPrefix" "$path_prefix")"

    _mmry_request POST "/api/formations/${formation_id}/claims" "$body"
}

mmry_get_formation_claims() {
    # Usage: mmry_get_formation_claims FORMATION_ID SESSION_ID
    #
    # Every area the formation is holding right now. A caller who is not a current member gets an
    # empty list rather than a refusal, so nothing here can tell an empty formation from one it
    # cannot see.
    local formation_id="$1" session_id="$2"
    _mmry_request GET "/api/formations/${formation_id}/claims?sessionId=$(_mmry_urlencode "$session_id")"
}

mmry_release_formation_claim() {
    # Usage: mmry_release_formation_claim FORMATION_ID CLAIM_ID SESSION_ID
    #
    # Release one of this session's OWN areas. Somebody else's is refused by the server: releasing
    # another member's area would let one session silence the warning that protects another.
    #
    # Leaving the formation needs none of this. A claim is live only while its roster entry has
    # not left, so /mmry:formation leave frees every area this session held, with nothing having
    # to remember to do it. This is for the session that moves on WITHOUT leaving.
    local formation_id="$1" claim_id="$2" session_id="$3"
    _mmry_request DELETE \
        "/api/formations/${formation_id}/claims/${claim_id}?sessionId=$(_mmry_urlencode "$session_id")"
}

mmry_set_formation_member_waiting() {
    # Usage: mmry_set_formation_member_waiting FORMATION_ID MEMBER_ID SESSION_ID [TOOL_NAME [PROGRAM_NAME [PROGRAM_ACTION]]]
    #
    # #33452. This member is waiting on a permission prompt in its own window, so the lead is told.
    # The server records it only for the caller's OWN entry, resolved from the session, and refuses
    # any other member id. TOOL_NAME is the bare name of the tool asking (Bash, apply_patch,
    # mcp__server__tool) or empty, and it is the only part of the prompt this ever sends: never the
    # command, its arguments, a path or a file's contents. formation-waiting.sh checks it is a bare
    # name before it gets here, and the server refuses anything else.
    # #34519 (DD-206 in MMRY-AI/mmry): PROGRAM_NAME, optional, is the bare program a shell command
    # runs (git, npm), the command's first word with any folder removed, under the same rule. Never
    # the rest of the command. Left out of the body when empty, so an older server is asked as before.
    # #34651 (DD-207 in MMRY-AI/mmry): PROGRAM_ACTION, optional, is what kind of run it is, from the
    # closed grammar formation-waiting.sh derives: one plain subcommand word (push), "script" and a
    # file name (script check.sh), or "inline". Never the command's arguments, paths or quoted text.
    # Sent only beside a program, and left out of the body when empty.
    local formation_id="$1" member_id="$2" session_id="$3" tool="${4:-}" program="${5:-}" action="${6:-}"
    local body
    [[ -n "$program" ]] || action=""
    body="$(_mmry_build_json "sessionId" "$session_id" "toolName" "$tool" "programName" "$program" "programAction" "$action")"
    _mmry_request PUT "/api/formations/${formation_id}/members/${member_id}/waiting" "$body"
}

mmry_clear_formation_member_waiting() {
    # Usage: mmry_clear_formation_member_waiting FORMATION_ID MEMBER_ID SESSION_ID
    #
    # #33452. The member has continued, so it is no longer waiting. The lead is told only if it was
    # told the member started waiting.
    local formation_id="$1" member_id="$2" session_id="$3"
    _mmry_request DELETE \
        "/api/formations/${formation_id}/members/${member_id}/waiting?sessionId=$(_mmry_urlencode "$session_id")"
}

mmry_hold_formation_member() {
    # Usage: mmry_hold_formation_member FORMATION_ID MEMBER_ID SESSION_ID
    #
    # #34465 (DD-218 in MMRY-AI/mmry). The lead holds a member's helper agents. Only the lead, from its own
    # session, is allowed: the server decides, and refuses anybody else with its own sentence. The server
    # records the hold and writes the member the fixed HOLD notice, which that member's formation-check.sh
    # turns into its local hold. Answers the member's roster entry, with heldSince.
    local formation_id="$1" member_id="$2" session_id="$3"
    _mmry_request PUT "/api/formations/${formation_id}/members/${member_id}/hold" "$(_mmry_build_json "sessionId" "$session_id")"
}

mmry_lift_formation_member_hold() {
    # Usage: mmry_lift_formation_member_hold FORMATION_ID MEMBER_ID SESSION_ID
    #
    # #34465. The lead lifts the hold, and the member is sent the fixed HOLD LIFTED notice. A lift with no
    # hold is answered without change.
    local formation_id="$1" member_id="$2" session_id="$3"
    _mmry_request DELETE \
        "/api/formations/${formation_id}/members/${member_id}/hold?sessionId=$(_mmry_urlencode "$session_id")"
}

# #34433 (DD-216 in MMRY-AI/mmry). Work waiting on the person. A member or the lead, from its own session,
# marks its work as waiting on the person with what it needs (201 with the wait's number); the member that set
# it, from its own session, or the lead clears it by number (204). The server cleans the need, owns its
# 500-character limit and decides who may.
mmry_add_formation_person_wait() {
    # Usage: mmry_add_formation_person_wait FORMATION_ID SESSION_ID NEED
    local formation_id="$1" session_id="$2" need="$3"
    _mmry_request POST "/api/formations/${formation_id}/waits" "$(_mmry_build_json "sessionId" "$session_id" "need" "$need")"
}

mmry_clear_formation_person_wait() {
    # Usage: mmry_clear_formation_person_wait FORMATION_ID SESSION_ID WAIT_ID
    local formation_id="$1" session_id="$2" wait_id="$3"
    _mmry_request DELETE "/api/formations/${formation_id}/waits/${wait_id}?sessionId=$(_mmry_urlencode "$session_id")"
}

mmry_submit_feedback() {
    # Usage: mmry_submit_feedback TYPE TITLE DESCRIPTION [COMPONENT] [REPRO_STEPS] [ENVIRONMENT]
    local type="$1" title="$2" description="$3"
    local component="${4:-}" repro_steps="${5:-}" environment="${6:-}"

    local body
    body="$(_mmry_build_json \
        "type" "$type" \
        "title" "$title" \
        "description" "$description" \
        "component" "$component" \
        "reproSteps" "$repro_steps" \
        "environment" "$environment")"

    _mmry_request POST "/api/feedback" "$body"
}

mmry_get_my_groups() {
    _mmry_request GET "/api/groups/mine"
}

mmry_set_memory_visibility() {
    # Retarget one memory's visibility (#29901). Creator-only, enforced server-side.
    # Usage: mmry_set_memory_visibility MEMORY_ID VISIBILITY [PERMISSION_GROUP_ID]
    local id="$1" visibility="$2" group_id="${3:-}"

    local body
    body="$(_mmry_build_json         "visibility" "$visibility"         "#permissionGroupID" "$group_id")"

    _mmry_request PUT "/api/memories/${id}/visibility" "$body"
}

mmry_get_default_visibility() {
    # Current user's default memory visibility (#29901).
    _mmry_request GET "/api/users/me/default-visibility"
}

mmry_set_default_visibility() {
    # Usage: mmry_set_default_visibility VISIBILITY [PERMISSION_GROUP_ID]
    # VISIBILITY is Global, Private, or Group; a group id is required for Group.
    local visibility="$1" group_id="${2:-}"

    local body
    body="$(_mmry_build_json \
        "visibility" "$visibility" \
        "#permissionGroupID" "$group_id")"

    _mmry_request PUT "/api/users/me/default-visibility" "$body"
}

mmry_process_context() {
    # Send session context to the server-side AI layer for processing.
    # Usage: mmry_process_context "context" "hookType" \
    #            ["workingDir" "sessionId" "projectId" "taskId" \
    #             "visibility" "permissionGroupId" "agentName" "supersedesId"]
    #
    # Visibility/permissionGroupId are forwarded uniformly to every memory
    # the server extracts from this single context (Option A -- no per-memory
    # AI scope reclassification). Empty values are omitted from the body.
    local context="$1"
    local hook_type="$2"
    local working_dir="${3:-}"
    local session_id="${4:-}"
    local project_id="${5:-}"
    local task_id="${6:-}"
    local visibility="${7:-}"
    local permission_group_id="${8:-}"
    # #30320: the creating agent's name, carried onto every memory the server extracts from this
    # context. Resolve it with mmry_resolve_agent_name first; empty is omitted from the body.
    local agent_name="${9:-}"
    # #31740: the memory this save replaces. Empty is omitted by _mmry_build_json, so a save
    # without it sends exactly the request it always has.
    local supersedes_id="${10:-}"

    local body
    body=$(_mmry_build_json \
        "context"             "$context" \
        "hookType"            "$hook_type" \
        "workingDirectory"    "$working_dir" \
        "sessionId"           "$session_id" \
        "projectId"           "$project_id" \
        "taskId"              "$task_id" \
        "visibility"          "$visibility" \
        "#permissionGroupID"  "$permission_group_id" \
        "agentName"           "$agent_name" \
        "#supersedesId"       "$supersedes_id")

    _mmry_request POST "/api/memories/process" "$body"
    local rc=$?

    # Bug #8 (Intervals #29950): server returns 202 with { "message": "..." }.
    # Surface the message for callers (save-memory.sh, process-context.sh) so
    # they can print the actual ack instead of a generic placeholder.
    MMRY_PROCESS_MESSAGE=""
    if [[ -n "$MMRY_RESPONSE" && -n "${MMRY_JQ:-}" ]]; then
        MMRY_PROCESS_MESSAGE="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r '.message // empty' 2>/dev/null || true)"
    fi

    # #31740: whether the API retired the memory this save named. "true" only when the response
    # says so; empty when it says nothing, which is what a server without #31740 does, so the
    # caller cannot mistake an ignored replacement for an applied one. Read only when one was
    # asked for, so an ordinary save spawns nothing extra.
    # And how many memories the save stored (#31740 QA round 1): with a replacement, "nothing was
    # stored" must never be reported as "saved, the old one is still active".
    # And the reason (#31740 QA round 2): "unverified" means the old memory MAY still be active,
    # which the caller must not report as "was not replaced".
    MMRY_SUPERSEDE_APPLIED=""
    MMRY_PROCESS_STORED=""
    MMRY_SUPERSEDE_REASON=""
    if [[ -n "$supersedes_id" && -n "$MMRY_RESPONSE" && -n "${MMRY_JQ:-}" ]]; then
        local _sup="" _rest=""
        _sup="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" -r \
            '[(if (.supersede | type) == "object" then (.supersede.applied | tostring) else "" end),
              (if (.stored | type) == "number" then (.stored | tostring) else "" end),
              (if (.supersede | type) == "object" and (.supersede.reason | type) == "string"
                 then (.supersede.reason | gsub("[|\r\n]"; "")) else "" end)] | join("|")' \
            2>/dev/null || true)"
        MMRY_SUPERSEDE_APPLIED="${_sup%%|*}"
        if [[ "$_sup" == *"|"* ]]; then
            _rest="${_sup#*|}"
            MMRY_PROCESS_STORED="${_rest%%|*}"
            [[ "$_rest" == *"|"* ]] && MMRY_SUPERSEDE_REASON="${_rest#*|}"
        fi
    fi

    # #29912 — record successful save so stop-check.sh can compute time-since-last-save
    # and reset the no-save-counter that drives compliance escalation.
    if [[ $rc -eq 0 ]]; then
        _mmry_mark_save_success || true
    fi

    return $rc
}

# Mark a successful save in the local state files. stop-check.sh reads these to
# (a) format the systemMessage with an incremental last-save anchor and
# (b) reset the per-firing counter that triggers compliance escalation.
# Errors here are non-fatal — the network call already succeeded.
_mmry_mark_save_success() {
    local d="${MMRY_TMPDIR:-${TMPDIR:-/tmp}}"
    date +%s > "${d}/.mmry-last-save" 2>/dev/null || true
    rm -f "${d}/.mmry-stop-count" 2>/dev/null || true
}

# ============================================================================
# AGENT NAME (#30320, DD-102 in the API repository)
# ============================================================================
#
# A memory records the name of the agent that created it. Where the name comes from, in order:
#
#   1. --agent-name on save-memory.sh / process-context.sh: the assistant names itself.
#   2. MMRY_AGENT_NAME: a name the user configured in their own environment. This is the route
#      on Codex, and anywhere else the host does not report an agent.
#   3. MMRY_SESSION_AGENT_NAME: what Claude Code reported. Its hook payload carries agent_type
#      when the session was started with `claude --agent <name>`; session-start.sh reads it there
#      and exports it through CLAUDE_ENV_FILE, which Claude Code sources before every Bash tool
#      command. That is how the name reaches save-memory.sh, which the assistant runs in a Bash
#      tool shell, not in a hook.
#
# None of them set means no agent name, and the server stores none.

MMRY_AGENT_NAME_MAX=100

# Prints the agent name to send, or nothing. A name that cannot be sent as given - longer than
# the server accepts, or carrying control characters - is NOT sent, and the save goes ahead
# without one: losing the memory to its label would be the wrong trade, and cutting the name
# short would store a name the agent does not have. A one-line note says so on stderr.
mmry_resolve_agent_name() {
    local name="${1:-}"
    [[ -z "$name" ]] && name="${MMRY_AGENT_NAME:-}"
    [[ -z "$name" ]] && name="${MMRY_SESSION_AGENT_NAME:-}"
    # Trim surrounding whitespace (bash 3.2 compatible: no extglob needed).
    name="${name#"${name%%[![:space:]]*}"}"
    name="${name%"${name##*[![:space:]]}"}"
    [[ -z "$name" ]] && return 0
    case "$name" in
        *[[:cntrl:]]*)
            echo "MMRY AI: the agent name contains control characters, so it was not sent; the memory is saved without one." >&2
            return 0 ;;
    esac
    if (( ${#name} > MMRY_AGENT_NAME_MAX )); then
        echo "MMRY AI: the agent name is longer than ${MMRY_AGENT_NAME_MAX} characters, so it was not sent; the memory is saved without one." >&2
        return 0
    fi
    printf '%s' "$name"
}

# Writes this session's agent name to Claude Code's per-session environment file, so the Bash
# tool shells the assistant runs save-memory.sh in can see it. Usage:
#   mmry_record_session_agent "<agent_type from the SessionStart payload, or empty>"
# Does nothing when CLAUDE_ENV_FILE is unset, which is every host other than Claude Code and every
# run outside a SessionStart hook. An empty name writes an unset, so a resumed or cleared session
# without --agent does not inherit a name from an earlier start that shared the file.
mmry_record_session_agent() {
    local agent="${1:-}"
    [[ -n "${CLAUDE_ENV_FILE:-}" ]] || return 0
    agent="${agent#"${agent%%[![:space:]]*}"}"
    agent="${agent%"${agent##*[![:space:]]}"}"
    case "$agent" in *[[:cntrl:]]*) agent="" ;; esac
    if (( ${#agent} > MMRY_AGENT_NAME_MAX )); then agent=""; fi
    if [[ -z "$agent" ]]; then
        printf 'unset MMRY_SESSION_AGENT_NAME\n' >> "$CLAUDE_ENV_FILE" 2>/dev/null || true
        return 0
    fi
    # Single-quoted, with any single quote closed, escaped and reopened, so the file sources to
    # exactly this value whatever characters the name contains.
    local q="'\\''"
    printf "export MMRY_SESSION_AGENT_NAME='%s'\n" "${agent//\'/$q}" >> "$CLAUDE_ENV_FILE" 2>/dev/null || true
}

# ============================================================================
# FORMATION MEMBER NAME (#31410, DD-143 in the API repository)
# ============================================================================
#
# A formation member carries a readable name, shown beside its member id on every message it sends,
# on the roster, in the status view and in the close-out record. The name is captured AUTOMATICALLY
# from the name the session already has, so nobody has to type it:
#
#   Claude Code  the session's title. Claude Code records it in the session transcript as a
#                custom-title entry, and appends another on every rename, so the LAST one is the
#                name. The transcript is <config>/projects/<project>/<session id>.jsonl, where
#                <config> is CLAUDE_CONFIG_DIR when set and the host config directory otherwise.
#   Codex        the thread's name, which Codex records in <CODEX_HOME>/session_index.jsonl, one
#                line per rename, so again the last line for this thread is the name.
#
# A name given explicitly (--name) always wins. No name available means none is sent, and the
# member is then shown by role and member id. Only THIS session's own record is ever read: the file
# is found by this session's id, and every line is matched on it again before it is believed.
#
# WHAT A NAME MAY CONTAIN is decided by the service (MemberNameRules there): no control character,
# no line or paragraph separator, no invisible formatting character that reorders or hides text,
# at most 100 UTF-16 units, not blank. A CAPTURED name is cleaned to that rule here, rather than
# sent and refused, because the customer never typed it and a join must not fail over a title. The
# cleaning is done by code point, with no regular expression: a backslash in a jq program passed on
# the command line is not reliable on Windows, where MSYS rewrites it before jq.exe sees it.

MMRY_MEMBER_NAME_MAX=100

# The jq definitions every formation script shares, so the rule is written once:
#   mmry_name_clean   refused characters become spaces, runs of spaces collapse, ends are trimmed
#   mmry_u16cut(n)    at most n UTF-16 units, never splitting a character
#   mmry_name_label   a name made safe to sit INSIDE a [label]: cleaned, brackets turned to parens
#   mmry_member_line  one roster line: "  <id>  <name>  <role>", or "  <id>  <role>" with no name
MMRY_JQ_NAME_DEFS='
def mmry_name_clean: tostring | explode
    | map(if . < 32 or (. >= 127 and . < 160) or . == 1564 or . == 8203 or . == 8206 or . == 8207
             or . == 8232 or . == 8233 or (. >= 8234 and . <= 8238) or . == 8288
             or (. >= 8294 and . <= 8297) or . == 65279 then 32 else . end)
    | implode | split(" ") | map(select(length > 0)) | join(" ");
def mmry_u16cut($n): reduce explode[] as $c ({n: 0, o: [], stop: false};
    (if $c > 65535 then 2 else 1 end) as $w
    | if .stop or (.n + $w > $n) then .stop = true else .o += [$c] | .n += $w end) | .o | implode;
def mmry_text_clean: tostring | explode
    | map(select(. == 9 or . == 10 or (. >= 32 and . < 127) or . >= 160)) | implode;
def mmry_name_label: mmry_name_clean | explode | map(if . == 91 then 40 elif . == 93 then 41 else . end) | implode | mmry_u16cut(100);
def mmry_member_line: "  " + (.id | tostring) + "  "
    + (if ((.displayName // "") | mmry_name_clean) != "" then (.displayName | mmry_name_label) + "  " else "" end)
    + (.role // "Member");
'

# Cleans a name to the service's rule and prints it, or nothing when nothing printable is left.
# Usage: mmry_member_name_clean "<name>"
mmry_member_name_clean() {
    local raw="${1:-}" out=""
    [[ -n "$raw" && -n "${MMRY_JQ:-}" ]] || return 0
    out="$(printf '%s' "$raw" | "$MMRY_JQ" -R -r -s "${MMRY_JQ_NAME_DEFS} mmry_name_clean | mmry_u16cut(${MMRY_MEMBER_NAME_MAX})" 2>/dev/null || true)"
    out="${out%$'\r'}"
    printf '%s' "$out"
}

# mmry_text_clean (in MMRY_JQ_NAME_DEFS above) is the single rule for multi-line text a member or the
# server wrote and the plugin shows (#34563): every C0 control but tab and newline goes, and so do DEL
# and every C1 control. Carriage return goes too, so a CRLF line keeps its break and loses only the CR.
# It is written by code point, with no regex backslashes, because MSYS can rewrite a backslash in a jq
# program passed on the command line before jq.exe sees it. 34646 extends this same def; nothing else
# should keep a cleaner of its own.
#
# Cleans text to one line and shortens it to whole characters, printing nothing when jq is missing.
# Tab and newline become spaces; the cut is mmry_u16cut, so a character is never split.
# Usage: mmry_text_clean_line "<text>" <max>
mmry_text_clean_line() {
    local raw="${1:-}" max="${2:-500}" out=""
    [[ -n "$raw" && -n "${MMRY_JQ:-}" && "$max" =~ ^[0-9]+$ ]] || return 0
    out="$(printf '%s' "$raw" | "$MMRY_JQ" -R -r -s "${MMRY_JQ_NAME_DEFS} mmry_text_clean | explode | map(if . == 9 or . == 10 then 32 else . end) | implode | mmry_u16cut(${max})" 2>/dev/null || true)"
    out="${out%$'\r'}"
    printf '%s' "$out"
}

# Prints THIS session's own name as the host records it, cleaned, or nothing.
# Usage: mmry_session_display_name [SESSION_ID]
mmry_session_display_name() {
    local sid="${1:-}"
    [[ -n "$sid" ]] || sid="$(mmry_session_id 2>/dev/null || true)"
    [[ -n "$sid" && -n "${MMRY_JQ:-}" ]] || return 0
    # The id is part of a file name below, so anything that could walk a path is refused outright.
    case "$sid" in *[!A-Za-z0-9._-]*|.*) return 0 ;; esac

    local raw=""
    if [[ "$(mmry_host 2>/dev/null || echo claude)" == "codex" ]]; then
        local index; index="$(mmry_host_config_dir)/session_index.jsonl"
        [[ -f "$index" ]] || return 0
        raw="$(grep -F "\"${sid}\"" "$index" 2>/dev/null \
            | "$MMRY_JQ" -r --arg sid "$sid" 'select(type == "object" and .id == $sid) | .thread_name // empty' 2>/dev/null \
            | tail -n 1 || true)"
    else
        local cfg="${CLAUDE_CONFIG_DIR:-$(mmry_host_config_dir)}" f transcript=""
        for f in "$cfg"/projects/*/"${sid}.jsonl"; do
            [[ -f "$f" ]] && { transcript="$f"; break; }
        done
        [[ -n "$transcript" ]] || return 0
        raw="$(grep -F '"custom-title"' "$transcript" 2>/dev/null \
            | "$MMRY_JQ" -r --arg sid "$sid" 'select(type == "object" and .type == "custom-title" and ((.sessionId // $sid) == $sid)) | .customTitle // empty' 2>/dev/null \
            | tail -n 1 || true)"
    fi
    raw="${raw%$'\r'}"
    mmry_member_name_clean "$raw"
}

mmry_health() {
    # Health check — does not require auth
    local tmp_resp
    tmp_resp="$(mktemp "${MMRY_TMPDIR}/mmry-health-XXXXXX")"
    MMRY_HTTP_CODE=$(curl -s -o "$tmp_resp" -w '%{http_code}' \
        --connect-timeout 10 --max-time 25 \
        "${MMRY_API_URL}/api/health")
    MMRY_RESPONSE="$(cat "$tmp_resp")"
    rm -f "$tmp_resp"
    [[ "$MMRY_HTTP_CODE" =~ ^2[0-9][0-9]$ ]]
}

# ============================================================================
# 7. AUTO-INIT
# ============================================================================

[[ "${MMRY_CLIENT_DEFINE_ONLY:-}" == "1" ]] || mmry_load_config

# The caller's errexit, nounset and pipefail, as they were before this file was sourced (#34252; see
# the top of this file). A caller re-sourcing it keeps what it had at that moment.
case "$_mmry_client_caller_opts" in *e*) ;; *) set +e ;; esac
case "$_mmry_client_caller_opts" in *u*) ;; *) set +u ;; esac
(( _mmry_client_caller_pipefail )) || set +o pipefail
unset _mmry_client_caller_opts _mmry_client_caller_pipefail
