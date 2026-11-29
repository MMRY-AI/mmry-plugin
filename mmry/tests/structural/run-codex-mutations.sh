#!/usr/bin/env bash
# run-codex-mutations.sh — prove that the #31245 assertions can refuse.
#
# A count of passing checks is not evidence. This applies one deliberate break at a time, runs the
# test file that is supposed to notice, and records whether it did. A mutation that leaves the
# suite green has found a check that cannot fail, which is the recurring defect on this project.
#
# Usage: bash tests/structural/run-codex-mutations.sh
# Requires a clean working tree: each mutation is reverted with `git checkout -- <file>`.
#
# This is a developer tool, not part of the suite. It is committed so the claim "every assertion
# was seen to refuse" is reproducible by whoever reviews it rather than taken on trust. The runs it
# has been put through are recorded in CODEX-MUTATIONS.md beside this file.
#
# ---------------------------------------------------------------------------------------------
# WHAT WENT WRONG WITH THE FIRST VERSION, AND WHY THIS ONE IS SHAPED THIS WAY (#31245 QA round 2)
#
# Three people ran it and got three different answers: 37 refused / 0 survived, 25 / 0, and
# 15 refused / 5 "survived" - where re-running those five ONE AT A TIME reproduced every one of
# them as REFUSED. The harness was telling a reviewer that a working assertion cannot fail, which
# is worse than telling them nothing. Four causes, all fixed here:
#
#   1. AN EXPERIMENT THAT COULD NOT BE PERFORMED WAS COUNTED AS A SURVIVING MUTANT. "NOT APPLIED"
#      incremented the same counter the summary printed as "survived". A harness fault and a dead
#      assertion are opposite findings and they were reported as the same number. They are now
#      three separate counters, and the summary refuses to collapse them.
#   2. THE INTERPRETER WAS UNPINNED. `python` on the machine this was written on is 2.7.2, while
#      `python3` is 3.12. Two reviewers ran two different languages. It now resolves an explicit
#      Python 3 and stops with a message if it cannot find one, instead of silently producing
#      "NOT APPLIED" for everything.
#   3. ANY PYTHON FAILURE LOOKED LIKE A MISSING PATTERN. Exit 3 means "the pattern is not in the
#      file"; every other non-zero exit means the experiment did not run at all. They were
#      conflated and the interpreter's own error message was discarded. Both are reported now.
#   4. LINE ENDINGS. .gitattributes pins LF for *.sh only. On a machine with core.autocrlf=true the
#      .json, .md and .bats files in the working tree are CRLF, and every mutation whose pattern
#      spans a newline silently failed to match. Demonstrated on one commit: the stop-check
#      mutations apply against an LF tree and report "MUTATION DID NOT APPLY" against a CRLF one.
#      The file is normalised to LF for matching and written back in its original form, so a
#      mutation now means the same thing on every machine.
#
# It also restores the file from an EXIT trap. A run killed by an impatient timeout used to leave a
# mutation applied in the working tree, which is how the next run starts from a state nobody chose.
# And it prints [i/N], so a truncated run is visibly truncated rather than looking like a smaller
# suite that passed.
# ---------------------------------------------------------------------------------------------

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
PLUGIN="$REPO_ROOT/mmry"
TESTS="$PLUGIN/tests"
BATS="${MMRY_BATS_BIN:-$TESTS/libs/bats-core/bin/bats}"

cd "$REPO_ROOT" || exit 1

# Work folder (#33618), for the interpreter's error file: made inside an existing TMPDIR by a checked
# mktemp, never in a fallback /tmp, before anything is mutated, and removed only through
# mmry_work_dir_remove, which refuses anything it did not make.
# shellcheck source=../helpers/work-dir.bash
. "$TESTS/helpers/work-dir.bash" || { echo "REFUSED TO START: tests/helpers/work-dir.bash is missing" >&2; exit 1; }
mmry_work_dir_new codex-mut || exit 1
WORK="$MMRY_WORK_DIR"
# Removed on every exit from here, including the refusals below (no Python 3, a dirty tree); the
# trap set before the first mutation replaces this one and also restores the mutated file.
trap 'mmry_work_dir_remove "$WORK"' EXIT

# ---- Pin the interpreter, BY BEHAVIOUR AND NOT BY NAME. ---------------------------------------
#
# Three traps live in this six-line problem, and this harness fell into all of them:
#
#   `python`  on this machine is 2.7.2, a different language from the one these fragments are
#             written in.
#   `python3` on this machine is the Windows Store app execution alias in
#             %LOCALAPPDATA%/Microsoft/WindowsApps. It answers `-c` and reports version 3.12, so a
#             version probe passes - and then it IGNORES the `-` that means "read the program from
#             stdin" and runs argv[1] instead. argv[1] here is a .sh file, so it read the shebang
#             and tried to launch bash: "A shebang 'bash' was found ... treated as an arbitrary
#             command", exit 127, on all 50 experiments.
#   A launcher that forwards to a real interpreter reports the real one in sys.executable, which is
#             the path that actually works.
#
# So: find a candidate, ask it where the real interpreter is, and then PROVE the stdin form works
# by running it, before trusting it with fifty file edits. A harness that cannot verify its own
# tool has no business reporting on anyone else's.
PYBIN=""
_probe_stdin_form() {
    # Echoes nothing; returns 0 only if "$1" runs a program from stdin AND sees argv[1].
    printf 'import sys
sys.exit(0 if len(sys.argv) > 1 and sys.version_info[0] >= 3 else 1)
'         | "$1" - probe-argument >/dev/null 2>&1
}
for candidate in python3 python py; do
    command -v "$candidate" >/dev/null 2>&1 || continue
    _real="$("$candidate" -c 'import sys; print(sys.executable)' 2>/dev/null)" || continue
    [[ -n "$_real" && -f "$_real" ]] || continue
    if _probe_stdin_form "$_real"; then
        PYBIN="$_real"
        break
    fi
done
if [[ -z "$PYBIN" ]]; then
    echo "REFUSING: no usable Python 3 found." >&2
    echo "Tried python3, python and py. A candidate has to be Python 3 AND has to run a program" >&2
    echo "from stdin with arguments - the Windows Store alias named 'python3' does neither, while" >&2
    echo "reporting version 3.12, which is how 50 experiments came back as exit 127." >&2
    exit 1
fi
echo "interpreter: $PYBIN  $("$PYBIN" -c 'import sys; print(sys.version.split()[0])')"

if [[ -n "$(git status --porcelain -- mmry docs)" ]]; then
    echo "REFUSING: the working tree under mmry/ or docs/ is dirty. Commit or stash first, because" >&2
    echo "each mutation is undone with 'git checkout -- <file>' and would discard your edits." >&2
    exit 1
fi

REFUSED=0
SURVIVED=0
ERRORS=0
RUN=0
SKIPPED=0
# Counted from this file rather than typed in: a hand-maintained total drifted every time an
# experiment was added or retired, and "ran 99 of 99" then meant nothing.
TOTAL="$(grep -c '^mutate ' "${BASH_SOURCE[0]}")"
SURVIVOR_LIST=""
ERROR_LIST=""
CURRENT_FILE=""

# A run that is killed part-way must not leave a mutation behind.
# A file OUTSIDE mmry/ is named with a leading ../ - docs/codex.md is the customer-facing page and
# lives at the repository root. Normalising here keeps every call site spelled the same way.
_repo_path() {
    case "$1" in
        ../*) printf '%s' "${1#../}" ;;
        *)    printf 'mmry/%s' "$1" ;;
    esac
}

_restore() {
    if [[ -n "$CURRENT_FILE" ]]; then
        git checkout -- "$(_repo_path "$CURRENT_FILE")" 2>/dev/null
        CURRENT_FILE=""
    fi
}
trap '_restore; mmry_work_dir_remove "$WORK"' EXIT
trap _restore INT TERM

# mutate <label> <file> <python-expression-file-edit> <test-file> <expected-failing-test-substring>
mutate() {
    local label="$1" file="$2" pyfrag="$3" testfile="$4" expect="$5"

    # RUN ONE EXPERIMENT, OR A NAMED FEW. A full run is upwards of two hours on Windows, and a
    # reviewer who wants to check a single finding should not have to sit through the other
    # sixty-eight. MMRY_MUTATION_FILTER is a substring of the label; a filtered run says so in the
    # summary and does not pretend to be a complete one (#31245 QA round 3).
    if [[ -n "${MMRY_MUTATION_FILTER:-}" && "$label" != *"${MMRY_MUTATION_FILTER}"* ]]; then
        SKIPPED=$((SKIPPED + 1))
        return
    fi

    RUN=$((RUN + 1))
    CURRENT_FILE="$file"

    # The interpreter is run as a plain statement with stderr to a file, NOT inside a command
    # substitution. `$( ... <<HEREDOC )` around a Windows python spawns unreliably under Git Bash
    # ("fatal error - couldn't create signal pipe") and every experiment came back as exit 127 -
    # another harness fault that looks like a finding.
    local pyerr applied
    local errfile="$WORK/mmry-mutation-stderr"
    "$PYBIN" - "$PLUGIN/$file" 2>"$errfile" <<PY
import io, sys
p = sys.argv[1]

# Read as bytes and normalise to LF for matching. The patterns below are written with '\n', and a
# working tree with CRLF endings - which is what core.autocrlf=true produces for every file
# .gitattributes does not pin - would silently fail to match every multi-line pattern. The original
# form is restored on write, so the only change to the file is the mutation itself.
raw = io.open(p, 'rb').read().decode('utf-8')
was_crlf = '\r\n' in raw
s = raw.replace('\r\n', '\n')
before = s
$pyfrag
if s == before:
    sys.stderr.write("pattern not present in the file\n")
    sys.exit(3)
out = s.replace('\n', '\r\n') if was_crlf else s
io.open(p, 'wb').write(out.encode('utf-8'))
PY
    applied=$?
    pyerr="$(cat "$errfile" 2>/dev/null || true)"
    rm -f "$errfile" 2>/dev/null || true

    if [[ $applied -eq 3 ]]; then
        printf '[%2d/%2d] NOT APPLIED  %s\n' "$RUN" "$TOTAL" "$label"
        printf '                     the pattern is not in mmry/%s. The mutation is STALE and this\n' "$file"
        printf '                     assertion was NOT tested by this run. It is not a survivor.\n'
        ERRORS=$((ERRORS + 1))
        ERROR_LIST="${ERROR_LIST}
  stale pattern: ${label}"
        _restore
        return
    fi
    if [[ $applied -ne 0 ]]; then
        printf '[%2d/%2d] HARNESS ERROR %s\n' "$RUN" "$TOTAL" "$label"
        printf '                     %s failed (exit %s): %s\n' "$PYBIN" "$applied" "$pyerr"
        ERRORS=$((ERRORS + 1))
        ERROR_LIST="${ERROR_LIST}
  interpreter failure: ${label}"
        _restore
        return
    fi

    # DRY RUN: prove the PATTERN still applies, without paying for the test run.
    #
    # A full run is over two hours, and round 3 lost most of a cycle to experiments whose
    # patterns had gone stale against an edited file - each of which reports NOT APPLIED only
    # after the harness has already spent minutes reaching it. MMRY_MUTATION_DRYRUN answers the
    # only question that goes stale, in seconds, for every experiment at once.
    #
    # IT IS NOT A RESULT ABOUT THE TESTS and says so in the summary: applying cleanly proves the
    # experiment can still be performed, not that any assertion refuses.
    if [[ -n "${MMRY_MUTATION_DRYRUN:-}" ]]; then
        printf '[%2d/%2d] APPLIES      %s
' "$RUN" "$TOTAL" "$label"
        DRYRUN_OK=$((DRYRUN_OK + 1))
        _restore
        return
    fi

    local out
    out="$("$BATS" "$TESTS/$testfile" 2>&1)"
    _restore

    if printf '%s' "$out" | grep -q "^not ok.*${expect}"; then
        printf '[%2d/%2d] REFUSED      %s\n' "$RUN" "$TOTAL" "$label"
        REFUSED=$((REFUSED + 1))
    else
        local n
        n="$(printf '%s' "$out" | grep -c '^not ok' || true)"
        if [[ "$n" -gt 0 ]]; then
            printf '[%2d/%2d] REFUSED(*)   %s   [%s test(s) failed, but not the named one]\n' "$RUN" "$TOTAL" "$label" "$n"
            printf '%s' "$out" | grep '^not ok' | sed 's/^/                     /'
            REFUSED=$((REFUSED + 1))
        else
            printf '[%2d/%2d] SURVIVED     %s   <-- THIS ASSERTION CANNOT FAIL\n' "$RUN" "$TOTAL" "$label"
            SURVIVED=$((SURVIVED + 1))
            SURVIVOR_LIST="${SURVIVOR_LIST}
  ${label}   (expected a failure matching: ${expect})"
        fi
    fi
}

DRYRUN_OK=0
echo "=== #31245 mutation run: $TOTAL experiments ==="
if [[ -n "${MMRY_MUTATION_DRYRUN:-}" ]]; then
    echo "DRY RUN: patterns are applied and restored, no tests are run. This checks that the"
    echo "experiments can still be PERFORMED; it says nothing about whether assertions refuse."
fi

# ---- lib-host.sh: the requirement-4 literals -------------------------------------------------
mutate "claude config dir drifts" hooks-handlers/lib-host.sh   's = s.replace("_MMRY_HOST_DIR_V=" + chr(34) + "$(mmry_home)/.claude" + chr(34), "_MMRY_HOST_DIR_V=" + chr(34) + "$(mmry_home)/.claude-v2" + chr(34), 1)'   unit/lib-host.bats "Claude config dir"

# REPAIRED (#31245 QA round 6). The literal moved: the accessors were rewritten in round 4 to
# print a cached variable rather than a constant, so `printf 'claude-code'` is not in the file any
# more and this experiment silently stopped being performed. It now targets the assignment in
# _mmry_host_resolve, which is where the literal actually is.
mutate "claude client name becomes codex" hooks-handlers/lib-host.sh \
  's = s.replace("_MMRY_HOST_CLIENT_V=" + chr(34) + "claude-code" + chr(34), "_MMRY_HOST_CLIENT_V=" + chr(34) + "codex" + chr(34), 1)' \
  unit/lib-host.bats "Claude client name"

mutate "claude script ref becomes absolute" hooks-handlers/lib-host.sh   's = s.replace("${CLAUDE_PLUGIN_ROOT}/hooks-handlers/%s", "/abs/%s")'   unit/lib-host.bats "unexpanded"

# REPAIRED (#31245 QA round 6). Same cause: the case arm assigns rather than prints now.
mutate "default host becomes codex" hooks-handlers/lib-host.sh \
  's = s.replace("        *)     _MMRY_HOST_V=" + chr(34) + "claude" + chr(34) + " ;;", "        *)     _MMRY_HOST_V=" + chr(34) + "codex" + chr(34) + " ;;", 1)' \
  unit/lib-host.bats "MMRY_HOST unset"

mutate "CODEX_HOME ignored" hooks-handlers/lib-host.sh   's = s.replace(chr(34) + "${CODEX_HOME:-$(mmry_home)/.codex}" + chr(34), chr(34) + "$(mmry_home)/.codex" + chr(34), 1)'   unit/lib-host.bats "CODEX_HOME wins"

# REPAIRED (#31245 QA round 6). mmry_host_script_ref stopped calling $(mmry_host_state_dir) in
# round 4 - the whole point of that change was to remove a nested command substitution from a hot
# path - so the pattern named a line that no longer existed.
mutate "codex script ref keeps the variable" hooks-handlers/lib-host.sh \
  's = s.replace("printf " + chr(39) + "%s/mmry/hooks-handlers/%s" + chr(39) + " " + chr(34) + "$_MMRY_HOST_DIR_V" + chr(34) + " " + chr(34) + "$script" + chr(34), "printf " + chr(39) + "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/%s" + chr(39) + " " + chr(34) + "$script" + chr(34), 1)' \
  unit/lib-host.bats "ABSOLUTE path"

mutate "the double-source guard becomes a no-op" hooks-handlers/lib-host.sh   's = s.replace(chr(34) + "${_MMRY_LIB_HOST_SOURCED:-}" + chr(34) + " ]] && return 0", chr(34) + "${_MMRY_LIB_HOST_SOURCED:-}" + chr(34) + " ]] && true", 1)'   unit/lib-host.bats "clobber"

# ---- codex-hook.sh ---------------------------------------------------------------------------
mutate "shim stops declaring the host" hooks-handlers/codex-hook.sh \
  "s = s.replace('export MMRY_HOST=\"codex\"', 'MMRY_HOST_NOT_EXPORTED=1')" \
  handlers/codex-hook.bats "MMRY_HOST=codex"

mutate "shim drops the path-separator guard" hooks-handlers/codex-hook.sh \
  "s = s.replace('    *[/\\\\\\\\]*|.*|\"\") exit 0 ;;', '    \"\") exit 0 ;;')" \
  handlers/codex-hook.bats "path separator"

# "shim swallows the handler exit code" is retired, not lost (#31245 QA round 8): its premise was
# reversed on purpose. codex-hook.sh now DISCARDS the handler's exit code, because on Codex any
# non-zero exit is shown to the customer as "Hook failed" and delivers nothing. The experiment
# below breaks the new contract instead: the shim passes a failure through again.
mutate "shim passes a handler failure through to Codex again" hooks-handlers/codex-hook.sh   's = s.replace("bash " + chr(34) + "$TARGET" + chr(34) + " " + chr(34) + "$@" + chr(34) + chr(10) + "set -e" + chr(10) + "exit 0", "bash " + chr(34) + "$TARGET" + chr(34) + " " + chr(34) + "$@" + chr(10) + "exit $?", 1)'   handlers/codex-hook.bats "non-zero exit is NOT passed through"

# NOTE: there is no "shim stops setting MMRY_CONFIG_FILE" mutation any more. The shim used to
# repeat that export and the repetition was deleted precisely because this harness showed it could
# be removed with no test failing. The assertion is covered by "lib-host stops exporting
# MMRY_CONFIG_FILE" further down, which does refuse.

# ---- codex-hooks.json ------------------------------------------------------------------------
mutate "PreCompact gets registered" hooks/codex-hooks.json   's = s.replace("    " + chr(34) + "PostToolUse" + chr(34) + ": [", "    " + chr(34) + "PreCompact" + chr(34) + ": [{" + chr(34) + "hooks" + chr(34) + ":[{" + chr(34) + "type" + chr(34) + ":" + chr(34) + "command" + chr(34) + "," + chr(34) + "command" + chr(34) + ":" + chr(34) + "sh x" + chr(34) + "," + chr(34) + "timeout" + chr(34) + ":5}]}]," + chr(10) + "    " + chr(34) + "PostToolUse" + chr(34) + ": [", 1)'   structural/codex-manifest.bats "PreCompact is NOT registered"

mutate "a handler gains asyncRewake" hooks/codex-hooks.json \
  "s = s.replace('\"timeout\": 10', '\"asyncRewake\": true, \"timeout\": 10', 1)" \
  structural/codex-manifest.bats "fields HookHandlerConfig"

mutate "the PostToolUse group gains a matcher" hooks/codex-hooks.json   's = s.replace(chr(34)+"PostToolUse"+chr(34)+": [", chr(34)+"PostToolUse"+chr(34)+": [{"+chr(34)+"matcher"+chr(34)+":"+chr(34)+"Bash"+chr(34)+","+chr(34)+"hooks"+chr(34)+":[]},", 1)'   structural/codex-manifest.bats "NO matcher"

mutate "a handler loses commandWindows" hooks/codex-hooks.json \
  "import re; s = re.sub(r'\n *\"commandWindows\":[^\n]*\n', '\n', s, count=1)" \
  structural/codex-manifest.bats "commandWindows"

mutate "a command bypasses the codex entry point" hooks/codex-hooks.json \
  "s = s.replace('hooks-handlers/codex-hook.sh\\\\\" stop-check', 'hooks-handlers/stop-check.sh\\\\\"', 1)" \
  structural/codex-manifest.bats "routes through codex-hook.sh"

mutate "the formation check on Stop is given a poller's budget" hooks/codex-hooks.json \
  "i = s.index('\"Stop\": ['); j = s.index('\"timeout\": 15', i); s = s[:j] + '\"timeout\": 300' + s[j + len('\"timeout\": 15'):]" \
  structural/codex-manifest.bats "on Stop is one synchronous check"

mutate "additionalContextLimit is emitted" hooks/codex-hooks.json \
  "s = s.replace('\"timeout\": 30', '\"additionalContextLimit\": 2500, \"timeout\": 30', 1)" \
  structural/codex-manifest.bats "additionalContextLimit"

mutate "commandWindows reverts to the quoted form PowerShell prints instead of running" hooks/codex-hooks.json \
  "s = s.replace('\"commandWindows\": \"cmd /d /c ', '\"commandWindows\": \"')" \
  structural/codex-manifest.bats "runs through PowerShell"

mutate "an unknown event name is registered" hooks/codex-hooks.json \
  "s = s.replace('\"SessionStart\": [', '\"SessionStarted\": [', 1)" \
  structural/codex-manifest.bats "event name is one Codex declares"

# ---- .codex-plugin/plugin.json ---------------------------------------------------------------
mutate "codex manifest points at the Claude skills dir" .codex-plugin/plugin.json \
  "s = s.replace('\"./skills-codex/\"', '\"./skills/\"')" \
  structural/codex-manifest.bats "own directory"

mutate "codex manifest points at the Claude hooks file" .codex-plugin/plugin.json \
  "s = s.replace('\"./hooks/codex-hooks.json\"', '\"./hooks/hooks.json\"')" \
  structural/codex-manifest.bats "NOT at the Claude Code hooks.json"

mutate "codex manifest hardcodes a version" .codex-plugin/plugin.json \
  "s = s.replace('\"name\": \"mmry\",', '\"name\": \"mmry\",\n  \"version\": \"2.9.1\",')" \
  structural/codex-manifest.bats "NO version"

mutate "a manifest path loses its ./ prefix" .codex-plugin/plugin.json \
  "s = s.replace('\"./commands-codex/\"', '\"commands-codex/\"')" \
  structural/codex-manifest.bats "./ form"

mutate "codex manifest inherits the default commands dir" .codex-plugin/plugin.json   's = s.replace(chr(34)+"commands"+chr(34)+":", chr(34)+"commandsX"+chr(34)+":", 1)'   structural/codex-manifest.bats "explicitly rather than inheriting"

# ---- stop-check.sh ---------------------------------------------------------------------------
mutate "the compaction sentence fires on Claude Code too" hooks-handlers/stop-check.sh \
  "s = s.replace('if [[ \"\$(mmry_host)\" == \"codex\" ]]; then\n    compaction_clause=', 'if true; then\n    compaction_clause=')" \
  handlers/codex-hook.bats "NO compaction sentence"

mutate "the compaction sentence never fires" hooks-handlers/stop-check.sh \
  "s = s.replace('if [[ \"\$(mmry_host)\" == \"codex\" ]]; then\n    compaction_clause=', 'if false; then\n    compaction_clause=')" \
  handlers/codex-hook.bats "compaction warning"

mutate "the save prompt stops exiting 2" hooks-handlers/stop-check.sh \
  "s = s.replace(\"printf '%s\\\\n' \\\"\$DIRECTIVE\\\" >&2\nexit 2\", \"printf '%s\\\\n' \\\"\$DIRECTIVE\\\" >&2\nexit 0\")" \
  handlers/codex-hook.bats "exits 2"

# ---- formation-check.sh ----------------------------------------------------------------------
mutate "codex tool delivery reverts to stderr+exit 2" hooks-handlers/formation-check.sh \
  "s = s.replace('        if [[ \"\$(mmry_host)\" == \"codex\" ]]; then\n            printf \\'%s\\' \"\$FORMATION_BLOCK\" | \"\$MMRY_JQ\" -Rsc', '        if false; then\n            printf \\'%s\\' \"\$FORMATION_BLOCK\" | \"\$MMRY_JQ\" -Rsc')" \
  structural/codex-formation-delivery.bats "PostToolUse additionalContext"

mutate "codex idle guard removed, so the poller waits" hooks-handlers/formation-check.sh \
  "s = s.replace('        if [[ \"\$(mmry_host)\" == \"codex\" ]]; then\n            _poll_once || exit 0\n            printf \\'%s\\\\n\\' \"\$FORMATION_BLOCK\" >&2\n            exit 2\n        fi\n', '')" \
  structural/codex-formation-delivery.bats "ONE pass"

mutate "formation-check stops guarding the credential, so a hot-path hook exits 1" hooks-handlers/formation-check.sh   's = s.replace("mmry_host_assert_own_credential 2>/dev/null || exit 0", "true", 1)'   structural/codex-formation-delivery.bats "silent, not noisy"

# ---- requirement-4 guards on the Claude surface ----------------------------------------------
mutate "a Claude command file gains frontmatter" commands/setup.md \
  "s = '---\ndescription: x\n---\n' + s" \
  structural/codex-manifest.bats "gained YAML frontmatter"

mutate "the e2e fixture stops copying lib-host" tests/e2e/setup-join.bats   's = s.replace("cp "+chr(34)+chr(36)+"PLUGIN_ROOT/hooks-handlers/lib-host.sh"+chr(34), "true #", 1)'   structural/codex-manifest.bats "mirrored by the e2e fixture"

# ---- the model-invoked credential path, and the incomplete-copy fallbacks -------------------
mutate "lib-host stops reading the host off its own location" hooks-handlers/lib-host.sh   's = s.replace("*/.codex/*", "*/.no-such-marker/*", 1)'   handlers/codex-hook.bats "resolves the CODEX credential"

mutate "lib-host stops exporting MMRY_CONFIG_FILE" hooks-handlers/lib-host.sh   's = s.replace("export MMRY_CONFIG_FILE=", "_MMRY_UNUSED=", 1)'   handlers/codex-hook.bats "resolves the CODEX credential"

mutate "lib-jq stops sourcing the host resolver" hooks-handlers/lib-jq.sh   's = s.replace("source " + chr(34) + "${_mmry_libjq_dir}/lib-host.sh" + chr(34), "source " + chr(34) + "${_mmry_libjq_dir}/lib-host-absent.sh" + chr(34), 1)'   handlers/codex-hook.bats "resolves the CODEX credential"

mutate "location detection overreaches to any CODEX_HOME in the environment" hooks-handlers/lib-host.sh   's = s.replace("if [[ -z " + chr(34) + "${MMRY_HOST:-}" + chr(34) + " ]]; then", "if [[ -z " + chr(34) + "${MMRY_HOST:-}" + chr(34) + " ]]; then\n    [[ -n " + chr(34) + "${CODEX_HOME:-}" + chr(34) + " ]] && MMRY_HOST=codex", 1)'   handlers/codex-hook.bats "does NOT make a Claude install think it is Codex"

mutate "hook-guard loses its missing-resolver fallback" hooks-handlers/hook-guard.sh   's = s.replace("TARGET=" + chr(34) + "${HOME}/.claude/mmry/hooks-handlers/${SCRIPT_NAME}.sh" + chr(34), "TARGET=" + chr(34) + "/nonexistent/${SCRIPT_NAME}.sh" + chr(34), 1)'   handlers/codex-hook.bats "hook-guard with NO lib-host.sh"

mutate "stop-check loses its missing-resolver fallback" hooks-handlers/stop-check.sh   's = s.replace("    mmry_host_script_ref() { printf ", "    _unused_ref() { printf ", 1)'   handlers/codex-hook.bats "stop-check with NO lib-host.sh"

# ---- the refusal to borrow the other product's credential (QA round 2) -----------------------
mutate "lib-jq stops asserting, so the client walks on to the Claude file" hooks-handlers/lib-jq.sh   's = s.replace("    mmry_host_assert_own_credential || exit 1", "    true", 1)'   handlers/codex-hook.bats "REFUSES rather than resolving the Claude one"

mutate "the assertion always passes" hooks-handlers/lib-host.sh   's = s.replace("mmry_host_assert_own_credential() {", "mmry_host_assert_own_credential() {\n    return 0", 1)'   handlers/codex-hook.bats "REFUSES rather than resolving the Claude one"

mutate "the refusal goes quiet" hooks-handlers/lib-host.sh   's = s.replace("MMRY AI: no %s credential was found", "", 1)'   handlers/codex-hook.bats "SAYS SO"

# REPAIRED (#31245 QA round 6). This is the requirement-4 guard - the one that stops the Codex
# credential refusal firing on a Claude Code install - and it is the most important of the five to
# have gone untested. mmry_host_assert_own_credential stopped calling $(mmry_host) in round 4 and
# reads the resolved variable instead, so the pattern matched nothing.
mutate "the refusal fires on Claude Code too" hooks-handlers/lib-host.sh \
  's = s.replace(chr(34) + "$_MMRY_HOST_V" + chr(34) + " == " + chr(34) + "codex" + chr(34) + " ]] || return 0", chr(34) + "$_MMRY_HOST_V" + chr(34) + " != " + chr(34) + "no-such-host" + chr(34) + " ]] || return 0", 1)' \
  handlers/codex-hook.bats "Claude install with no credential at all is unaffected"

# ---- session-init.sh and session-start.sh, which had no mutation coverage at all -------------
mutate "session-init installs into the Claude directory on every host" hooks-handlers/session-init.sh   's = s.replace("MMRY_STATE_DIR=" + chr(34) + "$(mmry_host_state_dir)" + chr(34), "MMRY_STATE_DIR=" + chr(34) + "${HOME}/.claude/mmry" + chr(34), 1)'   handlers/codex-session.bats "installs the handlers under"


mutate "session-init loses the pipefail guard on the plugin-root search" hooks-handlers/session-init.sh   's = s.replace("|| true)" + chr(34), ")" + chr(34), 1)'   handlers/codex-session.bats "plugin root cannot be found"

mutate "session-start registers every session as claude-code" hooks-handlers/session-start.sh   's = s.replace(chr(34) + "$(mmry_host_client_name)" + chr(34), chr(34) + "claude-code" + chr(34), 1)'   handlers/codex-session.bats "registered as codex"

mutate "session-start sources the client before asking about the credential" hooks-handlers/session-start.sh   's = s.replace("if ! mmry_host_assert_own_credential 2>/dev/null; then", "if false; then", 1)'   handlers/codex-session.bats "told how to set up"

mutate "session-start stops reporting an absent session_id field" hooks-handlers/session-start.sh   's = s.replace("if [[ -z " + chr(34) + "$SESSION_ID" + chr(34) + " && " + chr(34) + "$HOOK_READ_STATUS" + chr(34) + " == " + chr(34) + "ok" + chr(34) + " ]]; then", "if false; then", 1)'   handlers/codex-session.bats "no session_id field"

# ---- the one command a new Codex customer runs -----------------------------------------------
mutate "setup forces the host to claude before resolving" setup/mmry-setup.sh   's = s.replace("[[ -n " + chr(34) + "${MMRY_HOST:-}" + chr(34) + " ]] && export MMRY_HOST", "export MMRY_HOST=" + chr(34) + "${MMRY_HOST:-claude}" + chr(34), 1)'   e2e/codex-setup.bats "writes ~/.codex/mmry-config.json"

mutate "setup loses its opt-out and can no longer run before a credential exists" setup/mmry-setup.sh   's = s.replace("MMRY_ALLOW_NO_CREDENTIAL=1", "true", 1)'   e2e/codex-setup.bats "writes ~/.codex/mmry-config.json"

# ---- QA ROUND 3: the uninstaller, the relocated home, the update path, the Windows guard,
# ---- the customer-facing page, and the three assertions that could not fail -------------------
mutate "the shell uninstaller stops refusing on Codex" setup/uninstall.sh   's = s.replace("if [[ "+chr(34)+"$MMRY_UNINSTALL_HOST"+chr(34)+" != "+chr(34)+"claude"+chr(34)+" ]]; then", "if false; then", 1)'   e2e/install-uninstall.bats "REFUSES"
mutate "the shell uninstaller destroys the other product's state dir again" setup/uninstall.sh   's = s.replace("if [[ "+chr(34)+"$MMRY_UNINSTALL_HOST"+chr(34)+" != "+chr(34)+"claude"+chr(34)+" ]]; then"+chr(10)+"    _mmry_codex_home", "if false; then"+chr(10)+"    _mmry_codex_home", 1)'   e2e/install-uninstall.bats "STATE DIRECTORY survives"
mutate "lib-host stops reading the install marker" hooks-handlers/lib-host.sh   's = s.replace("_mmry_marker="+chr(34)+"${_mmry_self_dir}/../.mmry-host"+chr(34), "_mmry_marker="+chr(34)+"/nonexistent/.mmry-host"+chr(34), 1)'   unit/lib-host.bats "install marker"
mutate "the marker names the host but not the place" hooks-handlers/lib-host.sh   's = s.replace("[[ -n "+chr(34)+"$_MMRY_HOST_DIR_FROM_MARKER"+chr(34)+" ]] && export _MMRY_HOST_DIR_FROM_MARKER", "_MMRY_HOST_DIR_FROM_MARKER="+chr(34)+chr(34), 1)'   unit/lib-host.bats "where the marker IS"
mutate "any marker content is read as codex" hooks-handlers/lib-host.sh   's = s.replace("if [[ "+chr(34)+"$_mmry_marker_host"+chr(34)+" == "+chr(34)+"codex"+chr(34)+" ]]; then", "if [[ -n "+chr(34)+"$_mmry_marker_host"+chr(34)+" ]]; then", 1)'   unit/lib-host.bats "marker reading claude"
mutate "the drive-letter spelling is no longer normalised" hooks-handlers/lib-host.sh   's = s.replace("if [[ "+chr(34)+"$p"+chr(34)+" =~ ^([A-Za-z]):(/.*)?$ ]]; then", "if false; then", 1)'   unit/lib-host.bats "Windows spelling"
mutate "session-init writes no host marker" hooks-handlers/session-init.sh   's = s.replace(chr(34) + "${MMRY_STATE_DIR}/.mmry-host" + chr(34), chr(34) + "/dev/null" + chr(34), 1)'   handlers/codex-session.bats "host marker"
mutate "self-update updates the Claude directory from a Codex session" hooks-handlers/self-update.sh   's = s.replace("INSTALLED_DIR="+chr(34)+"$(mmry_host_state_dir)"+chr(34), "INSTALLED_DIR="+chr(34)+"${HOME}/.claude/mmry"+chr(34), 1)'   handlers/self-update.bats "CODEX state directory"
mutate "self-update loses its credential opt-out and dies silently" hooks-handlers/self-update.sh   's = s.replace("MMRY_ALLOW_NO_CREDENTIAL=1", "true", 1)'   handlers/self-update.bats "update check"
mutate "the Windows guard forgets the install marker" setup/uninstall.bat   's = s.replace("if exist "+chr(34)+"%~dp0.."+chr(92)+".mmry-host"+chr(34)+" (", "if exist "+chr(34)+"%~dp0.."+chr(92)+".no-such-file"+chr(34)+" (", 1)'   structural/codex-docs-and-eol.bats "marker alone"
# REPAIRED (#31245 QA round 6). Round 4 added trailing-separator stripping to the Windows
# uninstaller, which copies CODEX_HOME into MMRY_CODEX_HOME first; the guard now tests the copy,
# so `if defined CODEX_HOME (` is not in the file.
mutate "the Windows guard forgets CODEX_HOME" setup/uninstall.bat \
  's = s.replace("if defined MMRY_CODEX_HOME (", "if defined NO_SUCH_VARIABLE (", 1)' \
  structural/codex-docs-and-eol.bats "CODEX_HOME alone"
mutate "the Windows guard refuses on any marker at all" setup/uninstall.bat   's = s.replace("findstr.exe /i /l /c:"+chr(34)+"codex"+chr(34)+" "+chr(34)+"%~dp0.."+chr(92)+".mmry-host"+chr(34), "findstr.exe /i /l /c:"+chr(34)+"c"+chr(34)+" "+chr(34)+"%~dp0.."+chr(92)+".mmry-host"+chr(34), 1)'   structural/codex-docs-and-eol.bats "does NOT make it refuse"
mutate "the customer-facing page goes back to a hard-coded path" ../docs/codex.md   's = s.replace("bash "+chr(34)+"${CODEX_HOME:-$HOME/.codex}/mmry/setup/mmry-setup.sh"+chr(34), "bash ~/.codex/mmry/setup/mmry-setup.sh", 1)'   structural/codex-docs-and-eol.bats "hard-codes"
mutate "the 401 reply names a slash command on Codex too" hooks-handlers/session-start.sh   's = s.replace("_mmry_reauth_hint="+chr(34)+"ask the assistant to run $(mmry_host_setup_hint)"+chr(34), "_mmry_reauth_hint="+chr(34)+"run /mmry:setup"+chr(34), 1)'   handlers/codex-session.bats "actually run"
mutate "formation-join registers every session as claude-code" hooks-handlers/formation-join.sh   's = s.replace("_mmry_client_name="+chr(34)+"$(mmry_host_client_name)"+chr(34), "_mmry_client_name="+chr(34)+"claude-code"+chr(34), 1)'   handlers/codex-session.bats "registers the session as codex"
mutate "formation-start registers every session as claude-code" hooks-handlers/formation-start.sh   's = s.replace("_mmry_client_name="+chr(34)+"$(mmry_host_client_name)"+chr(34), "_mmry_client_name="+chr(34)+"claude-code"+chr(34), 1)'   handlers/codex-session.bats "starting a formation"
mutate "setup exports its opt-out into everything it spawns" setup/mmry-setup.sh   's = s.replace("MMRY_ALLOW_NO_CREDENTIAL=1", "export MMRY_ALLOW_NO_CREDENTIAL=1", 1).replace(chr(10) + "unset MMRY_ALLOW_NO_CREDENTIAL", "", 1)'   e2e/codex-setup.bats "does not leak"
mutate "the tool-call delivery handler does nothing at all" hooks-handlers/formation-check.sh   's = s.replace("#!/usr/bin/env bash", "#!/usr/bin/env bash"+chr(10)+"exit 1", 1)'   structural/codex-formation-delivery.bats "never cancels a tool call"
mutate "the Codex skill becomes a byte-for-byte copy of the Claude Code one" skills-codex/memory-system/SKILL.md   's = io.open(p.replace("skills-codex", "skills"), encoding="utf-8").read().replace(chr(13) + chr(10), chr(10))'   structural/codex-manifest.bats "DIFFERENT document"

# ---- #31245 QA ROUND 4 -----------------------------------------------------------------------
# The four failures, the three verified findings and the reachability items. Each experiment
# reverts one round-4 fix and names the test that must refuse.

# R1 - the Codex Foundation hook budget, and the drift between the two registrations.
# 20 is unique in this file - the registered budgets are 8, 10, 10, 15, 20 and 30 - so this
# anchor cannot drift onto another hook the way a multi-line one did.
mutate "the codex Foundation budget drifts back below its own deadline [R4]" hooks/codex-hooks.json   's = s.replace(chr(34)+"timeout"+chr(34)+": 20", chr(34)+"timeout"+chr(34)+": 5", 1)'   structural/hook-budgets.bats "SAME Foundation budget"

# R2 - the unconfigured Codex install shouting on every prompt.
mutate "the Foundation hook stops asking whether this host has its own credential [R4]" hooks-handlers/userpromptsubmit-foundation.sh   's = s.replace("if ! mmry_host_assert_own_credential >/dev/null 2>&1; then", "if false; then", 1)'   handlers/userpromptsubmit-foundation.bats "emits NOTHING on a prompt"

# R3 - an unrecognised --host falling through to the other product's account.
mutate "setup stops validating --host and lets an unknown value default [R4]" setup/mmry-setup.sh   's = s.replace("--host)        MMRY_HOST_ARG=", "--host)        MMRY_HOST=", 1)'   e2e/codex-setup.bats "REFUSED, not quietly resolved"

# R4 - a lowercase Windows CODEX_HOME resolving as the wrong host.
mutate "the host comparison stops folding case on Windows [R4]" hooks-handlers/lib-host.sh   's = s.replace("msys*|cygwin*|win32*) return 0 ;;", "msys*|cygwin*|win32*) return 1 ;;", 1)'   unit/lib-host.bats "LOWERCASE Windows spelling"

# The remedy that contradicted itself.
# Aimed at the RELOCATED branch only, so the Claude literal is untouched and the experiment
# isolates the defect it is about rather than breaking everything at once.
# RETARGETED (#31245 QA round 6). Round 6 factored the tilde logic out of mmry_host_setup_hint
# into _mmry_host_display_dir, so that the credential file and the state directory spell the same
# directory the same way. That deleted the line this experiment named, and the dry run caught it -
# which is what the dry run is for.
mutate "the setup hint goes back to a hardcoded home [R4]" hooks-handlers/lib-host.sh   's = s.replace("        printf " + chr(39) + "%s" + chr(39) + " " + chr(34) + "$dir" + chr(34), "        printf " + chr(39) + "~/.codex" + chr(39), 1)'   unit/lib-host.bats "two lines of the refusal message agree"

# A trailing separator on CODEX_HOME.
mutate "a trailing separator is left on the resolved config dir [R4]" hooks-handlers/lib-host.sh   's = s.replace("while [[ " + chr(34) + "$_MMRY_HOST_DIR_V" + chr(34) + " == */ || " + chr(34) + "$_MMRY_HOST_DIR_V" + chr(34) + " == *" + chr(92) + chr(92) + " ]]; do", "while false; do", 1)'   unit/lib-host.bats "trailing separator on CODEX_HOME"

# The marker invariant.
mutate "session-init copies handlers even when the marker could not be written [R4]" hooks-handlers/session-init.sh   's = s.replace("if (( _mmry_marker_ok == 0 )) && [[ " + chr(34) + "$(mmry_host)" + chr(34) + " == " + chr(34) + "codex" + chr(34) + " ]]; then", "if false; then", 1)'   handlers/codex-session.bats "handlers are NOT installed"

# The Windows uninstaller's trailing backslash.
mutate "the uninstaller uses CODEX_HOME raw, so a trailing backslash breaks the pattern [R4]" setup/uninstall.bat   's = s.replace("findstr.exe /i /l /c:" + chr(34) + "%MMRY_CODEX_HOME%" + chr(34), "findstr.exe /i /l /c:" + chr(34) + "%CODEX_HOME%" + chr(34), 1)'   structural/codex-docs-and-eol.bats "trailing backslash still makes it refuse"

# The session-start fault note.
mutate "the session-start fault note goes back in unescaped [R4]" hooks-handlers/session-start.sh   's = s.replace("MMRY_HOOK_FAULT_NOTE=" + chr(34) + "$(_mmry_json_escape ", "MMRY_HOOK_FAULT_NOTE_UNUSED=" + chr(34) + "$(_mmry_json_escape ", 1)'   handlers/codex-session.bats "still emits VALID JSON"

# The credential file's permissions.
mutate "the credential file is written before its mode is narrowed [R4]" setup/mmry-setup.sh   's = s.replace("chmod 600 " + chr(34) + "$CONFIG_FILE" + chr(34), "true " + chr(34) + "$CONFIG_FILE" + chr(34), 1)'   e2e/codex-setup.bats "created private BEFORE"

# Reachability: the marketplace manifest naming only the other product.
mutate "the marketplace description stops naming Codex [R4]" ../.claude-plugin/marketplace.json   's = s.replace("Persistent memory for Claude Code and OpenAI Codex.", "Persistent memory system for Claude Code.", 1)'   structural/codex-docs-and-eol.bats "marketplace description names Codex"

# Reachability: the page over-promising the formation surface again.
mutate "the customer page goes back to promising the whole feature set [R4]" ../docs/codex.md   's = s.replace("| **The memory operations** |", "| **Everything the memory system can do** |", 1)'   structural/codex-docs-and-eol.bats "does not claim the whole feature set"

# Reachability: uninstall disappearing from the Codex surfaces again.
mutate "the Codex skill stops explaining how to uninstall [R4]" skills-codex/memory-system/SKILL.md   's = s.replace("## Removing MMRY from Codex", "## Removing MMRY from somewhere else", 1)'   structural/codex-docs-and-eol.bats "uninstall is documented on the Codex surfaces"

# ---- the formation remedy a Codex customer is handed (#31245 QA round 5) ---------------------
#
# Three experiments, because there are three distinct ways this fix can be undone and only the
# first is the obvious one.

# 1. THE DERIVATION IS REVERTED. The helper stops answering differently for Codex, so every
#    remedy goes back to naming a slash command the Codex customer cannot type. The Codex
#    assertions must go red; the Claude controls must stay green, since the Claude string is
#    exactly what this mutation restores everywhere.
mutate "the formation remedy stops being derived per host" hooks-handlers/lib-host.sh   's = s.replace("printf " + chr(39) + "bash %s/mmry/hooks-handlers/formation-%s.sh%s" + chr(39) + " " + chr(34) + "$_MMRY_HOST_DIR_V" + chr(34) + " " + chr(34) + "$sub" + chr(34) + " " + chr(34) + "$rest" + chr(34), "printf " + chr(39) + "/mmry:formation %s%s" + chr(39) + " " + chr(34) + "$sub" + chr(34) + " " + chr(34) + "$rest" + chr(34), 1)'   structural/codex-formation-instructions.bats "a command that exists on their machine"

# 2. THE REMEDY STOPS NAMING ANY COMMAND AT ALL. This is the mutation the Claude-side controls
#    exist for. "No slash command appears on Codex" is trivially satisfied by a handler that
#    names nothing, leaving the customer with a complaint and no way forward - and without a
#    control that is indistinguishable from a fix. The Claude assertions must go red here.
mutate "the formation remedy names no command on Claude Code (the Codex branch is untouched)" hooks-handlers/lib-host.sh   's = s.replace("printf " + chr(39) + "/mmry:formation %s%s" + chr(39) + " " + chr(34) + "$sub" + chr(34) + " " + chr(34) + "$rest" + chr(34), "printf " + chr(39) + "the formation %s operation%s" + chr(39) + " " + chr(34) + "$sub" + chr(34) + " " + chr(34) + "$rest" + chr(34), 1)'   structural/codex-formation-instructions.bats "still names the slash command, unchanged"

# 3. A HANDLER STOPS ASKING. The helper is left correct and one handler goes back to a hardcoded
#    literal. This is the experiment that proves the assertions read the HANDLER'S OUTPUT rather
#    than the helper: a test written against mmry_host_formation_ref directly would survive this,
#    and surviving it is precisely how twenty such strings shipped in the first place.
# ---- round 6 ----------------------------------------------------------------------------------
mutate "the roster footer is re-wrapped, same bytes, different breaks [R6]" hooks-handlers/formation-roster.sh \
  's = s.replace("printf " + chr(39) + "%s, and read the whole account" + chr(92) + "n" + chr(39) + " " + chr(34) + "$(mmry_host_formation_ref progress " + chr(39) + "<Accepted|Done|Blocked|Abandoned|Free>" + chr(39) + ")" + chr(34) + chr(10) + "printf " + chr(39) + "with %s." + chr(92) + "n" + chr(39), "printf " + chr(39) + "%s," + chr(39) + " " + chr(34) + "$(mmry_host_formation_ref progress " + chr(39) + "<Accepted|Done|Blocked|Abandoned|Free>" + chr(39) + ")" + chr(34) + chr(10) + "printf " + chr(39) + chr(92) + "nand read the whole account with %s." + chr(92) + "n" + chr(39), 1)' \
  structural/codex-formation-instructions.bats "BYTE FOR BYTE"

mutate "the sweep is satisfied by a handler that says nothing [R6]" hooks-handlers/formation-join.sh \
  's = s.replace("    echo " + chr(34) + "Which formation? Usage: $(mmry_host_formation_ref join " + chr(34) + "<formationId>" + chr(34) + ")" + chr(34), "    true", 1)' \
  structural/codex-formation-instructions.bats "replaces its slash command"

mutate "the Foundation notice names the other product's config file again [R6]" hooks-handlers/userpromptsubmit-foundation.sh \
  's = s.replace("_FOUND_CONFIG_REF=" + chr(34) + "$(mmry_host_config_file_ref)" + chr(34), "_FOUND_CONFIG_REF=" + chr(39) + "~/.claude/mmry-config.json" + chr(39), 1)' \
  handlers/userpromptsubmit-foundation.bats "CONFIGURED Codex install past the deadline"

mutate "the Foundation notice names the slash command again [R6]" hooks-handlers/userpromptsubmit-foundation.sh \
  's = s.replace("_FOUND_RELOAD_REF=" + chr(34) + "$(mmry_host_command_ref load-memories)" + chr(34), "_FOUND_RELOAD_REF=" + chr(39) + "/mmry:load-memories" + chr(39), 1)' \
  handlers/userpromptsubmit-foundation.bats "CONFIGURED Codex install past the deadline"

mutate "the client's credential message names /mmry:setup on every host [R6]" hooks-handlers/mmry-client.sh \
  's = s.replace("        mmry_host_command_ref setup && return 0", "        return 1", 1)' \
  structural/codex-customer-strings.bats "credential messages name"

mutate "a command with no Codex surface gets an invented one [R6]" hooks-handlers/lib-host.sh \
  's = s.replace("        [[ -n " + chr(34) + "$script" + chr(34) + " ]] || return 1", "        [[ -n " + chr(34) + "$script" + chr(34) + " ]] || script=" + chr(39) + "hooks-handlers/help.sh" + chr(39), 1)' \
  structural/codex-customer-strings.bats "no Codex equivalent"

mutate "MMRY_HOST_ARG is honoured from the environment again [R6]" setup/mmry-setup.sh \
  's = s.replace(chr(10) + "MMRY_HOST_ARG=" + chr(34) + chr(34) + chr(10), chr(10), 1)' \
  structural/codex-customer-strings.bats "exported MMRY_HOST_ARG"

mutate "lib-jq resolves its own directory with a fork again [R6]" hooks-handlers/lib-jq.sh \
  's = s.replace("_mmry_libjq_dir=" + chr(34) + "${BASH_SOURCE[0]%/*}" + chr(34) + chr(10) + "[[ " + chr(34) + "$_mmry_libjq_dir" + chr(34) + " == " + chr(34) + "${BASH_SOURCE[0]}" + chr(34) + " ]] && _mmry_libjq_dir=" + chr(34) + "." + chr(34), "_mmry_libjq_dir=" + chr(34) + "$(cd " + chr(34) + "$(dirname " + chr(34) + "${BASH_SOURCE[0]}" + chr(34) + ")" + chr(34) + " && pwd)" + chr(34), 1)' \
  structural/hook-budgets.bats "resolves its own directory with a fork"

mutate "the host resolver forks on its own directory again [R6]" hooks-handlers/lib-host.sh \
  's = s.replace("_mmry_norm_path_str_g " + chr(34) + "$_mmry_self_dir" + chr(34) + "; _mmry_self_dir=" + chr(34) + "$_MMRY_NP" + chr(34), "_mmry_norm_path " + chr(34) + "$_mmry_self_dir" + chr(34) + "; _mmry_self_dir=" + chr(34) + "$_MMRY_NP" + chr(34), 1)' \
  structural/hook-budgets.bats "resolving the host spawns NO process"

mutate "the Windows source spelling resolves to the working directory again [R6]" hooks-handlers/lib-host.sh \
  's = s.replace("_mmry_self_src=" + chr(34) + "${BASH_SOURCE[0]//" + chr(92) + chr(92) + "//}" + chr(34) + chr(10) + "    _mmry_self_dir=" + chr(34) + "${_mmry_self_src%/*}" + chr(34) + chr(10) + "    [[ " + chr(34) + "$_mmry_self_dir" + chr(34) + " == " + chr(34) + "$_mmry_self_src" + chr(34) + " ]] && _mmry_self_dir=" + chr(34) + "." + chr(34), "_mmry_self_dir=" + chr(34) + "${BASH_SOURCE[0]%/*}" + chr(34) + chr(10) + "    [[ " + chr(34) + "$_mmry_self_dir" + chr(34) + " == " + chr(34) + "${BASH_SOURCE[0]}" + chr(34) + " ]] && _mmry_self_dir=" + chr(34) + "." + chr(34), 1)' \
  unit/lib-host.bats "by its POSIX path and by its WINDOWS path"

mutate "the string sweep waves through a new bad literal [R6]" hooks-handlers/visibility.sh \
  's = s.replace("$(mmry_host_command_ref visibility group " + chr(39) + chr(34) + "NAME" + chr(34) + chr(39) + ")", "/mmry:visibility group " + chr(92) + chr(34) + "NAME" + chr(92) + chr(34), 1)' \
  structural/codex-customer-strings.bats "names a command or the other product"

mutate "a handler hardcodes the slash command again instead of deriving it" hooks-handlers/formation-join.sh   's = s.replace("echo " + chr(34) + "Which formation? Usage: $(mmry_host_formation_ref join " + chr(34) + "<formationId>" + chr(34) + ")" + chr(34), "echo " + chr(34) + "Which formation? Usage: /mmry:formation join <formationId>" + chr(34), 1)'   structural/codex-formation-instructions.bats "a command that exists on their machine"

# ---- The plugin-root recovery remedy (#31245, after round 6) ---------------------------------
#
# session-init.sh's only error branch. It printed the setup hint, which was develop's literal for
# every OTHER caller and not for this one, and which on Codex names a file this branch has not
# copied yet. It survived five rounds because the Codex half was asserted and the Claude half was
# not, so the requirement-4 regression was invisible to a green suite.

mutate "the plugin-root remedy goes back to the setup hint [R6+]" hooks-handlers/session-init.sh \
  's = s.replace("$(mmry_host_plugin_recovery_ref)", "$(mmry_host_setup_hint)", 1)' \
  handlers/codex-session.bats "Run /mmry:setup, byte for byte"

mutate "the recovery remedy names the Claude command on Codex too [R6+]" hooks-handlers/lib-host.sh \
  's = s.replace("printf " + chr(39) + "codex plugin add mmry@mmry-plugin" + chr(39), "printf " + chr(39) + "/mmry:setup" + chr(39), 1)' \
  unit/lib-host.bats "not a path under a directory not yet filled"

mutate "the documented install command drifts from the printed one [R6+]" ../docs/codex.md \
  's = s.replace("codex plugin add mmry@mmry-plugin", "codex plugin add mmry@mmry-ai")' \
  structural/codex-docs-and-eol.bats "is the one this page documents"

# ---- QA round 8 (2026-10-02): the six failed items, each with an experiment ------------------
#
# Replaced in this round, not silently dropped: "Windows command uses POSIX expansion" looked for
# %CLAUDE_PLUGIN_ROOT%, which no registration has carried since 1a5560d, and "session-init stops
# copying the Windows entry point" looked for a cp of hooks-handlers/*.cmd, which session-init has
# never needed: the Windows launcher runs from the plugin root, beside codex-hook.sh. Both reported
# NOT APPLIED. The first is replaced by the commandWindows experiment above.
mutate "the Claude Code save prompt goes quiet after a save again" hooks-handlers/stop-check.sh   's = s.replace("if [[ " + chr(34) + "$(mmry_host)" + chr(34) + " == " + chr(34) + "codex" + chr(34) + " && -f ", "if [[ -f ", 1)'   handlers/stop-check.bats "aged marker still blocks"
mutate "formation-check reverts to the Claude-first session chain" hooks-handlers/formation-check.sh   's = s.replace("session_id=" + chr(34) + "${session_id:-$(mmry_session_id)}" + chr(34), "session_id=" + chr(34) + "${session_id:-${CLAUDE_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-}}}" + chr(34), 1)'   structural/formation-check-identity.bats "polls as its own id"
mutate "the Windows launcher echoes its commands into the model's context" hooks-handlers/codex-hook.cmd   's = s.replace("@echo off", "@echo on", 1)'   structural/codex-manifest.bats "starts with @echo off"
mutate "the Windows launcher stops finding Git from the git.exe on PATH" hooks-handlers/codex-hook.cmd   's = s.replace("where.exe $PATH:git.exe", "where.exe $PATH:no-such-git.exe", 1)'   structural/codex-manifest.bats "prefers the Git whose"
# Reverts the launcher to its pre-fix shape: the variable unset AND the tools called by bare name.
# Removing only the first two safeguards survived, because an explicit .exe never matches a
# planted .bat or .cmd; that was the harness under-mutating, not the test failing to bite.
mutate "the Windows launcher runs where, reg and findstr from the project folder again" hooks-handlers/codex-hook.cmd   's = s.replace("set " + chr(34) + "NoDefaultCurrentDirectoryInExePath=1" + chr(34), "rem removed", 1).replace("%MMRY_SYS32%" + chr(92) + "where.exe $PATH:git.exe", "where git.exe", 1).replace("%MMRY_SYS32%" + chr(92) + "reg.exe", "reg", 1).replace("%MMRY_SYS32%" + chr(92) + "findstr.exe", "findstr", 1)'   structural/codex-manifest.bats "planted in the project folder"
mutate "the README comparison table promises Codex a save prompt at session end" ../README.md   's = s.replace("| on your next message, when something is unsaved |", "| at session end |", 1)'   structural/codex-docs-and-eol.bats "no customer surface promises"
mutate "the customer page promises Codex a save before the session ends" ../docs/codex.md   's = s + chr(10) + "On Codex, MMRY prompts you to save before the session ends." + chr(10)'   structural/codex-docs-and-eol.bats "no customer surface promises"
mutate "session-init stops copying the bundled jq beside the installed handlers" hooks-handlers/session-init.sh   's = s.replace("if [[ " + chr(34) + "$(mmry_host)" + chr(34) + " == " + chr(34) + "codex" + chr(34) + " && -f " + chr(34) + "$P/vendor/jq/CHECKSUMS.txt" + chr(34) + " ]]; then", "if false; then", 1)'   handlers/codex-session.bats "bundled jq where"
mutate "session-init copies the bundled jq on Claude Code too" hooks-handlers/session-init.sh   's = s.replace("if [[ " + chr(34) + "$(mmry_host)" + chr(34) + " == " + chr(34) + "codex" + chr(34) + " && -f " + chr(34) + "$P/vendor/jq/CHECKSUMS.txt" + chr(34) + " ]]; then", "if [[ -f " + chr(34) + "$P/vendor/jq/CHECKSUMS.txt" + chr(34) + " ]]; then", 1)'   handlers/codex-session.bats "copies no vendor directory"

# ---- QA round 9 -> round 10 fixes (2026-10-03) ----------------------------------------------
mutate "the Windows setup message loses its Git Bash block" hooks-handlers/session-start.sh   's = s.replace("$(mmry_host_setup_hint)${win_block}", "$(mmry_host_setup_hint)", 1)'   structural/codex-windows-commands.bats "setup message: on Windows Codex"
mutate "the skill's Windows block goes back to finding Git from the git.exe path" skills-codex/memory-system/SKILL.md   's = s.replace("(Split-Path (Split-Path (Split-Path (git --exec-path))))", "(Split-Path (Split-Path (Get-Command git).Source))", 1)'   structural/codex-windows-commands.bats "skill: the Windows block"
mutate "the README promises Codex continuity notes before compression" ../README.md   's = s.replace("| not available: Codex gives plugins no moment before it compresses |", "| yes |", 1)'   structural/codex-docs-and-eol.bats "no customer surface promises"
mutate "the README promises Codex an accepted-plan record" ../README.md   's = s.replace("| not available: Codex has no plan-accepted moment |", "| yes |", 1)'   structural/codex-docs-and-eol.bats "no customer surface promises"
mutate "the README promises Codex typed slash commands" ../README.md   's = s.replace("| not available: ask in plain words, for example " + chr(34) + "save this" + chr(34) + " |", "| yes |", 1)'   structural/codex-docs-and-eol.bats "slash commands are not available"
mutate "session-start goes back to the GNU-only sed for the fault note" hooks-handlers/session-start.sh   's = s.replace("MMRY_HOOK_FAULT_NOTE=" + chr(34) + "$(_mmry_json_escape " + chr(34) + "$MMRY_HOOK_FAULT_NOTE" + chr(34) + ")" + chr(34), "MMRY_HOOK_FAULT_NOTE=" + chr(34) + "$(printf %s " + chr(34) + "$MMRY_HOOK_FAULT_NOTE" + chr(34) + ")" + chr(34), 1)'   handlers/codex-session.bats "quote in a field name"

# ---- trial merge onto #31411, and QA round 10 (2026-10-03) ------------------------------------
mutate "the client falls back to the Claude credential on Codex again [TC6]" hooks-handlers/mmry-client.sh   's = s.replace("elif _mmry_claude_config_fallback_ok && [[ -f ", "elif [[ -f ", 1)'   unit/codex-claude-config-isolation.bats "before a Codex credential exists"
mutate "the Foundation off switch reads the Claude credential on Codex again [TC6]" hooks-handlers/lib-foundation-switch.sh   's = s.replace("elif _mmry_claude_config_fallback_ok && [[ -f ", "elif [[ -f ", 1)'   unit/codex-claude-config-isolation.bats "on Codex the off switch does not read"
# Removed: "the TC6 guard trusts MMRY_HOST alone, not the resolved host". It survived because it is
# EQUIVALENT, not because a test was weak: lib-host.sh sets MMRY_HOST for every Codex route and
# the resolver keys on it, so the branch it deleted could never change an answer. The guard is
# now that one comparison.
mutate "Codex registers part 1 twice and never part 6 [31411 split]" hooks/codex-hooks.json   's = s.replace("userpromptsubmit-foundation --part 6" + chr(34) + ",", "userpromptsubmit-foundation --part 1" + chr(34) + ",", 1)'   handlers/codex-foundation-parts.bats "registers every part the handler can send"
mutate "a Foundation part is sized past the Codex 10,000-byte spill line [31411 split]" hooks-handlers/userpromptsubmit-foundation.sh   's = s.replace("MMRY_FND_PART_CAP=9500", "MMRY_FND_PART_CAP=9900", 1)'   handlers/codex-foundation-parts.bats "every part under its spill line"
mutate "the by-reference text for the assistant names Claude Code on Codex again" hooks-handlers/userpromptsubmit-foundation.sh   's = s.replace("more than ${_fnd_lbl} lets a plugin show", "more than Claude Code lets a plugin show", 1)'   handlers/codex-foundation-parts.bats "names Codex to both audiences"
mutate "the refusal notice names /mmry:foundation-status on Codex again" hooks-handlers/userpromptsubmit-foundation.sh   's = s.replace("then ${_FOUND_STATUS_REF} to confirm.", "then /mmry:foundation-status to confirm.", 1)'   handlers/codex-foundation-parts.bats "commands that exist on Codex"
mutate "the sweep misses a customer notice naming Claude Code" hooks-handlers/userpromptsubmit-foundation.sh   's = s.replace("larger than ${_FOUND_HOST_LABEL} lets a plugin show", "larger than Claude Code lets a plugin show", 1)'   structural/codex-customer-strings.bats "no installed file names a command"
mutate "foundation-status names the Claude config file on Codex again" hooks-handlers/foundation-status.sh   's = s.replace("Set foundationReinject to true in ${_FS_CONFIG}", "Set foundationReinject to true in ~/.claude/mmry-config.json", 1)'   handlers/codex-foundation-parts.bats "points at the Codex config file"
mutate "the Foundation-store fault note names slash commands on Codex again" hooks-handlers/session-start.sh   's = s.replace("Tell the user, and ${_mmry_fnd_retry_hint}. ", "Tell the user, and ask them to run /mmry:load-memories to try again, or /mmry:foundation-status to check. ", 1)'   handlers/codex-foundation-parts.bats "store failure at session start"
mutate "stop-check.bats:155 goes back to a bare [[ ]] [QA r10]" tests/handlers/stop-check.bats   's = (lambda t, i: t[:i] + t[i:].replace(" || return 1", "", 1))(s, s.rfind("Save what is new since the last memory" + chr(39) + "* ]] || return 1"))'   structural/bash32-portability.bats "beyond its file"
mutate "a hook-budgets (( )) assertion goes back to bare [QA r10]" tests/structural/hook-budgets.bats   's = s.replace("    (( count >= 6 )) || return 1" + chr(10), "    (( count >= 6 ))" + chr(10), 1)'   structural/bash32-portability.bats "beyond its file"
mutate "a pinned file gains one inert assertion over its inherited count [QA r10]" tests/unit/lib-jq.bats   's = s + chr(10) + "@test " + chr(34) + "mutant" + chr(34) + " {" + chr(10) + "    [[ 1 -eq 1 ]]" + chr(10) + "    true" + chr(10) + "}" + chr(10)'   structural/bash32-portability.bats "beyond its file"
mutate "the launcher drops the PATH: prefix from the where.exe lookup [QA r10 security]" hooks-handlers/codex-hook.cmd   's = s.replace("where.exe $PATH:git.exe", "where.exe git.exe", 1)'   structural/codex-manifest.bats "SUBFOLDER"
mutate "the README table loses the idle-wake gap row [QA r10]" ../README.md   's = s.replace("| A message that arrives while your assistant is idle wakes it | yes | not available: it arrives with the next thing that happens in the session |" + chr(10), "", 1)'   structural/codex-docs-and-eol.bats "not-available row for every gap"
mutate "the Windows uninstaller calls findstr by bare name again [QA r10 security]" setup/uninstall.bat   's = s.replace("%SystemRoot%" + chr(92) + "System32" + chr(92) + "findstr.exe /i /l /c:" + chr(34) + "codex" + chr(34), "findstr /i /l /c:" + chr(34) + "codex" + chr(34), 1)'   structural/codex-docs-and-eol.bats "bare name"

# ---- #31746 round 2: the formation membership gate ------------------------------------------
# Each break is one way the gate could stop doing its job; formation-gate.bats must refuse every
# one. The first is the gate removed outright: every registration put back as it was before it.
# The one marked Windows can only refuse on Windows, where the cmd launcher runs.
mutate "hooks.json loses the gate: the pre-gate registrations come back [31746 gate, 31844 form]" hooks/hooks.json   's = __import__("re").sub("sh -c " + chr(39) + "d=[^\n]*?hook-guard[.]sh formation-check; fi; fi; exit 0" + chr(39), lambda m: "bash -c " + chr(92) + chr(34) + "[ -f ~/.claude/mmry/hooks-handlers/formation-check.sh ] || exit 0; bash ~/.claude/mmry/hooks-handlers/hook-guard.sh formation-check" + chr(92) + chr(34), s)'   structural/formation-gate.bats "gate 1 claude"
mutate "codex-hooks.json loses the gate: the pre-gate registrations come back [31746 gate, 31844 form]" hooks/codex-hooks.json   's = __import__("re").sub("sh -c " + chr(39) + "for f in [^\n]*?done; exit 0" + chr(39) + " mmry-formation-gate ", lambda m: "sh ", s)'   structural/formation-gate.bats "gate 1 codex"
# #33903: the Codex approval hook runs only for Formation members. codex-approval-gate.bats must
# refuse the gate taken off the PermissionRequest registration, and the cmd launcher letting
# formation-waiting past its membership gate.
mutate "the Codex PermissionRequest loses its membership gate [33903]" hooks/codex-hooks.json   's = __import__("re").sub("sh -c " + chr(39) + "for f in [^\n]*?done; exit 0" + chr(39) + " mmry-formation-gate (?=[^\n]*formation-waiting)", lambda m: "sh ", s)'   structural/codex-approval-gate.bats "TC1: no membership, the registered"
mutate "the Windows launcher lets formation-waiting past the membership gate [33903]" hooks-handlers/codex-hook.cmd   's = s.replace("if /i " + chr(34) + "%~1" + chr(34) + "==" + chr(34) + "formation-waiting" + chr(34) + " if " + chr(34) + "%~2" + chr(34) + "==" + chr(34) + chr(34) + " goto :formation_gate\n", "", 1)'   structural/codex-approval-gate.bats "gate: the Windows launcher"
# #31844: leftover memberships. Each of these must turn a formation-stale-membership.bats check red.
mutate "the Claude Code gate goes machine-wide again: a member elsewhere opens it [31844]" hooks/hooks.json   's = s.replace("if [ -n " + chr(92) + chr(34) + "$s" + chr(92) + chr(34) + " ]; then", "if [ -n " + chr(92) + chr(34) + chr(92) + chr(34) + " ]; then")'   structural/formation-stale-membership.bats "with ANOTHER session"
mutate "the Codex scan counts delivery locks as membership again [31844]" hooks/codex-hooks.json   's = s.replace("case " + chr(92) + chr(34) + "${f##*/}" + chr(92) + chr(34) + " in .mmry-formation-cs-*) continue ;; .mmry-formation-poll-*) continue ;; .mmry-formation-handover-*) continue ;; .mmry-formation-renewed-*) continue ;; esac; ", "")'   structural/formation-stale-membership.bats "lock FILES never open the fallback"
# REPAIRED (#31844 QA round 2): the sweep moved from session-init.sh to session-start.sh, where the
# hook payload's own session id is known, so the experiment follows it.
mutate "session start no longer sweeps leftover memberships [31844]" hooks-handlers/session-start.sh   's = s.replace("&& mmry_formation_sweep", "&& true")'   structural/formation-stale-membership.bats "removed by the next session start"
# #31844 QA round 2: a genuine member never loses its record to the sweep (requirement 2, F1, D1).
mutate "the sweep removes on age and no watch alone, without asking the service [31844 r2 F1]" hooks-handlers/formation-state.sh   's = s.replace("[[ " + chr(34) + "$MMRY_FS_ANSWER" + chr(34) + " == " + chr(34) + "not-member" + chr(34) + " ]] && doomed+=", "doomed+=")'   structural/formation-stale-membership.bats "member 2a"
mutate "the sweep protects an inherited environment id instead of the payload's [31844 r2 D1]" hooks-handlers/session-start.sh   's = s.replace("mmry_formation_sweep " + chr(34) + "$SESSION_ID" + chr(34), "mmry_formation_sweep " + chr(34) + "${CLAUDE_CODE_SESSION_ID:-$SESSION_ID}" + chr(34))'   structural/formation-stale-membership.bats "member 2 D1"
mutate "the sweep itself runs with no own id [31844 r2 D1]" hooks-handlers/formation-state.sh   's = s.replace("    [[ -n " + chr(34) + "${1:-}" + chr(34) + " ]] || return 0\n    mmry_formation_safe_sid", "    mmry_formation_safe_sid")'   structural/formation-stale-membership.bats "sweep itself refuses"
mutate "a member:false under a non-2xx status is read as an answer [31844 r2 F1]" hooks-handlers/formation-state.sh   's = s.replace("        *) return 0 ;;\n    esac\n    member=", "    esac\n    member=")'   structural/formation-stale-membership.bats "other than 2xx"
mutate "an unreachable service no longer stops the questions [31844 r2 bounded]" hooks-handlers/formation-state.sh   's = s.replace("[[ " + chr(34) + "$MMRY_FS_ANSWER" + chr(34) + " == " + chr(34) + "stop" + chr(34) + " ]] && break", "true")'   structural/formation-stale-membership.bats "forty stale records"
mutate "the per-start question cap is ignored [31844 r2 bounded]" hooks-handlers/formation-state.sh   's = s.replace("(( asks < asks_max && per > 0 )) || break", "(( per > 0 )) || break")'   structural/formation-stale-membership.bats "at most MMRY_FORMATION_SWEEP_MAX_ASKS"
mutate "the sweep's time budget is ignored [31844 r2 bounded]" hooks-handlers/formation-state.sh   's = s.replace("(( SECONDS - started + per <= budget )) || break", "true")'   structural/formation-stale-membership.bats "time budget"
mutate "a record whose name was rewritten is asked about [31844 r2 F1]" hooks-handlers/formation-state.sh   's = s.replace("[[ " + chr(34) + "$sid" + chr(34) + " == *_* ]] && continue", "true")'   structural/formation-stale-membership.bats "not the session id as written"
mutate "a member's checks stop refreshing its record [31844]" hooks-handlers/formation-check.sh   's = s.replace("mmry_formation_state_refresh " + chr(34) + "$session_id" + chr(34) + " || true", "true")'   structural/formation-stale-membership.bats "refresh 2: a member"
mutate "the service saying member:false leaves the record behind [31844]" hooks-handlers/formation-check.sh   's = s.replace("{ _fc_forget_membership; return 1; }", "return 1")'   structural/formation-stale-membership.bats "no longer a member"
# #31844 QA round 3: every stale record is reached (requirement 1), and only a collected record is removed (security).
mutate "a member the service vouches for is not refreshed [31844 r3]" hooks-handlers/formation-state.sh   's = s.replace("[[ " + chr(34) + "$MMRY_FS_ANSWER" + chr(34) + " == " + chr(34) + "member" + chr(34) + " ]] && _mmry_formation_sweep_refresh", "false && _mmry_formation_sweep_refresh")'   structural/formation-stale-membership.bats "ten quiet members"
mutate "the questions go in the same fixed order at every start [31844 r3]" hooks-handlers/formation-state.sh   's = s.replace("while (( i > 0 )) && (( ages[i - 1] > mtime )); do", "while false; do")'   structural/formation-stale-membership.bats "stale longest is asked first"
mutate "the record-name filter is removed [31844 r3]" hooks-handlers/formation-state.sh   's = s.replace("        [[ " + chr(34) + "$name" + chr(34) + " =~ $_MMRY_FS_RECORD_RE ]] || continue\n", "")'   structural/formation-stale-membership.bats "byte outside"
mutate "a stat line is trusted without matching a collected record [31844 r3]" hooks-handlers/formation-state.sh   's = s.replace("        (( known )) || continue\n", "")'   structural/formation-stale-membership.bats "forged line"
mutate "the question names formation 1 instead of the record's own (QA M5) [31844 r3]" hooks-handlers/formation-state.sh   's = s.replace("_mmry_formation_sweep_ask " + chr(34) + "$fid" + chr(34), "_mmry_formation_sweep_ask " + chr(34) + "1" + chr(34))'   structural/formation-stale-membership.bats "ten quiet members"
mutate "the Claude Code gate opens without a membership file [31746 gate]" hooks/hooks.json   's = s.replace("if [ -n " + chr(92) + chr(34) + "$m" + chr(92) + chr(34) + " ]; then", "if true; then")'   structural/formation-gate.bats "gate 1 claude"
mutate "one Claude Code registration's gate drifts to a hard-coded /tmp [31746 gate]" hooks/hooks.json   's = s.replace("${TMPDIR:-/tmp}", "/tmp", 1)'   structural/formation-gate.bats "gate 4: every formation-check"
mutate "the gate takes a lock directory for a membership file [31746 gate]" hooks/hooks.json   's = s.replace("[ -f " + chr(92) + chr(34) + "$f" + chr(92) + chr(34), "[ -e " + chr(92) + chr(34) + "$f" + chr(92) + chr(34))'   structural/formation-gate.bats "lock DIRECTORY"
mutate "the Windows launcher no longer exits when there is no membership file [31746 gate]" hooks-handlers/codex-hook.cmd   's = s.replace("if not defined MMRY_MEMBER exit /b 0" + chr(10), "", 1)'   structural/formation-gate.bats "launcher's first step"
mutate "the Windows launcher ignores TMPDIR [31746 gate, Windows]" hooks-handlers/codex-hook.cmd   's = s.replace("if not defined TMPDIR goto :gate_usertemp", "goto :gate_usertemp", 1)'   structural/formation-gate.bats "gate 3 windows codex"

# #33967: the per-message checks finish inside their limits on Codex for Windows. Each break adds back
# one process the budget took out, or one limit the held condition depends on; codex-per-message-in-
# time.bats must refuse every one. The budget experiments can only refuse on Windows, where the job
# object counts.
mutate "the launcher finds git with for /f over where.exe again [33967 budget]" hooks-handlers/codex-hook.cmd   's = s.replace("if defined PATH call :from_path\n", "for /f " + chr(34) + "delims=" + chr(34) + " %%G in (" + chr(39) + "%MMRY_SYS32%" + chr(92) + "where.exe $PATH:git.exe 2^>nul" + chr(39) + ") do if not defined MMRY_GIT_BASH if exist " + chr(34) + "%%~dpG.." + chr(92) + "bin" + chr(92) + "bash.exe" + chr(34) + " set " + chr(34) + "MMRY_GIT_BASH=%%~dpG.." + chr(92) + "bin" + chr(92) + "bash.exe" + chr(34) + "\n", 1)'   structural/codex-per-message-in-time.bats "budget windows"
mutate "codex-hook.sh resolves its folder with a fork again [33967 budget]" hooks-handlers/codex-hook.sh   's = s.replace("        HANDLER_DIR=" + chr(34) + "$PWD" + chr(34) + "\n", "        HANDLER_DIR=" + chr(34) + "$(pwd)" + chr(34) + "\n", 1)'   structural/codex-per-message-in-time.bats "budget windows"
mutate "codex-hook.sh starts the per-message handler as a child bash again [33967 budget]" hooks-handlers/codex-hook.sh   's = s.replace("        ( set +o posix; source " + chr(34) + "$TARGET" + chr(34) + " " + chr(34) + "$@" + chr(34) + " )\n", "        bash " + chr(34) + "$TARGET" + chr(34) + " " + chr(34) + "$@" + chr(34) + "\n", 1)'   structural/codex-per-message-in-time.bats "budget windows"
mutate "stop-check stamps its marker with touch again [33967 budget]" hooks-handlers/stop-check.sh   's = s.replace("    : > " + chr(34) + "$MARKER" + chr(34) + " 2>/dev/null || return\n", "    touch " + chr(34) + "$MARKER" + chr(34) + " 2>/dev/null || return\n", 1)'   structural/codex-per-message-in-time.bats "budget windows: every"
mutate "the Foundation deadline no longer counts the launch [33967]" hooks-handlers/userpromptsubmit-foundation.sh   's = s.replace("        DEADLINE=$(( DEADLINE - _FND_LAUNCH ))\n", "", 1)'   structural/codex-per-message-in-time.bats "launch of 8 s"
mutate "a Foundation part whose launch used the whole deadline still runs [33967]" hooks-handlers/userpromptsubmit-foundation.sh   's = s.replace("        if (( _FND_LAUNCH >= DEADLINE + 2 )); then\n            _mmry_fnd_mark_cut\n            exit 0\n        fi\n", "", 1)'   structural/codex-per-message-in-time.bats "launch used 17 s"
mutate "stop-check ignores a launch that used its time [33967]" hooks-handlers/stop-check.sh   's = s.replace("(( _mmry_sc_launch < 6 )) || exit 0\n", "", 1)'   structural/codex-per-message-in-time.bats "R2: stop-check"
mutate "codex-hook.sh no longer hands the launch to the handler [33967]" hooks-handlers/codex-hook.sh   's = s.replace("        export MMRY_HOOK_LAUNCH_SECS=" + chr(34) + "$_mmry_launch" + chr(34) + "\n", "", 1)'   structural/codex-per-message-in-time.bats "R1+R2"
mutate "the launcher no longer stamps every handler [33967]" hooks-handlers/codex-hook.cmd   's = s.replace("set " + chr(34) + "MMRY_CODEX_HOOK_STARTED=%TIME%" + chr(34) + "\n", "if /i " + chr(34) + "%~1" + chr(34) + "==" + chr(34) + "session-init" + chr(34) + " set " + chr(34) + "MMRY_CODEX_HOOK_STARTED=%TIME%" + chr(34) + "\n", 1)'   structural/codex-per-message-in-time.bats "stamp windows"
mutate "the PATH scan accepts a relative entry [33967 security]" hooks-handlers/codex-hook.cmd   's = s.replace("        if defined MMRY_PE_ABS (\n", "        if defined MMRY_PE (\n", 1)'   structural/codex-per-message-in-time.bats "security windows"
mutate "the PATH walk keeps the quotes in PATH [33967 path]" hooks-handlers/codex-hook.cmd   's = s.replace("set " + chr(34) + "MMRY_PS=!PATH:" + chr(34) + "=!" + chr(34) + "\n", "set " + chr(34) + "MMRY_PS=!PATH!" + chr(34) + "\n", 1)'   structural/codex-per-message-in-time.bats "path windows"
mutate "the PATH walk copies each entry with delayed expansion on again [33967 security]" hooks-handlers/codex-hook.cmd   's = s.replace("    setlocal disabledelayedexpansion\n", "    setlocal enabledelayedexpansion\n", 1)'   structural/codex-per-message-in-time.bats "holding !NAME!"
mutate "the launcher leaves delayed expansion to the machine's default [33967 security]" hooks-handlers/codex-hook.cmd   's = s.replace("setlocal enableextensions disabledelayedexpansion\n", "setlocal enableextensions\n", 1)'   structural/codex-per-message-in-time.bats "walk itself"
mutate "the PATH walk's answer is set before the walk's own setlocal ends, and lost [33967 path]" hooks-handlers/codex-hook.cmd   's = s.replace("do endlocal & endlocal & endlocal & set ", "do endlocal & endlocal & set ", 1)'   structural/codex-per-message-in-time.bats "walk itself"
mutate "a sourced per-message handler keeps the POSIX mode of sh [33967 sh form]" hooks-handlers/codex-hook.sh   's = s.replace("( set +o posix; source ", "( source ", 1)'   structural/codex-per-message-in-time.bats "sh form: the sourced"
# Round 4 (#33967 live proof: stop-check failed at its 10 s limit). stop-check's quiet message ends in
# cmd from the record beside its marker, and its prompt runs in codex-hook.sh's own shell. Each break
# undoes one piece of that, or one of the launcher's reasons not to trust the record.
mutate "the launcher no longer ends a quiet stop-check in cmd [33967 r4 budget]" hooks-handlers/codex-hook.cmd   's = s.replace("if /i " + chr(34) + "%~1" + chr(34) + "==" + chr(34) + "stop-check" + chr(34) + " if defined MMRY_SQ_QUIET exit /b 0\n", "", 1)'   structural/codex-per-message-in-time.bats "budget windows: every"
mutate "codex-hook.sh runs stop-check in a subshell again [33967 r4 budget]" hooks-handlers/codex-hook.sh   's = s.replace("            source " + chr(34) + "$TARGET" + chr(34) + " " + chr(34) + "$@" + chr(34) + "\n            exit 0\n", "            ( source " + chr(34) + "$TARGET" + chr(34) + " " + chr(34) + "$@" + chr(34) + " )\n            exit 0\n", 1)'   structural/codex-per-message-in-time.bats "not a subshell"
mutate "codex-hook.sh no longer discards stop-check's exit code [33967 r4]" hooks-handlers/codex-hook.sh   's = s.replace("            trap " + chr(39) + "exit 0" + chr(39) + " EXIT\n", "", 1)'   structural/codex-per-message-in-time.bats "not a subshell"
mutate "stop-check keeps the POSIX mode of sh again [33967 r4 sh form]" hooks-handlers/codex-hook.sh   's = s.replace("            set +o posix\n            trap ", "            trap ", 1)'   structural/codex-per-message-in-time.bats "sh form: the sourced"
mutate "the launcher ignores the record's date [33967 r4]" hooks-handlers/codex-hook.cmd   's = s.replace("if not " + chr(34) + "!MMRY_SQ_REC:~6!" + chr(34) + "==" + chr(34) + "!MMRY_CODEX_HOOK_DATE!" + chr(34) + " goto :stop_check_loud\n", "", 1)'   structural/codex-per-message-in-time.bats "quiet windows: the launcher ends"
mutate "the launcher's quiet time has no end [33967 r4]" hooks-handlers/codex-hook.cmd   's = s.replace("if !MMRY_SQ_AGE! geq 880 goto :stop_check_loud\n", "if !MMRY_SQ_AGE! geq 99999 goto :stop_check_loud\n", 1)'   structural/codex-per-message-in-time.bats "quiet windows: the launcher ends"
mutate "the launcher trusts a record from the future [33967 r4]" hooks-handlers/codex-hook.cmd   's = s.replace("if !MMRY_SQ_AGE! lss 0 goto :stop_check_loud\n", "", 1)'   structural/codex-per-message-in-time.bats "quiet windows: the launcher ends"
mutate "the launcher ignores a waiting renewal turn [33967 r4]" hooks-handlers/codex-hook.cmd   's = s.replace("if exist " + chr(34) + "%MMRY_SQ_DIR%" + chr(92) + ".mmry-renewal-turn-*" + chr(34) + " exit /b 0\n", "", 1)'   structural/codex-per-message-in-time.bats "quiet windows: the launcher ends"
mutate "the launcher trusts a record with no marker beside it [33967 r4]" hooks-handlers/codex-hook.cmd   's = s.replace("if not exist " + chr(34) + "%MMRY_SQ_DIR%" + chr(92) + ".mmry-stop-checked" + chr(34) + " exit /b 0\n", "", 1)'   structural/codex-per-message-in-time.bats "quiet windows: the launcher ends"
mutate "the launcher trusts a TMPDIR that is not absolute [33967 r4]" hooks-handlers/codex-hook.cmd   's = s.replace("if not defined MMRY_SQ_ABS exit /b 0\n", "", 1)'   structural/codex-per-message-in-time.bats "quiet windows: the launcher ends"
mutate "the launcher takes the record's seconds without checking they are digits [33967 r4]" hooks-handlers/codex-hook.cmd   's = s.replace("for /f " + chr(34) + "delims=0123456789" + chr(34) + " %%X in (" + chr(34) + "!MMRY_SQ_RS!x" + chr(34) + ") do if not " + chr(34) + "%%X" + chr(34) + "==" + chr(34) + "x" + chr(34) + " goto :stop_check_loud\n", "", 1)'   structural/codex-per-message-in-time.bats "quiet windows: the launcher ends"
mutate "stop-check keeps an old record when the launcher handed it none [33967 r4]" hooks-handlers/stop-check.sh   's = s.replace("    elif [[ -e " + chr(34) + "$_MMRY_SC_CMD_FILE" + chr(34) + " ]]; then\n        : > " + chr(34) + "$_MMRY_SC_CMD_FILE" + chr(34) + " 2>/dev/null\n", "", 1)'   structural/codex-per-message-in-time.bats "writes the launcher"
# Round 5 (#33967 round 4 live measurement: at a load of 496 ms, stop-check's prompting path failed at its
# 10 s limit beside a 9.5 s floor). codex-hook.cmd says the prompt itself, from a clock codex-hook.sh leaves
# it. Each break undoes one piece of that, or one of the launcher's reasons to let stop-check run instead.
mutate "the launcher no longer says a prompting stop-check in cmd [33967 r5 budget]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if /i " + Q + "%~1" + Q + "==" + Q + "stop-check" + Q + " call :stop_check_say\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "the launcher hands its seconds and date to stop-check only [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if /i not " + Q + "%MMRY_HANDLER%" + Q + "==" + Q + "stop-check" + Q + " call :launch_clock\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "codex-hook.sh leaves the launcher no clock [33967 r5]" hooks-handlers/codex-hook.sh   'Q=chr(34); s = s.replace("                printf " + chr(39) + "%05d %s %s" + chr(39) + " " + Q + "$_mmry_ck_s" + Q, "                : " + chr(39) + "%05d %s %s" + chr(39) + " " + Q + "$_mmry_ck_s" + Q, 1)'   structural/codex-stop-check-in-cmd.bats "leaves the launcher a clock"
mutate "codex-hook.sh writes a clock across midnight [33967 r5]" hooks-handlers/codex-hook.sh   's = s.replace("(( _mmry_ck_l < 86400 && _mmry_ck_s >= _mmry_ck_l ))", "(( _mmry_ck_l < 86400 ))", 1)'   structural/codex-stop-check-in-cmd.bats "leaves the launcher a clock"
mutate "codex-hook.sh rewrites the clock on every launch [33967 r5]" hooks-handlers/codex-hook.sh   's = s.replace("_mmry_ck_s - 10#${BASH_REMATCH[1]} >= 60 ))", "_mmry_ck_s - 10#${BASH_REMATCH[1]} >= 0 ))", 1)'   structural/codex-stop-check-in-cmd.bats "leaves the launcher a clock"
mutate "the launcher trusts another day's clock [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_GO if not " + Q + "!MMRY_SS_C:~17!" + Q + "==" + Q + "!MMRY_CODEX_HOOK_DATE!" + Q + " set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher trusts a clock ahead of this launch [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_GO if !MMRY_SS_SINCE! lss 0 set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher's digit check passes letters [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_W set " + Q + "MMRY_SS_GO=" + Q + "\n", "")'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher takes a last save of any length [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_SV if defined MMRY_SS_GO if " + Q + "!MMRY_SS_SV:~9,1!" + Q + "==" + Q + Q + " set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher takes a clock past 2147483647 [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_GO if " + Q + "!MMRY_SS_E!" + Q + " gtr " + Q + "2147483647" + Q + " set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher prompts inside stop-check's quiet time by the marker's time [33967 r5]" hooks-handlers/codex-hook.cmd   's = s.replace("if !MMRY_SS_AGE! lss 900 set ", "if !MMRY_SS_AGE! lss 0 set ", 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher prompts with a renewal turn waiting [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_GO if exist " + Q + "!MMRY_SS_DIR!" + chr(92) + ".mmry-renewal-turn-*" + Q + " set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher prompts without the launcher's record beside the marker [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_HAS if not defined MMRY_SS_R set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1); s = s.replace("if defined MMRY_SS_HAS if defined MMRY_SS_GO if not " + Q + "!MMRY_SS_R:~5,1!" + Q + "==" + Q + " " + Q + " set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1); s = s.replace("if defined MMRY_SS_HAS if defined MMRY_SS_GO set " + Q + "MMRY_SS_W=!MMRY_SS_R:~0,5!" + Q, "if defined MMRY_SS_R if defined MMRY_SS_GO set " + Q + "MMRY_SS_W=!MMRY_SS_R:~0,5!" + Q, 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher takes a count with a leading zero [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_N if defined MMRY_SS_GO if " + Q + "!MMRY_SS_N:~0,1!" + Q + "==" + Q + "0" + Q + " if not " + Q + "!MMRY_SS_N!" + Q + "==" + Q + "0" + Q + " set " + Q + "MMRY_SS_GO=" + Q + "\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "where cmd cannot be sure"
mutate "the launcher prompts though a save landed since the marker [33967 r5]" hooks-handlers/codex-hook.cmd   's = s.replace("if !MMRY_SS_SV! geq !MMRY_SS_AT! >", "if 1==0 >", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "the launcher does not count the firing [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_GO set /a " + Q + "MMRY_SS_N+=1" + Q + "\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "the launcher drops the escalation [33967 r5]" hooks-handlers/codex-hook.cmd   's = s.replace("if defined MMRY_SS_GO if !MMRY_SS_N! geq 3 set ", "if defined MMRY_SS_GO if !MMRY_SS_N! geq 99 set ", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "the launcher drops the last save's minutes [33967 r5]" hooks-handlers/codex-hook.cmd   's = s.replace("if !MMRY_SS_MIN! geq 1 set ", "if !MMRY_SS_MIN! geq 99999 set ", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "the launcher writes no record beside the marker [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if defined MMRY_SS_GO <nul >" + Q + "!MMRY_SS_MK!.cmd" + Q + " 2>nul set /p ", "if 1==0 <nul >" + Q + "!MMRY_SS_MK!.cmd" + Q + " 2>nul set /p ", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "the launcher writes the marker's time as its seconds of the day [33967 r5]" hooks-handlers/codex-hook.cmd   's = s.replace("2>nul echo !MMRY_SS_NOW!\n", "2>nul echo !MMRY_CODEX_HOOK_SECS!\n", 1)'   structural/codex-stop-check-in-cmd.bats "r5 budget windows"
mutate "a cut stop-check is not said on the next message from cmd [33967 r5]" hooks-handlers/codex-hook.cmd   'Q=chr(34); s = s.replace("if /i " + Q + "%~1" + Q + "==" + Q + "stop-check" + Q + " if defined MMRY_SQ_SAID exit /b 0\n", "", 1)'   structural/codex-stop-check-in-cmd.bats "said on the next message"

echo
if [[ -n "${MMRY_MUTATION_DRYRUN:-}" ]]; then
    echo "=== DRY RUN: patterns that still apply: $DRYRUN_OK   stale or broken: $ERRORS   (checked $RUN of $TOTAL) ==="
else
echo "=== refused: $REFUSED   survived: $SURVIVED   experiments not performed: $ERRORS   (ran $RUN of $TOTAL) ==="
fi
if [[ -n "${MMRY_MUTATION_FILTER:-}" ]]; then
    echo "FILTERED RUN: only labels containing '${MMRY_MUTATION_FILTER}' were run; $SKIPPED were" >&2
    echo "skipped. This is not a result about the suite, only about the experiments named." >&2
elif [[ "$RUN" -ne "$TOTAL" ]]; then
    echo "INCOMPLETE: this run stopped after $RUN of $TOTAL experiments. Do not report its counts" >&2
    echo "as a result - a truncated run says nothing about the mutations it never reached." >&2
fi
if [[ -n "$SURVIVOR_LIST" ]]; then
    echo "SURVIVING MUTANTS - these assertions cannot fail:${SURVIVOR_LIST}" >&2
fi
if [[ -n "$ERROR_LIST" ]]; then
    echo "EXPERIMENTS THAT DID NOT RUN. This is a fault in the harness, NOT a finding about a" >&2
    echo "test, and the counts above are incomplete until it is fixed:${ERROR_LIST}" >&2
fi
[[ "$SURVIVED" -eq 0 && "$ERRORS" -eq 0 && ( "$RUN" -eq "$TOTAL" || -n "${MMRY_MUTATION_FILTER:-}" ) ]]
