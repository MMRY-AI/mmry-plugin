#!/usr/bin/env bash
# check-rename-damage.sh - two guards for a rename (#32957 fix round 3). The same file lives in
# MMRY-AI/mmry and MMRY-AI/mmry-plugin.
#
# Why this exists: round 1 of #32957 renamed "format" to "database" as a SUBSTRING, so the Formation
# names that contain it were damaged: mmry_create_formation became mmry_create_databaseion (plugin)
# and readMemoryFormationId became readMemoryDatabaseionId (API tests). Formation is a different
# feature and the ticket says it is not touched. Nothing caught it, because every check looked for
# old names and none looked for names that had gone missing or been mangled.
#
#   1. FORMATION KEPT. Every token on the base ref (default origin/develop) that contains formation
#      or Formation - function, script, route, type, test helper, file path - must still exist,
#      unchanged, in the working tree. One that is gone is reported with where it was.
#      A name a ticket removed on purpose is declared in RETIRED below, with its reason (#31854).
#   2. DAMAGED WORDS. No token in a tracked file may join a letter onto database or entry where no
#      name means it: databaseion, entryion, mydatabase. A token is split at case changes, digits,
#      _ - . and /, and each piece holding database, entry or entries must be exactly database,
#      databases, entry or entries, or one of the intended joins listed in INTENDED below.
#
# Usage: bash scripts/check-rename-damage.sh [--base REF] [--root DIR]
#   --root DIR   a checkout to read (default: this repository); it must be a git work tree.
# Exit 0 clean, 1 with one line per finding, 2 when the base ref or the tree cannot be read.
# Portable to the bash 3.2, BSD awk and BSD sort macOS ships; git grep does the reading.

set -u
base="origin/develop"
root=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --base) base="${2:-}"; shift 2 ;;
        --root) root="${2:-}"; shift 2 ;;
        *) echo "check-rename-damage: unknown argument: $1" >&2; exit 2 ;;
    esac
done
[ -n "$root" ] || root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" 2>/dev/null || { echo "check-rename-damage: cannot read $root" >&2; exit 2; }
git rev-parse --is-inside-work-tree > /dev/null 2>&1 || { echo "check-rename-damage: $root is not a git work tree" >&2; exit 2; }
git rev-parse --verify --quiet "$base^{commit}" > /dev/null || { echo "check-rename-damage: no such base ref: $base (fetch it first)" >&2; exit 2; }

tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:?}"' EXIT
findings=0
report() { findings=$((findings + 1)); printf '%s\n' "$1"; }

# Files outside the product: vendored libraries and recorded evidence are history, not names.
# The guard and its self-test name the damage they look for, so they are not read.
EXCLUDE=":(exclude)mmry/tests/libs/** :(exclude)docs/evidence/** :(exclude)**/node_modules/** :(exclude)scripts/check-rename-damage.sh :(exclude)scripts/testing_VerifyCheckRenameDamage.sh"

# ---- 1. Formation kept ---------------------------------------------------------------------------
# A name: letters, digits and _, joined by - . or / (formation-start.sh, /api/formations/{id}/close-out).
TOKEN='[A-Za-z0-9_][A-Za-z0-9_./-]*[Ff]ormation[A-Za-z0-9_./-]*|[Ff]ormation[A-Za-z0-9_./-]*'
# shellcheck disable=SC2086
git grep -h -o -I -E "$TOKEN" "$base" -- . $EXCLUDE 2>/dev/null | sed -e 's|[./-]*$||' | LC_ALL=C sort -u > "$tmp/base"
# shellcheck disable=SC2086
git grep -h -o -I -E "$TOKEN" -- . $EXCLUDE 2>/dev/null | sed -e 's|[./-]*$||' | LC_ALL=C sort -u > "$tmp/head"
nbase="$(wc -l < "$tmp/base" | tr -d ' ')"
if [ "$nbase" -lt 20 ]; then
    echo "check-rename-damage: found only $nbase Formation names on $base; refusing to call that a pass" >&2
    exit 2
fi
LC_ALL=C comm -23 "$tmp/base" "$tmp/head" > "$tmp/gone"
# Retired names: Formation names a ticket removed on purpose, each with why and the ticket that
# retired it. A name listed here is not reported when it is gone, or gone from code. The match is
# the whole name, so a longer name that begins with a listed one is still reported. Only this guard
# reads the list; guard 2 does not. Add a name only in the change that removes it.
#   Formations.GetByIdAsync: #31854 moved the connector's status tool, the last caller through the
#     Formations accessor, from the acting read to the member read (GetForMemberAsync), so nothing
#     calls the acting read by this name any more.
#   mmry/hooks-handlers/formation-claim.sh: #36031 gave Codex the formation_claim, formation_release
#     and formation_claims tools, so the Codex skill no longer shows the claim script by its installed
#     path (a script run in Codex's sandbox has no network). The script itself, its name and every
#     other mention of it are unchanged.
RETIRED=" Formations.GetByIdAsync mmry/hooks-handlers/formation-claim.sh "
retired() { case "$RETIRED" in *" $1 "*) return 0 ;; esac; return 1; }
while IFS= read -r name; do
    [ -n "$name" ] || continue
    retired "$name" && continue
    where="$(git grep -l -w -F "$name" "$base" -- . 2>/dev/null | head -1 | sed "s|^$base:||")"
    report "formation name gone: $name (on $base in $where)"
done < "$tmp/gone"
# Code, not words about code. A name that is in the repository only inside a comment, a Markdown page
# or a workflow file is not kept: renaming mmry_create_formation away and leaving "# calls
# mmry_create_formation" must fail. So every name that the CODE of the base uses (function
# definitions and calls, methods, test names, routes in code strings: shell, C#, TypeScript, JavaScript
# and SQL files, comment text removed) must still appear in code in the working tree. The two repos
# hold different languages, so each pass simply finds nothing where there are no such files.
# Self-tests (testing_Verify*.sh) are left out: they name identifiers inside the changes they plant.
CODE_EXCLUDE=":(exclude)mmry/tests/libs/** :(exclude)docs/evidence/** :(exclude)**/node_modules/** :(exclude)**/bin/** :(exclude)**/obj/** :(exclude)**/testing_Verify*.sh :(exclude)scripts/check-rename-damage.sh :(exclude)scripts/testing_VerifyCheckRenameDamage.sh"
# Each stripper drops whole-line comments and trailing ones. A // is a comment only after a space or
# at the start of a line, so the // in https:// is kept.
strip_slash() { sed -E -e 's#^[[:space:]]*(//|/\*|\*).*$##' -e 's#[[:space:]]//.*$##'; }
strip_hash()  { sed -e 's/^[[:space:]]*#.*$//' -e 's/[[:space:]]#.*$//'; }
strip_dash()  { sed -e 's/^[[:space:]]*--.*$//' -e 's/[[:space:]]--[[:space:]].*$//'; }
code_dump() { # $1 = ref, or empty for the working tree
    # shellcheck disable=SC2086
    { git grep -h -I -e '' $1 -- ':(glob)**/*.cs' ':(glob)**/*.ts' ':(glob)**/*.mjs' ':(glob)**/*.js' $CODE_EXCLUDE 2>/dev/null | strip_slash
      git grep -h -I -e '' $1 -- ':(glob)**/*.sh' ':(glob)**/*.bats' $CODE_EXCLUDE 2>/dev/null | strip_hash
      git grep -h -I -e '' $1 -- ':(glob)**/*.sql' $CODE_EXCLUDE 2>/dev/null | strip_dash
    } | grep -o -E "$TOKEN" | sed -e 's|[./-]*$||' | LC_ALL=C sort -u
}
code_dump "$base" > "$tmp/cbase"
code_dump "" > "$tmp/chead"
ncode="$(wc -l < "$tmp/cbase" | tr -d ' ')"
if [ "$ncode" -lt 5 ]; then
    echo "check-rename-damage: found only $ncode Formation names in the code of $base; refusing to call that a pass" >&2
    exit 2
fi
LC_ALL=C comm -23 "$tmp/cbase" "$tmp/chead" | LC_ALL=C comm -23 - "$tmp/gone" > "$tmp/cgone"
while IFS= read -r name; do
    [ -n "$name" ] || continue
    retired "$name" && continue
    # shellcheck disable=SC2086
    where="$(git grep -l -w -F "$name" "$base" -- ':(glob)**/*.cs' ':(glob)**/*.ts' ':(glob)**/*.mjs' ':(glob)**/*.js' ':(glob)**/*.sh' ':(glob)**/*.bats' ':(glob)**/*.sql' $CODE_EXCLUDE 2>/dev/null | head -1 | sed "s|^$base:||")"
    report "formation name gone from code: $name (code on $base in $where; the tree keeps it only in a comment, prose or not at all)"
done < "$tmp/cgone"
# File paths with formation in them.
git ls-tree -r --name-only "$base" | grep -i 'formation' | grep -v '^mmry/tests/libs/' | grep -v '^docs/evidence/' | LC_ALL=C sort > "$tmp/pbase"
git ls-files | grep -i 'formation' | grep -v '^mmry/tests/libs/' | grep -v '^docs/evidence/' | LC_ALL=C sort > "$tmp/phead"
LC_ALL=C comm -23 "$tmp/pbase" "$tmp/phead" | while IFS= read -r p; do [ -n "$p" ] && echo "formation file gone: $p"; done > "$tmp/pgone"
while IFS= read -r line; do report "$line"; done < "$tmp/pgone"

# ---- 2. Damaged words ----------------------------------------------------------------------------
# Intended joins, each with why:
#   aidatabase/aidatabases: the lower-case form of AiDatabase (testing/aidatabases, "aidatabases" in
#     the 084 body verifier); databasez: a deliberately wrong address the link checks plant, so a
#     404 can be proven; apidatabasesidoff: a Markdown anchor GitHub builds from a heading.
#   entryrevision: the EntryRevision column written in capitals in SQL; databasepropertyex: the
#     SQL Server function DATABASEPROPERTYEX.
INTENDED=" aidatabase aidatabases databasez apidatabasesidoff entryrevision databasepropertyex "
# shellcheck disable=SC2086
git grep -n -o -I -i -E '[\]?[A-Za-z0-9_]*(database|entr(y|ies))[A-Za-z0-9_]*' -- . $EXCLUDE 2>/dev/null \
  | awk -v intended="$INTENDED" '
    BEGIN { bs = sprintf("%c", 92) }
    function pieces_bad(s,   out, i, c, prev, next1, n, piece, k, w, bad) {
        # split into pieces: a lower->upper change, an acronym ending, digits and _ start a new piece
        out = ""
        for (i = 1; i <= length(s); i++) {
            c = substr(s, i, 1); prev = (i > 1) ? substr(s, i - 1, 1) : ""
            next1 = (i < length(s)) ? substr(s, i + 1, 1) : ""
            if (c ~ /[A-Z]/ && prev ~ /[a-z0-9]/) out = out " "
            else if (c ~ /[A-Z]/ && prev ~ /[A-Z]/ && next1 ~ /[a-z]/) out = out " "
            if (c ~ /[0-9_]/) { out = out " "; continue }
            out = out c
        }
        n = split(tolower(out), piece, / +/)
        bad = ""
        for (k = 1; k <= n; k++) {
            w = piece[k]
            if (w !~ /database|entry|entries/) continue
            if (w == "database" || w == "databases" || w == "entry" || w == "entries") continue
            if (index(intended, " " w " ")) continue
            # an ordinary English word holding entry: sentry, gentry, reentry
            if (w ~ /^(sentry|sentries|gentry|reentry|reentries|reentrant|reentrancy)$/) continue
            bad = w
        }
        return bad
    }
    {
        # path:line:token
        p = index($0, ":"); rest = substr($0, p + 1); q = index(rest, ":")
        where = substr($0, 1, p + q - 1); tok = substr(rest, q + 1)
        if (substr(tok, 1, 1) == bs) {
            # After a backslash: a Windows path separator (the word follows whole) or a regex escape
            # such as a word boundary (one letter, then the word). Damaged only if neither reads clean.
            w = pieces_bad(substr(tok, 2))
            if (w != "" && pieces_bad(substr(tok, 3)) == "") w = ""
        } else w = pieces_bad(tok)
        if (w != "") printf "damaged word: %s in %s (%s)\n", w, tok, where
    }' > "$tmp/damaged"
while IFS= read -r line; do report "$line"; done < "$tmp/damaged"

if [ "$findings" -gt 0 ]; then
    echo "check-rename-damage: $findings finding(s). A Formation name changed or went missing, or a rename joined a letter onto database or entry." >&2
    exit 1
fi
echo "check-rename-damage: clean ($nbase Formation names on $base all present; no damaged database or entry word)"
exit 0
