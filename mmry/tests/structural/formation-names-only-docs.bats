#!/usr/bin/env bats
# formation-names-only-docs.bats - the formation command page and the Codex skill describe a
# names-only list and member-only details (#31854, DD-198; requirements 4 and 5).
#
# The sentences are held here as the customer reads them, with line breaks folded, so a page that
# drops one fails by name. They are the text cmo-mmry approved on 2026-11-21 (W2, W3, W8, and X2, X3, X4 from wording-31854-extra.md). Joining from the list is unchanged and is asserted too, because the
# first plan for this ticket removed it.

setup() {
    ROOT="${BATS_TEST_DIRNAME}/../.."
    CMD="$(tr '\n' ' ' < "${ROOT}/commands/formation.md" | tr -s ' ')"
    CODEX="$(sed 's/^> \{0,1\}//' "${ROOT}/skills-codex/memory-system/SKILL.md" | tr '\n' ' ' | tr -s ' ')"
}

@test "command page: the list is described as every active formation by id and name only" {
    [[ "$CMD" == *"The list shows every active Formation on the account by id, name and type (Team or Coordination Formation) only. A Formation's members, messages, claimed areas, work queue and close-out record are shown only to its current members and the person who created it."* ]]
}

@test "command page: a formation's details are described as for current members and the starter" {
    [[ "$CMD" == *"A Formation's members, messages, claimed areas, work queue and close-out record are shown only to its current members and the person who created it."* ]]
}

@test "command page: roster, status and report each say who can read them and what anyone else gets" {
    local s="Only a current member of the Formation, or the person who created it, can read this. For anyone else, the Formation is not found: that includes another window of the same person that has not joined, an account administrator who is not in the Formation, and a member who has left."
    local n
    n="$(printf '%s' "$CMD" | grep -o -F "$s" | wc -l | tr -d ' ')"
    [ "$n" -ge 3 ]
}

@test "command page: the list is not said to show an objective or a member count" {
    [[ "$CMD" != *"Show the objective and id of each"* ]] || return 1
    [[ "$CMD" != *"active member(s)"* ]] || return 1
    [[ "$CMD" == *"Show the id, name and type of each, ask which one, and stop."* ]]
}

@test "command page: joining from the list is still the guidance" {
    [[ "$CMD" == *"If they gave no id, do not guess. List their active formations so they can pick one:"* ]] || return 1
    [[ "$CMD" == *'hooks-handlers/formation-list.sh'* ]]
}

@test "codex skill: the list is names only and everything else is for members and the starter" {
    [[ "$CODEX" == *"\`mmry_formation_list\` shows every Formation running on the account by id, name and type (Team or Coordination Formation) only. Everything else about a Formation is shown only to its current members and the person who created it."* ]]
}

@test "codex skill: the list script is described as printing ids and names only" {
    [[ "$CODEX" == *"\`formation-list.sh\` shows the Formations a customer can join. It prints each active Formation's id, name and type (Team or Coordination Formation) and nothing else. A Formation's members, messages, claimed areas, work queue and close-out record are shown only to its current members and the person who created it; for anyone else the Formation is not found."* ]]
}

@test "command page: the close-out record is no longer said to be readable by people never in the formation" {
    [[ "$CMD" != *"readable by people who were never in the formation"* ]] || return 1
    [[ "$CMD" == *"this record can be read by every current member and by the person who created the Formation"* ]]
}
