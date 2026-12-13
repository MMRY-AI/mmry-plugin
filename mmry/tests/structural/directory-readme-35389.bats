#!/usr/bin/env bats
# directory-readme-35389.bats - the listing description says what MMRY runs and what it sends
# (#35389, requirement 2).
#
# The Claude plugin directory shows mmry/README.md as the listing's description. It Blocks a README
# under 40 words, not counting words inside code blocks (pre-submission checklist, "README and
# license"), and its security scan rejects a first submission that sends data somewhere it has not
# disclosed ("Prepare for the security scan"). So the README must name everything the plugin runs on
# the customer's computer (hooks on 10 events, the local tool server, the self-update check) and
# every data item the plugin sends.
#
# THE DATA ITEMS COME FROM THE REQUEST INVENTORY, not from memory: every request in the hook
# handlers, the client library, setup, self-update and the local tool server, with file and line,
# is in plans/MMRY/v1.41/seats/seat2/35389-request-inventory.md. Its "Distinct data items" list is
# copied, label for label, into tests/fixtures/readme-disclosure-35389.tsv with the words the README
# must use for each item. A data item missing from the README fails here.
#
# THE WORDING IS NOT DECIDED HERE. It is customer-facing copy that cmo-mmry drafts or approves and
# Eric approves (#35389 requirement 2). This file checks coverage only, so approved wording passes
# it as long as each item is still named.

load '../helpers/test-helper'

README=""
DISCLOSURE=""

HOOK_EVENTS="SessionStart UserPromptSubmit Stop PreCompact PreToolUse PostToolUse Notification PermissionRequest SubagentStart SubagentStop"
PRIVACY_URL="https://mmryai.com/privacy"
# Filled from the inventory's "Distinct data items" section.
INVENTORY_LABELS="api-key session-id working-directory machine-name client-name memory-text session-summaries search-keywords database-content visibility-settings agent-name task-project-ids feedback formation-content session-title permission-prompt-tool formation-activity login-email-password device-code ip-and-user-agent"

setup() {
    README="$PLUGIN_ROOT/README.md"
    DISCLOSURE="$PLUGIN_ROOT/tests/fixtures/readme-disclosure-35389.tsv"
}

# The README with fenced code blocks and inline code removed.
_prose() {
    awk '/^[[:space:]]*```/ { inblock = !inblock; next } !inblock' "$1" | sed 's/`[^`]*`//g'
}

# Checks README $1 against disclosure list $2. Prints every problem; returns 1 if there is one.
_check_readme() {
    local readme="$1" list="$2" bad=0 words ev label phrase n=0 prose
    [[ -f "$readme" ]] || { echo "no README at $readme"; return 1; }
    prose="$(_prose "$readme")"
    words="$(printf '%s\n' "$prose" | wc -w | tr -d '[:space:]')"
    (( words >= 40 )) || { echo "README has $words words outside code, under 40"; bad=1; }

    for ev in $HOOK_EVENTS; do
        grep -qw -- "$ev" <<<"$prose" || { echo "README does not name the hook event $ev"; bad=1; }
    done
    grep -qiE 'local (tool|MCP) server' <<<"$prose" \
        || { echo "README does not name the local tool server"; bad=1; }
    grep -qiE 'self-update|update check|checks for (a )?(new|newer) (version|release)' <<<"$prose" \
        || { echo "README does not name the self-update check"; bad=1; }
    grep -qF -- "$PRIVACY_URL" "$readme" || { echo "README does not link $PRIVACY_URL"; bad=1; }

    [[ -f "$list" ]] || { echo "no disclosure list at $list"; return 1; }
    while IFS=$'\t' read -r label phrase; do
        label="${label%$'\r'}"; phrase="${phrase%$'\r'}"
        [[ -z "$label" || "$label" == \#* ]] && continue
        n=$((n + 1))
        [[ -n "$phrase" ]] || { echo "disclosure list entry $label has no phrase"; bad=1; continue; }
        grep -qiF -- "$phrase" <<<"$prose" \
            || { echo "README does not disclose $label (looked for: $phrase)"; bad=1; }
    done < "$list"
    (( n > 0 )) || { echo "the disclosure list is empty"; bad=1; }
    { echo "disclosure items checked: $n" >&3; } 2>/dev/null || true
    return "$bad"
}

@test "35389 R2: mmry/README.md names the 10 hook events, the local tool server, the update check, every data item sent, and the privacy policy" {
    run _check_readme "$README" "$DISCLOSURE"
    [[ "$status" -eq 0 ]] || fail "$output"
}

@test "35389 R2: the root README links the privacy policy and points to the plugin README's disclosure" {
    local root_readme="$PLUGIN_ROOT/../README.md"
    grep -qF -- "$PRIVACY_URL" "$root_readme" || fail "the root README does not link $PRIVACY_URL"
    grep -qF -- "mmry/README.md" "$root_readme" || fail "the root README does not point to mmry/README.md"
}

@test "35389 R2: the disclosure list carries every data item label the request inventory names" {
    # The labels the inventory's "Distinct data items" section named on 2026-12-13. A label taken
    # out of the list, so that the README check stops asking for it, fails here.
    local label missing=""
    for label in $INVENTORY_LABELS; do
        grep -q "^${label}"$'\t' "$DISCLOSURE" || missing="$missing $label"
    done
    [[ -z "$missing" ]] || fail "the disclosure list has lost:$missing"
}

# ---- mutation: the README check refuses each gap -------------------------------------------------

_refuses_readme() { # $1 sed program applied to a copy of the README
    local copy="$BATS_TEST_TMPDIR/README.md"
    sed "$1" "$README" > "$copy"
    run _check_readme "$copy" "$DISCLOSURE"
    [[ "$status" -ne 0 ]] || fail "the check passed a README changed by: $1"
}

@test "35389 R2 mutation: the privacy link removed" { _refuses_readme 's#https://mmryai.com/privacy#https://mmryai.com/#g'; }
@test "35389 R2 mutation: a hook event dropped" { _refuses_readme 's/PermissionRequest/permission/g'; }
@test "35389 R2 mutation: the local tool server dropped" { _refuses_readme 's/[Ll]ocal tool server/tool/g; s/[Ll]ocal MCP server/server/g'; }

@test "35389 R2 mutation: each data item, removed on its own, fails the check" {
    local label phrase copy="$BATS_TEST_TMPDIR/README.md" n=0 escaped
    while IFS=$'\t' read -r label phrase; do
        label="${label%$'\r'}"; phrase="${phrase%$'\r'}"
        [[ -z "$label" || "$label" == \#* ]] && continue
        n=$((n + 1))
        # Remove every case-insensitive occurrence of the phrase.
        escaped="$(printf '%s' "$phrase" | sed 's/[][\.*^$/]/\\&/g')"
        sed "s/${escaped}//Ig" "$README" > "$copy"
        run _check_readme "$copy" "$DISCLOSURE"
        [[ "$status" -ne 0 ]] || fail "the check passed a README with no mention of $label ($phrase)"
    done < "$DISCLOSURE"
    (( n > 0 )) || fail "no items to mutate"
}

@test "35389 R2 mutation: a README of 39 words fails" {
    local copy="$BATS_TEST_TMPDIR/README.md"
    {
        printf 'one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty '
        printf 'one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen\n'
        printf '```\n'
        _prose "$README"
        printf '```\n'
    } > "$copy"
    run _check_readme "$copy" "$DISCLOSURE"
    [[ "$status" -ne 0 ]] || fail "the check passed a README with 39 words outside code"
    [[ "$output" == *"under 40"* ]] || fail "it failed, but not on the word count: $output"
}
