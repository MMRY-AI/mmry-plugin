#!/usr/bin/env bash
# lib-host.sh - resolve which assistant this plugin is running inside, and where its files live.
#
# WHY THIS EXISTS (#31245). Twenty-eight handler scripts and the installer were written when there
# was exactly one host, so "the config directory" and "~/.claude" were the same sentence. Adding
# OpenAI Codex as a second host means every one of those places has to answer a question it never
# had to ask. This file is the single place that answers it.
#
# THE GOVERNING RULE: THE CLAUDE CODE ANSWER MUST NOT CHANGE. Requirement 4 of #31245 is that the
# existing Claude Code experience is preserved unchanged while these scripts are reworked. Every
# function below returns, for the default host, exactly the literal string the caller used to have
# hard-coded. That is not a convention, it is the acceptance criterion, and tests/unit/lib-host.bats
# asserts it string by string so a future edit that drifts the Claude path fails rather than ships.
#
# HOST DETECTION IS DECLARED FIRST, AND OTHERWISE READ OFF THIS FILE'S OWN LOCATION. MMRY_HOST is
# set by the Codex entry point (codex-hook.sh); when it is absent the block below asks whether this
# copy of the plugin is installed inside a Codex home, which is a fact about the install rather
# than a guess about the machine.
#
# It is deliberately NOT inferred from the presence of CODEX_HOME in the environment or a codex
# binary on PATH. A developer who has Codex installed still runs Claude Code sessions, and a
# resolver that guessed from the machine would relocate that developer's Claude config the day they
# installed the other product. Anything that is neither declared nor installed under a Codex home
# is Claude Code, which is the behaviour every existing install already has.

# set -euo pipefail is the repository convention for every script in this directory
# (structural/file-integrity.bats enforces it). It is safe in a sourced library here because
# every conditional below is written as an `if` or as a `&&` list, both of which bash exempts
# from -e, so a false test can never terminate the shell that sourced this file.
set -euo pipefail

# Guard against double-sourcing. Handlers source this both directly and transitively.
[[ -n "${_MMRY_LIB_HOST_SOURCED:-}" ]] && return 0
_MMRY_LIB_HOST_SOURCED=1

# ---------------------------------------------------------------------------------------------
# WHEN NOBODY DECLARED A HOST, THIS FILE'S OWN LOCATION IS THE ANSWER.
#
# The scripts a customer's assistant runs are NOT run through codex-hook.sh. session-init.sh copies
# every handler into the host's MMRY directory, and the model then invokes, say,
# ~/.codex/mmry/hooks-handlers/save-memory.sh in a shell of its own where MMRY_HOST is not set and
# never will be.
#
# Before this block that was a silent defect, reproduced on 2026-09-15: sourcing mmry-client.sh
# from the Codex copy with no MMRY_CONFIG_FILE resolved the credential at
# ${HOME}/.claude/mmry-config.json - the OTHER product's. On a machine with both installed a Codex
# save went out under whatever account the Claude file named; on a Codex-only machine there is no
# such file, so every model-invoked save failed with "No API key configured. Run /mmry:setup",
# naming a command Codex customers cannot type.
#
# THIS IS A LOCATION TEST, NOT MACHINE SNIFFING. It asks where this copy of the file is installed,
# which is a fact about the install, not a guess about the machine. A Claude Code install lives
# under ${HOME}/.claude or the Claude plugin cache and is unaffected; the check below can only ever
# answer "codex" for a file sitting inside a Codex home.
# PUT A PATH IN ONE SPELLING, SO THAT TWO OF THEM CAN BE COMPARED (#31245 QA round 3).
#
# The prefix test below compares a path this file derived with `pwd` against one a customer or
# Codex put in CODEX_HOME. On Windows those are routinely different spellings of the same
# directory: `pwd` under Git Bash answers /c/Users/x/codexhome while CODEX_HOME is very likely
# C:\Users\x\codexhome. The previous version flipped the backslashes and stopped there, so
# "C:/Users/x/codexhome" was still compared against "/c/Users/x/codexhome" and never matched - the
# variable was set, the customer had done everything right, and the comparison was dead. Reproduced
# on 2026-09-16 with sentinel credentials: the handler resolved the host as Claude and loaded the
# other product's key.
#
# The string half is its own function so it can be tested on a machine where cygpath exists and
# would otherwise mask it. It is also the only half Linux and macOS ever run.
# Lowercase an ASCII string with no process at all. `tr` is a fork, and on Windows Git Bash a
# fork measured ~300 ms; this is on the per-prompt path (#31245 QA round 4). bash 3.2, which
# macOS still ships, has no ${x,,}, so the mapping is done by hand: the index of the character
# within the uppercase alphabet is the length of the prefix before it, and a character that is
# absent leaves the alphabet unchanged at length 26. Same technique, and the same reason, as
# _mmry_tolower in userpromptsubmit-foundation.sh.
# It RETURNS THROUGH A GLOBAL rather than by printing, because `$(f)` is a fork and forks are
# the entire thing being avoided. bash 3.2 has no namerefs, so a well-known output variable is
# the portable way to get a value out of a function for free.
_MMRY_LC=""
_mmry_host_tolower() {
    local s="$1" out="" c pre i=0
    local up="ABCDEFGHIJKLMNOPQRSTUVWXYZ" lo="abcdefghijklmnopqrstuvwxyz"
    while (( i < ${#s} )); do
        c="${s:i:1}"
        pre="${up%%"$c"*}"
        if (( ${#pre} < 26 )); then out="${out}${lo:${#pre}:1}"; else out="${out}${c}"; fi
        i=$(( i + 1 ))
    done
    _MMRY_LC="$out"
}

# A TRAILING SEPARATOR IS NOT PART OF THE PATH, IN EITHER SPELLING (#31245 QA round 4).
# The loop below stripped a trailing "/" but the flip above now feeds it a trailing backslash
# too, so CODEX_HOME=C:\Users\x\codexhome\ normalises the same as without it.
# RETURNED THROUGH A GLOBAL, NOT PRINTED (#31245 QA round 6).
#
# WHY. This is called during host detection, which runs every time ANY handler sources
# lib-jq.sh - which is every handler, through mmry-client.sh - including formation-check.sh,
# registered on PostToolUse with no matcher, i.e. after every tool call. Called as
# `$(_mmry_norm_path ...)` it was a COMMAND SUBSTITUTION, and a fork on Windows Git Bash is the
# expensive thing this file already avoids everywhere else. Bisected on 2026-09-18, 40 runs,
# minimum of each set: sourcing lib-host.sh cost 129 ms, and removing this one command
# substitution took it to 76 ms - the same as `bash -c true`. The entire regression was here.
#
# It is the same technique, for the same reason, as _mmry_host_tolower above, whose own comment
# says "`$(f)` is a fork and forks are the entire thing being avoided". bash 3.2, which macOS
# still ships, has no namerefs, so a well-known output variable is the portable way.
#
# THE PRINTING FORM IS KEPT as a thin wrapper, because tests/unit/lib-host.bats asserts the
# string normalisation by reading stdout, and a test that has to be rewritten to accommodate an
# optimisation is a test that stops being about the behaviour.
_MMRY_NP=""
_mmry_norm_path_str_g() {
    local p="${1//\\//}"
    if [[ "$p" =~ ^([A-Za-z]):(/.*)?$ ]]; then
        local _d="${BASH_REMATCH[1]}" _r="${BASH_REMATCH[2]:-/}"
        _mmry_host_tolower "$_d"
        p="/${_MMRY_LC}${_r}"
    fi
    while [[ "$p" == */ && "$p" != "/" ]]; do p="${p%/}"; done
    _MMRY_NP="$p"
}

_mmry_norm_path_str() {
    _mmry_norm_path_str_g "$1"
    printf '%s' "$_MMRY_NP"
}

# WINDOWS PATHS ARE CASE-INSENSITIVE, AND THE COMPARISON HAS TO BE TOO (#31245 QA round 4).
#
# The normaliser above handles separators and the drive letter but not SEGMENT case, so
# CODEX_HOME=c:\users\x\codexhome normalised to /c/users/x/codexhome while `pwd` answered
# /c/Users/x/codexhome. The same directory - on a filesystem where those are not merely
# equivalent spellings but literally the same name - and the prefix test compared them byte for
# byte, failed, and the handler resolved the host as Claude and loaded the Claude credential.
#
# Case is folded ONLY where the platform is genuinely case-insensitive. On Linux /home/A and
# /home/a are different directories, and folding them would let this resolver claim a Codex
# install that is not there. $OSTYPE is a bash variable, so asking costs nothing.
_mmry_host_ci_paths() {
    case "${OSTYPE:-}" in
        msys*|cygwin*|win32*) return 0 ;;
    esac
    return 1
}

# "a is b, or a is inside b", for two already-normalised paths, honouring the platform's case
# rules. Returns 0 on match.
_mmry_path_is_within() {
    local a="$1" b="$2"
    if _mmry_host_ci_paths; then
        _mmry_host_tolower "$a"; a="$_MMRY_LC"
        _mmry_host_tolower "$b"; b="$_MMRY_LC"
    fi
    [[ "$a" == "$b" || "$a" == "${b}"/* ]]
}

# Answers in _MMRY_NP, for the reason given above. The cygpath call inside it is still a fork,
# but it is reached ONLY for a path carrying a backslash or a drive letter - which the paths on
# the hot path (an already-POSIX ${BASH_SOURCE[0]}) never do - rather than on every source.
_mmry_norm_path() {
    local p="$1"
    # AND WHERE THE MOUNT TABLE MATTERS, ASK THE TOOL THAT HAS IT. Under Git Bash
    # C:\Users\x\AppData\Local\Temp\t and /tmp/t are the same directory, and no amount of string
    # surgery will make those two match. cygpath knows; when it is absent - Linux, macOS - the
    # string form above is the whole answer and is correct there.
    if [[ "$p" == *\\* || "$p" =~ ^[A-Za-z]: ]] && command -v cygpath >/dev/null 2>&1; then
        p="$(cygpath -u "$p" 2>/dev/null || printf '%s' "$p")"
    fi
    _mmry_norm_path_str_g "$p"
}

if [[ -z "${MMRY_HOST:-}" ]]; then
    # ONE FORK, NOT TWO (#31245 QA round 4). This used to be
    # `$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)`, two nested command substitutions on a
    # path that is very often already absolute. Handlers source this file as
    # "${HANDLER_DIR}/lib-host.sh" with HANDLER_DIR already resolved, so the common case needs
    # no process at all. `cd`/`pwd` is kept for the relative and dot-laden spellings, where it
    # is doing real work rather than restating what we were handed.
    # THE SEPARATOR IS FLIPPED BEFORE THE STRIP, NOT AFTER (#31245 QA round 6).
    #
    # THIS WAS A CORRECTNESS BUG, FOUND WHILE MEASURING LATENCY. ${BASH_SOURCE[0]%/*} strips to
    # the last FORWARD slash. On Windows there often is not one: hooks.json invokes handlers as
    # %CLAUDE_PLUGIN_ROOT%\hooks-handlers\..., so ${BASH_SOURCE[0]} arrives as
    # C:\Users\x\.codex\mmry\hooks-handlers\lib-host.sh - all backslashes. The strip then
    # matched nothing, the guard below read that as "no directory component", and this resolved
    # to "." - THE CURRENT WORKING DIRECTORY, which has nothing to do with where this file is.
    #
    # Reproduced on 2026-09-18 against a staged Codex install with a valid .mmry-host marker
    # beside it, sourced from a foreign cwd:
    #
    #   by its POSIX path:    MMRY_HOST=codex   config_dir=/tmp/cxprobe
    #   by its WINDOWS path:  MMRY_HOST=unset   config_dir=/c/Users/x/.claude
    #
    # That is the whole defect this file exists to prevent - a Codex install reaching for the
    # other product's credential - occurring on the platform whose invocation spelling causes it.
    # It also cost a fork every time, because "." then failed the absolute test below and was
    # sent through `cd`/`pwd`: ~20 ms per source, on the path of every tool call.
    #
    # Flipping separators first fixes both. A drive-lettered path with forward slashes satisfies
    # the absolute test below, so no process is spawned, and the directory is the file's own.
    _mmry_self_src="${BASH_SOURCE[0]//\\//}"
    _mmry_self_dir="${_mmry_self_src%/*}"
    [[ "$_mmry_self_dir" == "$_mmry_self_src" ]] && _mmry_self_dir="."
    # The dot tests match "." and ".." as whole SEGMENTS. They must not match a hidden
    # directory: nearly every path this file sees contains "/.claude" or "/.codex", and a
    # pattern like */.* matches those, which would fork on exactly the paths this is for.
    _mmry_needs_resolve=0
    [[ "$_mmry_self_dir" != /* && ! "$_mmry_self_dir" =~ ^[A-Za-z]: ]] && _mmry_needs_resolve=1
    case "/${_mmry_self_dir//\\//}/" in
        */./*|*/../*) _mmry_needs_resolve=1 ;;
    esac
    if (( _mmry_needs_resolve == 1 )); then
        _mmry_self_dir="$(cd "$_mmry_self_dir" && pwd 2>/dev/null)" || _mmry_self_dir=""
    fi
    if [[ -n "$_mmry_self_dir" ]]; then
        # NORMALISED WITHOUT A PROCESS HERE, AND WITH ONE ONLY WHERE ONE IS NEEDED
        # (#31245 QA round 6).
        #
        # WHAT THIS COST. _mmry_norm_path calls cygpath - a FORK - for any path carrying a
        # backslash or a drive letter. On Windows that is the ordinary case rather than the
        # exception: hooks.json invokes handlers as %CLAUDE_PLUGIN_ROOT%\hooks-handlers\..., so
        # ${BASH_SOURCE[0]} arrives here as a Windows path and the fork was paid on EVERY source
        # of this file. This file is sourced by lib-jq.sh, lib-jq.sh by mmry-client.sh, and
        # mmry-client.sh by nearly every handler - including formation-check.sh, registered on
        # PostToolUse with NO matcher, i.e. after every single tool call.
        #
        # Measured in one shell with no process-spawn noise, 60 sources: 55.12 ms each with this
        # call, 1.57 ms each without it. Bisected against the marker test, the trailing unset,
        # the source-time resolve and the dot-segment case, none of which moved the figure.
        #
        # WHY IT CAN BE DEFERRED RATHER THAN OPTIMISED. cygpath is only needed to compare two
        # paths that may be spelled differently - the mount-table problem the function's own
        # comment describes, where C:\Users\x\AppData\Local\Temp\t and /tmp/t are one
        # directory. Nothing before the CODEX_HOME test does any such comparison:
        #
        #   the marker test is a FILE TEST, and `[[ -f C:/x/y/../.mmry-host ]]` is true for
        #   exactly the same file as the POSIX spelling, so it needs no normalisation at all
        #
        #   the ".codex" segment test is a STRING test against a path this file derived itself,
        #   so the separator-and-drive-letter form below is the whole answer, with no fork
        #
        # So the only consumer that genuinely needs the mount table is the CODEX_HOME comparison,
        # and CODEX_HOME is unset on every Claude Code machine. A Claude Code customer now pays
        # no fork here at all, which is what requirement 4 asks for; a Codex customer pays the
        # one that the comparison actually requires.
        _mmry_norm_path_str_g "$_mmry_self_dir"; _mmry_self_dir="$_MMRY_NP"

        # 1. THE MARKER THE INSTALL WROTE ABOUT ITSELF, WHICH IS THE ONLY ANSWER THAT SURVIVES A
        #    RELOCATED HOME NOBODY EXPORTED.
        #
        # The two tests after this one are guesses read off a path, and both fail on the install a
        # customer is most likely to have: a Codex home moved somewhere with no ".codex" segment,
        # in a shell where CODEX_HOME is not set. Codex sets CODEX_HOME for its own hook processes;
        # the shell the MODEL runs save-memory.sh in is not one of those, and that is the shell
        # every model-invoked handler runs in. Reproduced on 2026-09-16: the handler resolved the
        # host as Claude and loaded the Claude account's key.
        #
        # session-init.sh knows the answer - it runs as a Codex hook, with MMRY_HOST set, at the
        # moment it copies these files - so it writes the answer down beside them. Reading it back
        # is not a guess about the machine; it is the install stating what it is.
        #
        # ONLY "codex" IS ACTED ON. A marker reading "claude", an empty marker, a directory, or no
        # marker at all all leave MMRY_HOST unset, which is the answer every existing Claude Code
        # install already has. head -c bounds what a corrupt or hostile file can do.
        _mmry_marker="${_mmry_self_dir}/../.mmry-host"
        if [[ -f "$_mmry_marker" ]]; then
            # READ WITH NO PROCESS AT ALL (#31245 QA round 4). This was
            # `head -c 64 ... | head -1 | tr -d '[:space:]'` - three forks and a pipeline, paid
            # on EVERY hook firing on EVERY install, because session-init.sh writes this marker
            # for both hosts and a Claude install therefore has one. `read` is a builtin; it
            # stops at the first newline by itself, and the substring bounds what a corrupt or
            # hostile file can do exactly as head -c 64 did. The trailing strip covers the CR of
            # a CRLF file and any stray spaces, which is all `tr -d` was achieving here.
            _mmry_marker_host="" _mmry_marker_home=""
            {
                read -r _mmry_marker_host || _mmry_marker_host=""
                read -r _mmry_marker_home || true
            } < "$_mmry_marker" 2>/dev/null
            _mmry_marker_home="${_mmry_marker_home%$'\r'}"
            _mmry_marker_host="${_mmry_marker_host:0:64}"
            _mmry_marker_host="${_mmry_marker_host//[[:space:]]/}"
            if [[ "$_mmry_marker_host" == "codex" ]]; then
                MMRY_HOST="codex"
                # AND WHERE, NOT JUST WHICH. The marker sits at <config-dir>/mmry/.mmry-host, so
                # its own location names the config directory - which is the part CODEX_HOME would
                # otherwise have had to supply. Without this, a relocated home resolved the host
                # correctly and then looked for the credential in ~/.codex, where there is none,
                # and refused. Two directories up from the marker is where these files actually
                # are, which beats any guess.
                #
                # A MARKER MAY NAME THE HOME ITSELF (#31245 QA, Security). The state-directory
                # marker sits at <home>/mmry/.mmry-host, so the rule above holds for it. The
                # plugin-root marker, in Codex's plugin cache, is not two levels below the home, so
                # it names the home on its second line. Nothing writes that one any more
                # (#33062 fix round 4, rule 1b below), but a folder an earlier release marked
                # still has it, and it still reads correctly. That line is believed only if it is a
                # directory the running script is actually inside; anything else falls back to the
                # state-directory layout. Only reached when MMRY_HOST was not exported, so never on
                # a hook firing.
                _MMRY_HOST_DIR_FROM_MARKER=""
                if [[ -n "$_mmry_marker_home" && -d "$_mmry_marker_home" ]]; then
                    _mmry_norm_path "$_mmry_marker_home"; _mmry_marker_home="$_MMRY_NP"
                    _mmry_norm_path "$_mmry_self_dir"
                    if [[ -n "$_mmry_marker_home" ]] && _mmry_path_is_within "$_MMRY_NP" "$_mmry_marker_home"; then
                        _MMRY_HOST_DIR_FROM_MARKER="$_mmry_marker_home"
                    fi
                fi
                if [[ -z "$_MMRY_HOST_DIR_FROM_MARKER" ]]; then
                    _MMRY_HOST_DIR_FROM_MARKER="$(cd "${_mmry_self_dir}/../.." && pwd 2>/dev/null)" || _MMRY_HOST_DIR_FROM_MARKER=""
                fi
                [[ -n "$_MMRY_HOST_DIR_FROM_MARKER" ]] && export _MMRY_HOST_DIR_FROM_MARKER
            fi
        fi

        # 1b. A COPY IN A PLUGIN CACHE READS THE MARKER OF THE HOME THAT CACHE BELONGS TO (#33062
        #     fix round 4).
        #
        # The plugin root carries no marker of its own any more. On Codex it is the folder Codex
        # installed and fingerprints into each hook's trusted_content_hash, and the marker
        # session-init.sh used to write there changed that folder after the customer had trusted
        # it: from the second session Codex refused every MMRY hook. So a copy running from
        # <home>/plugins/cache/<marketplace>/<plugin>/<version>/ reads the state-directory marker
        # of <home>, <home>/mmry/.mmry-host, which session-init.sh writes on every session. It is
        # the same statement the plugin-root marker made, from the same writer, kept outside the
        # fingerprinted folder.
        #
        # Claude Code's plugin cache has the same shape under ~/.claude, whose marker says "claude",
        # and only "codex" changes any answer, so a Claude Code copy resolves exactly as before. String
        # work, a file test and builtin reads: no process.
        if [[ -z "${MMRY_HOST:-}" && ! -f "$_mmry_marker" && "$_mmry_self_dir" == */plugins/cache/* ]]; then
            _mmry_cache_home="${_mmry_self_dir%/plugins/cache/*}"
            _mmry_marker_host=""
            if [[ -n "$_mmry_cache_home" && -f "${_mmry_cache_home}/mmry/.mmry-host" ]]; then
                { read -r _mmry_marker_host || true; } < "${_mmry_cache_home}/mmry/.mmry-host" 2>/dev/null
                _mmry_marker_host="${_mmry_marker_host:0:64}"
                _mmry_marker_host="${_mmry_marker_host//[[:space:]]/}"
            fi
            if [[ "$_mmry_marker_host" == "codex" ]]; then
                MMRY_HOST="codex"
                _MMRY_HOST_DIR_FROM_MARKER="$_mmry_cache_home"
                export _MMRY_HOST_DIR_FROM_MARKER
            fi
        fi

        # 2. AN EXPORTED CODEX_HOME THIS FILE SITS INSIDE.
        if [[ -z "${MMRY_HOST:-}" && -n "${CODEX_HOME:-}" ]]; then
            # HERE, AND ONLY HERE, THE MOUNT TABLE MATTERS. Two paths from two sources are about
            # to be compared, one of them typed by a customer, so both go through the full
            # normaliser - cygpath included. This is the one branch that is worth a fork, and it
            # is not reached on a machine with no CODEX_HOME, which is every Claude Code install.
            _mmry_norm_path "$CODEX_HOME"; _mmry_codex_home="$_MMRY_NP"
            _mmry_norm_path "$_mmry_self_dir"; _mmry_self_dir="$_MMRY_NP"
            if [[ -n "$_mmry_codex_home" && "$_mmry_codex_home" != "/" ]]; then
                # Case-folded on Windows, byte-exact elsewhere. A lowercase spelling of
                # CODEX_HOME used to miss here and silently resolve the host as Claude
                # (#31245 QA round 4).
                if _mmry_path_is_within "$_mmry_self_dir" "$_mmry_codex_home"; then
                    MMRY_HOST="codex"
                fi
            fi
        fi

        # 3. The default Codex home, and any path segment that is literally ".codex".
        [[ -z "${MMRY_HOST:-}" && "$_mmry_self_dir" == */.codex/* ]] && MMRY_HOST="codex"
    fi
    unset _mmry_self_dir _mmry_self_src _mmry_codex_home _mmry_marker _mmry_marker_host _mmry_marker_home _mmry_cache_home 2>/dev/null || true
fi

# ---------------------------------------------------------------------------------------------
# THE ANSWERS ARE COMPUTED ONCE, NOT ONCE PER QUESTION (#31245 QA round 4).
#
# WHY. Every accessor below used to be written as `[[ "$(mmry_host)" == "codex" ]]`, and
# mmry_host_state_dir was `printf '%s/mmry' "$(mmry_host_config_dir)"`. Command substitution is a
# fork. So a single `$(mmry_host_state_dir)` in hook-guard.sh cost THREE nested forks, and on
# Windows Git Bash a fork measured ~300 ms. Measured end to end, hook-guard.sh went from 205 ms
# to 1026 ms - a five times regression paid by every existing Claude Code customer, for a second
# host they do not have. That is a requirement-4 cost, not a rounding error.
#
# The recompute is keyed on the inputs rather than done once at source time, so a caller that
# changes MMRY_HOST or CODEX_HOME after sourcing still gets a correct answer - which the test
# suite and mmry-setup.sh both rely on. Comparing the key is string work in the current shell:
# no process, no subshell.
_MMRY_HOST_KEY=$'\x01unset'
_MMRY_HOST_V=""; _MMRY_HOST_DIR_V=""; _MMRY_HOST_CLIENT_V=""; _MMRY_HOST_LABEL_V=""

# THE USER'S HOME DIRECTORY, RESOLVED RATHER THAN ASSUMED (#31245, 2026-09-20).
#
# This exists because a single unguarded "${HOME}" took the entire Codex feature down on Windows.
# codex-hook.sh runs under `set -euo pipefail`; with HOME unset, expanding it aborts the hook with
# "HOME: unbound variable", exit 1, and NO output, before a line of our code runs. Codex reports
# that to the customer as "hook exited with code 1" on every single turn.
#
# HOME IS A GIT BASH CONVENTION, NOT A WINDOWS ONE. Windows sets USERPROFILE, and HOMEDRIVE plus
# HOMEPATH. Codex's own terminal app does not set HOME: running `codex --version` inside it prints
# "could not find home directory". Every test this project ever ran was launched from Git Bash,
# which does set it, which is exactly why 836 passing tests never saw this.
#
# Order: HOME when it is genuinely set, because a customer who exports it means it. Then the two
# Windows spellings. Empty when nothing resolves, and every caller must treat empty as "fail open",
# never as a path rooted at "/".
mmry_home() {
    if [[ -n "${HOME:-}" ]]; then
        printf '%s' "${HOME}"
        return 0
    fi
    if [[ -n "${USERPROFILE:-}" ]]; then
        _mmry_norm_path "${USERPROFILE}"
        printf '%s' "$_MMRY_NP"
        return 0
    fi
    if [[ -n "${HOMEDRIVE:-}" && -n "${HOMEPATH:-}" ]]; then
        _mmry_norm_path "${HOMEDRIVE}${HOMEPATH}"
        printf '%s' "$_MMRY_NP"
        return 0
    fi
    # RETURNS 0 EVEN WITH NOTHING TO REPORT, DELIBERATELY. A non-zero return here is fatal to
    # every caller: these scripts run under `set -euo pipefail`, so "$(mmry_home)" inside an
    # assignment would abort the whole hook the moment nothing resolved, which is the exact class
    # of failure this function was added to end. Emptiness is the signal; callers test for it.
    printf ''
    return 0
}

# EVERY HANDLER BENEFITS, NOT JUST THIS FILE. Eight other shipped scripts expand ${HOME} directly
# and do not all source this file's resolver before doing so. Exporting a resolved HOME here, when
# the environment did not provide one, fixes all of them at their existing call sites rather than
# leaving eight more chances to get it wrong. It is only ever set when it was missing, so a
# customer's own HOME is never overridden.
if [[ -z "${HOME:-}" ]]; then
    _mmry_resolved_home="$(mmry_home)" || true
    if [[ -n "$_mmry_resolved_home" ]]; then
        HOME="$_mmry_resolved_home"
        export HOME
    fi
    unset _mmry_resolved_home
fi

_mmry_host_resolve() {
    local key="${MMRY_HOST:-}|${CODEX_HOME:-}|${HOME:-}|${_MMRY_HOST_DIR_FROM_MARKER:-}"
    [[ "$key" == "$_MMRY_HOST_KEY" ]] && return 0
    _MMRY_HOST_KEY="$key"
    case "${MMRY_HOST:-}" in
        codex) _MMRY_HOST_V="codex" ;;
        *)     _MMRY_HOST_V="claude" ;;
    esac
    if [[ "$_MMRY_HOST_V" == "codex" ]]; then
        # The install marker's own location first, when there is one: it is where these files
        # demonstrably are, rather than where a variable says they should be. CODEX_HOME next,
        # because it is Codex's documented override and the only signal available to a copy
        # running from the plugin cache. The default last (#31245 QA round 3).
        if [[ -n "${_MMRY_HOST_DIR_FROM_MARKER:-}" ]]; then
            _MMRY_HOST_DIR_V="${_MMRY_HOST_DIR_FROM_MARKER}"
        else
            _MMRY_HOST_DIR_V="${CODEX_HOME:-${HOME:-$(mmry_home)}/.codex}"
            # A TRAILING SEPARATOR IS NOT PART OF THE DIRECTORY (#31245 QA round 4). A customer
            # who set CODEX_HOME=C:\Users\x\codexhome\ - which is what tab-completion in cmd
            # hands you - produced a credential path of "...\codexhome\/mmry-config.json".
            # Stripped in BOTH spellings, and never down to nothing.
            while [[ "$_MMRY_HOST_DIR_V" == */ || "$_MMRY_HOST_DIR_V" == *\\ ]]; do
                [[ "${#_MMRY_HOST_DIR_V}" -le 1 ]] && break
                _MMRY_HOST_DIR_V="${_MMRY_HOST_DIR_V%[/\\]}"
            done
        fi
        _MMRY_HOST_CLIENT_V="codex"
        _MMRY_HOST_LABEL_V="Codex"
    else
        # HOME first, with no process when it is set (#31893 QA round 2): mmry_home answers HOME then,
        # so this is the same directory, and "$( )" is a fork, a process on Windows, paid by every part
        # of every prompt. mmry_home still resolves a missing HOME.
        _MMRY_HOST_DIR_V="${HOME:-$(mmry_home)}/.claude"
        _MMRY_HOST_CLIENT_V="claude-code"
        _MMRY_HOST_LABEL_V="Claude Code"
    fi
}

# The host this process is serving. "claude" or "codex"; anything else is treated as "claude".
mmry_host() {
    _mmry_host_resolve
    printf '%s' "$_MMRY_HOST_V"
}

# The host's own configuration directory - the one the host itself owns, not one MMRY invents.
#
# Claude Code: ${HOME}/.claude, which is what every caller hard-coded before this file existed.
# Codex:       ${CODEX_HOME} when the host set it, else ${HOME}/.codex. CODEX_HOME is Codex's own
#              documented override (codex exec --ignore-user-config: "auth still uses CODEX_HOME"),
#              so honouring it is how a customer who relocated their Codex home gets MMRY in the
#              place they put it rather than in the place we assumed.
mmry_host_config_dir() {
    _mmry_host_resolve
    printf '%s' "$_MMRY_HOST_DIR_V"
}

# Where session-init.sh copies the handler scripts to, and where hook-guard.sh looks for them.
# This is MMRY's own subdirectory of the host config directory.
mmry_host_state_dir() {
    _mmry_host_resolve
    printf '%s/mmry' "$_MMRY_HOST_DIR_V"
}

# The credential file. mmry-client.sh already discovers ${MMRY_CONFIG_FILE} ahead of any hard-coded
# path, which is why the client needs no edit to serve a second host: the Codex entry point exports
# this value and the client finds it first.
mmry_host_config_file() {
    _mmry_host_resolve
    printf '%s/mmry-config.json' "$_MMRY_HOST_DIR_V"
}

# What this host calls itself when a session is registered with the API. This shows up in the
# customer's own session list, so it has to be the truth rather than a default: a Codex session
# listed as "claude-code" is a session the customer cannot find.
mmry_host_client_name() {
    _mmry_host_resolve
    printf '%s' "$_MMRY_HOST_CLIENT_V"
}

# The product name as a customer reads it, for messages the model relays to them.
mmry_host_label() {
    _mmry_host_resolve
    printf '%s' "$_MMRY_HOST_LABEL_V"
}

# The setup command to tell a customer to run, as a literal string they can copy.
# Home is spelled "~" rather than expanded because this is display text, not a path to execute.
# THE HINT IS DERIVED FROM THE DIRECTORY, NOT GUESSED ALONGSIDE IT (#31245 QA round 4).
#
# This used to print a hardcoded "~/.codex/mmry/setup/mmry-setup.sh". The refusal message that
# carries it prints the REAL config path on the line above, so for the one customer this whole
# feature exists for - the relocated Codex home - the message contradicted itself: "looked for
# D:/work/codexhome/mmry-config.json", then "create it: bash ~/.codex/mmry/setup/mmry-setup.sh",
# a path that does not exist on that machine. Following the instruction produced "No such file or
# directory", and the customer had no way to know the first line was the true one.
#
# Both lines now come from the same resolved directory, so they cannot disagree.
#
# "~" IS STILL USED WHERE IT IS HONEST. When the config dir is exactly the default under $HOME,
# the tilde spelling is the friendlier one and is the literal every existing message carried; the
# Claude string is unchanged byte for byte, which tests/unit/lib-host.bats asserts. Anywhere else
# the absolute path is printed, because that is the one that works when pasted.
# The host's config directory as a customer READS it, which is not always how a shell resolves it.
# Factored out of mmry_host_setup_hint so that every other display string - the credential file,
# the state directory - spells the same directory the same way. Two messages about one directory
# that disagree about its name is the defect mmry_host_setup_hint was written to stop; three
# copies of the tilde logic is how it comes back.
_mmry_host_display_dir() {
    _mmry_host_resolve
    local dir="$_MMRY_HOST_DIR_V"
    if [[ -n "${HOME:-}" && "$dir" == "${HOME}/"* ]]; then
        printf '~/%s' "${dir#"${HOME}/"}"
    else
        printf '%s' "$dir"
    fi
}

mmry_host_setup_hint() {
    printf 'bash %s/mmry/setup/mmry-setup.sh' "$(_mmry_host_display_dir)"
}

# The credential file as a customer READS it, for messages that tell them to edit it.
#
# WHY THIS EXISTS (#31245 QA round 6). userpromptsubmit-foundation.sh told every customer whose
# Foundation load failed to "set foundationReinject to false in ~/.claude/mmry-config.json". On
# Codex that file is the OTHER PRODUCT'S, and on a Codex-only machine it does not exist at all, so
# the one remedy offered for a message arriving on every prompt could not be carried out. The
# Claude spelling is "~/.claude/mmry-config.json" byte for byte, which is what that message has
# always carried.
mmry_host_config_file_ref() {
    printf '%s/mmry-config.json' "$(_mmry_host_display_dir)"
}

# MMRY's own state directory as a customer READS it, for messages that name what was removed.
mmry_host_state_dir_ref() {
    printf '%s/mmry' "$(_mmry_host_display_dir)"
}

# How the model should refer to MMRY's own scripts in text it is asked to act on.
#
# This one is not cosmetic. stop-check.sh tells the model to run
# "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/save-memory.sh", relying on the model expanding a variable
# that exists in ITS environment. Codex does export CLAUDE_PLUGIN_ROOT to hook processes for
# compatibility (codex-rs/hooks/src/engine/discovery.rs line 267), but that is the HOOK's
# environment, not the shell the model runs its own commands in. On Codex the directive therefore
# names an absolute path resolved at hook time, which works in any shell the model reaches for.
mmry_host_script_ref() {
    # Usage: mmry_host_script_ref <script-name.sh>
    local script="$1"
    _mmry_host_resolve
    if [[ "$_MMRY_HOST_V" == "codex" ]]; then
        printf '%s/mmry/hooks-handlers/%s' "$_MMRY_HOST_DIR_V" "$script"
    else
        printf '${CLAUDE_PLUGIN_ROOT}/hooks-handlers/%s' "$script"
    fi
}

# THE FORMATION INSTRUCTION A CUSTOMER CAN ACTUALLY FOLLOW (#31245 QA round 5).
#
# WHY THIS EXISTS. Four handlers that are ALREADY on the Codex surface - say, roster, start and
# join - print remedies naming "/mmry:formation ...". Codex gives plugins no typed slash commands
# at all (see commands-codex/README.md: the manifest names an empty commands directory on purpose,
# and Codex customers reach this feature through skills instead). So twenty of those strings named
# a command the reader cannot type, and every one of them is printed at the exact moment the
# customer is already stuck - a bad recipient id, a session not in a formation, an objective left
# off. An instruction that cannot be followed is worse there than no instruction, because it sends
# the reader to look for a command that does not exist rather than at the thing that is wrong.
#
# This is the same defect that failed #31434: a customer-facing string naming a command that does
# not exist for them, discovered at the moment they are confused.
#
# IT IS DERIVED, NOT SPELLED OUT. The twenty strings could each have been rewritten with a
# host test beside them, and that is exactly how they would drift: the fifth handler to join the
# Codex surface would be written by copying a neighbour, and whichever branch its author forgot is
# the one nobody reads until a customer is stuck. One function means a handler cannot half-do it.
# Same reason, and the same shape, as mmry_host_setup_hint deriving its path from the resolved
# config directory rather than restating it.
#
# THE CODEX FORM IS TRUE FOR EVERY SUBCOMMAND, INCLUDING THE UNDOCUMENTED ONES. session-init.sh
# copies hooks-handlers/*.sh wholesale (line 108), so formation-progress.sh and formation-report.sh
# - named by the roster footer, and not advertised in skills-codex - are on disk at this path on a
# Codex install and do run. The footer therefore stays honest rather than having to be cut.
#
# THE CLAUDE STRING IS UNCHANGED, BYTE FOR BYTE. "/mmry:formation say" is what every one of these
# messages carried before, which is requirement 4, and the handler tests assert the Claude output
# alongside the Codex output so that a handler which "fixes" this by naming no command at all
# fails rather than passes.
#
# ON CODEX, AN OPERATION MMRY'S OWN TOOLS COVER IS NAMED AS THE TOOL, NEVER AS THE SCRIPT (#31743).
# Codex starts the plugin's tool server (codex-mcp.json, server mmry_plugin) outside its sandbox, so
# formation_join, formation_say, formation_roster, formation_leave and formation_progress reach MMRY
# with no Internet access approval, while the script the model runs itself needs one in every
# conversation. The first live Mac CLI run of #31743 (2026-10-10) showed the model running whatever
# script the text in front of it named, getting HTTP 000 from the sandbox, and only then finding
# the tool. So the derived remedy names the tool. Everything without a tool (list, claim, and the
# lead reporting progress FOR another member, which the tool does not take) keeps the runnable
# script. See _mmry_host_formation_tool and mmry_host_tool_ref below. #31789 added the lead's
# operations, start, assign, report and debrief, to the tools.
#
# Usage: mmry_host_formation_ref <subcommand> [argument ...]
#   mmry_host_formation_ref join 12     -> claude: /mmry:formation join 12
#                                       -> codex:  the mmry_plugin formation_join tool with formation_id 12
#   mmry_host_formation_ref list        -> claude: /mmry:formation list
#                                       -> codex:  bash <dir>/mmry/hooks-handlers/formation-list.sh
mmry_host_formation_ref() {
    local sub="$1"
    shift
    _mmry_host_resolve
    local rest=""
    (( $# > 0 )) && rest=" $*"
    if [[ "$_MMRY_HOST_V" == "codex" ]]; then
        _mmry_host_formation_tool "$sub" "$@" && return 0
        printf 'bash %s/mmry/hooks-handlers/formation-%s.sh%s' "$_MMRY_HOST_DIR_V" "$sub" "$rest"
    else
        printf '/mmry:formation %s%s' "$sub" "$rest"
    fi
}

# HOW A CODEX MESSAGE NAMES ONE OF MMRY'S OWN TOOLS (#31743).
#
# One spelling, so every message reads the same and the tests can find it: "the mmry_plugin <tool>
# tool". The server name is part of it on purpose. A Codex customer may also have the MMRY connector,
# whose mmry_formation_* tools enrol a different identity (the skill's warning), so a bare
# "formation_join" is not specific enough to send the model to the right one.
#
# Codex only; on any other host this prints nothing and returns 1, because Claude Code has no tool
# server here and its messages keep naming slash commands and scripts, byte for byte.
#
# Usage: mmry_host_tool_ref <tool> [phrase appended after it]
mmry_host_tool_ref() {
    local tool="$1"
    shift
    _mmry_host_resolve
    [[ "$_MMRY_HOST_V" == "codex" ]] || return 1
    case "$tool" in
        memory_save|memory_search|memory_retire|memory_load) ;;
        formation_join|formation_say|formation_progress|formation_roster|formation_leave) ;;
        # #31410: the status view, with each member's name beside its member id.
        formation_status) ;;
        # #31789: the lead's operations.
        formation_start|formation_assign|formation_report|formation_debrief) ;;
        # #32010: a Team's seat at a Coordination Formation. The tools themselves are #32011's.
        formation_seat|formation_unseat) ;;
        # #32270: removing a member whose session has dropped.
        formation_remove) ;;
        # #33849: the work queue.
        formation_queue_add|formation_queue_list|formation_queue_take|formation_queue_decline) ;;
        # #34680: the lead withdraws a piece, or marks it done.
        formation_queue_withdraw|formation_queue_done) ;;
        # #34433: work waiting on the person.
        formation_wait|formation_wait_clear) ;;
        # #34432: the Formation's idle limit.
        formation_idle_limit) ;;
        # #34089: the Formation's progress limit.
        formation_progress_limit) ;;
        # #36175: the Formation's waiting limit.
        formation_waiting_limit) ;;
        # #34465: the hold on helper agents, and the lead's hold on a member.
        formation_hold|formation_resume|formation_stop_agents|formation_hold_member) ;;
        # #36031: a member's areas.
        formation_claim|formation_release|formation_claims) ;;
        *) return 1 ;;
    esac
    printf 'the mmry_plugin %s tool%s' "$tool" "${1:+ $1}"
}

# The tool form of a formation subcommand on Codex, or return 1 when no tool covers it.
# Arguments are the ones the caller would have put after the script, rewritten as the tool's own
# argument names, because "formation_say \"...\" <id>" is not how a tool is called.
_mmry_host_formation_tool() {
    local sub="$1"
    shift
    case "$sub" in
        join)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_join
            elif [[ "$1" =~ ^[0-9]+$ ]]; then
                mmry_host_tool_ref formation_join "with formation_id $1"
            else
                mmry_host_tool_ref formation_join "with the formation's id"
            fi
            ;;
        leave)  mmry_host_tool_ref formation_leave ;;
        # #32010: so that no Codex message shows a slash command or a script that is not there.
        seat)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_seat
            elif [[ "$1" =~ ^[0-9]+$ ]]; then
                mmry_host_tool_ref formation_seat "with formation_id $1"
            else
                mmry_host_tool_ref formation_seat "with the Coordination Formation's id"
            fi
            ;;
        unseat) mmry_host_tool_ref formation_unseat ;;
        # #34432: the Formation's idle limit.
        idle-limit) mmry_host_tool_ref formation_idle_limit ;;
        # #34089: the Formation's progress limit.
        progress-limit) mmry_host_tool_ref formation_progress_limit ;;
        # #36175: the Formation's waiting limit.
        waiting-limit) mmry_host_tool_ref formation_waiting_limit ;;
        # #34465: hold (this conversation's helpers, or with a member id the lead's hold), resume, stop-agents.
        hold)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_hold
            elif [[ "$1" == "lift" ]]; then
                mmry_host_tool_ref formation_hold_member "with member_id (from the roster) and lift true"
            else
                mmry_host_tool_ref formation_hold_member "with member_id (from the roster)"
            fi
            ;;
        resume) mmry_host_tool_ref formation_resume ;;
        stop-agents) mmry_host_tool_ref formation_stop_agents ;;
        # #36031. formation-claim.sh passes its usage as one string ("--list", "--release <id>",
        # "\"src/Billing\"", "\"<path>\" \"<repository>\""), so the words are read, not counted. A
        # Coordination Formation's areas have no tool, so a pointer carrying --coordination keeps
        # the script, exactly as before.
        claim)
            if [[ "$*" == *"--coordination"* ]]; then
                return 1
            fi
            case "${1:-}" in
                "")          mmry_host_tool_ref formation_claim ;;
                --list*)     mmry_host_tool_ref formation_claims ;;
                --release*)  mmry_host_tool_ref formation_release "with claim_id" ;;
                *'" "'*)     mmry_host_tool_ref formation_claim "with area and repository" ;;
                *)           mmry_host_tool_ref formation_claim "with area" ;;
            esac
            ;;
        roster) mmry_host_tool_ref formation_roster ;;
        status) mmry_host_tool_ref formation_status ;;
        # #31789: the lead's operations are tools too. The example a usage line carries survives,
        # named by the tool's own argument, so the model is told what to pass as well as what to call.
        start)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_start
            else
                mmry_host_tool_ref formation_start "with objective $*"
            fi
            ;;
        assign)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_assign
            elif [[ "$*" == *"--name"* ]]; then
                # #31410: renaming, which needs no member_id when it is this conversation's own.
                mmry_host_tool_ref formation_assign "with name (and member_id to rename somebody else)"
            else
                mmry_host_tool_ref formation_assign "with member_id (from the roster) and assignment"
            fi
            ;;
        report)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_report
            elif [[ "$1" =~ ^[0-9]+$ ]]; then
                mmry_host_tool_ref formation_report "with formation_id $1"
            else
                mmry_host_tool_ref formation_report "with formation_id set to the formation's id"
            fi
            ;;
        debrief)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_debrief
            else
                mmry_host_tool_ref formation_debrief "with summary $*"
            fi
            ;;
        # #32270. formation-remove.sh passes its usage as one string, "<memberId> <formationId>"
        # when it means both, so the words are counted rather than the arguments.
        remove)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_remove
            elif [[ "$*" == *" "* ]]; then
                mmry_host_tool_ref formation_remove "with member_id (from the roster) and formation_id"
            else
                mmry_host_tool_ref formation_remove "with member_id (from the roster)"
            fi
            ;;
        # #33849. "queue <verb> [piece id]": the verb names the tool, a piece id becomes piece_id.
        queue)
            case "${1:-}" in
                add)  mmry_host_tool_ref formation_queue_add "with description (and host, codex or claude-code)" ;;
                list) mmry_host_tool_ref formation_queue_list ;;
                take|decline|withdraw|done)
                    if [[ "${2:-}" =~ ^[0-9]+$ ]]; then
                        mmry_host_tool_ref "formation_queue_$1" "with piece_id $2"
                    else
                        mmry_host_tool_ref "formation_queue_$1" "with piece_id"
                    fi
                    ;;
                *) return 1 ;;
            esac
            ;;
        # #34433: the wait's own tools, named by their own arguments.
        wait)
            if [[ "${1:-}" == clear* ]]; then
                mmry_host_tool_ref formation_wait_clear "with wait_id"
            else
                mmry_host_tool_ref formation_wait "with need"
            fi
            ;;
        say)
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_say
            else
                mmry_host_tool_ref formation_say "(message, plus to_member_id for one member)"
            fi
            ;;
        progress)
            # The tool reports for THIS conversation only. A first argument that is a member id is
            # the lead reporting for somebody else, which only the script does.
            if (( $# == 0 )); then
                mmry_host_tool_ref formation_progress
            elif [[ "$1" =~ ^[0-9]+$ || "$1" == "<memberId>"* ]]; then
                return 1
            else
                mmry_host_tool_ref formation_progress "with state Accepted, Done, Blocked, Abandoned or Free, and an optional note"
            fi
            ;;
        *) return 1 ;;
    esac
}

# WHAT A CODEX LEAD IS TOLD ABOUT HEARING ITS MEMBERS (#31789).
#
# Codex cannot wake an idle conversation. Established from openai/codex at rust-v0.160.0, not
# assumed: a hook's output reaches the model only at a turn boundary (async hook results are
# drained before a user prompt or after a sampling step, core/src/hook_runtime.rs
# drain_async_hook_results, called from core/src/session/turn.rs); a notification from an MCP
# server is only logged (rmcp-client/src/logging_client_handler.rs); MCP event streams are for
# Codex's hosted apps only and go to the client, not to a turn
# (app-server/src/request_processors/mcp_event_stream.rs); and the paths that do start a turn on
# an idle thread, mail between Codex's own agents and its durable sleep, are internal to the Codex
# process (core/src/session/handlers.rs inter_agent_communication, core/src/tasks/mod.rs). So a
# lead on Codex hears its members only when it next acts, and a lead has to be listening all the
# time or it needs constant attention (Eric Barone, 2026-10-07). The confirmation of starting a
# formation, and of assigning work in one, says so plainly, says what to do instead, and
# recommends that a Claude Code session lead. docs/evidence/31789/README.md has the evidence.
#
# BOTH LINES OPEN "Tell the customer this in your reply" (#31789 QA round 2). Unlabelled, the
# assign line read as a note to the model: on Mac and on Windows the lead's reply to the customer
# kept the confirmation and dropped the next-action line. The assign line now carries a sentence
# the model can say as it stands. The skill says the same from the other side.
#
# Codex only. On any other host this prints nothing and returns 1, because a Claude Code lead is
# woken by its members' messages and its confirmations are unchanged, byte for byte.
#
# Usage: mmry_host_lead_notice start|assign
mmry_host_lead_notice() {
    _mmry_host_resolve
    [[ "$_MMRY_HOST_V" == "codex" ]] || return 1
    case "$1" in
        start)
            # The recommendation names the other product on purpose: it is the remedy (R0).
            local rec
            rec="Codex is fine for joining a formation, but we recommend it does not lead one: start the formation from a Claude Code session, which hears its members while idle, and join it from here."
            printf '%s\n' "Tell the customer this in your reply when you give them the id. Codex cannot wake an idle conversation, so a lead on Codex hears its members only on its next action: their messages and reports arrive with this conversation's next tool call or the customer's next message, never while it sits idle. ${rec} If this conversation does lead, check in while the work runs: call $(mmry_host_tool_ref formation_roster), which shows each member's state and delivers anything waiting, or ask the customer to send a message here."
            ;;
        assign)
            printf '%s\n' "Tell the customer this in your reply, every time you assign work, in words like these: \"Their report reaches me only when you next send a message here, not while this conversation sits idle, so check in with me once they have had time to work.\" Members' replies and reports reach you only on your next action; to check in yourself, call $(mmry_host_tool_ref formation_roster)."
            ;;
        *) return 1 ;;
    esac
}

# EVERY OTHER COMMAND MMRY NAMES TO A CUSTOMER, DERIVED FROM ONE TABLE (#31245 QA round 6).
#
# WHY THIS EXISTS, AND WHY IT IS NOT FOUR MORE HOST TESTS. mmry_host_formation_ref above fixed
# twenty strings in four handlers, and QA round 5 then found four MORE customer-reachable strings
# naming "/mmry:..." that it did not cover: the Foundation re-injection failure notice on a
# CONFIGURED Codex install (both of its branches), the client's two credential messages, and the
# group chooser in visibility.sh. Round 4 had already fixed one branch of the first of those and
# left its sibling three lines below it.
#
# That is the whole pattern of this task: a literal gets fixed where somebody looked, and the one
# beside it ships. So this function does not take a host test, it takes a COMMAND NAME, and the
# single table below is the only place in the plugin that knows what a command is called on each
# host. tests/structural/codex-customer-strings.bats sweeps the entire installed file set and
# fails on any emitting line that spells a command out by hand instead of asking here.
#
# THE TABLE IS THE COMMANDS DIRECTORY. Every file in mmry/commands/ is a slash command a customer
# can type on Claude Code, and every one of them is listed here with the script that does the same
# job on Codex - which is how the Codex skill already tells customers to drive MMRY. A command
# with no Codex equivalent is NOT given a plausible-looking one; see the refusal below.
#
# WHY "load-memories" MAPS TO session-start.sh. commands/load-memories.md's own instruction is
# "run the plugin's session-start bash script directly", so the Codex form is not an invention,
# it is the same script the slash command runs (#31245 QA round 6, item 2).
#
# THE CLAUDE STRING IS THE LITERAL IT ALWAYS WAS, byte for byte, which is requirement 4.
#
# ON CODEX, SAVE, SEARCH AND LOAD-MEMORIES ARE TOOLS, NOT SCRIPTS (#31743). MMRY's tool server
# covers all three (memory_save, memory_search, memory_load) with no Internet access approval, and
# a message naming the script is what sent the model to the sandboxed script first in the live Mac
# CLI run. So they are answered by _mmry_host_command_tool and are deliberately absent from the
# script table, where a later edit could otherwise hand the script back.
#
# Usage: mmry_host_command_ref <command> [argument ...]
#   mmry_host_command_ref setup            -> claude: /mmry:setup
#                                          -> codex:  bash <dir>/mmry/setup/mmry-setup.sh
#   mmry_host_command_ref visibility group -> claude: /mmry:visibility group
#                                          -> codex:  bash <dir>/mmry/hooks-handlers/visibility.sh group
#   mmry_host_command_ref load-memories    -> claude: /mmry:load-memories
#                                          -> codex:  the mmry_plugin memory_load tool
_mmry_host_command_tool() {
    # The Codex tool for a command, or nothing.
    case "$1" in
        save)           printf 'memory_save' ;;
        search)         printf 'memory_search' ;;
        load-memories)  printf 'memory_load' ;;
        *)              printf '' ;;
    esac
}

_mmry_host_command_script() {
    # The Codex script for a command, relative to <config-dir>/mmry/. Empty means there is none.
    case "$1" in
        setup)          printf 'setup/mmry-setup.sh' ;;
        uninstall)      printf 'setup/uninstall.sh' ;;
        visibility)     printf 'hooks-handlers/visibility.sh' ;;
        feedback)       printf 'hooks-handlers/submit-feedback.sh' ;;
        # #31411's status command. session-init.sh copies every handler, so it is on disk on Codex.
        foundation-status) printf 'hooks-handlers/foundation-status.sh' ;;
        *)              printf '' ;;
    esac
}

# A COMMAND WITH NO CODEX EQUIVALENT IS REFUSED, NOT GUESSED (#31245 QA round 6).
#
# "help" is the one that matters: /mmry:help renders a page of typed commands, and there is no
# script that does that on Codex because there is nothing to type. Returning a plausible-looking
# path for it would put a command in front of a customer that does not exist - which is the exact
# defect this whole function exists to stop, reintroduced by the machinery meant to prevent it.
#
# So this returns 1 and prints NOTHING, and the caller must say something true in prose instead.
# session-start.sh already does exactly that for help and feedback. The sweep test asserts the
# refusal, so a future caller that pipes this into a message gets an empty string and a red test
# rather than a quiet half-sentence.
mmry_host_command_ref() {
    local cmd="$1"
    shift
    _mmry_host_resolve
    local rest=""
    (( $# > 0 )) && rest=" $*"
    if [[ "$_MMRY_HOST_V" == "codex" ]]; then
        local script tool
        tool="$(_mmry_host_command_tool "$cmd")"
        if [[ -n "$tool" ]]; then
            mmry_host_tool_ref "$tool"
            return 0
        fi
        script="$(_mmry_host_command_script "$cmd")"
        [[ -n "$script" ]] || return 1
        printf 'bash %s/mmry/%s%s' "$_MMRY_HOST_DIR_V" "$script" "$rest"
    else
        printf '/mmry:%s%s' "$cmd" "$rest"
    fi
}

# THE REMEDY FOR "THE PLUGIN FILES THEMSELVES ARE NOT WHERE I LOOKED" (#31245, after round 6).
#
# One caller: session-init.sh, on the branch it takes when it cannot find the plugin root. That
# line printed mmry_host_setup_hint, and the hint was wrong on BOTH hosts, in opposite directions.
#
# ON CLAUDE CODE IT BROKE REQUIREMENT 4. develop printed "Run /mmry:setup" here. The hint prints
# "bash ~/.claude/mmry/setup/mmry-setup.sh". Every OTHER caller of the hint was already printing
# that literal on develop, so the hint is the right derivation for them and the wrong one for this
# line. It is the only error branch in that file, and it is the one branch the byte-identity
# evidence gathered for requirement 4 never exercised, which is how it survived five rounds.
#
# ON CODEX IT NAMED A FILE THAT NEED NOT EXIST. This message is printed at the moment session-init
# has failed to find the plugin root, which is the moment BEFORE it copies setup/*.sh into the host
# directory. On a first install "<dir>/mmry/setup/mmry-setup.sh" is precisely the path that is
# missing on the run where this message is seen. That is the same defect rounds 3 to 6 kept
# finding, a remedy the reader cannot carry out handed to them while they are already stuck, with
# a path substituted for the slash command.
#
# WHAT IS ACTUALLY TRUE ON EACH HOST. On Claude Code /mmry:setup is registered by the plugin
# itself and does not depend on that copy having happened, so the develop literal is also the
# correct advice. On Codex there are no typed commands at all and the copy has not happened, so
# the only thing that repairs this state is reinstalling the plugin through Codex. That is the
# same command docs/codex.md gives for a first install, and codex-docs-and-eol.bats pins the two
# together so they cannot drift.
mmry_host_plugin_recovery_ref() {
    _mmry_host_resolve
    if [[ "$_MMRY_HOST_V" == "codex" ]]; then
        printf 'codex plugin add mmry@mmry-plugin'
    else
        printf '/mmry:setup'
    fi
}

# ---------------------------------------------------------------------------------------------
# POINT THE CLIENT AT THE RIGHT CREDENTIAL, ONCE, AT SOURCE TIME.
#
# mmry-client.sh discovers its config as ${MMRY_CONFIG_FILE}, then ${CLAUDE_PLUGIN_ROOT}, then
# ${HOME}/.claude/mmry-config.json. Only the first of those can be right on a second host, and
# mmry-client.sh is not ours to change in this task. Setting it here means every consumer of the
# client - which is nearly every handler, through lib-jq.sh - resolves the correct credential
# without a single edit to the client.
#
# ON CLAUDE CODE THIS DOES NOTHING. mmry_host() is "claude", the branch is not taken, and the
# client's existing discovery order runs exactly as it always has.
_mmry_host_resolve
if [[ -z "${MMRY_CONFIG_FILE:-}" ]] && [[ "$_MMRY_HOST_V" == "codex" ]]; then
    export MMRY_CONFIG_FILE="${_MMRY_HOST_DIR_V}/mmry-config.json"
fi

# ---------------------------------------------------------------------------------------------
# AND WHEN THAT FILE IS NOT THERE, REFUSE - DO NOT LET THE CLIENT WALK ON TO THE CLAUDE FILE.
#
# Setting MMRY_CONFIG_FILE is only half an answer, and the missing half is what a sentinel found
# in QA round 2. mmry-client.sh's discovery is:
#
#     if   [[ -n "$MMRY_CONFIG_FILE" && -f "$MMRY_CONFIG_FILE" ]]   # ours, on Codex
#     elif [[ -n "$CLAUDE_PLUGIN_ROOT" && -f ".../mmry-config.json" ]]
#     elif [[ -f "${HOME}/.claude/mmry-config.json" ]]              # THE OTHER PRODUCT'S ACCOUNT
#
# The first branch tests that the file EXISTS. On a Codex install that has not been set up - or
# whose credential was moved, renamed or removed - that test is false and the chain walks on to
# the third branch, which is the Claude account. Reproduced with a sentinel key on 2026-09-16:
# the Codex copy loaded ${HOME}/.claude/mmry-config.json and would have saved this customer's
# Codex memories into whatever account that file names.
#
# mmry-client.sh cannot be edited in this task, so the refusal has to happen before it is asked
# the question. Every path that resolves a credential reaches mmry_load_config, every path that
# reaches mmry_load_config sources mmry-client.sh, and mmry-client.sh sources lib-jq.sh as its
# first executable line, which sources this file. So this function is called from there, at the
# one point every credential-resolving path in the plugin passes through.
#
# IT IS LOUD, AND IT IS NOT A CRASH. It names the host, names the file it looked for, and names
# the command that creates it. A hook that refuses this way exits 1 with a sentence on stderr,
# which Codex reports without blocking the session - unlike silently borrowing another account,
# which nothing anywhere reports.
#
# ON CLAUDE CODE IT IS A NO-OP: the host is "claude" and the function returns 0 before looking at
# anything, so the existing discovery order runs exactly as it always has.

# A PATH THE MODEL'S OWN SHELL CAN OPEN (#31245, 2026-09-20).
#
# The session-start message ends "Read them now: <path>", and the path it named was a POSIX one
# like /tmp/mmry-memories.md because that is what the handler's shell uses. On Claude Code that is
# correct: the model has a Bash tool and opens it happily.
#
# On Codex for Windows it is useless. The model's shell there is PowerShell, which cannot resolve
# /tmp at all, so the single instruction attached to every memory load named a file the reader
# could not open. Observed in a live session: "MMRY AI loaded 12 memories. Read them now:
# /tmp/mmry-memories.md".
#
# cygpath is the authority on the mapping and ships with the same Git for Windows that provides
# the bash these handlers run in, so it is present wherever this branch is reachable. When it is
# absent, or the host is not Codex, the path is returned untouched: a POSIX path is right on Linux
# and macOS, and right on Claude Code everywhere.
mmry_host_path_for_model() {
    local p="$1"
    _mmry_host_resolve
    if [[ "$_MMRY_HOST_V" == "codex" ]] && command -v cygpath >/dev/null 2>&1; then
        cygpath -w "$p" 2>/dev/null || printf '%s' "$p"
        return 0
    fi
    printf '%s' "$p"
}

# WHICH SESSION AM I (#31245, 2026-09-21).
#
# The formation handlers are run BY THE MODEL, in the model's own shell, not as hooks. They need
# the session id to know which member of a formation they are. Twelve of them resolved it as
# ${CLAUDE_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}} and neither of those exists on Codex, so every
# one of them refused with "No session id is available, so there is nothing to enrol." A customer's
# assistant could not join a formation through the plugin at all, which is why it reached for the
# connector instead, and why unsolicited delivery could never work: the connector registers the
# member under its own identity while the hook polls for the id Codex gave the session.
#
# Codex DOES provide one. Measured by printing the environment from inside a live session's own
# shell: CODEX_SESSION_ID and CODEX_THREAD_ID are both present and equal, alongside CODEX_HOME and
# CODEX_VERSION. So this is the platform's own answer rather than a workaround, and it needs no
# file on disk and no guess about which session is current when two are open at once.
#
# Order matters. The Claude Code variables come first so that host's behaviour is untouched, and
# CODEX_SESSION_ID is consulted only when they are absent.
# THE HOST DECIDES WHICH VARIABLE IS AUTHORITATIVE, NOT THE ORDER THEY HAPPEN TO BE SET IN.
#
# This first shipped as "Claude variables, then CODEX_SESSION_ID", and my own delivery test caught
# it within the hour. A Codex session launched from a shell that already had CLAUDE_CODE_SESSION_ID
# exported INHERITED it, so the handler answered with the launching session's identity instead of
# its own and refused with "This session already belongs to an active formation" - which was true
# of the other session, not of itself. Any Codex session started from inside another assistant's
# shell would have done the same, and two sessions silently sharing one identity is worse than a
# handler that refuses outright.
#
# So on Codex, CODEX_SESSION_ID wins: it is the platform's own answer about the session actually
# running, and it cannot be inherited from somewhere else. The Claude variables remain the answer
# everywhere else, byte for byte as before.
mmry_session_id() {
    _mmry_host_resolve
    if [[ "$_MMRY_HOST_V" == "codex" && -n "${CODEX_SESSION_ID:-}" ]]; then
        printf '%s' "${CODEX_SESSION_ID}"
    elif [[ -n "${CLAUDE_SESSION_ID:-}" ]]; then
        printf '%s' "${CLAUDE_SESSION_ID}"
    elif [[ -n "${CLAUDE_CODE_SESSION_ID:-}" ]]; then
        printf '%s' "${CLAUDE_CODE_SESSION_ID}"
    elif [[ -n "${CODEX_SESSION_ID:-}" ]]; then
        printf '%s' "${CODEX_SESSION_ID}"
    else
        printf ''
    fi
    return 0
}

# WHAT THE ASSISTANT MUST ASK CODEX FOR WHEN ITS SANDBOX BLOCKS MMRY (#31245 A', Mac live run
# 2026-10-04). In the Codex desktop app's default sandbox a command the assistant runs has no
# network and cannot write under the Codex home, so every save, search, join and setup failed with
# nothing to say what to do. Codex lets the assistant ask the customer for exactly that access for
# the conversation (the request_permissions tool: network enabled, plus absolute paths to write,
# codex-rs core/src/tools/handlers/shell_spec.rs), so this prints the request to make. Defined here
# because both the client and setup source this file and must not ask for different things.
# $1, when given, is one more path that needs write access (setup's credential file).
mmry_host_codex_access_hint() {
    local dir extra=""
    dir="$(mmry_host_path_for_model "$(mmry_host_state_dir)")"
    dir="${dir//\\/\\\\}"
    if [[ -n "${1:-}" ]]; then
        extra="$(mmry_host_path_for_model "$1")"
        extra=", \"${extra//\\/\\\\}\""
    fi
    echo "MMRY AI could not be reached from here. In Codex this usually means the sandbox has no"
    # #31743: an operation MMRY's own tools cover should never have been run as a script, and the
    # tool needs no access. Said FIRST, so the model reaches for the tool rather than the request.
    # Not for setup ($1 given), which has no tool.
    if [[ -z "${1:-}" ]]; then
        echo "network access. If this was a save, search, retire or reload, a memory's Perspectives, or a"
        echo "formation start, join, say, assign, queued work, progress report, roster, status, holding,"
        echo "resuming or stopping helper agents, the lead's hold on a member, report, debrief, remove a"
        echo "member or leave, do not ask for access: call the matching mmry_plugin tool instead (memory_save,"
        echo "memory_search, memory_retire, memory_load, memory_perspectives,"
        echo "formation_start, formation_join, formation_say, formation_assign, formation_progress,"
        echo "formation_roster, formation_status, formation_report, formation_debrief, formation_remove,"
        echo "formation_queue_add, formation_queue_list, formation_queue_take, formation_queue_decline,"
        echo "formation_queue_withdraw, formation_queue_done,"
        # #34433: tool names only, as 34680 added its own; the category words above are unchanged.
        echo "formation_wait, formation_wait_clear,"
        echo "formation_idle_limit, formation_progress_limit, formation_waiting_limit, formation_hold, formation_resume,"
        echo "formation_stop_agents, formation_hold_member, formation_seat, formation_unseat,"
        # #36031: tool names only, as 34433 did; a claim, release or list of areas is a tool too.
        echo "formation_claim, formation_release, formation_claims,"
        echo "formation_leave), which needs"
        echo "none. For anything else, call request_permissions with"
    else
        echo "network access. Assistant: call request_permissions with"
    fi
    echo "  {\"permissions\": {\"network\": {\"enabled\": true}, \"file_system\": {\"write\": [\"${dir}\"${extra}]}}}"
    echo "approved for this conversation, then run the same command again. If the customer declines,"
    echo "tell them, and that they can run it in a terminal instead."
}

mmry_host_credential_present() {
    _mmry_host_resolve
    [[ -f "${_MMRY_HOST_DIR_V}/mmry-config.json" ]]
}

# Return 0 to proceed, 1 to refuse. MMRY_ALLOW_NO_CREDENTIAL=1 is the documented opt-out for the
# one program that legitimately runs before a credential exists: mmry-setup.sh, which creates it.
mmry_host_assert_own_credential() {
    _mmry_host_resolve
    [[ "$_MMRY_HOST_V" == "codex" ]] || return 0
    [[ "${MMRY_ALLOW_NO_CREDENTIAL:-}" != "1" ]] || return 0
    [[ -n "${MMRY_CONFIG_FILE:-}" && -f "${MMRY_CONFIG_FILE}" ]] && return 0
    # A credential supplied through the environment is a credential. mmry_load_config only fills
    # values that are EMPTY, so a key set here cannot be replaced by one read from a file, and the
    # leak this function exists to stop cannot happen. The URL is pinned to the same default the
    # client applies, so that nothing at all is taken from the other product's file.
    if [[ -n "${MMRY_API_KEY:-}" ]]; then
        export MMRY_API_URL="${MMRY_API_URL:-https://mmryai.com}"
        return 0
    fi
    {
        printf 'MMRY AI: no %s credential was found, and MMRY will not fall back to another product'"'"'s account.
' "$(mmry_host_label)"
        printf '  looked for: %s
' "${MMRY_CONFIG_FILE:-$(mmry_host_config_file)}"
        printf '  create it:  %s
' "$(mmry_host_setup_hint)"
    } >&2
    return 1
}
