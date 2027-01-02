#!/usr/bin/env bash
# test-helper.sh — Common setup for all BATS test files.
# Source via: load '../helpers/test-helper'

# Load BATS libraries
load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/teardown-tmp'

# Set plugin root to the repo's mmry/ directory
# Allow override via env var (set in run-tests.sh or manually)
if [[ -z "${PLUGIN_ROOT:-}" ]]; then
    PLUGIN_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
fi
export PLUGIN_ROOT
export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"

# Ensure a jq is on PATH for the whole suite. #30624: the plugin bundles jq, so a
# jq-less host (e.g. Windows Git Bash) can still run tests that shell out to bare
# `jq`. Prefer a system jq; otherwise shim the bundled binary onto PATH. Inlined
# (not sourced from lib-jq.sh) so lib-jq's `set -euo pipefail` never leaks into
# test shells.
if ! command -v jq >/dev/null 2>&1; then
    _mmry_os="$(uname -s 2>/dev/null || echo unknown)"
    _mmry_arch="$(uname -m 2>/dev/null || echo unknown)"
    case "$_mmry_os" in
        Linux) _mmry_os=linux ;;
        Darwin) _mmry_os=macos ;;
        MINGW*|MSYS*|CYGWIN*|Windows_NT) _mmry_os=windows ;;
    esac
    case "$_mmry_arch" in
        x86_64|amd64) _mmry_arch=amd64 ;;
        arm64|aarch64) _mmry_arch=arm64 ;;
    esac
    _mmry_name="jq-${_mmry_os}-${_mmry_arch}"
    [[ "$_mmry_os" == "windows" ]] && _mmry_name="${_mmry_name}.exe"
    _mmry_bundled="$PLUGIN_ROOT/vendor/jq/${_mmry_name}"
    if [[ -f "$_mmry_bundled" ]]; then
        chmod +x "$_mmry_bundled" 2>/dev/null || true
        _mmry_shim="$(mktemp -d)"
        printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$_mmry_bundled" > "$_mmry_shim/jq"
        chmod +x "$_mmry_shim/jq"
        export PATH="$_mmry_shim:$PATH"
    fi
fi

# Temp directory for test artifacts
export TEST_TMPDIR
TEST_TMPDIR="$(mktemp -d)"

# Override TMPDIR so scripts write to test-controlled location
export TMPDIR="$TEST_TMPDIR"
export MMRY_TMPDIR="$TEST_TMPDIR"

# Per-test HOME, on top of the isolation that already happened (#31434 QA round 2).
#
# THIS IS NO LONGER THE GUARANTEE. It was, for one round, and that was the defect: eleven
# suites never load this file, so the guarantee did not cover them and two rounds of review
# read "isolated in the helper" as "isolated". The isolation now happens in
# helpers/isolate-home.bash, applied from run-tests.sh and from each test directory's
# setup_suite.bash - neither of which a test file can decline.
#
# What remains here is narrower and still worth having: a FRESH home per suite, inside this
# suite's own TEST_TMPDIR, so one suite cannot see what another wrote under ~/.claude.
export HOME="$TEST_TMPDIR/fakehome"
mkdir -p "$HOME/.claude"

# Disable any real config from interfering
export MMRY_CONFIG_FILE="$TEST_TMPDIR/mmry-config.json"
export MMRY_API_URL=""
export MMRY_API_KEY=""
export MMRY_AUTH_METHOD=""

# Clean up after each test
teardown() {
    mmry_teardown_tmp "$TEST_TMPDIR"
}

# mmry_copy_plugin DEST - the plugin at DEST, whole but for its tests, for a test that changes one of its
# files (#36545). Never `cp -R "$PLUGIN_ROOT"`: tests/libs holds bats-core, whose own fixtures include a
# symbolic link Git Bash on Windows cannot create, so that copy fails there. No handler reads tests/.
mmry_copy_plugin() {
    local entry
    mkdir -p "${1:?}" || return 1
    for entry in "$PLUGIN_ROOT"/* "$PLUGIN_ROOT"/.[!.]*; do
        [[ -e "$entry" && "${entry##*/}" != tests ]] || continue
        cp -R "$entry" "$1/" || return 1
    done
}

# Whole seconds now, into the variable named $1: the printf builtin on bash 4.2 and later, date on bash 3.2
# (the bash a Mac ships, which has no printf %(...)T), as the product's _fh_epoch_v reads it (#35032).
mmry_test_epoch_v() {
    local _mmry_te=""
    if (( BASH_VERSINFO[0] > 4 || ( BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2 ) )); then
        printf -v _mmry_te '%(%s)T' -1 2>/dev/null || _mmry_te=""
    fi
    [[ "$_mmry_te" =~ ^[0-9]+$ ]] || _mmry_te="$(date +%s)"
    printf -v "$1" '%s' "$_mmry_te"
}
