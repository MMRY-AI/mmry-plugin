#!/usr/bin/env bats
# no-permission-samples.bats - #36157 (DD-256 in MMRY-AI/mmry): the plugin ships no sample permission
# list, for Claude Code or for Codex, and no shipped text points a subscriber to one.
#
# From 1.38 (#34651) to 2.24.0 the plugin shipped two samples under examples/, one for Claude Code
# settings and one for Codex rules, and the help page invited subscribers to copy them. A copied
# sample becomes the subscriber's standing permissions, which MMRY can neither see nor maintain, so
# they were withdrawn (Eric Barone, 2026-12-19). Removing them from existing installs is proven by
# tests/handlers/self-update-cleanup.bats and tests/handlers/codex-self-update.bats.
#
#   N-01  release-files.txt names no examples folder and no permission sample.
#   N-02  the tree git tracks under mmry/ holds no examples folder, no Codex rules file and no
#         settings file carrying a permissions block.
#   N-03  no shipped file outside tests/ names a permission sample. tests/ is left out because the
#         update cleanup cases must name the withdrawn files to prove they are removed, and this
#         file must name the words it looks for; no test file is read by a subscriber.

load '../helpers/test-helper'

REPO_ROOT=""

# Words that name a permission sample, read case-blind.
SAMPLE_WORDS='member-permissions|permission samples?|sample permission|samples? you can copy|examples/'

setup() {
    REPO_ROOT="$(cd "$PLUGIN_ROOT/.." && pwd)"
}

@test "N-01 36157: release-files.txt names no examples folder and no permission sample" {
    local hits
    hits="$(tail -n +2 "$PLUGIN_ROOT/release-files.txt" | tr -d '\r' | grep -E -i '^examples/|member-permissions|\.rules$' || true)"
    [[ -z "$hits" ]] || fail "the release file list still ships a permission sample:
$hits"
}

@test "N-02 36157: the shipped tree holds no examples folder, no Codex rules file and no settings file with a permissions block" {
    command -v git >/dev/null 2>&1 || fail "git is needed to read the tree"
    git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
        || fail "not a git checkout; run this suite from a clone of mmry-plugin"
    local files hits="" f
    files="$(git -C "$REPO_ROOT" ls-files -- mmry | sed 's|^mmry/||')"
    hits="$(printf '%s\n' "$files" | grep -E -i '^examples/|member-permissions|\.rules$' || true)"
    [[ -z "$hits" ]] || fail "the tree ships a permission sample:
$hits"
    # A settings-shaped JSON file anywhere outside tests/ that carries an allow or deny list.
    while IFS= read -r f; do
        [[ -n "$f" && "$f" == *.json && "$f" != tests/* ]] || continue
        if grep -q '"permissions"' "$PLUGIN_ROOT/$f" 2>/dev/null \
            && grep -E -q '"(allow|deny)"[[:space:]]*:' "$PLUGIN_ROOT/$f" 2>/dev/null; then
            hits="${hits}${f}"$'\n'
        fi
    done <<< "$files"
    [[ -z "$hits" ]] || fail "a shipped JSON file carries a permissions allow or deny list:
$hits"
}

@test "N-03 36157: no shipped file outside tests/ names a permission sample" {
    local f hits=""
    while IFS= read -r f; do
        f="${f%$'\r'}"
        [[ -n "$f" && "$f" != tests/* && "$f" != */ ]] || continue
        [[ -f "$PLUGIN_ROOT/$f" ]] || continue
        if grep -I -E -i -q -- "$SAMPLE_WORDS" "$PLUGIN_ROOT/$f" 2>/dev/null; then
            hits="${hits}${f}: $(grep -I -E -i -n -m1 -- "$SAMPLE_WORDS" "$PLUGIN_ROOT/$f" | cut -c1-160)"$'\n'
        fi
    done < <(tail -n +2 "$PLUGIN_ROOT/release-files.txt")
    [[ -z "$hits" ]] || fail "shipped text still names a permission sample:
$hits"
}
