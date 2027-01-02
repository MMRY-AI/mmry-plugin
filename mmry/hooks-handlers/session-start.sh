#!/usr/bin/env bash
# SessionStart hook: loads memories from MMRY AI API via curl.
# Outputs hook JSON with path to temp file containing loaded memories.

set -euo pipefail

# ON CODEX, WITHOUT A PROCESS (#33062 fix round 7). codex-hook.sh starts this file as
# "${HANDLER_DIR}/session-start.sh" with HANDLER_DIR already what `cd` and `pwd` print, so the plugin
# root is that string up to its last slash: the `$(cd "$(dirname ...)/.." && pwd)` below is three
# processes on Windows, 0.6 to 2.4 s of the start's budget there, measured. Only a POSIX absolute path
# with no "." or ".." segment and no doubled slash is taken as it stands; Claude Code, and any other
# spelling, go the old way. It is found by BASH_SOURCE, which is $0 when bash runs this file and this
# file when codex-hook.sh reads it into its own subshell (fix round 7, the same round).
_mmry_ss_self="${BASH_SOURCE[0]:-$0}"
_mmry_ss_dir="${_mmry_ss_self%/*}"
if [[ "${MMRY_HOST:-}" == "codex" && "$_mmry_ss_self" == /*/* && "$_mmry_ss_dir" == /?*/?* ]] \
    && [[ "${_mmry_ss_dir}/" != *//* && "${_mmry_ss_dir}/" != */./* && "${_mmry_ss_dir}/" != */../* ]]; then
    PLUGIN_ROOT="${_mmry_ss_dir%/*}"
else
    PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fi
unset _mmry_ss_dir _mmry_ss_self
export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"

# #31245: which assistant this session belongs to. Unset MMRY_HOST means Claude Code, so every
# value below is the one this file already used.
# shellcheck source=/dev/null
source "${PLUGIN_ROOT}/hooks-handlers/lib-host.sh"

# WHAT A SESSION WITH NO CREDENTIAL IS TOLD. Defined here, ahead of the client, because on Codex
# this message has to be delivered WITHOUT sourcing the client at all (#31245 QA round 2): an
# unconfigured Codex install used to resolve ${HOME}/.claude/mmry-config.json and run under the
# other product's account, and lib-jq.sh now refuses rather than allow that. Refusing would have
# cost the customer this message - the one that tells them how to fix it - so it is emitted from
# here instead. On Claude Code the text is identical to what this file has always printed.
_mmry_emit_setup_message() {
    local help_line setup_msg escaped
    # #31245: the setup command, the product to restart and the way to get help all differ by host.
    # A Codex customer told to type /mmry:help is being told to do something this platform does not
    # let them do - it converts plugin commands into skills and there is nothing to type.
    if [[ "$(mmry_host)" == "codex" ]]; then
        help_line='Tell them they can ask "what can MMRY do here" any time; there are no slash commands to type on this platform.'
    else
        help_line='Mention /mmry:help for a quick reference.'
    fi

    # ON WINDOWS CODEX, THE COMMAND ABOVE CANNOT BE RUN AS WRITTEN (#31245 QA round 9). Codex runs
    # the model's commands in PowerShell, where a bare `bash` is the Linux subsystem's and fails with
    # execvpe(/bin/bash). QA's evidence shows a session improvising its way round it; the message
    # now gives the working form, the same one the Codex skill teaches. The block is read with a
    # quoted heredoc so that its $, quotes, backslash and backtick reach the model untouched.
    local win_block=""
    if [[ "$(mmry_host)" == "codex" ]]; then
        case "$(uname -s 2>/dev/null)" in
            MINGW*|MSYS*|CYGWIN*)
                IFS= read -r -d '' win_block <<'PS' || true

On Windows, do NOT type bash at the PowerShell prompt; it is the Linux subsystem's and fails. Run this whole block as one command instead, which hands the same setup script to Git Bash:

$c = @'
bash "${CODEX_HOME:-$HOME/.codex}/mmry/setup/mmry-setup.sh"
'@; $f = Join-Path $env:TEMP "mmry-$PID.sh"; [IO.File]::WriteAllText($f, $c.Replace("`r", "")); & (Join-Path (Split-Path (Split-Path (Split-Path (git --exec-path)))) 'bin\bash.exe') $f; Remove-Item $f
PS
                win_block="${win_block%$'\n'}"
                ;;
        esac
    fi
    setup_msg="MMRY AI is installed but needs to be set up. Run the setup script to authenticate via the browser.

## Setup

Run this command using the Bash tool:

$(mmry_host_setup_hint)${win_block}

This will open a browser window where the user can log in or create an account on mmryai.com. Once they authorize, the script writes the config file and permissions automatically.

If the browser does not open, the script prints a URL the user can copy and paste.

After setup completes, tell the user: \"You are all set. Restart $(mmry_host_label) and your memories will start loading automatically.\" ${help_line}

If the user does not have an account yet, direct them to https://mmryai.com to sign up first, then run setup again."

    # Escaped by parameter expansion, NOT sed (#31245 QA round 10, found on the Mac bench). The
    # sed ':a;N;$!ba' that joined lines here is GNU sed only: BSD sed on macOS rejects the label,
    # exits 0 anyway and passes the text through, so every new Mac user with no credential got a
    # setup message with raw newlines inside the JSON string, which the host rejects. The same idiom
    # was fixed for the fault note further down; this one was missed. _mmry_json_escape cannot be
    # called here because on Codex this runs BEFORE mmry-client.sh is sourced (deliberately, see
    # the credential check below), so the same expansions are written out. Output is byte-identical
    # wherever GNU sed worked, since the message holds no tab or carriage return.
    escaped="$setup_msg"
    escaped="${escaped//\\/\\\\}"
    escaped="${escaped//\"/\\\"}"
    escaped="${escaped//$'\n'/\\n}"
    escaped="${escaped//$'\r'/\\r}"
    escaped="${escaped//$'\t'/\\t}"
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}' "$escaped"
}

# THIS HOST HAS NO CREDENTIAL: say how to get one, and do not source the client. Sourcing it is
# what would reach for another product's account, and lib-jq.sh exits rather than do that.
if ! mmry_host_assert_own_credential 2>/dev/null; then
    _mmry_emit_setup_message
    exit 0
fi

# Self-update check — runs before anything else, debounced to once per hour.
# NOT ON CODEX (#33062): there it would spend Codex's 30 s session-start limit before a single memory
# was handed over (up to 40 s on a slow network: a 10 s version check and a 30 s download), so
# session-init.sh makes it after the memories are delivered. _MMRY_HOST_V is set by lib-host.sh's
# resolver; reading it starts no process, which on a slow Windows machine is most of the cost.
_mmry_host_resolve
_mmry_codex=0
[[ "$_MMRY_HOST_V" == "codex" ]] && _mmry_codex=1

# THE TEMPORARY FOLDER MUST TAKE A WRITE, AND A START THAT FINDS IT DOES NOT SAYS SO (#33468).
#
# Almost everything this start does next is a write into the folder the client resolves as
# MMRY_TMPDIR, which is ${TMPDIR:-/tmp} (mmry-client.sh, line 81): the update check's marker, the
# session record, the startup memories the assistant is told to read, the Foundation set and its
# markers, the Formation watch. When that folder cannot be written every one of them fails quietly,
# and in October it did, on one of our own machines, for four days: memories stopped loading,
# idle members stopped hearing their lead and time stopped recording, each looking like a
# different problem (the 1.32.3 retrospective, F3). So this is the FIRST thing the start does with
# the folder, before the first of those writes: write a small marker, read it back, delete it.
#
# THE FOLDER IS THE ONE THE PLUGIN USES ON BOTH HOSTS. Since 1.35 the Codex hand-off lives in
# CODEX_HOME/mmry-handoff (#33231), but Codex still keeps the startup memories, the Foundation set
# and its markers here, and the Claude Code hooks.json gate reads ${TMPDIR:-/tmp}/.mmry-formation-*.
#
# NO WARNING AND NO ADDED DELAY WHEN IT WORKS. Builtins only: a test, a redirection and a read, no
# process, which on Windows is what the Codex budget is spent on (#33062). The marker is removed
# straight away on Claude Code; on Codex that rm waits for the exit trap below, which runs after the
# output is closed, for the same reason the sweep does.
#
# WHEN IT FAILS, ONE THING HAPPENS AND THE START ENDS: the person is told, in the sentence cmo-mmry and
# Eric approved on 2026-11-17, the assistant being told to say it word for word as the 402 sentence
# above is; one line is recorded in the host's own folder (never the folder that failed) for the
# Foundation and Formation checks to find; and the start exits 0 with that one answer. Nothing is
# loaded, because nothing could be kept, and no error line is printed. The start's one answer is the
# only place this is said, so two prompts later it is not said again. #33628 (degrade quietly, and
# record why, in the other hooks) builds on exactly this shape: one check, before the first write.
_mmry_tmpcheck_file=""
# On Codex it also removes, in the same rm, the temporary files of the requests made before the memories
# were handed over (#35718; _mmry_request_files_done in the client), and ends the holding of them.
_mmry_tmpcheck_cleanup() {
    _MMRY_REQ_FILES_HELD=0
    [[ -n "$_mmry_tmpcheck_file" || -n "${_MMRY_REQ_FILES[*]:-}" ]] || return 0
    rm -f ${_mmry_tmpcheck_file:+"$_mmry_tmpcheck_file"} ${_MMRY_REQ_FILES[@]+"${_MMRY_REQ_FILES[@]}"} 2>/dev/null || true
    _mmry_tmpcheck_file=""
    _MMRY_REQ_FILES=()
}
# 0 when a marker can be written in $1 and read back as written. Sets _mmry_tmpcheck_why when not.
_mmry_tmp_takes_a_write() {
    local d="$1" f back="" had_c=0
    _mmry_tmpcheck_why=""
    if [[ ! -e "$d" ]]; then
        _mmry_tmpcheck_why="does not exist"; return 1
    elif [[ ! -d "$d" ]]; then
        _mmry_tmpcheck_why="is not a folder"; return 1
    fi
    f="${d%/}/.mmry-tmpcheck.$$.${RANDOM}${RANDOM}"
    # Created exclusively (noclobber): a name already there, a link included, is never written through.
    case "$-" in *C*) had_c=1 ;; esac
    set -C
    if ! { printf 'mmry-tmpcheck %s' "$$" > "$f"; } 2>/dev/null; then
        (( had_c == 1 )) || set +C
        _mmry_tmpcheck_why="cannot be written"; return 1
    fi
    (( had_c == 1 )) || set +C
    _mmry_tmpcheck_file="$f"
    IFS= read -r back < "$f" 2>/dev/null || true
    if [[ "$back" != "mmry-tmpcheck $$" ]]; then
        _mmry_tmpcheck_why="cannot be read back"; return 1
    fi
    return 0
}
_mmry_tc_dir="${TMPDIR:-/tmp}"
_mmry_tc_state="${_MMRY_HOST_DIR_V}/mmry"
if _mmry_tmp_takes_a_write "$_mmry_tc_dir"; then
    (( _mmry_codex == 1 )) || _mmry_tmpcheck_cleanup
    # A folder that works again ends yesterday's record: the checks that read it must not keep
    # blaming a folder that is now fine. Tested first, so nothing is started when there is none.
    if [[ -e "${_mmry_tc_state}/mmry-tmp-unwritable.log" ]]; then
        rm -f "${_mmry_tc_state}/mmry-tmp-unwritable.log" 2>/dev/null || true
    fi
else
    _mmry_tmpcheck_cleanup
    # One line, in the host's own folder: when, which folder, and what was wrong with it.
    { mkdir -p "$_mmry_tc_state" \
        && printf '%s\t%s\t%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || printf 'unknown-time')" "$_mmry_tc_dir" "$_mmry_tmpcheck_why" \
            > "${_mmry_tc_state}/mmry-tmp-unwritable.log"; } 2>/dev/null || true
    # The approved sentence, with only its two placeholders filled: the folder as resolved, and the
    # one host in use. Escaped here by expansion, as _mmry_emit_setup_message does, because the
    # client that holds _mmry_json_escape is not sourced yet on this path.
    _mmry_tc_say="MMRY AI could not load your memories for this conversation because it cannot save its working files in ${_mmry_tc_dir}. Make sure that folder exists and you can write to it, then restart ${_MMRY_HOST_LABEL_V}. Until then, Formation messages may not reach this conversation. Your saved memories are safe."
    _mmry_tc_msg="MMRY AI did not load memories for this session: its temporary folder cannot be used. Tell the user this sentence, word for word: \"${_mmry_tc_say}\""
    _mmry_tc_msg="${_mmry_tc_msg//\\/\\\\}"
    _mmry_tc_msg="${_mmry_tc_msg//\"/\\\"}"
    _mmry_tc_msg="${_mmry_tc_msg//$'\n'/\\n}"
    _mmry_tc_msg="${_mmry_tc_msg//$'\r'/\\r}"
    _mmry_tc_msg="${_mmry_tc_msg//$'\t'/\\t}"
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}' "$_mmry_tc_msg"
    exit 0
fi
unset _mmry_tc_dir _mmry_tc_state _mmry_tc_say _mmry_tc_msg

if (( _mmry_codex == 0 )); then
    bash "${PLUGIN_ROOT}/hooks-handlers/self-update.sh" 2>/dev/null || true
fi

source "${PLUGIN_ROOT}/hooks-handlers/mmry-client.sh"

# jq is required and bundled by setup. If none is usable (unsupported platform
# or a broken install), fail fast with a clear message rather than stalling on a
# slow fallback (#30624 absorbs #30319).
if [[ -z "${MMRY_JQ:-}" ]]; then
    mmry_jq_unavailable_message
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI could not find a usable jq on this machine, so memories were not loaded. Ask the user to re-run setup to restore the bundled jq: %s"}}' "$(mmry_host_setup_hint)"
    exit 0
fi

WORK_DIR="$PWD"

# WHICH MOMENT THIS RUN IS (#33480, DD-172). The account chooses, per Foundation memory, the moments
# it is sent on. A session starting is "when a conversation starts"; the reload command
# (/mmry:load-memories on Claude Code, the memory_load tool on Codex) runs this file with --reload,
# which is "when the assistant reloads memories". Each asks the service for its own moment's
# memories; nothing here chooses among them. Only the exact word --reload counts: on Codex this file
# is read into codex-hook.sh's shell, whose own arguments ("session-init") are still in "$@".
_mmry_moment="conversation-start"
for _mmry_arg in "$@"; do
    [[ "$_mmry_arg" == "--reload" ]] && _mmry_moment="reload"
done
unset _mmry_arg

# Bug #9 (Intervals #29949): read session_id from the SessionStart hook stdin
# payload (always present per the Claude Code hook spec). The CLAUDE_SESSION_ID
# env var is not reliably exported across hook and Bash-tool environments, so
# we treat stdin as the canonical source. The fallback chain ends at "unknown"
# only when the script is invoked outside a hook context (e.g., manual tests).
#
# #31385: the read used to be `timeout 2 cat`. GNU `timeout` is absent from a stock macOS (and the
# Homebrew coreutils build names it `gtimeout`), so on a Mac that line ran a command that does not
# exist, `2>/dev/null || true` swallowed exit 127, and the payload came back empty. The session id
# then fell through to CLAUDE_SESSION_ID and finally to the literal "unknown", and that is the id
# this session was REGISTERED UNDER below - an entry against this workspace carrying no real
# identifier. lib-hookread.sh reads it with the `read -t` builtin instead, which needs nothing
# installed and works on the bash 3.2 macOS ships.
# shellcheck source=/dev/null
source "${PLUGIN_ROOT}/hooks-handlers/lib-hookread.sh"

HOOK_PAYLOAD='{}'
HOOK_READ_STATUS="notty"
if [[ ! -t 0 ]]; then
    mmry_read_hook_payload "${MMRY_HOOK_READ_TIMEOUT:-2}" || true
    HOOK_READ_STATUS="${MMRY_HOOK_READ_STATUS:-empty}"
    HOOK_PAYLOAD="${MMRY_HOOK_PAYLOAD:-}"
    [[ -z "$HOOK_PAYLOAD" ]] && HOOK_PAYLOAD='{}'
fi

# AN EMPTY READ MUST SAY SO (#31385). The defect was not only the missing binary: it was that a
# payload which came back empty was indistinguishable from a hook that legitimately had nothing to
# say, so a total failure looked healthy from every angle. This handler is the one place in the
# plugin that always has a channel to the model, so it is where the fault gets stated. Anything
# formation-check.sh recorded while it was obliged to stay silent is picked up here too.
MMRY_HOOK_FAULT_NOTE=""
# A MANUAL RELOAD IS NOT A FAULT (#32346). /mmry:load-memories runs this script in the Bash tool with
# no hook payload, but the Bash tool sets CLAUDE_CODE_SESSION_ID, so the session's own id is known
# and registration below uses it. An empty read WITH an id from the environment is therefore that
# reload, and warning that the session "could not learn its own session id" was false. A read that
# timed out is still a fault, a start with no id from any source still warns, and Codex is excluded
# so its start behaviour is exactly what it was.
_mmry_manual_reload=0
if [[ "$HOOK_READ_STATUS" == "empty" && -n "${CLAUDE_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}}"       && "$(mmry_host)" != "codex" ]]; then
    _mmry_manual_reload=1
fi
if [[ "$_mmry_manual_reload" -eq 0 && ( "$HOOK_READ_STATUS" == "empty" || "$HOOK_READ_STATUS" == "timeout" ) ]]; then
    mmry_note_hook_read_fault "session-start" "$HOOK_READ_STATUS" || true
    # The host is named rather than assumed. Telling a Codex customer that "the Claude Code hook
    # payload" failed sends them looking for a product they are not running (#31245). The report
    # route differs too: there is no /mmry:feedback to type on Codex.
    if [[ "$(mmry_host)" == "codex" ]]; then
        _mmry_report_hint="ask them to report it by saying so - the memory system's feedback script will be used"
    else
        _mmry_report_hint="ask them to report it with /mmry:feedback"
    fi
    MMRY_HOOK_FAULT_NOTE="WARNING FROM MMRY AI: the $(mmry_host_label) hook payload could not be read from stdin (${HOOK_READ_STATUS}), so this session could not learn its own session id and coordination features will not work correctly. Tell the user, and ${_mmry_report_hint}. "
fi

# stdin may not be JSON outside a hook context; jq returns empty and we fall
# back to the env vars, then "unknown". This is a data fallback, not a jq one.
# CLAUDE_CODE_SESSION_ID is what the Bash tool sets: /mmry:load-memories runs this script there with
# no payload, and its Foundation marker must be filed under the real session (#31597 QA round 3, R3).
# ON CODEX, A BUILTIN MATCH FIRST (#33062 fix round 7): the jq below is four processes on Windows, 0.7
# to 2.8 s of the start's budget there, measured. Taken only as Codex sends it: session_id as the
# payload's FIRST field, with a value of plain id characters, which can hold no escape. jq would answer
# differently only for a payload that repeats the field or is not JSON after it, which Codex does not
# send. Anything else is parsed by jq as before.
SESSION_ID=""
_mmry_re_sid0='^[[:space:]]*\{[[:space:]]*"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_-]{1,100})"[[:space:]]*[,}]'
if (( _mmry_codex == 1 )) && [[ "$HOOK_PAYLOAD" =~ $_mmry_re_sid0 ]]; then
    SESSION_ID="${BASH_REMATCH[1]}"
else
    SESSION_ID="$(printf '%s' "$HOOK_PAYLOAD" | "$MMRY_JQ" -r '.session_id // empty' 2>/dev/null || true)"
fi

# AND IF THE PAYLOAD ARRIVED BUT DID NOT CARRY session_id, SAY SO (#31245 QA round 2).
#
# "session_id" is CLAUDE CODE's field name. It is an assumption about Codex, not a fact: no
# captured Codex hook payload exists yet, and every Codex delivery test in this suite bypasses the
# question by setting MMRY_FORMATION_MODE, a variable whose own comment says it exists for the test
# suite. If Codex names the field differently, registration silently degrades to the literal
# "unknown" and formation delivery silently does nothing - installed, quiet, useless.
#
# So a payload that arrived and parsed but does not contain the field is reported through the one
# channel this handler has. The KEYS are named and no value is printed: a hook payload can carry a
# prompt or a tool result, and this note goes to the model verbatim.
if [[ -z "$SESSION_ID" && "$HOOK_READ_STATUS" == "ok" ]]; then
    _mmry_keys="$(printf '%s' "$HOOK_PAYLOAD" | "$MMRY_JQ" -r 'if type=="object" then (keys | join(", ")) else "not a JSON object" end' 2>/dev/null || true)"
    mmry_note_hook_read_fault "session-start-session-id-absent" "${_mmry_keys:-unparsable}" || true
    MMRY_HOOK_FAULT_NOTE="${MMRY_HOOK_FAULT_NOTE}WARNING FROM MMRY AI: the $(mmry_host_label) hook payload was read successfully but carried no 'session_id' field (fields present: ${_mmry_keys:-none - it did not parse as JSON}). MMRY assumes the Claude Code payload field names; this session is being registered without a real id, so coordination features will not work. Tell the user and ask them to report it. "
fi

# LEFTOVER FORMATION MEMBERSHIPS (#31844). Other sessions' records that are stale, unwatched, and
# that the service says are no longer members are removed here; the rule, its bounds and why a
# genuine member is never removed are in formation-state.sh. ONLY WITH THE PAYLOAD'S OWN ID (QA
# round 2, D1): the id that protects this session's own record must be this session's, so the
# environment fallback below is deliberately not used, and a start without a payload id sweeps
# nothing. Before the memory load, whose failure paths exit early. In-process and best-effort.
if [[ -n "$SESSION_ID" && -f "${PLUGIN_ROOT}/hooks-handlers/formation-state.sh" ]]; then
    { source "${PLUGIN_ROOT}/hooks-handlers/formation-state.sh" 2>/dev/null \
        && mmry_formation_sweep "$SESSION_ID"; } 2>/dev/null || true
fi

SESSION_ID="${SESSION_ID:-${CLAUDE_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-unknown}}}"

# THE AGENT THIS SESSION RUNS AS (#30320). Claude Code puts agent_type in the SessionStart payload
# when the session was started with `claude --agent <name>`. Saves are made by save-memory.sh in a
# Bash tool shell, which never sees this payload, so the name is handed over through
# CLAUDE_ENV_FILE, which Claude Code sources before each Bash tool command. Only from a payload
# that was actually read: /mmry:load-memories runs this script with no payload, and treating that
# as "no agent" would clear the name the real SessionStart recorded.
# On Codex (#33062) only when there is a CLAUDE_ENV_FILE to record it in: without one
# mmry_record_session_agent does nothing, and Codex sets none, so the jq read is processes spent for
# nothing before the memories are handed over. Claude Code is unchanged.
if [[ "$HOOK_READ_STATUS" == "ok" ]] && { (( _mmry_codex == 0 )) || [[ -n "${CLAUDE_ENV_FILE:-}" ]]; }; then
    _mmry_agent_type="$(printf '%s' "$HOOK_PAYLOAD" | "$MMRY_JQ" -r '.agent_type // empty' 2>/dev/null || true)"
    mmry_record_session_agent "$_mmry_agent_type" || true
fi

# SESSION-SCOPE THE FOUNDATION DELIVERY RECORD (#31583 QA round 4, finding 4c).
#
# The per-prompt hook records each verified delivery so it can tell two states apart that
# look identical on disk: a session that has never had its directives built, which has lost
# nothing and must stay silent, and a session that HAD them and finds them gone, which must
# say so. The record lived at a fixed name in the shared temp directory and nothing ever
# cleared it, so its presence meant "some session on this machine once delivered", not "this
# session did". A brand new session whose fetch failed - offline, API down, expired key - on a
# machine an earlier session had used was therefore told, on every prompt, that its directives
# had disappeared, when nothing had been delivered and so nothing had disappeared. Reviewers
# reproduced it at 932 characters a prompt, indefinitely.
#
# The record now carries the id of the session that wrote it, and this is the only place that
# id is known: it comes off the hook payload above. The per-prompt hook cannot read stdin
# cheaply enough to ask on every prompt, so it reads this file instead, which costs one
# redirect and no process.
#
# UNCONDITIONAL AND EARLY, before any fetch, because the failure being closed is precisely a
# session whose fetch did not happen. A clear that only ran on success would leave the exact
# case it exists for untouched.
#
# WHAT THIS DOES NOT FIX, stated rather than implied, and CORRECTED (#31583 QA round 5): the
# token is one file in a shared temp directory, so it means "the most recent SessionStart in this
# temp directory", not "this session". Two concurrent sessions overwrite each other's token, and
# that errs in BOTH directions. The older session stops recognising its own record, which turns a
# true disappearance into silence. And a delivery by session A is stamped with session B's token,
# so B can be told "Last sent: 1 second ago" having sent nothing; three reviewers reproduced that
# one. An earlier version of this comment claimed only the first, safer direction could happen.
# Real per-session scoping needs the per-prompt hook to know its own session id, which it does
# not today; that is its own piece of work.
# NAMED BY THIS SESSION'S ACCOUNT AND SERVER (#32889), as the set is: another account's session starting
# on this machine writes its own marker and never this one.
# On Codex the name is taken from the global the library sets, not by command substitution (#33062 fix
# round 7: a process on Windows). The same file.
if (( _mmry_codex == 1 )); then
    mmry_foundation_session_name_v "$MMRY_TMPDIR"
else
    _MMRY_FND_SESSION_NAME="$(mmry_foundation_session_path "$MMRY_TMPDIR")"
fi
# Written in place, so never through a link or into another user's file (#33652).
mmry_foundation_writable_name "$_MMRY_FND_SESSION_NAME" && { printf '%s' "$SESSION_ID" > "$_MMRY_FND_SESSION_NAME"; } 2>/dev/null || true
# The id-less delivery record is this account's own now, mmry-foundation.status.<key>.none (#32915, QA
# round 1, requirement 2); the bare name an older plugin writes is cleared as it always was. The keyed
# name is the one mmry_foundation_record_path spells for no id, taken here from the library's global
# rather than a command substitution, and on Codex the rm runs only when there is something to remove
# (#33062 fix round 7: rm is two processes on Windows).
mmry_foundation_session_part_v ""
_mmry_idless_status="${MMRY_TMPDIR}/mmry-foundation.status.${_MMRY_FND_SESSION_PART}"
if (( _mmry_codex == 0 )) || [[ -e "${MMRY_TMPDIR}/mmry-foundation.status" || -L "${MMRY_TMPDIR}/mmry-foundation.status" || -e "$_mmry_idless_status" || -L "$_mmry_idless_status" ]]; then
    rm -f "${MMRY_TMPDIR}/mmry-foundation.status" "$_mmry_idless_status" 2>/dev/null || true
fi
unset _mmry_idless_status
# THE MACHINE-WIDE COPY AN OLDER PLUGIN LEFT IS IGNORED, AND REMOVED ONLY WHEN IT IS SAFE (#32889). The
# unkeyed mmry-foundation-set.md and mmry-foundation.session are never read by this version, so an
# upgrade cannot inject what they hold. They are not removed on sight: an older plugin still running in
# another session on this machine reads and rewrites them, and deleting them under it would make that
# session report its directives DISAPPEARED on every prompt. They go with the week-old sweep below, by
# the rule it already applies: a file nothing has touched in seven days belongs to no running session.
# Records named by session id (#31583 QA round 6) are never cleared by the session that wrote them,
# because it cannot know it has ended. They are a few dozen bytes each; anything a week old is from
# a session that is over. find -mtime and -delete behave the same on GNU and BSD find.
# The per-prompt hook's prepared set, claim, result and cut-short markers (#31893) are one each per
# session (a claim also leaves one small file per change of the set), and go the same way.
# THE STARTUP MEMORIES FILES GO THE SAME WAY (#32915): the keyed ones below are one per session, and
# the unkeyed mmry-memories.md an older plugin wrote is never read by this version (it is not this
# session's file, and the model is never pointed at it) but is left for an older plugin still running
# here, until it too is a week old.
_mmry_fnd_sweep() {
    find "${MMRY_TMPDIR}" -maxdepth 1 -type f \( -name 'mmry-foundation.status.*' -o -name 'mmry-foundation.outcome.*' -o -name 'mmry-foundation.stored.*' -o -name 'mmry-foundation.byref.*' -o -name '.mmry-foundation-byref-told.*' -o -name '.mmry-foundation-empty-told.*' -o -name '.mmry-foundation-inflight.*' -o -name '.mmry-foundation-prepared.*' -o -name '.mmry-foundation-claim.*' -o -name '.mmry-foundation-result.*' -o -name '.mmry-foundation-cutshort*' -o -name 'mmry-foundation-set.md' -o -name 'mmry-foundation.session' -o -name 'mmry-memories.md' -o -name 'mmry-memories.*.md' -o -name 'mmry-foundation-moment.*' -o -name 'mmry-foundation-shortening.*' -o -name '.mmry-foundation-private.*' -o -name '.mmry-tmpcheck.*' \) -mtime +7 -delete 2>/dev/null || true
}
# ON CODEX THE SWEEP RUNS AS THIS FILE ENDS, AFTER ITS OUTPUT IS CLOSED (#33062 fix round 7). It removes
# week-old records and has nothing to do with the memories, and on Windows the find is two processes,
# 0.5 to 2.4 s of the start's budget, measured. The EXIT trap closes stdout first, so the hand-over is
# not held for it, and it runs on every way out of this file, as it ran before every one of them.
if (( _mmry_codex == 1 )); then
    # From here the trap removes the requests' temporary files, so the requests need not (#35718).
    _MMRY_REQ_FILES_HELD=1
    trap 'exec >/dev/null; _mmry_tmpcheck_cleanup; _mmry_fnd_sweep; mmry_foundation_private_v "$MMRY_TMPDIR"' EXIT
else
    _mmry_fnd_sweep
    mmry_foundation_private_v "$MMRY_TMPDIR"
fi

# NOTE: Bug #9 fix removed the /tmp/mmry-session-dir and
# /tmp/mmry-session-dir-${SESSION_ID} writes that previously lived here.
# Working directory is now persisted server-side via the /api/sessions POST
# below; save-memory.sh resolves it back from the API when needed.

# Check if config is loaded — guide unconfigured users to run setup
if [[ -z "${MMRY_API_KEY:-}" ]]; then
    _mmry_emit_setup_message
    exit 0
fi

# THE ACCOUNT AND SERVER MUST BE KNOWN, OR NOTHING IS LOADED (#32915, requirement 3). The startup
# file below is named for the account and server this session is configured for, so that a session
# on another account never reads it. A session that cannot say which account and server those are -
# a credential that is not an API key, or no server address at all, where the client would otherwise
# fall back to the default server - cannot name its own file, and so it delivers nothing rather than
# load memories under a name another such session would share. It is told why, once, here. The
# ordinary configuration setup writes (a server address and an API key) is never affected.
if ! mmry_foundation_identity_known_v || [[ "${MMRY_AUTH_METHOD:-}" != "apikey" ]]; then
    if [[ "$(mmry_host)" == "codex" ]]; then
        _mmry_identity_hint="offer to run $(mmry_host_setup_hint) to set it up again"
    else
        _mmry_identity_hint="ask them to run $(mmry_host_command_ref setup) to set it up again"
    fi
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}' \
        "$(_mmry_json_escape "MMRY AI did not load memories for this session: the configuration does not identify the account and server they belong to (it needs a server address and an API key). Nothing was loaded and nothing was guessed at. Tell the user, and ${_mmry_identity_hint}.")"
    exit 0
fi

# NAMED BY THIS SESSION'S ACCOUNT, SERVER AND SESSION (#32915): mmry-memories.<key>.<session id>.md,
# never the one machine-wide mmry-memories.md this used to be. With one name, a session on another
# account starting on this machine before this session's model had opened the file replaced its
# contents, and the model read that account's memories and directives (QA of #32889, NEW-1; in practice
# on 2026-10-10). The key is the one the Foundation set is named by (lib-foundation-key.sh); the
# session id keeps two sessions of one account apart as well. The model is told this name below.
mmry_foundation_memories_name_v "$MMRY_TMPDIR" "$SESSION_ID"
MEM_FILE="$_MMRY_FND_MEMORIES_NAME"

# Load startup memories, their Foundation memories the ones chosen for this moment (#33480).
if ! mmry_get_startup_memories "$WORK_DIR" "" "" "$_mmry_moment"; then
    if [[ "${MMRY_HTTP_CODE:-}" == "403" ]]; then
        # #31195: this used to state the expired trial as fact. A 403 says access was refused; it
        # does not say which of the things gating access is the one that fired, and telling a
        # subscriber whose payment lapsed that their free trial has ended points them at a trial
        # they finished months ago. The trial is still named first because it is the most common
        # cause and the message is more useful for saying so - it is just no longer the only
        # explanation on offer, and the assistant is told to let the user establish which it is.
        printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI refused the memory read (HTTP 403), which means this account is not currently entitled to it. The usual cause is an expired free trial; a lapsed or cancelled subscription does the same thing. Tell the user memories are unavailable for that reason, name both possibilities rather than asserting one, and point them at https://mmryai.com to check or restore their plan."}}'
        exit 0
    fi
    if [[ "${MMRY_HTTP_CODE:-}" == "402" ]]; then
        # The server's own sentence when it sent one (#33716): a renewal still in progress answers
        # 402 too, and telling that person their credits have run out is wrong. Cleaned and capped,
        # builtins only (_mmry_api_error_v in the client); the fixed text when the body has none.
        _mmry_api_error_v
        if [[ -n "$_MMRY_API_ERROR" ]]; then
            # Escaped here rather than through $(_mmry_json_escape), which is a subshell: the cleaned
            # text holds no control characters, so backslash and double quote are all there is.
            _mmry_said="${_MMRY_API_ERROR//\\/\\\\}"
            _mmry_said="${_mmry_said//\"/\\\"}"
            printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI did not load memories for this session (HTTP 402). Tell the user this sentence from MMRY AI, word for word: \\"%s\\""}}' \
                "$_mmry_said"
            exit 0
        fi
        printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI credits exhausted. Inform the user their API credits have run out. Visit https://mmryai.com to add more credits or upgrade their plan."}}'
        exit 0
    fi
    if [[ "${MMRY_HTTP_CODE:-}" == "401" ]]; then
        # #30321: the stored credential is present but invalid or expired. Tell the assistant
        # so it warns the user, instead of falling through to the generic failure below.
        #
        # #31245 QA round 3: this was the last line in the file still naming a Claude Code slash
        # command unconditionally, three host-branched messages after the others were fixed. A
        # Codex customer told to run /mmry:setup is being told to type something this platform does
        # not give them - Codex converts plugin commands into skills and there is nothing to type -
        # so the fix that re-authenticates them is the one instruction they cannot follow.
        if [[ "$(mmry_host)" == "codex" ]]; then
            _mmry_reauth_hint="ask the assistant to run $(mmry_host_setup_hint)"
        else
            _mmry_reauth_hint="run /mmry:setup"
        fi
        printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI: the stored sign-in credential is invalid or expired. Tell the user that their memories may not be saved or loaded, and direct them to %s to re-authenticate."}}' "$_mmry_reauth_hint"
        exit 0
    fi
    escaped_err="$(echo "$MMRY_RESPONSE" | sed "s/\"/'/g" | sed 's/\\/\\\\/g')"
    printf '{"error":"session-start failed: %s"}' "$escaped_err"
    exit 0
fi

# Parse JSON response into markdown using the resolved jq (#30624).
# Stamped with the account it was written for (#32915), as the Foundation set's record line is: a
# file that somehow reaches the wrong name still says whose it is.
# Byte for byte what the service sent (#33480): -b for a jq that would otherwise turn each newline it
# writes, a memory's own included, into CR LF (_mmry_jqb_v; a native Windows jq).
_mmry_jqb_v
# Written in place: a link or another user's file at the name is not written through (#33652); the
# write goes to /dev/null instead, as it would for a name that cannot be opened.
_mmry_mem_out="$MEM_FILE"
mmry_foundation_writable_name "$_mmry_mem_out" || _mmry_mem_out=/dev/null
# PERSPECTIVES (#36125): a memory's "perspectives" object is not written as a raw field. Its synthesis,
# when there is one to show (mmry_perspective, mmry-client.sh), is the memory's last line,
# "Perspectives: ...". A memory without the key is written exactly as before, field for field; a
# Foundation memory never gets the line. Same single jq, so the load asks for and waits on nothing more.
# shellcheck disable=SC2016  # the $ names are jq's
{
    echo "# MMRY AI — Loaded Memories (account ${_MMRY_FND_ACCT})"
    echo ""
    "$MMRY_JQ" ${_MMRY_JQB:+"$_MMRY_JQB"} -r "${MMRY_PERSPECTIVES_JQ}"'.[] | (to_entries | map(select(.key != "perspectives")) | map(.key + ": " + (.value | tostring)) | join("\n")),
        (mmry_perspective | if . == "" then empty else "Perspectives: " + . end), "---"' <<<"$MMRY_RESPONSE"
} > "$_mmry_mem_out" 2>/dev/null

# Count memories. Here, from the startup answer, on both hosts (#33480): the Foundation writer below
# is now given the every-message answer, so its jq can no longer report this length for Codex as it
# did (#33062 fix round 7). ON CODEX WITH NO PROCESS: every memory in the answer is one object with one
# "memoryTier" key, and that sequence cannot occur anywhere else in the JSON, because a quote inside a
# string value is escaped. So the count is the number of times it occurs, found with builtins. An
# answer that is not an array, or where that finds none but the array is not empty, is counted by jq.
if (( _mmry_codex == 1 )); then
    # In bytes (LC_ALL=C): a multibyte locale makes the same work far slower on a large answer.
    # One replacement on bash 4 and later. In pieces on the Mac's bash 3.2 (#32349), which takes minutes to
    # replace inside one large answer. Each piece runs 12 bytes into the next, one less than the 13 of the
    # key, so every key is whole in exactly one.
    _mmry_count_tier() {
        local LC_ALL=C; local piece r i; count=0
        if (( BASH_VERSINFO[0] >= 4 )); then
            r="${MMRY_RESPONSE//\"memoryTier\":/}"; count=$(( (${#MMRY_RESPONSE} - ${#r}) / 13 ))
            return 0
        fi
        for (( i = 0; i < ${#MMRY_RESPONSE}; i += 4096 )); do
            piece="${MMRY_RESPONSE:i:4108}"; r="${piece//\"memoryTier\":/}"
            count=$(( count + (${#piece} - ${#r}) / 13 ))
        done
    }
    _mmry_count_tier
    if [[ "$MMRY_RESPONSE" != \[* ]] || { (( count == 0 )) && [[ ! "$MMRY_RESPONSE" =~ ^\[[[:space:]]*\]$ ]]; }; then
        count="$("$MMRY_JQ" 'length' <<<"$MMRY_RESPONSE" 2>/dev/null || echo 0)"
        count="${count%$'\r'}"
    fi
else
    count="$(printf '%s' "$MMRY_RESPONSE" | "$MMRY_JQ" 'length' 2>/dev/null || echo 0)"
fi

# Write the Foundation-only cache the UserPromptSubmit hook re-injects each turn (#30579).
# Presentation/framing is applied at inject time; this file holds just the data.
#
# IT HOLDS THE MEMORIES CHOSEN FOR EVERY MESSAGE, ASKED OF THE SERVICE FOR THAT MOMENT (#33480,
# DD-172). It used to be the Foundation memories of the startup answer above. They are now the ones
# chosen for this run's own moment, so the set the per-prompt hook sends is asked for separately
# (mmry_store_every_message_set), on a start and on a reload alike, and never filtered here. A failed
# request stores nothing and is reported below exactly as a failed write always was.
#
# GUARDED, AND REPORTED (#31411 QA). This call used to be bare, and the comment here used to
# say "Best-effort", which was true while mmry_write_foundation_cache ended in `|| true` and
# had no failing path. #31583 gave it six. This file runs under `set -euo pipefail` with no
# trap, so from that point a bare call meant any writer failure terminated the hook HERE,
# before it printed its JSON: the session then ran with no Foundation directives and nobody
# was told. That is precisely the failure this release exists to remove, arriving through the
# code written to remove it. The neighbouring mmry_register_session call was already guarded,
# so the difference sat in the same screenful.
#
# Two things are therefore true of the line below. It cannot kill the hook, and it cannot be
# silent. `if !` is exempt from errexit, and the fault note is the channel this file already
# uses to put a warning in front of the model before it decides anything about the turn.
#
# The session id goes to the writer, which on success leaves the evidence that a set was stored for
# this session, so a set deleted before its first delivery is reported as missing (#31597, and r2:
# the writer does it, so the per-prompt refresh does it too). See mmry_foundation_stored_path.
EMPTY_SYSMSG=""
# On Codex the set's name comes from the library's global, not a command substitution (#33062 fix round 7).
if (( _mmry_codex == 1 )); then
    mmry_foundation_set_name_v "$MMRY_TMPDIR"
    _mmry_set_file="$_MMRY_FND_SET_NAME"
else
    _mmry_set_file="$(mmry_foundation_set_path "$MMRY_TMPDIR")"
fi
if ! mmry_store_every_message_set "$_mmry_set_file" "$SESSION_ID"; then
    # The remedy is the host's own (#31245 merged onto #31411): on Codex there is nothing to type,
    # so the assistant is told it can run the script itself, as the other Codex hints here do.
    if [[ "$(mmry_host)" == "codex" ]]; then
        _mmry_fnd_retry_hint="offer to run $(mmry_host_command_ref load-memories) to try again, or $(mmry_host_command_ref foundation-status) to check"
    else
        _mmry_fnd_retry_hint="ask them to run /mmry:load-memories to try again, or /mmry:foundation-status to check"
    fi
    MMRY_HOOK_FAULT_NOTE="${MMRY_HOOK_FAULT_NOTE}WARNING FROM MMRY AI: your Foundation directives could not be stored for this session, so they will NOT be applied on each prompt. Nothing partial was kept and nothing was guessed at. Tell the user, and ${_mmry_fnd_retry_hint}. "
elif [[ "${MMRY_FND_WRITTEN_ENTRIES:-}" == "0" ]]; then
    # AN EMPTY SET IS TOLD TO THE CUSTOMER, ONCE A SESSION (#31597 r2, TC4). systemMessage is the
    # channel the customer sees. The marker stops the per-prompt hook saying it again this session;
    # it is written in both the session-id form and the id-less form the hook falls back to. The
    # id-less form is THIS ACCOUNT'S (#32915, QA round 2, F-B): .mmry-foundation-empty-told.<key>.none,
    # the name the hook reads with no id (mmry_foundation_session_part_v ""), never the one bare
    # .mmry-foundation-empty-told every id-less session on the machine shared. The id form is this
    # account's too (#33363): .mmry-foundation-empty-told.<key>.<sid>, the name the hook reads for
    # the id (its _FND_SIDPART), never the bare <sid> two accounts on one resumed session would
    # share. It is written only for a real id: the token "unknown" is no session's own, and nothing
    # reads it. The id-less form is written first; the #32915 mutation runner names that line.
    # shellcheck source=/dev/null
    source "${PLUGIN_ROOT}/hooks-handlers/lib-foundation-switch.sh"
    # An account with Foundation memories, none chosen for every message, is told that, not that it
    # has none (#33480): the service said how many it has (MMRY_FND_ACCOUNT_FOUNDATION).
    if [[ "${MMRY_FND_ACCOUNT_FOUNDATION:-}" =~ ^[1-9][0-9]*$ ]]; then
        _mmry_fnd_set_empty_notice "$(mmry_host_command_ref foundation-status)" "$MMRY_FND_ACCOUNT_FOUNDATION"
    fi
    EMPTY_SYSMSG=",\"systemMessage\":\"$(_mmry_json_escape "$MMRY_FND_EMPTY_NOTICE")\""
    _fnd_esid="$(mmry_foundation_sid "$SESSION_ID")"
    _fnd_ekey="$(mmry_foundation_session_key "$MMRY_TMPDIR" "$SESSION_ID" || true)"
    mmry_foundation_session_part_v ""
    mmry_foundation_writable_name "${MMRY_TMPDIR}/.mmry-foundation-empty-told.${_MMRY_FND_SESSION_PART}" && printf '%s' "$(mmry_foundation_session_token "$MMRY_TMPDIR" || true)" > "${MMRY_TMPDIR}/.mmry-foundation-empty-told.${_MMRY_FND_SESSION_PART}" 2>/dev/null || true
    if [[ -n "$_fnd_esid" ]]; then
        mmry_foundation_session_part_v "$_fnd_esid"
        mmry_foundation_writable_name "${MMRY_TMPDIR}/.mmry-foundation-empty-told.${_MMRY_FND_SESSION_PART}" && printf '%s' "$_fnd_ekey" > "${MMRY_TMPDIR}/.mmry-foundation-empty-told.${_MMRY_FND_SESSION_PART}" 2>/dev/null || true
    fi
fi

# Register session — uses session_id read from hook stdin (see top of file).
# WORK_DIR is persisted server-side here; subsequent save calls reference it
# via session_id rather than reading a (collidable) /tmp file.
# #31245: the client name is the host's, not a constant. A Codex session listed as "claude-code" is
# a session the customer cannot find in their own session list.
# ON CODEX THE REGISTRATION WAITS UNTIL THE MEMORIES ARE OUT (#33062): see the end of this file.
if (( _mmry_codex == 0 )); then
    mmry_register_session "$SESSION_ID" "$(mmry_host_client_name)" "$WORK_DIR" "" 2>/dev/null || true
fi

# Escape path for JSON.
#
# The path shown to the model is spelled for the MODEL's shell, not for this handler's. On Codex
# for Windows that shell is PowerShell and cannot resolve a POSIX path, so the one instruction
# attached to every memory load used to name a file the reader could not open. The file itself is
# still written to MEM_FILE; only the spelling in the message changes.
model_path="$(mmry_host_path_for_model "$MEM_FILE")"
# On Codex (#33062) the same doubling of every backslash, by parameter expansion: no process. Claude
# Code keeps the sed.
if (( _mmry_codex == 1 )); then
    escaped_path="${model_path//\\/\\\\}"
else
    escaped_path="$(printf '%s' "$model_path" | sed 's/\\/\\\\/g')"
fi

# AND THE FAULT NOTE IS ESCAPED TOO, WHICH IT WAS NOT (#31245 QA round 4).
#
# MMRY_HOOK_FAULT_NOTE was interpolated into the JSON below raw. It is not a fixed string: it
# carries ${HOOK_READ_STATUS} and the list of field names found in the hook payload, both of
# which come from OUTSIDE this script. A payload whose keys contain a double quote or a
# backslash therefore produced invalid JSON, and a host discards an additionalContext it cannot
# parse - so the one message whose entire purpose is to report that something went wrong was
# silently dropped by the thing going wrong. The path beside it has been escaped since before
# this ticket; the note never was.
#
# Escaped in ONE place, so both emit sites below are covered by construction rather than by
# remembering to do it twice. With _mmry_json_escape from mmry-client.sh, sourced above, and NOT
# with sed (#31245 QA round 9): the first version joined lines with sed ':a;N;$!ba', which is GNU
# sed only. BSD sed on macOS rejects it, prints a warning on every session start, and leaves the
# newlines unescaped, so a multi-line note produced invalid JSON there and was discarded. That is
# what failed tests 415, 663, 739 and 741 on the macOS CI leg. Parameter expansion behaves the same
# on bash 3.2 and 5, with no external tool at all.
# On Codex (#33062) an empty note, the usual case, is not escaped: escaping nothing is a process.
if (( _mmry_codex == 0 )) || [[ -n "$MMRY_HOOK_FAULT_NOTE" ]]; then
    MMRY_HOOK_FAULT_NOTE="$(_mmry_json_escape "$MMRY_HOOK_FAULT_NOTE")"
fi

# MMRY'S BUILT-IN DIRECTIVE, ON A LINE OF ITS OWN AFTER THE LOADED LINE (#34281). The service sent it with
# the every-message answer asked for above, and mmry_store_every_message_set kept it; a start whose request
# failed delivers the copy kept before. It goes on a start, a reload (--reload), the start after compaction
# (SessionStart "compact" runs this file) and Codex's start, whose output codex-hook.sh hands over, on time
# or with the first prompt. Also for an account with no Foundation memories of its own, and after the
# text for a start that loaded no memories.
#
# THE START CONTEXT STILL OPENS AS IT ALWAYS HAS (fix round 1, QA finding (a)1). J-011 on Claude Code and
# Codex reads it as the fault note, if any (read first, #31385), then "MMRY AI loaded N memories. Read them
# now: <path>", the path being the rest of that line (the rule Codex's late delivery keeps, #33062 fix round
# 7). So the directive is not put in front of that line, nor on it: it follows it, after a newline, as its
# own block. The account's own Foundation memories are not in this context (they are in the file the line
# names and in the per-prompt parts), so nothing of the account's comes before it here.
# Builtins only: Codex's start is held to a process count.
_mmry_directive_ctx=""
if mmry_foundation_directive_block_v "$MMRY_TMPDIR" 2>/dev/null; then
    _mmry_directive_ctx="${_MMRY_FND_DIRECTIVE_BLOCK//\\/\\\\}"
    _mmry_directive_ctx="\\n${_mmry_directive_ctx//\"/\\\"}"
fi

# First-session onboarding: detect zero memories
# The fault note, when there is one, goes FIRST. Appended to the end of a long instruction block it
# would be read after the model has already decided what to do with the turn (#31385).
# A FRESH START IS AN ACCOUNT WITH NO MEMORIES, NOT A MOMENT WITH NONE (#33480). The startup answer now
# holds only the Foundation memories chosen for this moment, so it can be empty for an account whose
# Foundation memories are all chosen for other moments. Such an account is not welcomed as new.
# AND THIS FILE CANNOT KNOW THAT AN ACCOUNT HAS NONE (#32349): older memories and those of other work are
# found by a search and not loaded here. Told "no memories yet", Claude said so to somebody with thousands,
# without searching. So the text is true for a new account and for a full one.
_mmry_fresh=0
if [[ "$count" == "0" && "${MMRY_FND_WRITTEN_ENTRIES:-0}" == "0" && ! "${MMRY_FND_ACCOUNT_FOUNDATION:-}" =~ ^[1-9] ]]; then
    _mmry_fresh=1
fi
if (( _mmry_fresh == 1 )); then
    # #31245: the closing hint differs by host. There is no slash command to type on Codex.
    # #31743: and so does the way to save. A fresh Codex account is exactly the one a first "remember
    # this" lands on, and naming the script here sent the model to the sandboxed script, which fails
    # with HTTP 000, before it found MMRY's own tool, which needs no Internet access approval.
    if [[ "$(mmry_host)" == "codex" ]]; then
        _mmry_onboard_hint="they can always say remember this to save something new, or ask what MMRY can do here"
        _mmry_onboard_save="Use the mmry_plugin memory_save tool for each one, with working_dir set to the project directory."
    else
        _mmry_onboard_hint="they can always say remember this to save something new, or /mmry:help for a quick reference"
        _mmry_onboard_save="Use save-memory.sh with --working-dir and --session-id for each one."
    fi
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%sMMRY AI loaded no memories at the start of this conversation. The user may still have some, older or about other work, so search before answering about anything earlier, and never say there are none without searching. If the user is new to MMRY AI, help them create their first Foundation memories through natural conversation. Ask them to tell you about themselves: who they are, what they build, what tools they use, and what matters to them. Listen, then save each piece as a Foundation/Initialization memory with an appropriate scope. Keep it conversational, not a checklist. %s When done, let them know %s.%s"}%s}' "$MMRY_HOOK_FAULT_NOTE" "$_mmry_onboard_save" "$_mmry_onboard_hint" "$_mmry_directive_ctx" "$EMPTY_SYSMSG"
else
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%sMMRY AI loaded %s memories. Read them now: %s%s"}%s}' "$MMRY_HOOK_FAULT_NOTE" "$count" "$escaped_path" "$_mmry_directive_ctx" "$EMPTY_SYSMSG"
fi

# ON CODEX, THE REGISTRATION COMES AFTER THE MEMORIES (#33062). The output is closed first: on Codex
# this runs under codex-hook.sh, which hands the output to Codex the moment it closes, so the
# conversation starts with its memories while the session is registered. The registration is the
# same call Claude Code makes above, with the same id and directory; it only happens later.
if (( _mmry_codex == 1 )); then
    exec >/dev/null
    # The #33468 marker, and with it the two requests' files (#35718), go first, before the registration's
    # request: on a start that ends here they are the only things left to remove, and they are removed by
    # this line, not by the exit trap alone.
    _mmry_tmpcheck_cleanup
    # The client's name from the resolver's own variable, as mmry_host_client_name prints it (#35718).
    mmry_register_session "$SESSION_ID" "$_MMRY_HOST_CLIENT_V" "$WORK_DIR" "" 2>/dev/null || true
fi
