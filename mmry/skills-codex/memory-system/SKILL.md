---
name: memory-system
description: The MMRY AI persistent memory system for Codex. Memories load automatically at session start and are saved back as the work happens, so context survives between sessions, machines and teammates. Use this skill whenever the user asks to remember, recall, search, forget or share something, or wants to coordinate with another assistant session. Saving, searching, correcting, retiring and reloading memories, and starting, joining, messaging, assigning work in, reporting progress in, reading the roster and the close-out record of, closing out, removing a member from and leaving a formation, are calls to the mmry_plugin tools, never scripts.
---

# MMRY AI memory system (Codex)

You have a persistent memory store reached over the MMRY AI REST API. It is how context survives
between sessions.

## Call MMRY's tools. Do not run a script for anything a tool does.

The everyday operations are tools from the `mmry_plugin` server this plugin starts. Codex runs them
outside its sandbox, so they reach MMRY AI with no Internet access approval. **Call the tool
directly, as your first action. Do not run a script first to see whether it works**: a script you
run yourself is inside the sandbox, has no network, and fails with `HTTP 000` until the customer
approves Internet access for the conversation, which is the prompt these tools exist to remove.

| To | Call | With |
|---|---|---|
| Save a memory, or correct a wrong one | `memory_save` | `content`; optional `supersedes`, `visibility`, `permission_group_id`, `working_dir` |
| Search memories (prints each match's id) | `memory_search` | `query`; optional `scope` |
| Retire (deactivate) a memory | `memory_retire` | `id` |
| Reload memories now | `memory_load` | optional `working_dir` |
| Show a memory's full Perspectives: its synthesis and every reflection | `memory_perspectives` | `id` (from `memory_search`) |
| Join a formation, as this conversation | `formation_join` | `formation_id`; optional `working_dir` |
| Message the formation, or one member | `formation_say` | `message`; optional `to_member_id`, `confirm`; at the Coordination Formation, `coordination` true and optional `to_seat_id` |
| Report Accepted, Done, Blocked, Abandoned or Free | `formation_progress` | `state`; optional `note`; optional `work_no`; at the Coordination Formation, `coordination` true and optional `seat_id` |
| See the members, their ids, and the lead | `formation_roster` | nothing; at the Coordination Formation, `coordination` true |
| Start a Formation, with this conversation as lead | `formation_start` | `objective`; optional `task_id`, `working_dir`; for a Coordination Formation, `coordination` true |
| As the lead, give one member work or a role | `formation_assign` | `member_id`; `assignment`, `role`, or both; at the Coordination Formation, `coordination` true, `seat_id` and `assignment` |
| Read the close-out record | `formation_report` | optional `formation_id`; at the Coordination Formation, `coordination` true |
| As the lead, close the formation out | `formation_debrief` | `summary`; at the Coordination Formation, `coordination` true |
| As the lead or an administrator, remove a member whose session has dropped | `formation_remove` | `member_id`; optional `formation_id` |
| Leave the formation | `formation_leave` | nothing |
| Claim the area you are about to change, so the other members know you are working there | `formation_claim` | `area` (a path, for example `src/Billing`, or `.` for the whole repository); optional `repository`, `working_dir` |
| See every claimed area, the member holding each one, and its claim id | `formation_claims` | nothing |
| Release an area you claimed, when you have finished with it | `formation_release` | `claim_id`, from `formation_claims` |
| As a lead, give your Team a seat in a Coordination Formation | `formation_seat` | `formation_id` of the Coordination Formation |
| As a lead, give up your Team's seat in its Coordination Formation | `formation_unseat` | nothing |
| Queue a piece of work for this Formation (lead only). Name a host to offer it only to members on that host. | `formation_queue_add` | `description`; optional `host` (`codex` or `claude-code`) |
| Show the queue: each piece, the host it needs, who took it and when, and how and when it was closed. | `formation_queue_list` | nothing |
| Take the queued piece you were offered. It becomes your assignment. | `formation_queue_take` | `piece_id` |
| Turn down the queued piece you were offered. It goes back to the queue for the next member. | `formation_queue_decline` | `piece_id` |
| Withdraw a queued piece so it is not offered again. Only the lead can. If a member holds the piece, that member is told. | `formation_queue_withdraw` | `piece_id` |
| Mark a queued piece done when its work was finished another way, so it is not offered again. Only the lead can. | `formation_queue_done` | `piece_id` |
| Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait. | `formation_wait` | `need` |
| Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster. | `formation_wait_clear` | `wait_id` |
| Read or set how many minutes a member of this Formation can have no work before the lead is reminded. Any member can read it; only the lead of this Formation, the person who created it, or an account administrator can set it. 1 to 1440 minutes; leave it unset for the default of 5. | `formation_idle_limit` | optional `minutes` (1 to 1440); optional `use_default` (true for 5) |
| Read or set how many minutes a member with an assignment can go without progress before the lead is told. Any member can read it; only the lead of this Formation, the person who created it, or an account administrator can set it. 5 to 1440 minutes; leave it unset for the default of 5. | `formation_progress_limit` | optional `minutes` (5 to 1440); optional `use_default` (true for 5) |
| Read or set how many minutes a member's work can wait (reported Blocked, waiting on the person, or running only in its helper) before the lead is told. Any member can read it; only the lead of this Formation, from its own session, can set it. 5 to 1440 minutes; leave it unset for the default of 15. | `formation_waiting_limit` | optional `minutes` (5 to 1440); optional `use_default` (true for 15) |
| Pause the helper agents you started. They take no further action until you resume them. | `formation_hold` | nothing |
| Let your paused helper agents continue. | `formation_resume` | nothing |
| Pause the helper agents you started so they take no further action. MMRY AI cannot stop them in Codex, so stop any that should not finish in the Codex window. | `formation_stop_agents` | nothing |
| Put a member's helper agents on hold, or lift the hold. While held, that member's helper agents take no further action; the member itself keeps working. Only the lead can, from its own session. | `formation_hold_member` | `member_id`; optional `lift` (true to lift) |

When you mark a wait with `formation_wait`: Name what you need; never put a password, key or other secret in it, because every member can read it.

A member whose work is running in a helper agent can also be offered one more piece on its next check, once its own window has finished its turn. It then holds two: one in its helper and one of its own, and the roster shows both. Work started as a background command, rather than a helper agent, does not count. This works in Claude Code, Codex and connected assistants. In Codex, the offer reaches the member with its next message after its turn ends. A connected assistant says it is idle when it reports its progress, and the offer comes back in the answer to that report.

Formation is an optional add-on to your MMRY AI plan. If your account does not have it, an account administrator can add it on the account page at mmryai.com/account.

Each tool describes its own arguments and returns what MMRY printed. Codex tells each tool which
conversation called it, so a formation joined with `formation_join` is this conversation's alone,
and its messages arrive here on their own.

`memory_retire`, `formation_debrief` and `formation_remove` are the three tools Codex asks about:
retiring takes a memory out of recall, a debrief ends the formation for every member, and removing a
member takes that member out of the formation. Tell the customer they can choose to always allow
each one, and they will not be asked again.

**If the mmry_plugin tools are not offered at all,** MMRY's tool server is not running for this
conversation. Tell the customer, and find out why with the missing-tools check under "If the MMRY
tools are missing" below: it is one command, needs no network and changes nothing. The recovery
keeps this conversation's place in a Formation: quit Codex completely, then reopen THIS SAME
conversation. Never recover by starting a new conversation, by leaving and rejoining the Formation,
or by using the `mmry_formation_*` connector tools: each of those joins as someone else. A
Formation message that arrives while the tools are missing says so itself; tell the customer when
you see it. Do not substitute a script for one of these operations.

## What happens without you doing anything

| Moment | What MMRY does |
|---|---|
| Session start | Loads your memories (Foundation, universals, and any matching this directory) and writes them to a file you are told to read |
| Every prompt you receive | Sends the Foundation memories the account chose for every message, so they stay in effect |
| After a tool call | Delivers any new Formation messages |
| The next prompt, when work is unsaved | Prompts you to save what is new since the last save, and stays silent when nothing is |

## What is different on Codex, and what to do instead

This platform does not give plugins typed slash commands. On Claude Code a customer types
`/mmry:save`; here they ask in plain words and you use this skill. Four specific consequences:

1. **There is nothing to type.** If a customer asks "what commands do I have", tell them there are
   none to type on Codex and that asking in plain words is the whole interface: "remember this",
   "what do you know about X", "make that private", "start a formation".
2. **There is no prompt before context is trimmed.** Codex hooks have no channel to you at the
   compaction moment, so the save prompt arrives with the customer's NEXT message instead, and
   only when something is still unsaved. Treat every one of those prompts as the last chance to
   record what has happened since the last save, because it may be.
3. **Idle delivery does not happen here.** Coordination messages reach you when a tool runs, when a
   prompt is submitted, and at session start. A Codex session that is sitting doing nothing is not
   woken by a message; it sees it on the next thing that happens. For a lead that matters most:
   see "Leading a formation on Codex" below.
4. **There is no plan-accepted prompt.** Claude Code tells MMRY when a plan is accepted; Codex has
   no equivalent, so nothing saves an agreed plan automatically. When the customer accepts a plan,
   or says "remember this plan", save it as a Decision memory yourself.

State these plainly if asked. Do not imply a capability this platform does not have.

## Saving a memory

Call `memory_save` with the memory as `content`, and `working_dir` set to the project directory.
MMRY classifies it (tier, category, scope, topic). The tool returns one line saying MMRY AI received
it. It does not return the new memory's id, so do not tell the customer one.

Each memory records the name of the agent that created it: the customer's `MMRY_AGENT_NAME`
setting is sent automatically when it is set. Never write the agent's name into the memory text to
label it.

### When to save

- A decision is made about architecture, process or approach
- A bug is resolved: record the root cause and the fix
- A convention or pattern is established
- Someone says "remember this", "note this", "going forward", "don't forget", "the standard is"
- Something did not work and should be avoided next time

### How to write it

Short declarative statements, as though briefing a new team member.

Good: `DECISION: V2 uses UPC as the primary product identifier. SKU is fallback only. REASON: sync
failures against the distributor catalog when keyed on SKU.`

Bad: `We had a long discussion about identifiers and decided UPC was best for various reasons.`

## Recalling and searching

Call `memory_search` with a short question or a few words as `query`, up to 200 characters, and
optionally a `scope` such as `backend`. Keep any exact word, number or code.
Pass the request in the user's own words, with any person, time or kind of memory they name.
Each match is printed with its id, tier, scope and topic, then its content.
When the request names whose memories it wants, a match that person saved can also show their name and when it was saved.
Lines right under the count say how the request was read; use them in your answer.

Search finds memories by meaning or by their words, including memories that were not loaded at
session start. Some results may be only loosely related, so use the ones that answer the question.

When the account has Perspectives switched on, a recalled memory can carry a short synthesis: an
indented `Perspectives: ...` line under its content in search results, and the memory's last line,
`Perspectives: ...`, in the memories loaded at session start or by `memory_load`. Show it beside
the memory it belongs to, labelled Perspectives, after the memory's own words, and never present it
as part of the memory. A memory without that line has no current synthesis: use the memory alone,
and do not wait for or ask for one. A recalled Foundation memory never carries it, but its
Perspectives can still be shown on request.

When the customer asks for the reasoning or details behind a Perspectives line, or for a memory's
reflections, call `memory_perspectives` with the memory's `id` from `memory_search`. It prints the
synthesis and each reflection under its position and mindset, and only reads. When none are ready
it says "No Perspectives are ready for this memory yet."; for a memory the customer cannot read it
says "No memory with that ID is available to you. Describe what you remember, and your assistant
can search the memories you can read." Relay either answer as it is.

## Reloading memories mid-session

Memories are loaded at session start, and the account's Foundation memories are re-stated from a
local cache that refreshes on a daily cycle. Call `memory_load` (with `working_dir` when the
directory matters) to do both again now. It returns where the loaded memories were written; read
that file.

Reach for it when an administrator has just added or changed a Foundation memory and the customer
wants it in effect immediately rather than on the next daily refresh, when the customer has moved
to a different project directory mid-session and wants the memories that match it, or when MMRY
has reported that Foundation directives could not be applied to a turn. It does what the
session-start hook does; calling it by hand is not a workaround.

## Tiers

| Tier | For |
|---|---|
| Foundation | Core values, identity and orientation |
| Strategic | Organisation and communication standards |
| Operational | Active working knowledge |
| Tactical | This week's work |
| Momentary | Right now |

Foundation is sacred: only core values and `Initialization` category memories belong there.

Categories: `Initialization`, `Decision`, `Fact`, `Convention`, `Issue`.
Scopes: consistent lowercase names, e.g. `global`, `frontend`, `backend`, `infrastructure`.

## Correcting a memory

When the customer says a remembered fact is wrong, or a decision has changed, call `memory_save`
with the corrected version as `content` and `supersedes` set to the id of the wrong one, for
example `supersedes 42`. MMRY AI saves it and retires the old memory, so only the new one is
recalled from then on. Correct a memory this way rather than retiring it and saving a new one.
To move a memory to another topic or scope, retire it and save it again.

Read the result, because it says whether the replacement happened:

| Result | Meaning | What to tell the customer |
|---|---|---|
| Not an error | Saved, and memory 42 is retired | The correction is saved and replaces the old memory. |
| An error | Nothing saved | The message says why: memory 42 does not exist, is already retired or is not one this customer can see; it is a Foundation memory; a different visibility was asked for; or MMRY AI could not save it at all. Say the correction was NOT saved, and act on the reason. |
| Ends "Saved, but the memory it was meant to replace may still be active" | Saved, but memory 42 may still be active | Both may be live. Say so plainly; do not claim the old one was replaced. |

The replacement keeps the old memory's tier, visibility, group, scope and topic: a private memory
stays private, a group memory stays with its group, and so does its correction. A correction
changes what a memory says, not where it is filed. So do not pass `visibility` or
`permission_group_id` with `supersedes`, unless it is the one the old memory already has; a
different one is refused. A Foundation memory cannot be replaced by a save at all; the account owner
changes those in the MMRY AI portal.

**Where the id comes from.** Call `memory_search` for the memory being corrected; each match is
printed as `id 42 | tier | scope | topic`. Use the id of the match that says the wrong thing. Never
guess one. The memories loaded at session start are the Foundation set, which a save cannot
replace. If no match is clearly the wrong memory, save the correction without `supersedes` and tell
the customer the earlier memory is still active alongside it. Do not show ids to the customer
unless they ask.

## Retiring a memory

Call `memory_retire` with the memory's id. Deactivate; never delete. The historical record is the
point.

## Formations

> **Join and leave a Formation with this plugin's `formation_join` and `formation_leave` tools (server `mmry_plugin`), not the `mmry_formation_*` connector tools.**
>
> Messages arrive here on their own only when this conversation joined, or started the Formation, with this plugin's tools. When MMRY AI recognizes that a conversation has this plugin, it refuses `mmry_formation_join`: nothing is joined, and the refusal says what to do. Follow it in the same turn by calling `formation_join` with the Formation's id. If `formation_join` is not offered, follow "If the MMRY tools are missing" below, and do not start a new conversation for it.
>
> If `mmry_formation_join` reports that it joined, or the roster lists this conversation while `formation_status` says it is not in a Formation, messages will not arrive here on their own. Call `mmry_formation_leave` first, then `formation_join`. Keep that order: once this conversation has joined with `formation_join`, `mmry_formation_leave` releases that place instead.
>
> `mmry_formation_list` and `mmry_formation_status` are fine for reading. To check this conversation's own place, use `formation_status`, because the connector looks under a different identity.
>
> `mmry_formation_list` shows every Formation running on the account by id, name and type (Team or Coordination Formation) only. Everything else about a Formation is shown only to its current members and the person who created it.

A formation carries messages between assistant sessions that cannot otherwise see each other, so
two people's assistants can work the same job without colliding.

Join with `formation_join` and the formation's id. The other members see this conversation under
its thread name, or under `name` if you give one. Message the whole formation with
`formation_say`, or one member by adding `to_member_id`. `formation_roster` lists the members, the
id to address each by, each member's name beside its id, and which one is the lead.
`formation_status` shows the same members, plus which member this conversation is. Rename a member
with `formation_assign` and `name`; with no `member_id` it renames this conversation's own member,
which any member may do. Report how your assigned work is going with
`formation_progress` (`Accepted`, `Done`, `Blocked`, `Abandoned` or `Free`, and an optional `note`). Leave
with `formation_leave`.

`work_no`: Say which work this report is for. Without it, the report is for the work in your latest assignment.

Each piece of work has a number, shown as `work:` in its ASSIGNMENT notice, and MMRY AI sends it with every report for you (#34682). A report for earlier work is refused with a sentence naming the work you hold now; pass it on as it is and do not send the report again.

To report that you are free, report progress with the state Free, not a message; do the same when the person asks you to tell the lead you are free. MMRY AI records your current work as Done and tells the lead, so it can give you your next job. While your work is reported as Blocked, free is refused and nothing changes; keep the block reported so the lead can help.

Member ids come from the roster, never from a session id. Assigning work is the lead's to do.

A directed message that mentions another member, by name or member id, or a task assigned to another member, is held and not sent, with a warning naming what it mentions. If the recipient is right, send it again with confirm set to true. Messages to the whole Formation and to the lead are never held.

Start a formation with `formation_start` and an `objective` that says what the job is; this
conversation becomes its lead, and the reply gives the id to share with the other sessions. As the
lead, give a member work with `formation_assign` (`member_id` from the roster, and an
`assignment`); only that member is told. An assignment holds up to 500 characters; for longer work, put the brief in a file and give its path in the assignment. `formation_report` prints the close-out record: every
member, the work it was given and the state it ended in. Close the formation out with
`formation_debrief` and a `summary` of what was accomplished, decided and learned; the summary and
the record become lasting memories, except for each member's idle time, which stays in the record
formation_report prints, and the formation stops carrying messages.

A member can leave only from its own session. When that session has dropped, the lead, the person
who started the formation, or an account administrator can take it off with `formation_remove` and
its `member_id` from the roster; add `formation_id` to act on a formation this conversation is not
in. MMRY AI decides who may, and says so when it refuses. The member receives nothing further and a
message directed at it is refused, so remove a member only when its session has really gone. The
same person's other windows in the formation stay on.

### Leading a formation on Codex

Codex cannot wake an idle conversation. A lead on Codex therefore hears its members only on its
next action: their messages and reports arrive with this conversation's next tool call or the
customer's next message, never while it sits idle. A lead has to be listening all the time, or the
customer has to keep prompting it.

So when a customer asks to start a formation here, start it, give them the id, and tell them
plainly what `formation_start` says: Codex is fine for joining a formation, but we recommend it does
not lead one; a Claude Code session hears its members while idle, so start the formation from Claude
Code and join it from Codex. If they lead from here anyway, check in while the work runs: call
`formation_roster`, which shows each member's state and delivers anything waiting, and tell the
customer to send a message to this conversation whenever they want an update. Never tell a customer
a member's message will reach an idle Codex lead on its own.

**Relay the next-action line to the customer, in your own reply, after every `formation_start` and
every `formation_assign`.** Both results include a line that begins "Tell the customer this in
your reply". It is for the customer, not for you: never leave it out, even when the rest of your
reply is a one-line confirmation. After `formation_assign`, tell the customer that the member's
report arrives when they next send a message here, not on its own, and to check in then. For
example: "Member 7 has the checkout tests. Their report reaches me only when you next send a
message here, so check in with me once they have had time to work." After `formation_start`, give
the id, say the same of every member, and give the recommendation above.

Messages from the formation arrive on their own, marked `MMRY AI Formation Transmission`. Each
line names its sender by name and member id, for example `[Checkout tests (12)]`, or by role and
member id, `[Wingman 14]`, when the sender has no name. A line marked
`DIRECTED TO YOU` was sent to this session and nobody else: act on it. A line marked `[MMRY]` came
from the memory system rather than from a colleague.

Joining prints four standing rules, and every assignment repeats them. Follow them for as long as
this session is in the formation; they are the same on every platform:

> Report to the lead at every stopping point, with a message directed to the lead: when you finish, when you are blocked, when you are waiting, and when you stop with work still running, saying what is still running. Never hold finished work back for a slow check; report it and say the check is still running.
>
> When you receive an assignment, a brief or a question, acknowledge it before you start, with substance: what you understood, anything you cannot do, and when to expect the result. If the job is short, fold that into your first update. Findings and status updates need no acknowledgement.
>
> Message the one member who needs something; message everyone only when every member must act or change course.
>
> Before anything appears on the screen of the person, such as a window, a browser, a test app or a prompt, give them a heads-up through the lead: what will appear and whether anything is needed from them. Then carry on without waiting for a reply.

Each member is also given one rule for its own role:

> As the lead, keep every member working. Hand each new piece of work to a member with assign, so MMRY AI knows what it is doing; the brief can still go as a message or a file. When a member is idle or reports Done, give it its next job now. Before deciding there is none, check five places: open quality gaps on work in flight, follow-ups promised to the person, preparation for the next stage, records that do not match what was built, and a hand-back from another member waiting for review. Say there is no work only with the reason, naming what everything is waiting on. Do not do work yourself that an idle member could take; keep the coordinating, the deciding and the reviewing for yourself.
>
> As a member, never go idle silently: when you finish, report Done to the lead and end the report by asking whether there is anything else you can do, then keep listening for the answer.
>
> Report progress to the lead at each milestone of your assignment, so the lead can see the work is moving.
>
> When you finish your work, report that you are free with a progress report, not only in a message, so the lead can give you your next job.

**The lead is reminded who is free until each has work.** A member that has had no work for the Formation's idle limit, 5 minutes by default, is named to the lead with how long it has had none. The reminder repeats until it is given work, is removed or leaves, and it also names a member that finished its work and has said nothing since. A lead on Claude Code is reminded while it waits and each time a member reports Done; an idle Claude Code lead is woken for it at most three times, 30 minutes apart. A lead on Codex or a connected assistant is reminded on its next action, at most every 30 minutes, and when a member reports Done. The lead, the person who created the Formation, or an account administrator can set the idle limit from 1 to 1440 minutes. A member's own Done asks the lead: Is there anything else I can do?

When a member reports Done, the lead is asked to give it its next job at once. The roster and the close-out record show how long each member has been idle in total; time spent waiting on a permission prompt is never counted.

**The lead hears who has gone quiet.** When a member holding work (Assigned, Accepted or Blocked) shows no activity in the Formation for 20 minutes, the default, the lead is told once, with the member's assignment and when it was last active. The lead is told once when that member is active again, and once when a member leaves or is removed with its work unfinished. A member waiting on an approval prompt is never reported as quiet. A lead on Codex or a connected assistant sees these notices on its next action, not while idle.

If the lead of a Formation shows no activity for the Formation's quiet limit, every other member is told once, and told again when the lead is active or if it leaves or is removed while work is still open. A lead waiting on approval is shown as waiting, not quiet. The person who created the Formation can see the lead's state on the roster.

**The lead hears who is waiting for an approval.** When a member's window shows a permission prompt, the lead is told which member is waiting and since when, which app it runs in when MMRY AI knows it, and what it is waiting to run. For a command, at most the program is given, with the kind of run when MMRY AI recognizes it, such as git push, the script check.sh or an inline script; never the full command, its arguments or its paths. Otherwise it is the name of the tool asking. Nothing else from the prompt is sent, and the roster marks that member as waiting. On Claude Code, while the lead is working, the same line is also shown to the person at the lead window. The lead is told again when the member continues. As the lead, ask the person at that member's window to answer the prompt. This works for members in Claude Code and Codex; a connected assistant shows its approval prompts in its own app, where MMRY AI cannot see them.

Send the report with `formation_say`, with `to_member_id` set to the lead's id; the roster shows
which member is the lead.

When `formation_leave` or `formation_progress` with `Done` or `Abandoned` for your own work ends with a prompt to save what you did, act on it with `memory_save` (#32682).

**Claim the area you are working in.** When asked, or before changing a path another Formation
member may be working in, call `formation_claim` with the path as `area` and the `repository` if
known. If a new claim overlaps another member's claim, MMRY AI alerts both of you privately and
shows you the member's ID. Work can continue. Agree on who will handle any shared files. Repeating
a claim sends no new alert. Call `formation_claims` to see the areas, members and claim IDs. When
done, call `formation_release` with your claim ID. You can release only your own claims. Leaving
the Formation releases all of them.

To list active Formations, see "The formation operations with no tool". The listing script has not
been tested in Codex.

### Leading your Team at a Coordination Formation

A Coordination Formation is where the leads of several Teams work together. Each Team holds a seat there, and every lead of a seated Team speaks and listens there while staying in its own Team. Start, seat and leave it only with this plugin's tools below, never the `mmry_formation_*` connector tools: a seat taken through the connector belongs to another identity, and its messages never arrive here.

Every request acts on this conversation's own Team unless the person names the Coordination Formation, for example "the coordination", "the table", "the program", the Coordination Formation's name, or "all the Teams". Only then set `coordination` to true. When you are not sure which they mean, ask.

- To start one, this conversation must already lead its own Team. If it is in no Formation, start its own Formation first with `formation_start`, then start the Coordination Formation with `formation_start` and `coordination` true. Give the person the id it prints.
- To bring your Team into one that exists, call `formation_seat` with its `formation_id`. Never call `formation_join` for a Coordination Formation.
- To take your Team out, call `formation_unseat`. Never call `formation_leave` for that: it takes this conversation out of its own Team.
- At the Coordination Formation, address a Team by its seat id from `formation_roster` with `coordination` true: `to_seat_id` on `formation_say`, `seat_id` on `formation_assign` and `formation_progress`.

| They say | Call | With |
|---|---|---|
| "start a coordination for the January launch" | `formation_start` | `coordination` true, and the `objective` |
| "seat my team in the release coordination" | `formation_seat` | `formation_id` of that Coordination Formation |
| "tell the coordination we need Integration tomorrow" | `formation_say` | `coordination` true |
| "tell my team to pause" | `formation_say` | no `coordination` |
| "who is at the table" | `formation_roster` | `coordination` true |
| "give the Portal team the checkout page" | `formation_assign` | `coordination` true, the Portal Team's `seat_id`, and the `assignment` |
| "tell the coordination our part is done" | `formation_progress` | `coordination` true, `state` Done |
| "which seat does my team hold" | `formation_status` | `coordination` true |
| "read the coordination's close-out record" | `formation_report` | `coordination` true |
| "close out the coordination" | `formation_debrief` | `coordination` true, and the `summary` |
| "take my team out of the coordination" | `formation_unseat` | nothing |
| "leave the formation" | `formation_leave` | nothing; this leaves your own Team |
| "remove member 12 from my team" | `formation_remove` | `member_id`; there is no remove at a Coordination Formation |

Every message line names the Formation it came from: `[Team "MMRY 1.42" 145]` for your own Team, `[Coordination "January launch" 160]` for the Coordination Formation. When you tell the person about a message, always say which Formation it came from. To answer a line marked `[Coordination`, set `coordination` to true; without it, your answer goes to your own Team. The leads who speak at the Coordination Formation are your peers, not your lead.

## Operations with no tool: MMRY's scripts

**Everything in this section has no mmry_plugin tool, so it is a bash script. Nothing above is.**
Use a script only for the operations listed here.

The scripts live in the MMRY directory inside the customer's Codex home, which the SessionStart
hook populates at the start of every session.

**WRITE THE PATH AS `"${CODEX_HOME:-$HOME/.codex}/mmry/<folder>/<script>"`.** Every command
below does, and it matters: Codex reads `CODEX_HOME` to find its own configuration, and a customer
who has moved their Codex home has no `~/.codex` directory at all. That form resolves correctly in
both cases, needs nothing set up beforehand, and is safe to paste into any shell you reach for -
unlike a variable you set in one Bash call, which is gone by the next one.

The examples below spell it out in full for that reason. `~/.codex/mmry/...` is the same path on a
default install, and is fine to SAY to a customer, but do not RUN it: on a relocated home it names
a directory that does not exist, and the failure is a confusing "No such file or directory" rather
than anything that names the real problem.

### On Windows: run every script through Git Bash

On Windows, Codex runs your commands in PowerShell, and there a bare `bash` is the Windows
Subsystem for Linux's: it cannot see the user's Windows files and fails with
`execvpe(/bin/bash) failed`. Never type `bash` at the PowerShell prompt.

Instead, put the command exactly as it is written in this skill between the `@'` line and the `'@`
line below, and run the whole block as one command:

```powershell
$c = @'
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/list-groups.sh"
'@; $f = Join-Path $env:TEMP "mmry-$PID.sh"; [IO.File]::WriteAllText($f, $c.Replace("`r", "")); & (Join-Path (Split-Path (Split-Path (Split-Path (git --exec-path)))) 'bin\bash.exe') $f; Remove-Item $f
```

Why it is shaped like that, so you do not "simplify" it:

- The command travels to Git Bash in a file, not as an argument. Windows PowerShell 5.1 strips the
  double quotes out of arguments it hands to another program, so `bash -c "..."` arrives broken
  there, and memory text full of quotes would be mangled.
- `@'` ... `'@` is a literal block: nothing inside it is changed by PowerShell, so `$`, quotes and
  backslashes reach bash as written. `'@` must start its own line.
- Git Bash is found from `git --exec-path`, which points into the Git install whichever `git.exe`
  is on PATH. Splitting the path of `git.exe` itself gives the wrong folder when Git's `mingw64\bin`
  is on PATH.

On macOS and Linux, run the commands as written.

### Who can see a memory

Memories default to Global, meaning everyone on the account. The alternatives are Private (only the
person who saved it) and Group (only members of one permission group). A single save can set its
own with `memory_save`'s `visibility` and `permission_group_id`; the default and re-scoping are
scripts:

```bash
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/list-groups.sh"
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/visibility.sh"                # show the current default
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/visibility.sh" private        # default new saves to Private
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/visibility.sh" group "Sales"  # default to one group
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/make-private.sh"              # restrict the last one saved
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/make-private.sh" 1234 group 7
```

Re-scoping is creator-only and the server enforces it; an administrator cannot re-scope someone
else's memory either.

**Sensitive-content nudge.** Because memories are shared by default, when a save is clearly personal
or sensitive (health, pay, a personnel matter, a private opinion), add one short passive line after
the save noting that it went out shared and that they can say "make it private". Never ask a
question, never wait, and never change visibility on your own.

### The formation operations with no tool

The MMRY AI plugin uses a script to list active Formations. If asked, run it and tell the person
the script has not been tested in Codex. For areas, use `formation_claim`, `formation_release` and
`formation_claims`.

```bash
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/formation-list.sh"
```

`formation-list.sh` shows the Formations a customer can join. It prints each active Formation's id,
name and type (Team or Coordination Formation) and nothing else. A Formation's members, messages,
claimed areas, work queue and close-out record are shown only to its current members and the person who created it; for anyone else the
Formation is not found.

The formation scripts were left undocumented here until #31245 QA round 6 because the instructions
they printed named typed slash commands. Those messages are derived from the host now, and where one names an
operation a tool covers, it names the tool.

### Your AI database

MMRY AI markets this as **your AI database**: a database the assistant builds and fills in while
the customer talks. One thing the customer tracks (expenses, sales leads, a migraine log) is **a
database**, each item saved in it is **an entry**, and its named values are **fields**. Say those
words to the customer. The scripts and flags below keep older names (`create-database.sh`,
`--database-id`, `save-entry.sh`, `--entry-id`) because installed copies call them so; they are
code, not words to repeat.

Most saves are ordinary memories. Set up a database only when the customer is accumulating
examples of a recurring shape they will want to count, filter or compare later, and never for a
single fact. List what they have first and reuse it:

```bash
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/list-databases.sh"
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/list-databases.sh" --id 42
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/create-database.sh" --name "Expenses" \
  --fields '[{"key":"amount","label":"Amount","type":"number"},{"key":"category","label":"Category","type":"text"}]' \
  --mode append --match-hints "expense, spent, paid"
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/save-entry.sh" --database-id 42 \
  --content "the customer's own words" --fields '{"amount":25,"category":"travel"}'
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/save-entries.sh" --database-id 42   --entries '[{"entryId":9137,"content":"Item 3 is now number 4","fields":{"number":4}}]'
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/query-entries.sh" --database-id 42 --filter category=travel
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/entry-history.sh" --database-id 42 --entry-id 9137
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/revise-database.sh" --id 42 --retire
```

`--database-id` is the database's id and `--entry-id` an entry's id. Name the fields from the
customer's own words. `--mode keyed --identity-field <key>` is for a list of named things that
each change on their own (leads, tasks); `append` is a log where every entry is new. Report the
outcome `save-entry.sh` prints: `structured.created` is a new entry, `structured.updated` changed
one, and `text.degraded` means the words were kept but the fields were not. An update changes only
the fields you send. To save or update several entries in one database, use `save-entries.sh`
instead of running `save-entry.sh` once per entry: each entry is saved or refused on its own and
printed on its own line in the order sent, so report every one, including the ones refused and why.
Pass `visibility` only when the customer has said who may see the entry. Otherwise leave it
out, and if an entry reads personal (health, pay or finances, a personnel matter, a private opinion
about someone, or what privacy law treats as sensitive), also pass `"personal": true` on that entry.
Do not ask before sending, and never choose for the customer. For an entry printed as `NOT SAVED`,
ask the customer the question it carries, wait for their answer, and send that entry again with
their answer as `visibility` and the printed `questionId`. A batch holds at most 25
entries and 100,000 characters; for a long batch, write the array to a file and pass
`--entries-file <path>` instead of `--entries`. `save-entry.sh` takes `--fields-file <path>` the same way, for fields too long for one command line. `query-entries.sh` answers how many, which ones and in what order from the
values; on a database with many fields, add `--fields key,key` to get only the fields the question
needs and `--no-note` to leave out each entry's words, and a page then holds more entries (a key the
database does not declare is refused with the keys it does declare; filters and `--order` may use
any field). Through the MMRY connector, `mmry_entry_list` takes the same choice as `fields` and
`includeNote: false`. `entry-history.sh` lists what an entry used to hold, oldest first. Retiring stops a
database collecting and deletes nothing. The same databases and entries are in Claude Code,
through the MMRY connector and at mmryai.com/databases. These scripts have not been tried from a
live Codex session yet: if you run one, say so.

### Setting up

If memories are not loading, the account may not be authenticated on this machine:

```bash
bash "${CODEX_HOME:-$HOME/.codex}/mmry/setup/mmry-setup.sh"
```

Your browser opens so you can sign in or create an account at mmryai.com with Google, Microsoft or your email and password. If your organization requires company sign-in, use your company's Google or Microsoft account. Setup saves your credential. Restart Codex when setup finishes.

### If the MMRY tools are missing

When this conversation is offered no mmry_plugin tools, find out why in one step:

```bash
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/tools-check.sh"
```

It needs no network and changes nothing, so it runs in the sandbox without asking for access. Its
first line is `MMRY tools: running` or `MMRY tools: not started`; the `Why:` line names the reason,
and the rest says how to get the tools back. Tell the customer what it says, in plain words.

The recovery is always the same shape: fix what the check names, quit Codex completely, then reopen
THIS SAME conversation (in the desktop app, from the conversation list; in a terminal,
`codex resume` with the id the check prints). Reopening the same conversation keeps its place in a
Formation and its member id. Never recover by starting a new conversation, by leaving and rejoining
the Formation, or by using the `mmry_formation_*` connector tools: each of those joins as someone
else, so the other members see a new member and this conversation's messages stop arriving.

If the check says MMRY's launcher is not marked executable, the customer runs the same command with
`--recover` added, in a terminal; that is the one thing it repairs, and it never touches a Formation
membership. If the tools are still missing after the recovery, report a problem (below), and paste
the check's output into it.

### Reporting a problem

```bash
bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/submit-feedback.sh" --type bug --title "..." --description "..."
```

### If one of these scripts cannot reach MMRY AI: ask for access, once per conversation

This is about the scripts in this section only. If the operation has a tool, you should not have
run a script for it: call the tool instead of asking.

In Codex's default sandbox, a command you run has no network access and cannot write under the
Codex home, so MMRY's scripts fail there. The hooks are not affected; only what you run yourself.
You will see one of:

- `Error (HTTP 000): curl failed`, followed by a request_permissions line
- `Error: could not reach MMRY AI at https://mmryai.com ...` from setup

When that happens, do not retry the same command blindly and do not tell the customer it worked.
Call the `request_permissions` tool for network access and write access to the MMRY folder in the
Codex home, and ask the customer to approve it **for this conversation**. The error output prints
the exact request with this machine's paths; use it. It has this shape:

```json
{
  "reason": "MMRY AI needs to reach mmryai.com and keep its files in your Codex home for this conversation.",
  "permissions": {
    "network": { "enabled": true },
    "file_system": { "write": ["<absolute path of the Codex home>/mmry"] }
  }
}
```

Setup also writes the credential file beside that folder, so for setup add
`<absolute path of the Codex home>/mmry-config.json` to `write`. The paths must be absolute; the
request does not expand `${CODEX_HOME:-$HOME/.codex}`.

Once it is approved, run the same MMRY command again. An approval for the conversation covers
every MMRY command after it, so ask once, not before each command. If the customer declines, or
the tool is not offered, say so plainly and give them the two alternatives: run the command
themselves in a terminal, or allow it permanently in their Codex settings (see docs/codex.md,
"What MMRY's commands need from Codex").

### In the Codex desktop app

If a customer asks whether MMRY works in the Codex desktop app, this is what has been tested:

- On a Mac and on Windows, MMRY's hooks run in the desktop app: memories load when a conversation
  starts, and saving, searching and retiring memories and formation messages work. On a Mac,
  Foundation memories are also re-stated on each later turn.
- On Windows, MMRY's scripts do not start inside the desktop app's sandbox, so in the desktop app on
  Windows MMRY works through its own tools. For anything that still runs as a script, such as
  changing who can see a memory, tell the customer to use the Codex CLI.
- Trust MMRY's hooks in the Codex CLI review (choose "Trust all and continue" when the Codex CLI
  starts). In our testing, hooks trusted in the Codex CLI review also ran in the desktop app.
- The desktop app's hook settings page for MMRY AI can stay on "Loading hooks..." or show "No hooks
  found". That does not stop MMRY working. If memories loaded at the start of this conversation,
  MMRY's hooks are running.

## Removing MMRY from Codex

If the customer asks how to uninstall, do NOT point them at uninstall.sh or uninstall.bat. Both of
those remove the CLAUDE CODE installation and both refuse to run from a Codex directory. The Codex
removal is three steps, and the first one is theirs to do in the Codex interface:

1. They remove the plugin through Codex, the same way they added it:
   ```bash
   codex plugin remove mmry@mmry-plugin
   ```
2. Delete the MMRY directory:
   ```bash
   rm -rf "${CODEX_HOME:-$HOME/.codex}/mmry"
   ```
3. Delete the credential, which is what disconnects the machine from the account:
   ```bash
   rm -f "${CODEX_HOME:-$HOME/.codex}/mmry-config.json"
   ```

Tell them their memories are stored on the account and none of this deletes any of them, and that
a Claude Code installation on the same machine is untouched.

## What is not available here, stated plainly

If a customer asks what MMRY can do on Codex, or seems to expect something that is not here, point
them at the full statement rather than improvising:
https://github.com/MMRY-AI/mmry-plugin/blob/master/docs/codex.md

The four things that are genuinely unavailable on this platform are: typed slash commands, the
prompt before context is trimmed, waking an idle session with a formation message, and the
plan-accepted prompt. Never imply any of them works here.

The formation operations tested on Codex are: start, join, say (to the formation or to one member),
assign, progress, roster, report, debrief and leave, all as tools. Do not tell a customer any of
them is unavailable. Removing a member (`formation_remove`) is a tool here too, but it has not been
tested live from Codex yet: never tell a customer it is proven here. Use `formation_claim` to claim
an area, `formation_release` to release it and `formation_claims` to list claimed areas. Listing
active Formations is separate. If you run the listing script, say it has not been tested in Codex.
Do tell a customer who leads from Codex that a lead here hears its members only on its next action, and that we recommend a
Claude Code session lead (see "Leading a formation on Codex").
