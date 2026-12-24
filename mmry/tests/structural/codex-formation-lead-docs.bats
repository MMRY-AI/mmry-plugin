#!/usr/bin/env bats
# codex-formation-lead-docs.bats - the Codex page claims only formation operations proven on Codex,
# and says plainly that a Claude Code session should lead (#31789).
#
# Requirement 4: the Codex customer documentation states only formation capabilities proven on
# Codex. Test case 5: every formation claim on the Codex page names a case proven by test cases 1
# to 4, and no unproven operation is claimed. The page used to say "Formations work, all of them",
# listing eleven operations, when Version 1.25 had proven only joining and receiving a message.
#
# THE PROVEN SET IS WRITTEN DOWN HERE WITH THE TEST CASE THAT PROVES EACH ONE, so a claim added to
# the page without a case fails, and so does a case removed from the page's claim. The live runs of
# test cases 1 to 4 are docs/evidence/31789/README.md (procedure) and live-integration.sh (the
# automated run in the real codex app-server).
#
# #36031 adds area claiming. Its live evidence is test case 5 of 36031, passed on Integration at
# plugin 021ce9c (ClaudeAI/plans/MMRY/v1.43/36031/live-case5-36031-verdict.md). The three new
# phrases name that case as 36031-TC5. Listing the formations on the account stays untested on
# Codex, and the page still says so.
#
# Requirement 0: when an idle Codex lead cannot hear its members, the docs state the limit and
# recommend Claude Code as lead. The page, the skill and the README are each checked for it.

load '../helpers/test-helper'

setup() {
    REPO_ROOT="$(cd "$PLUGIN_ROOT/.." && pwd)"
    PAGE="$REPO_ROOT/docs/codex.md"
    SKILL="$PLUGIN_ROOT/skills-codex/memory-system/SKILL.md"
    README="$REPO_ROOT/README.md"
    PLUGIN_README="$PLUGIN_ROOT/README.md"
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
}

# Each claimed operation, as the page words it, and the test case of #31789 that proves it on Codex.
PROVEN='Start a formation and share its id|TC1
join one by its id|TC1
message the formation or one member|TC3
see the roster|TC3
assign work to a member|TC2
report progress|TC3
read the close-out record|TC4
close the formation out with a debrief|TC4
claim an area of the work|36031-TC5
see who holds each area|36031-TC5
release your claim|36031-TC5
and leave|TC4'

# The formation bullet under "What is the same", joined into one line.
_bullet() {
    tr -d '\r' < "$PAGE" | awk '/^## What is the same/{on=1; next} on && /^## /{exit} on' \
        | awk '/^- \*\*Formations work/{on=1} on && /^- \*\*/ && !/Formations work/{exit} on' | tr '\n' ' ' | tr -s ' '
}

# The part of the bullet that claims something: everything before the not-yet-tested sentence,
# which begins "Listing the formations". If that sentence is missing, the whole bullet is a claim.
_claims() {
    local b; b="$(_bullet)"
    printf '%s' "${b%%Listing the formations*}"
}

@test "TC5: the page has a formation claim, and it is the one this test reads" {
    [ -n "$(_bullet)" ] || { echo "no 'Formations work' bullet under What is the same"; return 1; }
    [[ "$(_bullet)" == *"Formations work, for the operations tested on Codex"* ]] || { _bullet; return 1; }
}

@test "TC5: every proven operation is claimed, and each names its test case" {
    local claims line phrase tc missing=""
    claims="$(_claims)"
    while IFS= read -r line; do
        phrase="${line%%|*}"; tc="${line##*|}"
        [[ "$tc" =~ ^(TC[1-4]|36031-TC5)$ ]] || { echo "$phrase is not mapped to a proving test case: $tc"; return 1; }
        [[ "$claims" == *"$phrase"* ]] || missing="${missing}
  ${phrase} (${tc})"
    done <<< "$PROVEN"
    [ -z "$missing" ] || { echo "proven operations the page does not claim:${missing}"; return 1; }
}

@test "TC5: nothing unproven is claimed: listing the formations appears only as not yet tested" {
    local claims; claims="$(_claims | tr 'A-Z' 'a-z')"
    [[ "$claims" != *"list the formations"* && "$claims" != *"listing"* && "$claims" != *" list,"* ]] || { echo "listing is claimed: $claims"; return 1; }
    # And the bullet says so, rather than leaving them out silently.
    [[ "$(_bullet)" == *"Listing the formations on your account has not been tested from Codex yet, so this page does not list it."* ]] || { _bullet; return 1; }
}

@test "TC5: the claim names nothing beyond the proven set" {
    # Strip each proven phrase from the claim; what is left may not name a formation operation.
    local rest line
    rest="$(_claims)"
    while IFS= read -r line; do rest="${rest//${line%%|*}/}"; done <<< "$PROVEN"
    rest="$(printf '%s' "$rest" | tr 'A-Z' 'a-z')"
    local op
    for op in "claim" "list" "debrief" "assign" "roster" "progress" "start" "join" "leave" "close-out" "speak"; do
        [[ "$rest" != *"$op"* ]] || { echo "the claim names '$op' outside the proven phrases: $rest"; return 1; }
    done
}

@test "TC5: no sentence anywhere on the page claims every formation operation" {
    local page; page="$(tr -d '\r' < "$PAGE" | tr 'A-Z' 'a-z')"
    [[ "$page" != *"formations work, all of them"* ]] || return 1
    [[ "$page" != *"every formation operation"* ]] || return 1
    [[ "$page" != *"every operation is usable here"* ]]
}

# The Codex skill names the same proven set, in its own words (tool operations, not page phrases).
SKILL_PROVEN='start|TC1
join|TC1
say (to the formation or to one member)|TC3
assign|TC2
progress|TC3
roster|TC3
report|TC4
debrief|TC4
and leave|TC4'

# The skill's sentence that states what is tested on Codex, joined into one line.
_skill_claim() {
    tr -d '\r' < "$SKILL" | tr '\n' ' ' | grep -o 'The formation operations tested on Codex are: [^.]*\.'
}

@test "TC5: the Codex skill claims exactly the proven operations, each mapped to a test case" {
    local claim line op tc rest
    claim="$(_skill_claim)"
    [ -n "$claim" ] || { echo "the skill has no 'The formation operations tested on Codex are:' sentence"; return 1; }
    rest="${claim#The formation operations tested on Codex are: }"
    while IFS= read -r line; do
        op="${line%%|*}"; tc="${line##*|}"
        [[ "$tc" =~ ^TC[1-4]$ ]] || { echo "$op is not mapped to a test case 1 to 4: $tc"; return 1; }
        [[ "$rest" == *"$op"* ]] || { echo "the skill does not claim the proven '$op' ($tc): $claim"; return 1; }
        rest="${rest//"$op"/}"
    done <<< "$SKILL_PROVEN"
    rest="$(printf '%s' "$rest" | tr 'A-Z' 'a-z')"
    for op in "list" "claim" "speak" "close-out" "script"; do
        [[ "$rest" != *"$op"* ]] || { echo "the skill's tested sentence names '$op' outside the proven set: $claim"; return 1; }
    done
}

@test "TC5: the Codex skill claims no unproven operation and states listing the formations as not yet tested" {
    # #36031: claiming an area, releasing it and listing the claimed areas are tools on Codex now
    # (formation_claim, formation_release, formation_claims), and the skill says they work here.
    # Listing the FORMATIONS is still a script, untested on Codex, and the skill still says so.
    local skill; skill="$(tr -d '\r' < "$SKILL" | tr '\n' ' ')"
    local low; low="$(printf '%s' "$skill" | tr 'A-Z' 'a-z')"
    [[ "$low" != *"every formation operation"* ]] || { echo "the skill claims every formation operation"; return 1; }
    [[ "$low" != *"list and claim as scripts"* ]] || { echo "the skill offers list and claim as available"; return 1; }
    [[ "$low" != *"formations work, all of them"* ]] || return 1
    [[ "$skill" == *"If you run the listing script, say it has not been tested in Codex"* ]] \
        || { echo "the skill does not state listing the formations as not yet tested"; return 1; }
    # Where the skill shows the script, it says the same thing.
    [[ "$skill" == *"the script has not been tested in Codex"* ]] \
        || { echo "the scripts section does not say listing is untested"; return 1; }
    [[ "$skill" == *"Use \`formation_claim\` to claim an area, \`formation_release\` to release it and \`formation_claims\` to list claimed areas"* ]] \
        || { echo "the skill does not state claiming as tools"; return 1; }
}

@test "TC5: neither plugin README claims an unproven formation operation on Codex" {
    local f low line
    for f in "$README" "$PLUGIN_README"; do
        low="$(tr -d '\r' < "$f" | tr 'A-Z' 'a-z')"
        [[ "$low" != *"every formation operation"* ]] || { echo "$f claims every formation operation"; return 1; }
        [[ "$low" != *"formations work, all of them"* ]] || { echo "$f claims all formations work"; return 1; }
        # A line that names formations and listing or claiming must say they are untested.
        while IFS= read -r line; do
            [[ "$line" == *"formation"* ]] || continue
            # Whole words only: "listening" must not match "list".
            [[ "$line" =~ (^|[^a-z])(list|lists|listed|listing|claim|claims|claimed|claiming)([^a-z]|$) ]] || continue
            [[ "$line" == *"not been tested"* ]] || { echo "$f claims listing or claiming: $line"; return 1; }
        done <<< "$low"
    done
}

@test "R0: the page states the lead limit and recommends a Claude Code lead" {
    local page; page="$(tr -d '\r' < "$PAGE" | tr '\n' ' ')"
    [[ "$page" == *"we recommend you lead a formation from Claude Code"* ]] || { echo "no recommendation"; return 1; }
    [[ "$page" == *"A Codex lead hears its members only on its next action"* ]] || { echo "no limit"; return 1; }
    [[ "$page" == *"start the formation from a Claude Code session"* ]] || { echo "no instruction"; return 1; }
    # And the customer is told what to do if they lead from Codex anyway.
    [[ "$page" == *"Check in while the work runs"* ]] || { echo "no instead"; return 1; }
}

@test "R0: the skill tells the model the limit and to recommend a Claude Code lead" {
    local skill; skill="$(tr -d '\r' < "$SKILL" | tr '\n' ' ')"
    grep -q '^### Leading a formation on Codex' "$SKILL"
    [[ "$skill" == *"hears its members only on its next action"* ]] || return 1
    [[ "$skill" == *"we recommend it does not lead one"* ]] || return 1
    [[ "$skill" == *"start the formation from Claude Code and join it from Codex"* ]] || return 1
    [[ "$skill" == *"Never tell a customer a member's message will reach an idle Codex lead on its own"* ]] || return 1
}

@test "R3 (QA round 2): the skill tells the model to relay the next-action line after every assign and every start" {
    # Live on Mac and on Windows the lead's reply after formation_assign dropped the next-action
    # line the tool returned. The skill must tell the model, in so many words, that the line is for
    # the customer and goes in its own reply, after assign AND after start.
    local section
    section="$(tr -d '\r' < "$SKILL" | awk '/^### Leading a formation on Codex/{on=1; next} on && /^##/{exit} on' | tr '\n' ' ')"
    [ -n "$section" ] || { echo "no Leading a formation on Codex section"; return 1; }
    local phrase
    for phrase in \
        'Relay the next-action line to the customer, in your own reply, after every `formation_start` and every `formation_assign`.' \
        'Tell the customer this in your reply' \
        'It is for the customer, not for you: never leave it out' \
        'After `formation_assign`, tell the customer that the member'"'"'s report arrives when they next send a message here, not on its own, and to check in then.' \
        'Their report reaches me only when you next send a message here' \
        'After `formation_start`, give the id, say the same of every member'; do
        [[ "$section" == *"$phrase"* ]] || { echo "the lead section lacks: $phrase"; return 1; }
    done
    # The label the skill names is the label both tools actually print, start and assign.
    [ "$(grep -c "printf '%s\\\\n' \"Tell the customer this in your reply" "$PLUGIN_ROOT/hooks-handlers/lib-host.sh")" -eq 2 ] \
        || { echo "start and assign must both carry the label the skill names"; return 1; }
}

@test "R0: the README's idle row recommends a Claude Code lead" {
    local row; row="$(grep -i '^| *A message that arrives while your assistant is idle' "$README" | tr -d '\r')"
    [[ "$row" == *"we recommend a Claude Code session lead a formation"* ]] || { echo "$row"; return 1; }
}

@test "the page's count of tools that ask once matches the server's destructive tools" {
    # Derived from the server, so a destructive tool added there without the page saying so fails.
    local n words
    n="$(printf '%s\n' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
        | env MMRY_HOST=codex CODEX_HOME="$BATS_TEST_TMPDIR" MMRY_API_KEY=k MMRY_API_URL=http://fake.invalid MMRY_AUTH_METHOD=apikey bash "$SERVER" 2>/dev/null \
        | jq '[.result.tools[] | select(.annotations.destructiveHint)] | length')"
    # 3 since #32270: formation_remove is destructive too.
    case "$n" in 1) words="One of them asks once" ;; 2) words="Two of them ask once" ;; 3) words="Three of them ask once" ;; *) words="(unexpected: $n)" ;; esac
    grep -q "$words" "$PAGE" || { echo "the server has $n destructive tools; the page does not say '$words'"; return 1; }
    grep -q 'closing' "$PAGE"
}

# ---- #33205 and #34521 (DD-202 in MMRY-AI/mmry): keep every member working, on Codex -------------
#
# A Codex lead learns the lead rule from the skill, and the connector's tools from the skill's table,
# so the skill must carry cmo-mmry's approved words: the lead rule (item 1 revision 1) with assign and
# the five places to look, the 5-minute default (item 4), and the two help sentences (item 6) that
# say a Done asks for the next job at once and that the roster and close-out show idle time in total.

LEAD_RULE_34521="As the lead, keep every member working. Hand each new piece of work to a member with assign, so MMRY AI knows what it is doing; the brief can still go as a message or a file. When a member is idle or reports Done, give it its next job now. Before deciding there is none, check five places: open quality gaps on work in flight, follow-ups promised to the person, preparation for the next stage, records that do not match what was built, and a hand-back from another member waiting for review. Say there is no work only with the reason, naming what everything is waiting on. Do not do work yourself that an idle member could take; keep the coordinating, the deciding and the reviewing for yourself."
IDLE_SENTENCES_34521="When a member reports Done, the lead is asked to give it its next job at once. The roster and the close-out record show how long each member has been idle in total; time spent waiting on a permission prompt is never counted."

@test "33205 T1 (Codex): the Codex skill quotes the approved lead rule, which names assign and each of the five checks" {
    local quoted; quoted="$(tr -d '\r' < "$SKILL" | grep -E '^> As the lead,' || true)"
    [ "$quoted" = "> ${LEAD_RULE_34521}" ] || { echo "the skill quotes: $quoted"; return 1; }
    local check
    for check in "open quality gaps on work in flight" "follow-ups promised to the person" "preparation for the next stage" \
        "records that do not match what was built" "a hand-back from another member waiting for review"; do
        [[ "$quoted" == *"$check"* ]] || { echo "the skill's lead rule lacks: $check"; return 1; }
    done
    [[ "$quoted" == *"Hand each new piece of work to a member with assign"* ]]
}

@test "34521 (Codex): the skill says a Done asks for the next job at once and that the roster and close-out show idle time in total" {
    [ "$(tr -d '\r' < "$SKILL" | grep -c -x -F -- "$IDLE_SENTENCES_34521")" -eq 1 ] || { echo "the skill does not carry item 6 on its own line"; return 1; }
    # Right after the idle reminder paragraph, as the help page places it.
    local after; after="$(tr -d '\r' < "$SKILL" | awk '/^\*\*The lead is reminded who is free until each has work\.\*\*/{getline; while ($0 == "") getline; print; exit}')"
    [ "$after" = "$IDLE_SENTENCES_34521" ] || { echo "after the reminder paragraph: $after"; return 1; }
}

@test "34521 (Codex): the skill's idle-limit row and the Codex help say the default is 5 minutes, and no 15-minute default is left" {
    local help="$PLUGIN_ROOT/skills-codex/help/SKILL.md"
    grep -q -F -- "1 to 1440 minutes; leave it unset for the default of 5. | \`formation_idle_limit\` | optional \`minutes\` (1 to 1440); optional \`use_default\` (true for 5) |" "$SKILL"
    grep -q -F -- "1 to 1440 minutes; leave it unset for the default of 5. (formation_idle_limit)" "$help"
    # #36175: the waiting limit's default is 15 minutes (cmo-mmry H2), so its own row is not an idle default.
    ! grep -n -E 'default of 15|15 by default|true for 15|15 minutes by default' "$SKILL" "$help" | grep -v -F 'formation_waiting_limit' || return 1
}
