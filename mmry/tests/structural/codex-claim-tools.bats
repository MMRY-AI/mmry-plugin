#!/usr/bin/env bats
# codex-claim-tools.bats - the Codex skill and help name the tools a Codex member claims, releases
# and lists Formation areas with, and no longer call claiming untested or script-only (#36031,
# requirement 4, test case 4).
#
# The tool names are read from the tool server's own tools/list answer, not typed here, so a tool
# renamed on the server and not in the docs fails this file. "Claiming" covers the three
# operations: claiming an area, releasing it and listing the claimed areas.
#
# Listing the FORMATIONS on an account (formation-list.sh) is a different operation, still a
# script on Codex and still untested there; the sentences that say so are allowed, as long as they
# do not also say it of claiming.

load '../helpers/test-helper'

setup() {
    SKILL="$PLUGIN_ROOT/skills-codex/memory-system/SKILL.md"
    HELP="$PLUGIN_ROOT/skills-codex/help/SKILL.md"
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
}

# The area tools the server offers: the formation_ tools whose name holds "claim" or "release".
_area_tools() {
    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' \
        | env MMRY_HOST=codex bash "$SERVER" 2>/dev/null \
        | jq -r 'select(.id == 1) | .result.tools[].name' | tr -d '\r' \
        | grep -E '^formation_.*(claim|release)' | sort
}

# Every sentence of $1 that speaks of claiming or of an area, one per line. The file is joined
# into one line first, so a sentence wrapped across lines is read whole.
_claim_sentences() {
    tr -d '\r' < "$1" | tr '\n' ' ' | sed 's/[.!?] /&\n/g' | grep -iE 'claim|an area|areas' || true
}

# The sentences of $1 that call claiming untested, unproven, script-only or without a tool.
_stale_claim_sentences() {
    _claim_sentences "$1" | grep -iE 'not been tested|untested|not tested|no tool|script|not.*proven' || true
}

@test "36031 TC4: the tool server offers the three area tools this file checks" {
    [ "$(_area_tools | tr '\n' ' ')" = "formation_claim formation_claims formation_release " ] || { _area_tools; return 1; }
}

@test "36031 TC4: the Codex skill and help name each area tool" {
    local t f missing=""
    while IFS= read -r t; do
        for f in "$SKILL" "$HELP"; do
            # The skill names a tool in backticks; the help in brackets after the item, (tool).
            grep -qF "\`$t\`" "$f" || grep -qF "($t)" "$f" || missing="${missing} $(basename "$(dirname "$f")")/$t"
        done
    done < <(_area_tools)
    [ -n "$(_area_tools)" ] || { echo "no area tools read from the server"; return 1; }
    [ -z "$missing" ] || { echo "not named:${missing}"; return 1; }
}

@test "36031 TC4: no sentence in the Codex skill or help calls claiming untested or script-only" {
    local f hits=""
    for f in "$SKILL" "$HELP"; do
        hits="${hits}$(_stale_claim_sentences "$f" | sed "s|^|$(basename "$(dirname "$f")"): |")"
    done
    [ -z "$hits" ] || { echo "stale sentences:"; echo "$hits"; return 1; }
    # Nor is the claim script shown or tabled for the model to run.
    ! grep -n 'formation-claim\.sh' "$SKILL" "$HELP" || { echo "the claim script is still named"; return 1; }
}

@test "36031 TC4 control: the check finds the sentences this ticket removed" {
    # The sentences as they stood at 435f295, one from each file, each wrapped as it was.
    local old="$BATS_TEST_TMPDIR/old.md"
    printf '%s\n' 'Listing formations and claiming an area have no tool and are scripts, and neither has been' \
        'tested from Codex yet; see the next section.' \
        '- Listing the Formations on your account and claiming an area to work on also work here, through MMRY'"'"'s scripts. They have not been tested from Codex yet.' > "$old"
    [ "$(_stale_claim_sentences "$old" | grep -c .)" -ge 2 ] || { _stale_claim_sentences "$old"; return 1; }
    # And it leaves alone a sentence about listing formations that says nothing of claiming.
    printf '%s\n' 'Listing the active formations has no tool, and it has not been tested from Codex yet.' > "$old"
    [ -z "$(_stale_claim_sentences "$old")" ] || { _stale_claim_sentences "$old"; return 1; }
}
