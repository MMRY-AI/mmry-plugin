#!/usr/bin/env bash
# codex-hook.sh - the single entry point every MMRY hook uses on OpenAI Codex (#31245).
#
# WHY AN ENTRY POINT RATHER THAN EDITING TWENTY-EIGHT HANDLERS. The handlers already locate
# themselves from ${BASH_SOURCE[0]} and already prefer environment variables over hard-coded paths
# where it matters - mmry-client.sh checks ${MMRY_CONFIG_FILE} before anything else. What they do
# not do is decide which host they are serving. This script decides once, exports the answer, and
# hands over. The alternative, teaching every handler to detect its own host, puts the same
# decision in twenty-eight places where it can be made twenty-eight different ways.
#
# It also keeps the Codex registration honest about what it is doing: hooks/codex-hooks.json names
# this file and a handler, so the whole Codex surface is readable in one place instead of being
# spread across command strings.
#
# Usage: bash codex-hook.sh <handler-name> [args...]
#   e.g. bash codex-hook.sh session-init
#        bash codex-hook.sh formation-check
#
# FAIL OPEN. A hook that cannot run must not break the customer's session. Every failure path here
# exits 0 with nothing on stdout, which Codex treats as "this hook had nothing to say"
# (codex-rs/hooks/src/events/post_tool_use.rs: Some(0) with empty stdout is a no-op). The one
# exception is the exit code of the handler itself, which is passed through untouched, because
# exit 2 is how Stop and PostToolUse handlers deliver text to the model and swallowing it would
# silently disable delivery.

# set -e is the repository convention (structural/file-integrity.bats enforces it) and is safe here
# only because every step below is explicitly guarded with `|| exit 0`. The fail-open promise is
# carried by those guards, not by the absence of -e.
# STARTED BY sh, NOT BY bash, AND THAT IS DELIBERATE (#31245, 2026-09-21).
#
# The hook command used to begin with a bare `bash`. On Windows Codex runs it through cmd, cmd
# takes the first `bash` on PATH, and Windows ships one in System32: the Linux subsystem's. On a
# machine where that wins, it cannot translate a Windows working directory and exits 1 with no
# output before any of this file runs. Measured on Eric's machine, where `where.exe bash` inside a
# live session returns C:\Windows\System32\bash.exe ahead of Git's, and the hook failed on every
# turn. commandWindows was the mitigation for exactly this and is unusable, because declaring it
# stops Codex consuming the hook's output at all.
#
# `sh` is immune to that trap: Windows ships bash.exe in System32 but NO sh.exe, so `sh` can only
# resolve to Git's, which is bash 5.2 wearing a different name and sets BASH_VERSION.
#
# On Linux `sh` is often dash, which has no [[ ]] and no pipefail, so the two lines below re-exec
# under a real bash before anything bash-specific is parsed. They are deliberately POSIX: this is
# the one part of the file that may be read by a shell that is not bash. Everything after the
# re-exec is guaranteed bash.
if [ -z "${BASH_VERSION:-}" ]; then
    exec bash "$0" "$@"
fi

set -euo pipefail
# EVERYTHING THIS HOOK AND ITS CHILDREN WRITE IS OWNER-ONLY (#33652, #33231, DD-182). The memories
# file, the Foundation set and markers, the hand-off and its logs are one person's; on a machine where
# several people share a temp folder the invoking umask (commonly 022) let every other user read them.
# A builtin, inherited by every handler started below: no process on the budgeted start.
umask 077

HANDLER_NAME="${1:-}"
[[ -n "$HANDLER_NAME" ]] || exit 0
shift

# Reject anything that is not a bare handler name. This runs with whatever the hook declaration
# says, and a declaration is editable by anyone who can write the customer's config, so a name
# carrying a path separator or "." is refused rather than resolved.
case "$HANDLER_NAME" in
    *[/\\]*|.*|"") exit 0 ;;
esac

# THE LAUNCHER'S CLOCK (#33967 round 5). codex-hook.cmd says stop-check's prompt itself, in cmd, when it
# can be sure of it (:stop_check_say), and for that it needs the time in seconds since 1970, which cmd
# cannot read. So every launch the launcher handed its seconds of the day and its date
# (MMRY_CODEX_HOOK_SECS and MMRY_CODEX_HOOK_DATE; the session start and the Foundation parts are such
# launches) leaves it a clock beside stop-check's marker: .mmry-codex-clock.cmd, "SSSSS EEEEEEEEEE <date>",
# bash's own seconds of the day and epoch read at one instant, with the launcher's date. Only when bash's
# day is the launcher's (bash's seconds are not before the launcher's: no midnight between them), and not
# again within a minute of a clock of the same date, so cmd seldom meets one half written (it then lets
# stop-check run). Builtins only, and only with bash's own clock (4.2 and later: on 3.2 the printf below
# fails, the regex does not match and nothing is written); the sh form hands nothing.
if [[ -n "${MMRY_CODEX_HOOK_DATE:-}" && "${MMRY_CODEX_HOOK_SECS:-}" =~ ^[0-9]{1,5}$ && "$MMRY_CODEX_HOOK_DATE" != *[$'\r\n']* ]]; then
    _mmry_ck=""
    # In variables, as this file keeps every regex holding a bracket: dash -n reads the whole file.
    _mmry_re_ck='^([0-9]{10}) ([0-9]{2}) ([0-9]{2}) ([0-9]{2})$'
    _mmry_re_ck_old='^([0-9]{5}) [0-9]{10} (.*)$'
    printf -v _mmry_ck '%(%s %H %M %S)T' -1 2>/dev/null || _mmry_ck=""
    if [[ "$_mmry_ck" =~ $_mmry_re_ck ]]; then
        _mmry_ck_e="${BASH_REMATCH[1]}"
        _mmry_ck_s=$(( 10#${BASH_REMATCH[2]} * 3600 + 10#${BASH_REMATCH[3]} * 60 + 10#${BASH_REMATCH[4]} ))
        _mmry_ck_l=$(( 10#$MMRY_CODEX_HOOK_SECS ))
        if (( _mmry_ck_l < 86400 && _mmry_ck_s >= _mmry_ck_l )); then
            _mmry_ck_f="${TMPDIR:-/tmp}/.mmry-codex-clock.cmd"
            _mmry_ck_old=""
            if [[ -f "$_mmry_ck_f" ]]; then
                { IFS= read -r _mmry_ck_old || true; } 2>/dev/null < "$_mmry_ck_f" || _mmry_ck_old=""
            fi
            if ! [[ "$_mmry_ck_old" =~ $_mmry_re_ck_old && "${BASH_REMATCH[2]}" == "$MMRY_CODEX_HOOK_DATE" ]] \
                || (( _mmry_ck_s < 10#${BASH_REMATCH[1]} || _mmry_ck_s - 10#${BASH_REMATCH[1]} >= 60 )); then
                printf '%05d %s %s' "$_mmry_ck_s" "$_mmry_ck_e" "$MMRY_CODEX_HOOK_DATE" > "$_mmry_ck_f" 2>/dev/null || true
            fi
        fi
    fi
fi

# THE FIRST PROMPT'S LATE MEMORIES RUN HERE, IN THIS SHELL, BEFORE ANYTHING BELOW (#33062 fix round 1).
# codex-first-prompt.sh needs no host, no library and no credential, only the temp folder, and it runs
# exactly when a start was already too slow, so it is sourced before the lines below start their
# subshells and their library, and without a second bash. Measured on a heavily loaded Windows machine
# (110 to 158 bash processes), the path through them took it past its limit.
# This file's own folder, with builtins, for the two early paths below, which run before HANDLER_DIR is
# resolved. Forward slashes first: codex-hook.cmd starts this file by its Windows path, C:\...\codex-hook.sh
# (measured: without this the late memories were never delivered on Windows). Only when there is a
# backslash: bash 3.2 (macOS sh) does not read that expansion the same way.
_mmry_self="${BASH_SOURCE[0]}"
case "$_mmry_self" in *\\*) _mmry_self="${_mmry_self//\\//}" ;; esac
[[ "$_mmry_self" == */* ]] || _mmry_self="./${_mmry_self}"

if [[ "$HANDLER_NAME" == "codex-first-prompt" ]]; then
    # Not found that way: carry on to the ordinary dispatch below, which also runs it, only slower.
    if [[ -f "${_mmry_self%/*}/codex-first-prompt.sh" ]]; then
        set +e
        # shellcheck source=/dev/null
        source "${_mmry_self%/*}/codex-first-prompt.sh"
        exit 0
    fi
fi

# THE SESSION START ARMS ITS HAND-OFF BEFORE ANYTHING ELSE (#33062 fix round 2). The payload is read
# here, with builtins, and the late marker, .mmry-codex-late.<key>.<session>, is written at once, holding this
# hook's pid: "the memories may come with the first prompt". It used to be written only when the
# reader below gave up, at the budget, and measured on a real Codex at 112 to 177 bash processes that
# was within a fraction of a second of Codex's own 30 s, after which Codex stops waiting for this hook
# and runs the first prompt: a marker written after the first prompt had looked for it would have
# delivered nothing, silently. Armed here, the first prompt always finds it. Then:
#   - a start that delivers in time rewrites it "delivered" (a builtin write), and the first prompt
#     and the deferred work remove it without delivering anything;
#   - a way out below that starts no work at all rewrites it "none" (the EXIT trap), so the first
#     prompt does not wait for work that was never started.
_mmry_payload="" _mmry_in="" _mmry_hand="" _mmry_late_file="" _mmry_armed=0 _mmry_dir=""
if [[ "$HANDLER_NAME" == "session-init" && ! -t 0 ]]; then
    IFS= read -r -d '' -t 5 _mmry_payload || true
    # THE PER-USER FOLDER FIRST (#33231, DD-182): the marker, the hand-off, the saved payload and the
    # start's log live in <CODEX_HOME, else $HOME/.codex>/mmry-handoff, created 700 when absent and
    # used only when it is this user's own directory and not a link (lib-codex-key.sh). Without it
    # nothing of the kind is written anywhere: no hand-off is armed, the payload goes by stdin and
    # the log to /dev/null, never to the shared temp folder.
    if [[ -f "${_mmry_self%/*}/lib-codex-key.sh" ]]; then
        # shellcheck source=/dev/null
        source "${_mmry_self%/*}/lib-codex-key.sh" 2>/dev/null || true
        if declare -F mmry_codex_private_dir_ready >/dev/null 2>&1; then
            mmry_codex_private_dir_v 2>/dev/null && mmry_codex_private_dir_ready 2>/dev/null && _mmry_dir="$_MMRY_CODEX_DIR"
        fi
    fi
    # The session id names the hand-off: the same characters the per-prompt hook accepts, and no dot,
    # so an id cannot reach outside the folder or name another conversation's file.
    _mmry_re_sid='"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_-]{1,100})"'
    if [[ -n "$_mmry_dir" && "$_mmry_payload" =~ $_mmry_re_sid ]]; then
        # THE NAMES CARRY THE ACCOUNT, <key>.<session>, NOT THE ID ALONE (#33617, DD-179). Two accounts on
        # one machine can share a session id (a conversation resumed under a second account, an id passed
        # by hand), and the independent QA of #33363 (S1) saw account B's first prompt handed account A's
        # memories path through a hand-off named by the id alone, and A's hand-off consumed. The key is
        # the Foundation account key, the part every Foundation file already carries (#33363), resolved
        # here, before lib-host.sh, by lib-codex-key.sh: the one place both early paths resolve the Codex
        # credential, with builtins only. Without the helper there is no key, and then NO hand-off is
        # armed and the start gives its old notice: a bare name is never written again.
        _mmry_part=""
        if declare -F mmry_codex_session_part_v >/dev/null 2>&1; then
            mmry_codex_session_part_v "${BASH_REMATCH[1]}" 2>/dev/null && _mmry_part="$_MMRY_CODEX_SESSION_PART"
        fi
        if [[ -n "$_mmry_part" ]]; then
            # In the per-user folder (#33231, DD-182), never the shared temp folder.
            _mmry_hand="${_mmry_dir}/.mmry-codex-start.${_mmry_part}.$$"
            _mmry_late_file="${_mmry_dir}/.mmry-codex-late.${_mmry_part}"
            # The pid ends with a newline, so every bash reads it back as a whole line.
            if printf '%s\n' "$$" > "$_mmry_late_file" 2>/dev/null; then
                _mmry_armed=1
                trap '(( _mmry_armed == 1 )) && printf "%s\nnone\n" "$$" > "$_mmry_late_file" 2>/dev/null; :' EXIT
            else
                _mmry_hand="" _mmry_late_file=""
            fi
        fi
    fi
fi

# WITHOUT A PROCESS WHERE THE PATH IS ALREADY WHAT pwd WOULD SAY (#33062 fix round 7). These two lines
# were `$(cd "$(dirname ...)" && pwd)` and `$(cd ../ && pwd)`: four processes on Windows, 0.6 to 3 s of
# the session start's budget there, measured. The registered command names this file by an absolute
# path, so the common case is a string: a POSIX absolute directory with no "." or ".." segment and no
# doubled slash is exactly what `cd` then `pwd` print back, and its parent is the string up to its last
# slash. Anything else (a Windows path from codex-hook.cmd, a relative or dotted spelling) still goes
# through `cd` and `pwd`, once, and the parent is taken from that canonical answer the same way.
_mmry_src="${BASH_SOURCE[0]//\\//}"
HANDLER_DIR="${_mmry_src%/*}"
[[ "$HANDLER_DIR" == "$_mmry_src" ]] && HANDLER_DIR="."
[[ -n "$HANDLER_DIR" ]] || HANDLER_DIR="/"
# WITHOUT A PROCESS (#33967). This was `$(cd "$HANDLER_DIR" && pwd)`, a fork, and on Windows every hook
# takes this branch, because codex-hook.cmd hands bash a C:\ path. A cd there and back in this shell
# gives the same logical answer, $PWD, with no process.
case "${HANDLER_DIR}/" in
    /*//*|*/./*|*/../*|[!/]*)
        _mmry_here="$PWD"
        cd -- "$HANDLER_DIR" 2>/dev/null || exit 0
        HANDLER_DIR="$PWD"
        cd -- "$_mmry_here" 2>/dev/null || true
        ;;
esac
[[ "$HANDLER_DIR" == /* ]] || exit 0
PLUGIN_ROOT="${HANDLER_DIR%/*}"
[[ -n "$PLUGIN_ROOT" ]] || PLUGIN_ROOT="/"

# ---- Declare the host, before anything reads a path. ----
export MMRY_HOST="codex"

# shellcheck source=/dev/null
# [[ -f ]] first (#31245 QA round 9): bash 3.2, the macOS bash, aborts under set -e when a sourced
# file is missing, even inside an if, so the fallback below was unreachable exactly where it mattered.
[[ -f "${HANDLER_DIR}/lib-host.sh" ]] || exit 0
source "${HANDLER_DIR}/lib-host.sh" 2>/dev/null || exit 0

# NO RESOLVABLE HOME MEANS NOTHING BELOW CAN WORK, SO STOP QUIETLY (#31245, 2026-09-20).
#
# Every path from here reads or writes under the customer's home: the credential, the state
# directory, the memories file. With none of HOME, USERPROFILE or HOMEDRIVE/HOMEPATH set, those
# become paths rooted at "/" and the handlers spend their time failing to create directories they
# were never going to be able to use. Exiting here keeps the session clean instead.
# HOME set is the first thing mmry_home answers with, so it is read here without the subshell (#33062
# fix round 7: a process on Windows); only without one is mmry_home asked.
[[ -n "${HOME:-}" ]] || [[ -n "$(mmry_home)" ]] || exit 0

# CLAUDE_PLUGIN_ROOT is exported by Codex itself for plugin-sourced hooks
# (codex-rs/hooks/src/engine/discovery.rs line 267, commented "For OOTB compat with existing
# plugins that use this env var"). It is re-derived here rather than trusted, because this script
# is also reachable from a hooks.json a customer wrote by hand, from config.toml, and from the test
# suite, none of which set it. Deriving it from our own location is correct in all four cases.
export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"

# THE CREDENTIAL IS SET BY lib-host.sh, SOURCED ABOVE, AND DELIBERATELY NOT AGAIN HERE.
#
# mmry-client.sh's discovery order is ${MMRY_CONFIG_FILE}, then the plugin root, then
# ${HOME}/.claude/mmry-config.json, so setting the first is what lets the client serve a second
# host without being edited. That has to happen for the handlers the MODEL runs directly as well,
# and those never come through this file, so it belongs in lib-host.sh where every consumer of the
# client reaches it.
#
# This file used to repeat it. The repetition was removed after the mutation harness showed the
# line could be deleted without a single test failing - lib-host.sh was already doing the work, so
# the second copy was unreachable code that looked load-bearing. An already-set MMRY_CONFIG_FILE is
# still left alone, by lib-host.sh, because it is the documented override.

TARGET="${HANDLER_DIR}/${HANDLER_NAME}.sh"
[[ -f "$TARGET" ]] || exit 0

# THE SESSION START HAS A DEADLINE, AND MISSING IT MUST BE SAID (#33062).
#
# Codex gives the SessionStart hook the seconds hooks/codex-hooks.json declares (30) and then cuts
# it off, and a hook that is cut off delivers nothing: the conversation starts without memories and
# without a word about it. Measured on a busy Windows machine, a start took 34 s to 75 s, and in
# one run 142 s, almost all of it starting processes, while the service answered in well under one.
#
# Two things keep that from reaching the person.
#
# THE MEMORIES FIRST, THE HOUSEKEEPING AFTER. _mmry_codex_start, below, runs session-start.sh before
# anything else, lets go of the output it hands to this hook, and only then runs session-init.sh
# (with --after-delivery, so it does not run session-start.sh a second time) for the handler
# install, the version check, the mirror and the update check. session-start.sh itself registers
# the session after it has printed and closed its output. So the output this hook waits for closes
# as soon as the memories are out, and the housekeeping carries on while the conversation starts.
# stdin is passed on explicitly, because a command started with & in a script otherwise reads
# /dev/null, and the SessionStart payload, with the session id, is on stdin.
#
# AND THE WAIT HAS A BUDGET: if the output is not complete within it, this prints a notice instead,
# so the person is told the memories were not loaded rather than told nothing.
#
# THE BUDGET IS BELOW THE LIMIT, NOT AT IT, AND IT IS COUNTED FROM THIS SHELL'S START. The limit runs
# from when Codex starts the hook. On Windows a few seconds of it are spent before this shell exists
# (cmd.exe, finding Git's bash, starting it: 3.3 s measured on the machine above), and under load
# the lines above this one, which source a library and start a few processes, took several seconds
# more. So the wait is what is left of 20 s since this shell started (bash's SECONDS, which bash 3.2
# has too), or, on Windows, since codex-hook.cmd started, whichever is longer ago: the .cmd records
# its %TIME% in MMRY_CODEX_HOOK_STARTED, read here with printf's clock (bash 4.2+, no process
# started). A value that does not read as H:MM:SS, or that is more than two minutes away, is ignored.
# Never less than 1. A test may shorten the 20 with MMRY_CODEX_START_BUDGET (whole seconds, 1 to 25);
# anything else means 20.
#
# THE HANDLER'S STDERR GOES TO A FILE, NOT TO CODEX. Its housekeeping runs on after this hook exits,
# and a process still holding the hook's stderr would keep Codex waiting for it exactly as one
# holding stdout would. The file is the previous start's diagnostics, overwritten each start.
#
# WHAT IS READ IS PASSED ON BYTE FOR BYTE. The read stops at end of input or at the budget; with
# IFS empty, -r, and a NUL delimiter the handler never writes, nothing is trimmed or unescaped.
#
# AND A START THAT RUNS OUT OF TIME STILL GETS ITS MEMORIES, WITH THE FIRST PROMPT (#33062 fix round 1).
# Under heavy load (76 to 88 bash processes on the machine above) the start took 23 to 32 s, so the
# notice came instead of the memories in 4 live runs of 5. The memories were not lost: the work goes
# on after this hook returns. So when the reader below gives up, it hands what is still coming to the
# conversation's first prompt, which Codex runs before the model answers it (codex-first-prompt.sh,
# registered as a UserPromptSubmit hook in hooks/codex-hooks.json).
#
# THE HAND-OFF, AND WHY IT IS EXACTLY ONCE. This hook reads the SessionStart payload itself, with
# builtins, for the session id, and gives session-start.sh the same bytes from a file written with a
# plain redirection. The marker, .mmry-codex-late.<key>.<session> with this hook's pid, is armed at the top of
# this file (fix round 2), and the reader rewrites it "delivered" when it hands the answer over in time.
# The first prompt delivers only when the marker exists and does not say so. So the memories are
# delivered at the start or with the first prompt, never both, and never neither unless they never
# arrive at all, which the first prompt then says.
#
# THE HAND-OFF IS WRITTEN BY THE WORK, NOT BY THIS HOOK (#33062 fix round 2). With a session id, the
# answer goes from session-start.sh through a drain, _mmry_codex_drain, started with the work: it
# writes the answer to .mmry-codex-start.<key>.<session>.<pid>.out, then .ready, then passes it on to the
# reader below. So the hand-off no longer waits on this hook getting past its budget, and nothing is
# started after the budget, when the margin to Codex's limit is all that is left. Measured on a real
# Codex at 157 to 177 bash processes, the drain started after the budget cost 2.3 s of that margin and
# the notice it delayed arrived past Codex's limit, which dropped it. The drain's pid goes to .pid:
# the first prompt waits while that process is alive, because the work it is waiting for can take
# far longer than any fixed wait (142 to 163 s there), and gives up at once when it is gone.
# session-start.sh RUNS IN THE SUBSHELL THE PIPELINE ALREADY STARTED, NOT IN A NEW bash (#33062 fix round 7).
# `bash session-start.sh` was one more bash.exe for Windows to load and start before a single memory was
# read: with the subshells around it, 1.7 to 2.7 s of the start's budget, measured on a loaded machine.
# A pipeline element is its own subshell already, so the file is read there instead. That subshell is
# what `bash session-start.sh` was: it has its own exit, its own EXIT trap (this file's is not run in a
# subshell), and session-start.sh sets its own options (-euo pipefail) as its first line. Two things
# a new bash had that this shell might not, and that are set here: POSIX mode is off (this file is
# started by sh, which on macOS is bash 3.2 in POSIX mode, where session-start.sh's process
# substitutions would not parse), and session-start.sh finds itself by BASH_SOURCE, not $0.
_mmry_codex_ss() {
    set +o posix
    source "${HANDLER_DIR}/session-start.sh"
}
_mmry_codex_drain() {
    local ans=""
    IFS= read -r -d '' ans
    # BEFORE ANYTHING IS EMITTED (#33231, DD-182): the folder is still this user's own directory and
    # not a link, and nothing stands at the two names that could be written through (a link). Else
    # the answer goes to the reader alone and no hand-off is written; the first prompt, finding no
    # .ready, says the memories were not loaded, which for a folder someone tampered with is right.
    if mmry_codex_private_dir_ok 2>/dev/null && [[ ! -L "${_mmry_hand}.out" && ! -L "${_mmry_hand}.ready" ]]; then
        printf '%s' "$ans" > "${_mmry_hand}.out" 2>/dev/null && : > "${_mmry_hand}.ready" 2>/dev/null
    fi
    # To the reader, if it is still listening. When it gave up the pipe is closed, and this ends here.
    printf '%s' "$ans"
}
_mmry_codex_start() {
    # fd 4 is the reader's pipe. This shell lets go of it at once, so the reader sees the end of the
    # answer when session-start.sh closes its output, not when this shell finishes the housekeeping.
    exec 4>&1 >/dev/null
    if [[ -n "$_mmry_hand" ]]; then
        if [[ -n "$_mmry_in" ]]; then
            _mmry_codex_ss < "$_mmry_in" 4>&- | _mmry_codex_drain >&4 4>&- &
        else
            _mmry_codex_ss <&0 4>&- | _mmry_codex_drain >&4 4>&- &
        fi
        printf '%s\n' "$!" > "${_mmry_hand}.pid" 2>/dev/null
    elif [[ -n "$_mmry_in" ]]; then
        _mmry_codex_ss < "$_mmry_in" >&4 4>&- &
    else
        _mmry_codex_ss <&0 >&4 4>&- &
    fi
    exec 4>&-
    wait || true
    [[ -n "$_mmry_in" ]] && rm -f "$_mmry_in" 2>/dev/null
    bash "$TARGET" --after-delivery "$@" </dev/null || true
    # A start that delivered in time marked its marker "delivered", which it does only when it got the
    # hand-off's claim: the marker and the hand-off are nobody's. A marker still pending, including one
    # a waiting first prompt has claimed, is the first prompt's to collect, and is left alone.
    if [[ -n "$_mmry_hand" ]]; then
        local _mmry_mpid="" _mmry_state=""
        if [[ -f "$_mmry_late_file" ]]; then
            { IFS= read -r _mmry_mpid; IFS= read -r _mmry_state; } < "$_mmry_late_file" 2>/dev/null || true
        fi
        if [[ "$_mmry_state" == delivered || ! -f "$_mmry_late_file" ]]; then
            [[ "$_mmry_state" == delivered ]] && rm -f "$_mmry_late_file" 2>/dev/null
            rm -f "${_mmry_hand}.out" "${_mmry_hand}.ready" "${_mmry_hand}.pid" "${_mmry_hand}.claim" 2>/dev/null
        fi
    fi
    # Hand-offs and markers no conversation collected (it ended before its first prompt), half a day on:
    # in the per-user folder, and under the old names in the temp folder a previous plugin wrote to
    # (never read since #33231; cleared here so an upgrade leaves nothing behind).
    [[ -n "$_mmry_dir" ]] && find "$_mmry_dir" -maxdepth 1 -type f \( -name '.mmry-codex-start.*' -o -name '.mmry-codex-late.*' \) -mmin +720 -delete 2>/dev/null || true
    find "${TMPDIR:-/tmp}" -maxdepth 1 -type f \( -name '.mmry-codex-start.*' -o -name '.mmry-codex-late.*' \) -mmin +720 -delete 2>/dev/null || true
}

if [[ "$HANDLER_NAME" == "session-init" ]]; then
    _mmry_budget="${MMRY_CODEX_START_BUDGET:-20}"
    if ! [[ "$_mmry_budget" =~ ^[0-9]+$ ]] || (( _mmry_budget < 1 || _mmry_budget > 25 )); then
        _mmry_budget=20
    fi
    _mmry_spent=$SECONDS
    _mmry_t0="${MMRY_CODEX_HOOK_STARTED:-}"
    _mmry_t0="${_mmry_t0// /}"
    _mmry_t0="${_mmry_t0%%[.,]*}"
    _mmry_re_t0='^([0-9]{1,2}):([0-9]{2}):([0-9]{2})$'
    if [[ "$_mmry_t0" =~ $_mmry_re_t0 ]]; then
        _mmry_t0s=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} ))
        _mmry_now=""
        printf -v _mmry_now '%(%H:%M:%S)T' -1 2>/dev/null || _mmry_now=""
        if [[ "$_mmry_now" =~ $_mmry_re_t0 ]]; then
            _mmry_since=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} - _mmry_t0s ))
            (( _mmry_since >= 0 )) || _mmry_since=$(( _mmry_since + 86400 ))
            if (( _mmry_since > _mmry_spent && _mmry_since <= 120 )); then
                _mmry_spent=$_mmry_since
            fi
        fi
    fi
    # What the launcher had spent before this shell's clock started; the reader adds its own clock to it.
    _mmry_off=$(( _mmry_spent - SECONDS ))
    # The start's log and the saved payload are the user's own (#33231, DD-182): in the per-user folder
    # when there is one, else nowhere (the log to /dev/null, the payload by stdin). Never the shared
    # temp folder: the log can carry the service's error text, the payload the working directory.
    _mmry_errlog=/dev/null
    [[ -n "$_mmry_dir" ]] && _mmry_errlog="${_mmry_dir}/mmry-codex-session-start.log"
    # The payload, read at the top of this file with builtins (Codex writes it and closes stdin), is
    # passed on from a file (a here-string would not parse under dash). If the file cannot be written,
    # session-start.sh reads what is left of stdin, as before.
    if [[ ! -t 0 ]]; then
        if [[ -n "$_mmry_dir" ]]; then
            _mmry_in="${_mmry_dir}/.mmry-codex-start.payload.$$"
            printf '%s' "$_mmry_payload" > "$_mmry_in" 2>/dev/null || _mmry_in=""
        else
            # NO PRIVATE FOLDER (refused or unmakeable): the payload still has to reach session-start.sh,
            # because this hook has already drained stdin for it, and without it the start would warn
            # that it could not learn its session id. So it goes through the temp folder, but as the
            # client makes its own request files (#33480, _mmry_mktemp_v): created exclusively under
            # noclobber, owner-only by the umask above, and used only if it is then a regular file and
            # not a link, so nothing is ever written through a name another user planted. Failing that,
            # session-start.sh reads what is left of stdin, as before.
            _mmry_in="${TMPDIR:-/tmp}/.mmry-codex-start.payload.$$.${RANDOM}${RANDOM}"
            set -C
            if { printf '%s' "$_mmry_payload" > "$_mmry_in"; } 2>/dev/null && [[ -f "$_mmry_in" && ! -L "$_mmry_in" ]]; then
                :
            else
                _mmry_in=""
            fi
            set +C
        fi
    fi
    # From here the work is started, so the marker stays armed whatever happens to this hook.
    (( _mmry_armed == 1 )) && _mmry_armed=2
    # A PIPELINE WHOSE WRITING SIDE ONLY STARTS THE WORK. `{ ... & }` returns at once, so the pipeline
    # ends when the reading side does: at the end of the output, or at the budget. The work carries on
    # in the background, holding nothing of this hook's but the pipe, which it closes once the memories
    # are out. Not process substitution: on macOS `sh` is bash 3.2 in POSIX mode, which has none, and
    # this file must also parse under dash. stdin goes through fd 3 because a command started with &
    # in a script otherwise reads /dev/null.
    exec 3<&0
    set +e
    { _mmry_codex_start "$@" <&3 3<&- 2>"$_mmry_errlog" & } | {
        _mmry_out=""
        # THE DEADLINE IS A MOMENT, NOT A LENGTH (#33062 fix round 2). What is left of the budget is
        # counted here, when the reader runs, not before the pipeline started it: on a real Codex at 157
        # to 177 bash processes starting the pipeline took 5 to 8 s, and a reader that then waited the
        # whole of what had been left gave its notice past Codex's limit, which dropped it.
        _mmry_left=$(( _mmry_budget - SECONDS - _mmry_off ))
        (( _mmry_left >= 1 )) || _mmry_left=1
        _mmry_read_at=$SECONDS
        IFS= read -r -d '' -t "$_mmry_left" _mmry_out
        _mmry_rc=$?
        # Out of time is status > 128 from bash 4. bash 3.2, the stock macOS bash, returns 1 for a
        # timeout exactly as for the end of the output, so there a read that returned at the budget
        # with an output that is not finished counts as out of time too. Every answer session-start.sh
        # gives is one JSON object, so a finished output ends with "}".
        _mmry_late=0
        if (( _mmry_rc > 128 )); then
            _mmry_late=1
        elif [[ "$_mmry_out" != *"}" ]] && (( SECONDS - _mmry_read_at >= _mmry_left - 1 )); then
            _mmry_late=1
        fi
        if (( _mmry_late == 1 )); then
            # Out of time. Fixed text, and NO PROCESS STARTED to build it: this runs after the
            # budget, when every second is the margin left before Codex's limit, and on a loaded
            # Windows machine each process cost 1 to 2 s. The reference is the one
            # mmry_host_command_ref load-memories gives on Codex, which is all this file serves:
            # mmry_host_tool_ref memory_load, "the mmry_plugin memory_load tool".
            # With a session id, the marker that sends the memories on with the first prompt, and the
            # notice that says so. Without one there is nothing to send them on by: the old notice.
            # The pid ends with a newline, so every bash reads it back as a whole line.
            # The rest of the answer reaches the hand-off through the drain the work started with
            # (_mmry_codex_drain), so nothing is started here. The marker is already armed: it is not
            # written again, because a first prompt that came before this deadline may have delivered
            # the memories and removed it already.
            if [[ -n "$_mmry_late_file" ]]; then
                printf '%s' '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI could not load your memories in time for the start of this conversation. They are still loading and will be delivered with the user'"'"'s first message. If they have not arrived when you answer it, load them with the mmry_plugin memory_load tool before you answer. Then tell the user this sentence, word for word, before anything else: \"MMRY AI: your saved memories were late to load at the start of this conversation. They are loaded now.\" If they cannot be loaded, tell the user this sentence instead, word for word: \"MMRY AI: your saved memories could not be loaded for this conversation.\""}}'
            else
                printf '%s' '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MMRY AI could not load your memories in time for the start of this conversation, so this conversation started without them. Tell the user this sentence, word for word, before anything else: \"MMRY AI: your saved memories could not be loaded for this conversation.\" Then offer to load them now with the mmry_plugin memory_load tool."}}'
            fi
        else
            printf '%s' "$_mmry_out"
            # Delivered in time: the first prompt has nothing to deliver. Only if the marker is still
            # there (a first prompt that came first has removed it, having delivered them itself), and
            # only if this gets the hand-off's claim (fix round 3, see codex-first-prompt.sh): a first
            # prompt already waiting holds it, because Codex is no longer listening to this answer.
            # noclobber creates the claim only if it is not there (O_EXCL); a builtin, no process.
            # printf, not `:`: under sh (bash in POSIX mode on Windows and macOS) a failed redirection
            # on a special builtin ends the shell, and a claim already taken is that failure.
            if [[ -n "$_mmry_late_file" && -f "$_mmry_late_file" ]]; then
                _mmry_claimed=0
                set -C
                { printf '%s\n' "$$" > "${_mmry_hand}.claim"; } 2>/dev/null && _mmry_claimed=1
                set +C
                (( _mmry_claimed == 1 )) && printf '%s\ndelivered\n' "$$" > "$_mmry_late_file" 2>/dev/null
            fi
        fi
    }
    set -e
    exit 0
fi

# FAIL OPEN, FOR REAL THIS TIME (#31245, 2026-09-20).
#
# This file's header has always promised that a hook which cannot run must not break the
# customer's session. It did not keep that promise: `exec` handed the handler's exit code straight
# to Codex, and Codex renders ANY non-zero as "hook exited with code 1" to the customer, on every
# turn, with no way to dismiss it. A single unset HOME was enough to produce that on a real
# machine, silently, before any of our code ran.
#
# AND EXIT 2 IS NOT A CHANNEL HERE, WHICH IS WHY IT IS NO LONGER PASSED THROUGH. The header used
# to argue that exit 2 had to reach Codex because it is how Stop and PostToolUse deliver text to
# the model. That was read from the platform's source and never run. Measured: an emitter exiting
# 2 is reported Failed on EVERY event, including SessionStart and Stop, and delivers nothing at
# all; the same emitter exiting 0 is reported Completed. So passing 2 through buys a visible
# failure and no delivery. Codex handlers deliver with additionalContext on stdout and exit 0,
# which formation-check.sh already does.
#
# The handler's own exit code is therefore deliberately discarded. If a handler needs to tell the
# model something, it prints it; there is no other channel, and pretending otherwise is what put
# "Hook failed" in front of a customer every turn.

# THE CODEX STOP: THE IDLE CHECK, THEN THE HELPER RECONCILE, IN ONE HANDLER (#34678 round 2, lead 439,
# 2026-11-29: "since Codex runs Stop hooks in parallel, do not rely on ordering between hooks").
# Codex starts every Stop registration of a turn at once (codex-rs hooks/src/engine/dispatcher.rs at
# rust-v0.171.0, one FuturesUnordered). The helper reconcile clears the member's helper mark at every Codex
# turn end, because Codex's Stop carries no background_tasks; as its own registration its clear could reach
# the service before formation-check's idle=1 check, which then found no mark and offered nothing. So
# hooks/codex-hooks.json registers ONE Stop entry, formation-check --then-helper-reconcile, behind the
# Formation gate, and this runs the two in order in this one hook: the idle check to its end (a deadline
# 27 seconds from the launch and a 3-second request, #34906), and only then the reconcile.
#   - The payload is read once, with a builtin, and handed to each on stdin (a here-document: this file
#     must parse under dash, which has no here-string).
#   - The reconcile runs only while this session's temp folder holds a helpers file, the gate its own
#     registration had (a glob and a file test, no process), and is handed MMRY_FH_BUDGET_SECS, what is
#     left of the registration's 35 seconds after the launch, the idle check and a 4-second reserve.
#     formation-helper.sh starts nothing it cannot finish in that (MMRY_CODEX_STOP_SECS, the registration's
#     seconds, is the tests' clock).
_mmry_codex_stop_pair() {
    local _p="" _f _has="" _secs _left _launch=0 _now="" _t0 _t0s _pend _line _first _el
    local _re_n='^[0-9]+$' _re_t='^([0-9]{1,2}):([0-9]{2}):([0-9]{2})$'
    IFS= read -r -d '' -t 5 _p || true
    # #35032: A PENDING CLEAR GOES FIRST, before the idle check. A clear the interrupt could not send (or its
    # detached sender could not) waits as clear:pending; run after the idle check it got what the idle check
    # left of the 35 seconds, which on a loaded Windows host was 0 to 6 (it needs 17), so it was never sent and
    # the mark stayed up to 28 minutes (v1.39.1/r1-35032-windows-A.md). The sender sends only when this
    # session's helpers file lists no helper (a running helper keeps its mark, and the #34906 order below), and
    # under the session's lock, so a sender still running from the interrupt and this one send it once.
    # Builtins only to decide (a glob and a read); the sender is started only when a clear is pending.
    _pend=""
    for _f in "${TMPDIR:-/tmp}"/.mmry-helpers-*; do
        [[ -f "$_f" ]] || continue
        while IFS= read -r _line || [[ -n "$_line" ]]; do
            [[ "${_line%$'\r'}" == "clear:pending" ]] && { _pend=1; break; }
        done < "$_f"
        [[ -n "$_pend" ]] && break
    done
    # THE IDLE CHECK STILL COMES IN TIME (Seat D's pre-read, lead 439). The idle check has 27 seconds from the
    # launch (#34906) and needs about 7 of them (its start and its 3-second request), so this send gets what is
    # left of 20 seconds from the launch, takes the lock at once or not at all (MMRY_FH_SEND_FIRST), and with
    # under 6 seconds sends nothing: the clear then stays pending for the detached sender or the next Stop.
    if [[ -n "$_pend" && -f "${HANDLER_DIR}/formation-helper.sh" ]]; then
        _first=$(( 20 - SECONDS ))
        _t0="${MMRY_CODEX_HOOK_STARTED:-}"; _t0="${_t0// /}"; _t0="${_t0%%[.,]*}"
        if [[ "$_t0" =~ $_re_t ]]; then
            _t0s=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} ))
            printf -v _now '%(%H:%M:%S)T' -1 2>/dev/null || _now=""
            if [[ "$_now" =~ $_re_t ]]; then
                _el=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} - _t0s ))
                (( _el >= 0 )) || _el=$(( _el + 86400 ))
                (( _el <= 120 )) || _el=0
                (( _el >= SECONDS )) && _first=$(( 20 - _el ))
            fi
        fi
        if (( _first >= 6 )); then
            MMRY_FH_SEND_FIRST=1 MMRY_FH_BUDGET_SECS="$_first" bash "${HANDLER_DIR}/formation-helper.sh" send <<_MMRY_STOP_PAYLOAD_
$_p
_MMRY_STOP_PAYLOAD_
        fi
    fi
    bash "$TARGET" <<_MMRY_STOP_PAYLOAD_
$_p
_MMRY_STOP_PAYLOAD_
    for _f in "${TMPDIR:-/tmp}"/.mmry-helpers-*; do
        if [[ -f "$_f" ]]; then _has=1; break; fi
    done
    [[ -n "$_has" && -f "${HANDLER_DIR}/formation-helper.sh" ]] || return 0
    _secs="${MMRY_CODEX_STOP_SECS:-35}"
    if ! [[ "$_secs" =~ $_re_n ]] || (( _secs < 1 || _secs > 35 )); then _secs=35; fi
    # What the Windows launcher spent before this shell's clock started (as for the per-message checks).
    _t0="${MMRY_CODEX_HOOK_STARTED:-}"; _t0="${_t0// /}"; _t0="${_t0%%[.,]*}"
    if [[ "$_t0" =~ $_re_t ]]; then
        _t0s=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} ))
        printf -v _now '%(%H:%M:%S)T' -1 2>/dev/null || _now=""
        if [[ "$_now" =~ $_re_t ]]; then
            _launch=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} - _t0s ))
            (( _launch >= 0 )) || _launch=$(( _launch + 86400 ))
            (( _launch <= 120 )) || _launch=0
            (( _launch >= SECONDS )) && _launch=$(( _launch - SECONDS )) || _launch=0
        fi
    fi
    _left=$(( _secs - 4 - SECONDS - _launch ))
    (( _left >= 0 )) || _left=0
    MMRY_FH_BUDGET_SECS="$_left" bash "${HANDLER_DIR}/formation-helper.sh" reconcile <<_MMRY_STOP_PAYLOAD_
$_p
_MMRY_STOP_PAYLOAD_
}

set +e
case "$HANDLER_NAME" in
    userpromptsubmit-foundation|stop-check|foundation-directive)
        # THE PER-MESSAGE CHECKS, IN TIME ON WINDOWS (#33967). Codex starts these on every message and
        # cuts them off at their registered limits (20 s and 10 s), and in the 33452 TC5 proof a message
        # sent while Codex was working timed out both: on a loaded Windows machine each process start
        # took about a second, and each check started eight before its own code ran.
        #
        # 1. HOW LONG THE LAUNCH TOOK, for the handler to take off its own deadline. codex-hook.cmd
        #    records the time as its first step (a builtin); this is the seconds since, by bash's own
        #    clock, no process. Unknown (the sh form, or a stamp that cannot be read) is 0.
        _mmry_launch=0
        _mmry_t0="${MMRY_CODEX_HOOK_STARTED:-}"; _mmry_t0="${_mmry_t0// /}"; _mmry_t0="${_mmry_t0%%[.,]*}"
        _mmry_re_t0='^([0-9]{1,2}):([0-9]{2}):([0-9]{2})$'
        if [[ "$_mmry_t0" =~ $_mmry_re_t0 ]]; then
            _mmry_t0s=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} ))
            _mmry_now=""
            printf -v _mmry_now '%(%H:%M:%S)T' -1 2>/dev/null || _mmry_now=""
            if [[ "$_mmry_now" =~ $_mmry_re_t0 ]]; then
                _mmry_launch=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} - _mmry_t0s ))
                (( _mmry_launch >= 0 )) || _mmry_launch=$(( _mmry_launch + 86400 ))
                (( _mmry_launch <= 120 )) || _mmry_launch=0
            fi
        fi
        export MMRY_HOOK_LAUNCH_SECS="$_mmry_launch"
        # 2. THE HANDLER IN A SUBSHELL OF THIS SHELL, not a new bash: one fork where a child bash is a
        #    fork and an exec, two Windows processes. A subshell, not this shell, so the handler's exit
        #    code is still discarded below, and it runs as a plain statement, never in an || list, where
        #    bash would ignore the handler's own set -e.
        #    POSIX MODE OFF FIRST (#33967 QA round 1), as _mmry_codex_ss does for session-start.sh. The
        #    `command` form starts this file with sh, which on macOS is bash 3.2 in POSIX mode, and a
        #    child bash used to clear it; a sourced subshell inherits it, and bash 3.2 in POSIX mode
        #    does not parse the process substitutions userpromptsubmit-foundation.sh uses.
        # STOP-CHECK IN THIS SHELL, NOT A SUBSHELL (#33967 round 4). A subshell is a fork, and under Git
        # Bash on a loaded Windows machine a fork costs about what a process start does; in the 33967
        # live proof stop-check ran out its 10 s. stop-check is the last thing this script runs and sets
        # no trap of its own, so the EXIT trap below discards its exit code exactly as the subshell did,
        # and POSIX mode goes off here as it did there (#33967 round 2).
        if [[ "$HANDLER_NAME" == stop-check ]]; then
            set +o posix
            trap 'exit 0' EXIT
            source "$TARGET" "$@"
            exit 0
        fi
        ( set +o posix; source "$TARGET" "$@" )
        ;;
    formation-hold)
        # #34465 (DD-218 in MMRY-AI/mmry). THE ONE HANDLER WHOSE EXIT 2 IS PASSED ON. The hold gate's
        # output form on Codex is the switch in formation-hold.sh (MMRY_HOLD_CODEX_DEFAULT): json prints a
        # PreToolUse deny and exits 0, like every other handler here; exit2 is the other form the Codex
        # probe measures (M1), and it only means anything if Codex sees the 2. Any other code is
        # discarded, as for every handler. The payload reaches the gate on this shell's own stdin.
        bash "$TARGET" "$@"
        _mmry_hold_rc=$?
        if (( _mmry_hold_rc == 2 )); then exit 2; fi
        ;;
    *)
        if [[ "$HANDLER_NAME" == formation-check && "${1:-}" == --then-helper-reconcile ]]; then
            _mmry_codex_stop_pair
        else
            bash "$TARGET" "$@"
        fi
        ;;
esac
set -e
exit 0
