#!/usr/bin/env bats
# codex-coordination-words.bats - the words a Codex model reads to pick a Formation tool (#32011, DD-236).
#
# A Codex customer asks in plain words, and the model picks a tool by its title, its description and
# the Codex skill. Until #32011 every Formation tool was titled a "coordination group", which is not a
# product name and now collides with the Coordination Formation: "tell the coordination" matched every
# tool. The lead's ruling (lead-rulings-32011-1.md): retitle them, give every renamed title a check that
# a plain-words request for a Coordination Formation reaches the right tool, and scan mmry/ for the old
# phrase, with a control that proves the scan can see it.
#
# What a BATS file can check is the words the model is given, not the model's choice: that the skill's
# example for each request names the right tool with the right argument, that the tool offers that
# argument, and that no title or description competes with it. The model's choice itself is the Codex
# proof on a real machine (proofs-142.md row D, P9).

setup() {
    PLUGIN_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
    SKILL="$PLUGIN_ROOT/skills-codex/memory-system/SKILL.md"
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
    TOOLS="$(printf '{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n' | env MMRY_HOST=codex bash "$SERVER" | jq -c '.result.tools[]' | tr -d '\r')"
    INSTR="$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}\n' | env MMRY_HOST=codex bash "$SERVER" | jq -r '.result.instructions' | tr -d '\r')"
}

_tool() { jq -c --arg n "$1" 'select(.name == $n)' <<< "$TOOLS"; }

# The old phrase, whole words, any case, with or without a hyphen or a plural.
OLD='coordination[ -]groups?'

# ---- the scan, and its control ------------------------------------------------------------------

@test "32011 words: no file under mmry/ says coordination group" {
    local hits
    hits="$(grep -rniwE "$OLD" "$PLUGIN_ROOT" --exclude-dir=libs --exclude=codex-coordination-words.bats || true)"
    [ -z "$hits" ] || { echo "$hits"; return 1; }
}

@test "32011 words: control: the same scan finds the phrase when it is there" {
    local d="$BATS_TEST_TMPDIR/control"
    mkdir -p "$d"
    printf 'Message the Coordination-Group now.\n' > "$d/a.md"
    printf '"title": "Show the coordination groups"\n' > "$d/b.json"
    printf 'a coordinationgroup is not the phrase, nor is coordination grouping\n' > "$d/c.txt"
    [ "$(grep -rliwE "$OLD" "$d" | sort | xargs -n1 basename | tr '\n' ' ')" = "a.md b.json " ]
}

@test "32011 words: no tool title, description, argument help or server instruction says coordination group" {
    local hits
    hits="$( { printf '%s\n' "$TOOLS" | jq -r '.. | strings'; printf '%s\n' "$INSTR"; } | grep -iwE "$OLD" || true)"
    [ -z "$hits" ] || { echo "$hits"; return 1; }
}

# ---- every renamed title, and the plain words that must reach it ---------------------------------

# A row of the skill's plain-words table: | "words" | `tool` | with |
_row() { tr -d '\r' < "$SKILL" | grep -F "| \"$1\" | \`$2\` |" || true; }

# $1 renamed tool, $2 the plain words for a Coordination Formation, $3 "coordination" when the row must
# set coordination true, or "none" when it must not.
_reaches() {
    local tool="$1" words="$2" want="$3" row t title
    t="$(_tool "$tool")"
    [ -n "$t" ] || { echo "the server offers no $tool"; return 1; }
    title="$(jq -r .title <<< "$t")"
    # Renamed (or new): the title is no longer a coordination group, and says Formation or Team.
    # formation_progress kept its title, "Report progress", which never said it.
    ! grep -qiwE "$OLD" <<< "$title" || { echo "$tool title: $title"; return 1; }
    if [[ "$tool" != formation_progress ]]; then
        [[ "$title" == *Formation* || "$title" == *Team* ]] || { echo "$tool title: $title"; return 1; }
    fi
    [ "$(jq -r .annotations.title <<< "$t")" = "$title" ] || { echo "$tool: annotations.title differs"; return 1; }
    row="$(_row "$words" "$tool")"
    [ -n "$row" ] || { echo "the skill has no example sending \"$words\" to $tool"; return 1; }
    if [[ "$want" == coordination ]]; then
        [[ "$row" == *'`coordination` true'* ]] || { echo "$row"; return 1; }
        [ "$(jq -r '.inputSchema.properties.coordination.type' <<< "$t")" = "boolean" ] || { echo "$tool takes no coordination"; return 1; }
        # The tool's own description tells the model what the argument is for.
        [[ "$(jq -r .description <<< "$t")" == *"Coordination Formation"* ]] || { echo "$t"; return 1; }
    else
        [[ "$row" != *'`coordination` true'* ]] || { echo "$row"; return 1; }
    fi
    # No OTHER example sends the same words somewhere else.
    [ "$(tr -d '\r' < "$SKILL" | grep -cF "| \"$words\" |")" -eq 1 ] || { tr -d '\r' < "$SKILL" | grep -F "| \"$words\" |"; return 1; }
}

@test "32011 words: \"tell the coordination we need Integration tomorrow\" reaches formation_say with coordination" {
    _reaches formation_say "tell the coordination we need Integration tomorrow" coordination
}
@test "32011 words: \"tell my team to pause\" reaches formation_say without coordination" {
    _reaches formation_say "tell my team to pause" none
}
@test "32011 words: \"who is at the table\" reaches formation_roster with coordination" {
    _reaches formation_roster "who is at the table" coordination
}
@test "32011 words: \"start a coordination for the January launch\" reaches formation_start with coordination" {
    _reaches formation_start "start a coordination for the January launch" coordination
}
@test "32011 words: \"give the Portal team the checkout page\" reaches formation_assign with coordination" {
    _reaches formation_assign "give the Portal team the checkout page" coordination
}
@test "32011 words: \"tell the coordination our part is done\" reaches formation_progress with coordination" {
    _reaches formation_progress "tell the coordination our part is done" coordination
}
@test "32011 words: \"read the coordination's close-out record\" reaches formation_report with coordination" {
    _reaches formation_report "read the coordination's close-out record" coordination
}
@test "32011 words: \"close out the coordination\" reaches formation_debrief with coordination" {
    _reaches formation_debrief "close out the coordination" coordination
}
@test "32011 words: \"which seat does my team hold\" reaches formation_status with coordination" {
    _reaches formation_status "which seat does my team hold" coordination
}
@test "32011 words: \"remove member 12 from my team\" reaches formation_remove, which has no Coordination form" {
    _reaches formation_remove "remove member 12 from my team" none
}
@test "32011 words: \"leave the formation\" reaches formation_leave, and never for the coordination" {
    _reaches formation_leave "leave the formation" none
}
@test "32011 words: \"seat my team in the release coordination\" reaches formation_seat" {
    _reaches formation_seat "seat my team in the release coordination" none
}
@test "32011 words: \"take my team out of the coordination\" reaches formation_unseat, not formation_leave" {
    _reaches formation_unseat "take my team out of the coordination" none
    [ -z "$(_row "take my team out of the coordination" formation_leave)" ]
}

# ---- cmo-mmry's cleared wording, word for word (wording-32011-cmo.md) ------------------------------

@test "32011 words: every renamed title is cmo-mmry's W1 to W11, word for word, in title and annotations.title" {
    local pair tool want t
    for pair in \
        "formation_say|Message your Formation" \
        "formation_roster|Show your Formation's roster" \
        "formation_start|Start a Formation" \
        "formation_assign|Assign work in your Formation" \
        "formation_report|Read your Formation's close-out record" \
        "formation_debrief|Close out your Formation" \
        "formation_remove|Remove a member from your Formation" \
        "formation_status|Show this conversation's Formation status" \
        "formation_leave|Leave your Formation" \
        "formation_seat|Seat your Team in a Coordination Formation" \
        "formation_unseat|Give up your Team's seat in its Coordination Formation"; do
        tool="${pair%%|*}"; want="${pair#*|}"
        t="$(_tool "$tool")"
        [ "$(jq -r .title <<< "$t")" = "$want" ] || { echo "$tool title: $(jq -r .title <<< "$t")"; return 1; }
        [ "$(jq -r .annotations.title <<< "$t")" = "$want" ] || { echo "$tool annotations.title: $(jq -r .annotations.title <<< "$t")"; return 1; }
    done
}

@test "32011 words: the README says Coordination Formations work from Codex, with cmo-mmry's W31 paragraph, and no later release" {
    local readme
    readme="$(tr -d '\r' < "$PLUGIN_ROOT/README.md")"
    grep -qxF "Coordination Formations work from Claude Code and from Codex." <<< "$readme" || { echo "W31 line missing"; return 1; }
    grep -qxF "From Codex, ask your assistant in plain words. If you lead a Team, it can start a Coordination Formation, seat your Team in one by its id, take your Team out, and speak there. Anything you ask acts on your own Team unless you name the Coordination Formation. Start your own Formation first: only a Team's lead can start a Coordination Formation or take a seat in one." <<< "$readme" || { echo "W31 paragraph missing"; return 1; }
    ! grep -qiF "Support for Codex comes in a later release" <<< "$readme" || { echo "the old line is still there"; return 1; }
}

# ---- no join, seat or leave path goes through the connector (test case 4) -------------------------

@test "32011 connector: the skill sends no join, seat, start or leave of a Coordination Formation to the mmry_formation_* tools" {
    local s used bad=""
    s="$(tr -d '\r' < "$SKILL")"
    # Every connector tool the skill names by full name, other than the four the 32009 warning names.
    used="$(grep -oE 'mmry_formation_[a-z_]+' <<< "$s" | sort -u)"
    while IFS= read -r t; do
        case "$t" in ''|mmry_formation_join|mmry_formation_leave|mmry_formation_list|mmry_formation_status) ;;
            *) bad="${bad} ${t}" ;; esac
    done <<< "$used"
    [ -z "$bad" ] || { echo "the skill names connector tools:${bad}"; return 1; }
    # The Coordination Formation section names no connector tool at all, and says not to use them.
    local sec; sec="$(awk '/^### Leading your Team at a Coordination Formation/{on=1; print; next} on && /^##/{exit} on{print}' <<< "$s")"
    [ -n "$sec" ] || { echo "no Coordination Formation section"; return 1; }
    ! grep -qE 'mmry_formation_[a-z]' <<< "$sec" || { grep -nE 'mmry_formation_[a-z]' <<< "$sec"; return 1; }
    [[ "$sec" == *'never the `mmry_formation_*` connector tools'* ]] || { echo "$sec"; return 1; }
}

@test "32011 connector: every join, seat, start and leave tool runs the plugin's own script, never another route" {
    local t want block scripts
    for t in formation_join:formation-join.sh formation_start:formation-start.sh formation_seat:formation-seat.sh \
             formation_unseat:formation-seat.sh formation_leave:formation-leave.sh; do
        want="${t#*:}"; t="${t%%:*}"
        # The tool's branch of the argument builder: from its test to the next tool's.
        block="$(tr -d '\r' < "$SERVER" | awk -v t="\"$t\"" '
            on && /^ *elif \$n == "/ {exit}
            index($0, "$n == " t) && /^ *(el)?if \$n == / {on=1}
            on {print}')"
        [ -n "$block" ] || { echo "no branch for $t"; return 1; }
        # Every script it can run is the plugin's own, and it is the one expected.
        scripts="$(grep -oE '\["[a-z-]+\.sh"' <<< "$block" | tr -d '["' | sort -u)"
        [ "$scripts" = "$want" ] || { echo "$t runs: ${scripts:-nothing}"; echo "$block"; return 1; }
    done
    # And no tool description invites the connector, other than the warning that says not to.
    local hits; hits="$(jq -r '.description' <<< "$TOOLS" | grep -oE 'mmry_formation_[a-z_*]+' | grep -v '^mmry_formation_\*$' || true)"
    [ -z "$hits" ] || { echo "$hits"; return 1; }
}
