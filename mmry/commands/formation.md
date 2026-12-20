---
description: "Join a formation, hand out its work, declare what you are touching, speak to it, say how it is going, remove a member whose session has dropped, or leave."
---

Join a formation, hand out its work, declare what you are touching, speak to it, say how it is going, remove a member whose session has dropped, or leave: a group of assistants coordinating on one job at the same time.

Usage: `/mmry:formation start "objective"` | `/mmry:formation join <formationId> [--name "name"]` | `/mmry:formation roster` | `/mmry:formation assign <memberId> "what they should work on"` | `/mmry:formation assign [memberId] --name "name"` | `/mmry:formation progress <state> ["note"] [--work <n>]` | `/mmry:formation free ["note"]` | `/mmry:formation claim "src/Billing"` | `/mmry:formation say "message" [--to <memberId>] [--confirm]` | `/mmry:formation report` | `/mmry:formation debrief "summary"` | `/mmry:formation remove <memberId> [formationId]` | `/mmry:formation leave` | `/mmry:formation status` | `/mmry:formation queue add "description" [--host codex|claude-code]` | `/mmry:formation queue list` | `/mmry:formation queue take <piece>` | `/mmry:formation queue decline <piece>` | `/mmry:formation queue withdraw <piece>` | `/mmry:formation queue done <piece>` | `/mmry:formation idle-limit [<minutes>|default]` | `/mmry:formation progress-limit [<minutes>|default]` | `/mmry:formation waiting-limit [<minutes>|default]` | `/mmry:formation wait "<what is needed>"` | `/mmry:formation wait clear <number>` | `/mmry:formation hold` | `/mmry:formation resume` | `/mmry:formation stop-agents` | `/mmry:formation hold <memberId>` | `/mmry:formation hold lift <memberId>` | `/mmry:formation start --coordination "objective"` | `/mmry:formation seat <formationId>` | `/mmry:formation unseat` | `--coordination` on `say`, `assign`, `claim`, `progress`, `report`, `roster`, `status` and `debrief`

## What This Does

Formation is an optional add-on to your MMRY AI plan. If your account does not have it, an account administrator can add it on the account page at mmryai.com/account.

A formation is several assistants working one objective together, sending each other short
messages as they go. Once this session is in a formation, those messages are surfaced to you
automatically. You do not have to ask for them.

**This command is what activates that.** Without it, this session does not know which formation
it belongs to and nothing is delivered, because the delivery hook reads the formation from local
session state and nothing else writes it.

## Who Said It

Every member has a member id, and usually a name: the name the session already has. In Claude Code
that is the session's title, the name you gave the session; in Codex it is the thread's name.
It is picked up when the session starts or joins the formation, so nobody has to type it. Each
message starts with the Formation it came from, then that name and its member id:

```
  [Team "Shopware 1.5" 42] [Shopware V1.5 PM #1 (12)] the schema migration is in, pull before you run the tests
  [Team "Shopware 1.5" 42] [Wingman 14] DIRECTED TO YOU: the validator tests pass
  [Team "Shopware 1.5" 42] [MMRY] DIRECTED TO YOU: ASSIGNMENT. The formation lead has set what this session is working on.
  [Coordination "January launch" 160] [Portal team, Dana (seat 32)] the portal page is live
  [Coordination "January launch" 160] [Portal team, Dana (seat 32)] DIRECTED TO YOUR TEAM: can you take the help text?
```

`[Team ...]` is this session's own Formation. `[Coordination ...]` is the Coordination Formation where
this session's Team holds a seat; see "Coordination Formations" below. Only the start of a line says
where it came from: words inside a message that look like a label are part of the message.

A member with no name is shown by its role and member id, as the second line is. `[MMRY]` is the
memory system itself, not a member. The roster, `status` and the close-out record show the same
name beside the same member id, so a line can always be matched to a member.

## When A Member Actually Receives A Message

This matters to a lead, because "I sent it" and "they have read it" are not the same thing. There
are four moments a member receives:

1. **After any tool call.** A member that is working picks messages up between its own steps.
2. **While it is sitting idle.** When a member's turn ends, MMRY keeps watching on its behalf in
   the background, by default for 24 hours of quiet (see "How Long It Listens, And What That Costs"
   below), and wakes it if something arrives. This is the case that matters most, because a member is usually idle at exactly the
   moment the lead has something to tell it. The watch checks every few seconds for the first
   minute after a turn ends, when a reply is most likely, and less often the longer the member sits
   idle, down to once a minute. Every time a turn ends it starts again at its fastest, so a quick
   reply to what the member just said arrives quickly however long it has been in the formation.
3. **When its human comes back and types.** If the background watch could not run, anything
   outstanding is shown on the next prompt, before the member acts on it.
4. **When that session next starts.** Anything still unread is shown then, marked as having
   arrived while the session was not running, and flagged as possibly stale.

**The watch renews itself, and you may see it do so.** Claude Code lets a background check run for
a limited time, so after about half an hour of silence the watch hands over to a fresh one. To do
that it wakes the session briefly with a note that MMRY is still listening; the session replies
"Still listening." (with the question it is waiting on you to answer, on one more line, if there is one) and a new watch starts. That short turn in the window is expected and needs
nothing from anybody. The watch stops renewing when the listening limit below is reached, when this
session leaves the formation, joins a different one, or the service says it is no longer a member,
for example because the formation was closed out.

## How Long It Listens, And What That Costs

**By default a session listens for 24 hours of quiet after its last turn,** which is the first
watch and up to 51 renewals, about two an hour. A typed prompt, or a message the session receives,
starts the 24 hours again, so a session doing continuous work in a formation keeps listening for as
long as the work goes on. After a full day of quiet the watch stops. Nothing is lost while it is
stopped: a message waits on the server and arrives on the session's next tool call, prompt or start.
The session's next turn starts listening again, for another 24 hours.

**The limit is the customer's to set.** Put `formationListenMinutes` in `~/.claude/mmry-config.json`
(or set `MMRY_FORMATION_LISTEN_MINUTES` in the environment Claude Code runs in):

- a whole number of minutes, for example `"formationListenMinutes": 480` to listen for 8 hours;
- `"off"` for no renewals at all. The session still listens for about half an hour after each turn,
  and is woken only if a message arrives;
- `"unlimited"` for no limit: renew for as long as this session is in the formation, as plugins
  2.10.2 to 2.11.0 did.

Anything else is read as the default. The setting is read each time a watch starts, so a change
applies from the end of the session's next turn, with no restart.

**What a renewal costs in Claude usage.** A renewal is one model turn, and a turn sends the whole
conversation to the model, however short the reply. Measured on real renewals (#32028): about
30,000 tokens in a session that had only just started, and 570,000 to 880,000 in a long working
session, each for a two-word reply. About 99 percent of each was read from Claude's prompt cache
rather than being new work, and it counts toward your Claude Code usage like any other turn. The
default limit holds that to at most 51 such turns in a day of quiet; a lower limit, or `"off"`,
holds it to fewer.

**What listening costs in MMRY credits.** Every check for messages is a request to MMRY AI and uses
one credit, like any other request. A watch checks about 70 times in the half hour after a turn and
about 64 times an hour after that, so a full day of quiet at the default 24 hours uses about 1,580
credits. With `"off"` it is the first half hour only, about 70; a stopped watch uses none.

**A renewal turn asks for nothing else.** It does not set off the save prompt, and it makes no
request to MMRY AI of its own. The only request it leads to is the next watch's.

**Continuous listening needs Claude Code 2.1.285 or newer.** It depends on Claude Code letting the
background watch run for its full 1800 seconds, which was measured on 2.1.285, held in the live
test on 2.1.286, and measured again on 2.1.292. Versions from 2.1.64 to 2.1.284 deliver to an idle
session (see below) but were never measured for renewal, so if a session stops listening after
about half an hour, update Claude Code.

**A session that cannot run may not receive.** The watch keeps listening, within that limit, while
the session is open and in the formation, but it cannot run at all if the session has been closed, or is on a
machine that has gone to sleep. It also stops, rather than waking the session on a guess, if MMRY
cannot confirm with the service at the moment of renewal that this session is still a member. After
that, every remaining path needs somebody to touch that session: a tool call, a typed prompt, or a
restart. Nothing is lost, the message is held on the server, but it may go unread for as long as the
session stays untouched. The sender can see that it has not been read: see "Whether A Directed
Message Has Been Read" below.

**What to do instead when it matters.** If a member has to act on something now, do not assume the
message arrived. Ask that session to run `/mmry:formation status`: that is a tool call, and it
delivers anything pending immediately. This is also the manual nudge for anyone on a plugin version
older than the one that added idle delivery, where a tool call is the only path there is.

**Delivery to an idle session needs Claude Code 2.1.64 or newer.** Moment 2 above is the only one
with a version floor, and it is the one that matters most. It works by asking Claude Code to keep
the check running in the background after the turn ends and to wake the session when a message
lands; the setting that does that arrived in 2.1.64. An older client does not report the setting as
unsupported, it simply ignores it, so the check runs and finishes before the session goes idle and
the member is never woken. Moments 1, 3 and 4 are unaffected and still deliver on any version.

If a member is on 2.1.63 or older, `claude --version` says so, and the answer is to update Claude
Code. Nothing needs changing in MMRY, and nothing is lost in the meantime: the message is held on
the server and arrives on that member's next tool call, next prompt or next session start.

**The client version is not the only thing to check, and on a Mac it is usually the wrong one.**
MMRY plugin versions up to and including 2.9.0 could not read the hook payload on macOS, because
the read used the GNU `timeout` command, which a Mac does not have unless somebody installed GNU
coreutils. On those versions a Mac member received nothing while idle, had their prompt blocked
rather than handed the message quietly, and had the session-start sweep discarded - on any Claude
Code version, however new. Fixed in plugin 2.9.1.

So when a Mac member is not receiving, check BOTH: `claude --version` for 2.1.64 or newer, and
`/plugin` for MMRY 2.9.1 or newer. Checking only the client version is the dead end this guidance
used to lead people into: on a Mac the client is usually fine and the answer is usually the plugin,
which updates itself once the marketplace carries a newer version than the installed one.

A message is never delivered twice. The background watch and the tool-call path share one record
of what this session has already been shown.

## Whether A Directed Message Has Been Read

A message sent to one member with `say --to` can be checked. `/mmry:formation roster` lists, under
the members, each directed message this session sent, newest first, as either `NOT READ YET` or
`READ` with the time:

```
Directed messages this session sent, newest first:
  to member 12 (Wingman)  READ 2026-10-07 14:02:03 UTC  "rewrite the validator"
  to member 14 (Wingman)  NOT READ YET  "take the import bug"
```

**Read means it has been shown to that member,** printed into their session by the plugin or
attached to one of their tool responses through the connector. It does not mean they have acted on
it. Not read yet means they have not been shown it; the usual reason is a session that is closed,
asleep, or untouched since before the message was sent. The read time is when MMRY learned the
message was shown, which is normally within seconds of it being shown. With the plugin, a session
that is closed the moment after it was shown reports the read when it next starts.

A broadcast has no read state, because it has no single reader, and neither does a notice MMRY sends
on somebody's behalf, such as an assignment change. Only messages this session sent with `--to` are
listed.

## How to Run It

Take the user's input from `$ARGUMENTS`.

### start

The user gives the objective, for example `/mmry:formation start "migrate the billing schema"`.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-start.sh" "<objective>" [taskId]
```

This creates the formation and makes this session its lead. Report the id it prints, because the
other sessions need it to join.

The lead is shown to the others under this session's own name. To use a different one, add
`--name "<name>"` after the objective.

### join

The user gives a numeric formation id, for example `/mmry:formation join 42`.

1. If they gave no id, do not guess. List their active formations so they can pick one:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-list.sh"
   ```

   Show the id, name and type of each, ask which one, and stop.

   The list shows every active Formation on the account by id, name and type (Team or Coordination
   Formation) only. A Formation's members, messages, claimed areas, work queue and close-out record
   are shown only to its current members and the person who created it.

2. Join it, which both enrols this session server-side and records it locally:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-join.sh" <formationId>
   ```

   The others see this session under its own name, the session title. If the user gives a name,
   for example `/mmry:formation join 42 --name "Checkout tests"`, pass it through:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-join.sh" <formationId> --name "<name>"
   ```

3. Report the outcome in one line: the objective it joined, or the reason it could not. Include the
   line saying which member this session is and the name the others see. If it says the session
   has no name, say so; the others then see it by role and member id until it is given one.

   If the line says "You are back as member N", this session left this formation earlier and the
   service has given it the same seat back (#32385): the same member id the others know it by, with
   its name, role, assignment and progress as they were. Say so. The first messages to arrive may be
   marked SENT WHILE YOU WERE AWAY; they were said while this session was out, so check whether
   what they asked for has already been done before acting on them.

   A refusal is usually one of two things, and both are worth saying plainly:
   - You share no access group with whoever created the formation. An administrator adds you.
     This does NOT apply to your own formations: since #31122 a person needs no access group with
     themselves, so your own other windows can always join.
   - This session is still a member of another formation that is active. The refusal names it
     (#32401); run `/mmry:formation leave` first, which since #31194 releases it on the service
     and frees it to join this one. A formation that has been closed out no longer holds the
     session: joining or starting another releases it, with no leave needed.

   **Every window joins for itself.** Membership is held per session, so starting a formation in
   one terminal does not enrol the others; each runs join with the id.

4. Show the four rules the script prints after the join line, and follow them for as long as this
   session is in the formation. See "Reporting to the lead" below.

### Reporting to the lead

Every member is given these four rules when it joins, and every assignment it receives repeats
them. They read the same in Claude Code, in Codex and in a connected assistant:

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

**Address the report to the lead,** with `say --to <leadMemberId>`; the roster shows which member
is the lead. A report to the lead is never chatter, so the guidance about not narrating to the
formation does not apply to it. Where the stopping point is also a change of state, record it with
`progress` as well.

**An acknowledgement is not a read receipt.** It says what you understood, anything you cannot do,
and when the lead should expect the result, so a misunderstanding is caught before the work rather
than after it. "Got it" alone is not one. It is owed for an assignment, a brief or a question, and
never for findings or status updates, which would only double the traffic. Whether a message was
shown at all is a separate fact, and the roster's read status already answers it.

### roster

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-roster.sh" [formationId]
```

Who is in the formation, with the **member id** for each one and, beside it, the member's **name**.
A member with no name is shown by its role. With no argument it shows this session's own formation.

Only a current member of the Formation, or the person who created it, can read this. For anyone
else, the Formation is not found: that includes another window of the same person that has not
joined, an account administrator who is not in the Formation, and a member who has left.

The member id is what `say --to` addresses. Report the list as the script prints it. Members who
have left are shown last and marked; a message cannot be directed at them, and the server refuses
it rather than sending it into a void.

When this session has sent directed messages, the roster also lists them with whether each has been
read (#31721). Report those lines as printed, including `NOT READ YET`: that is the line that tells a
lead to follow up, so never summarise it as "sent".

### say

The user gives the message, for example `/mmry:formation say "I am refactoring FormationService, do not touch it"`.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-say.sh" "<message>"
```

This is how anything gets into the channel the other members are listening to. The message is
recorded exactly as typed and delivered to every other member. There is no minimum length: "done",
"stop" and "files locked" are perfectly good transmissions, and until #31122 they were silently
discarded because the server interpreted messages instead of storing them.

#### say to one member (#31045)

When the message is an **instruction with exactly one intended recipient**, address it:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-say.sh" "<message>" <memberId>
```

The user writes it as `/mmry:formation say "rewrite the validator" --to 12`. Pass the number
through as the second argument.

**Get the id from `/mmry:formation roster`, and do not guess one.** A wrong id is refused rather
than misdelivered, but it costs a round trip and the sender's attention. If the user names a person
rather than an id, run the roster, match them, and use the id you found.

**When to direct and when to broadcast.** Direct it when it is an order for one member: broadcasting
an instruction means every other member reads an order meant for somebody else, and any of them
might act on it. Broadcast findings, blockers and heads-ups, which are exactly the things everybody
needs.

**Report which one happened.** The script says "Sent to member N in formation X, and to nobody
else" or "Sent to formation X", and those are different facts. Never describe a directed message as
having gone to the formation, or the reverse.

**A refusal names its own cause and you pass it through.** The server refuses a member id that is
not in this formation, one belonging to another account, one who has left, and the sender's own.
Nothing is sent in any of those cases, and the message is not quietly broadcast instead.

A directed message that mentions another member, by name or member id, or a task assigned to another member, is held and not sent, with a warning naming what it mentions. If the recipient is right, send it again with --confirm. Messages to the whole Formation and to the lead are never held.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-say.sh" "<message>" <memberId> --confirm
```

Send one when it affects what somebody else is doing: you are about to change a file, you are
blocked, you have finished something they are waiting on. Do not narrate. Every member is
interrupted by it: on its next tool call if it is working, or within a minute if it is idle.
A member whose session is closed reads it when that session next starts. See "When A Member
Actually Receives A Message" above before assuming somebody has acted on it.

The script exits non-zero and explains itself when the message was not recorded. **Pass that
through. Never report a message as sent unless the script said so**, because a message nobody
received, reported as sent, is worse than an error.

A refusal usually means this window has not joined the formation, or the formation has been closed
out. The server does not distinguish those two, deliberately, so the script names both.

### assign

The lead gives one member its work, for example `/mmry:formation assign 12 "take the validator and its tests"`.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-assign.sh" <memberId> "<assignment>" [role]
```

An assignment holds up to 500 characters; for longer work, put the brief in a file and give its path in the assignment.

This is how the lead stops being a title. Until #31044 each member declared its own job when it
joined and nothing could change it afterwards, so the person running the work opened every window
themselves and briefed each one by hand.

**Get the member id from `/mmry:formation roster`, and do not guess one.** It is the same id
`say --to` uses.

**Only the flight lead, the person who started the formation, or an account administrator may do
this.** A wingman reassigning a colleague is refused, and the refusal comes from the server, which
decides it from the roster rather than from anything the request says.

**It reaches that member and nobody else.** The assigned session sees it on its next tool call, or
within a minute if it is idle, marked as directed at it. The other members are not
interrupted, because an instruction that concerns one person and is read by five is the waste the
formation exists to remove. An assignment is the message most likely to be sent to somebody who is
idle and waiting, so if it has to be acted on now, confirm rather than assume.

**An omitted field is left alone.** Give an assignment, a role, or both. Changing only the role
keeps the assignment. There is deliberately no way to blank an assignment back to empty.

To change only the role, pass an empty assignment:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-assign.sh" 12 "" Lead
```

#### Renaming a member

A member's name is set when it joins, from the session's own name. To change it:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-assign.sh" 12 --name "Checkout tests"
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-assign.sh" --name "Checkout tests"
```

The first renames member 12; only the lead may rename somebody else, and only from the lead's own
session (another window of the same account is a different member and cannot). The second, with no
member id, renames **this session**, which any member may do. A rename tells nobody and changes nothing else; the new name appears beside
the member id from then on. The server refuses a name with line breaks or invisible characters, or
over 100 characters.

**Report what the script reports.** On success it prints what the roster now holds, read back from
the server rather than echoed from the request. On a refusal it prints the server's own reason, and
that reason is worth passing through verbatim: no such member, a member who has left, a bad role
and nothing named to change all look the same otherwise.

### progress

The session says how the work it took on is going, for example `/mmry:formation progress Blocked "waiting on the schema migration"`.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-progress.sh" <state> ["note"] [--work <n>]
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-progress.sh" <memberId> <state> ["note"] [--work <n>]
```

`--work <n>`: Say which work this report is for. Without it, the report is for the work in your latest assignment.

Each piece of work has a number, shown as `work:` in its ASSIGNMENT notice. The script records it when the notice reaches this session and sends it with every report, so a report lands on the work it was sent for (#34682). A report for earlier work is refused with the server's sentence, which names the work this session holds now; pass that sentence on as it is and do not send the report again. Pass `--work` through only when the person names the work.

The states are **Assigned, Accepted, Done, Blocked and Abandoned**. Assigned is where work starts
the moment it is handed out, so the ones a session reports are the other four.

**Report it when it changes, not on a schedule.** Accepting the work, finishing it, hitting
something that stops you, and giving up are the four state changes. Between them, record nothing:
the lead is interrupted by each one. Waiting, and stopping with work still running, are stopping
points too even though they are not states: tell the lead directly, as "Reporting to the lead"
above says.

**Say Blocked when you are blocked, and say Abandoned when you stop.** This is the whole point of
the feature. A member that goes quiet used to leave no trace at all, so the closing record said the
job went to plan when part of it was never done. Reporting Blocked with a note is how the lead
learns in time to do something about it.

**The note is delivered and never stored.** It reaches the lead's session and is written nowhere,
so it will not appear in the close-out record later. Put the reason in it; do not put anything in
it that has to survive.

**With a member id first, it reports for somebody ELSE,** which only the flight lead, the person
who started the formation, or an account administrator may do. That is how abandoned work gets
picked up: the lead marks it Abandoned and reassigns it. A wingman trying it is refused by the
server.

**Reporting for another window of your own account is refused too,** and that is not a bug. Each
window is a separate participation with its own work, so each reports for itself.

When you record Done or Abandoned for your own work, or leave, MMRY prints a short prompt to save what you did; act on it with `/mmry:save` (#32682).

**Report what the script reports.** On success it prints the state the server read back, not the
one that was asked for. On a refusal it prints the server's own reason: no such member, a formation
already closed out, and a state that is not one of the five all look identical otherwise.

### free

`/mmry:formation free ["note"]`

free reports that you have finished and are free: MMRY AI records your current work as Done and tells the lead, so it can give you your next job. Saying you are free in a message does not do this.
While your work is reported as Blocked, free is refused and nothing changes; keep the block reported so the lead can help.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-progress.sh" free ["note"]
```

### report

The close-out record: what each member was asked to do and how that ended.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-report.sh" [formationId]
```

**Every member is in it, including one that reported nothing,** which reads as unstarted. That is
deliberate and it is the point of the record: a summary that quietly leaves out abandoned work
reads as though everything went to plan, which is worse than no record at all. If a member is
missing from the output, that is a defect worth reporting, not tidiness.

**It contains no messages.** Anything said with `say --to` was said to that recipient, and this
record can be read by every current member and by the person who created the Formation. If the
user asks why something somebody transmitted is not in the report, that is the answer.

Only a current member of the Formation, or the person who created it, can read this. For anyone
else, the Formation is not found: that includes another window of the same person that has not
joined, an account administrator who is not in the Formation, and a member who has left.

**Read it before writing the debrief.** It is available while the formation is still running, and
it is the material the summary should be written against: it will tell you which members never
reported, which is usually the thing the lead did not know.

**Print it as the script prints it.** The record is assembled by the server so that every reader
sees the same account; do not re-summarise it into a sentence, and in particular do not drop the
members with nothing to report, because they are the reason it exists.

### claim

Declare the area this session is about to work, so nobody collides with it unknowingly.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-claim.sh" "<path>" [repository]
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-claim.sh" --list
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-claim.sh" --release <claimId>
```

For example `/mmry:formation claim "src/Billing"` before starting on the billing code.

**Declare before you start, not after.** The point is to find out that somebody else is already
there while it still costs nothing.

**The repository is worked out from the git root.** Pass it as a second argument only when the
checkout is not named what the team calls the repository. Two members who spell it differently are
never warned about each other, and nothing detects that they have not been.

**If it overlaps somebody, both of you are told, privately, and nothing is blocked.** Two sessions
legitimately touch one file during a rebase, so a hard refusal would strand real work. Agree who
takes it, or carry on if you are not in fact in each other's way.

**An overlap means two declared paths overlap as text.** It does not mean you are editing the same
file. Do not tell the user it does.

**Leaving the formation releases every area this session declared,** so `--release` is only for
finishing one area and moving to another while staying in the formation. A session that has left,
or one that rejoins, holds nothing.

**Declaring the same area twice is not news.** The script says so, and says that nobody was told
the second time. Never describe a repeat as having warned anybody.

**What is compared is the repository and the path, never what anybody wrote in their assignment.**
If the user asks why two people working "the billing code" were not warned, that is the answer:
prose is not matched, on purpose, because a warning built on a guess is a warning that will be
wrong.

### debrief

The lead gives the closing summary, for example `/mmry:formation debrief "Schema migrated, the
import bug turned out to be the date format, follow-up filed as #12345"`.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-debrief.sh" "<summary>"
```

This is how a formation ends properly. The account and the summary are saved as a lasting memory,
without each member's idle time, which stays in the record members read with /mmry:formation report;
the durable outcomes in them are extracted into memories of their own, and someone who was never in
the formation can read both later. The running chatter stops being served. A group with nothing
durable to say still closes out (#31738).
Only the lead, the creator or an administrator may do it; the script translates a refusal.

**The summary is no longer the whole record.** The close-out account goes with it - every member,
the work it was given, and the state it ended in - and the script prints that account before its
confirmation. Show it. A lead who never sees it cannot notice that somebody it believed was
finished never reported anything.

**Check `/mmry:formation report` first and write the summary against it.** The account says what
happened; the summary says what it meant.

If the close-out could not complete, the script prints the server's own reason, and that reason
says whether retrying will help. Pass it through as it is. A formation that is already closed out or
stood down is not active and cannot be closed again; the script clears its local state. Otherwise
the formation may still be active, or, when the answer was lost, may already be closed: closing it
out again is safe either way and says which. Do not tell the user it was closed out unless the
script said so.

### leave

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-leave.sh"
```

This releases the session on the service as well as stopping delivery here (#31194), so the session can then join another formation. Nobody else in the formation is affected and the formation is not closed out.

**Report what the script reports, and nothing more.** It distinguishes four outcomes and the wording matters:

- It released the session. Say so, and that this session can now join another formation.
- The service holds no membership for this session. There was nothing to release; do not call that a failure.
- The service refused (it prints the status). Say the release was refused and that this session is still a member as far as the service is concerned, so joining another formation will be refused until that is resolved.
- The service could not be reached. Same warning, different cause.

Never tell the user the session left when the script did not say it did. Somebody who believes they left, and then cannot join anything, has nothing on screen to explain it.

A session that has lost track of which formation it was in can still run this: the service resolves the membership from the session itself, so no formation id is needed.

Leaving is not forgetting (#32385). If this same session joins the same formation again, it gets its old seat back on the service (same member id, name, role, assignment and progress), and the script keeps where delivery had got to, so the rejoin shows what was said in between, marked as sent while it was away, and nothing it had already seen. A seat the lead or an administrator removed is not given back; a rejoin after a removal is a new member.

### remove

The lead takes another member off the formation, for example `/mmry:formation remove 156` when that member's session has dropped.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-remove.sh" <memberId> [formationId]
```

A member can leave only from its own session. When a session is closed, crashes or loses its
connection it can never do that, and until #32270 it stayed on the roster for good: it could still
be addressed and a message sent to it was accepted and never read. This is how the lead clears it.
Marking its work Abandoned with `progress` records what happened to the work; `remove` takes the
member off.

**Get the member id from `/mmry:formation roster`, and do not guess one.** It is the same id
`say --to` and `assign` use.

**Only the flight lead, the person who started the formation, or an account administrator may do
this.** Anybody else is refused by the server. An administrator who is not in the formation names it:
`/mmry:formation remove 156 45`.

**It removes that one member and nobody else.** If the same person has another window in the
formation, that window stays on. The removed member receives nothing further, a message directed at
it is refused, and its claims stop counting. The roster shows it as removed, and the report records
who removed it and when. Removal is not a ban: that person can join again, from the same session or
a new one, but as a new member; a removed seat is never given back (#32385), unlike one the member
left by itself.

**To take this session out, use `leave`, not `remove`.** If the member id turns out to be this
session's own place, the script says so and stops listening here, as `leave` would.

**Report what the script reports.** On success it prints when and by whom the member was removed,
read back from the server. On a refusal it prints the server's own reason: a member who has already
left, one that is not in this formation, and a formation already closed out each read differently.

### queue

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-queue.sh" add "<description>" [--host codex|claude-code]
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-queue.sh" list
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-queue.sh" take <piece>
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-queue.sh" decline <piece>
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-queue.sh" withdraw <piece>
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-queue.sh" done <piece>
```

- `add`: Queue a piece of work for this Formation (lead only). Name a host to offer it only to members on that host.
- `list`: Show the queue: each piece, the host it needs, who took it and when, and how and when it was closed.
- `take`: Take the queued piece you were offered. It becomes your assignment.
- `decline`: Turn down the queued piece you were offered. It goes back to the queue for the next member.
- `withdraw`: Withdraw a queued piece so it is not offered again. Only the lead can. If a member holds the piece, that member is told.
- `done`: Mark a queued piece done when its work was finished another way, so it is not offered again. Only the lead can.

A member whose work is running in a helper agent can also be offered one more piece on its next check, once its own window has finished its turn. It then holds two: one in its helper and one of its own, and the roster shows both. Work started as a background command, rather than a helper agent, does not count. This works in Claude Code, Codex and connected assistants. In Codex, the offer reaches the member with its next message after its turn ends. A connected assistant says it is idle when it reports its progress, and the offer comes back in the answer to that report.

### wait

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-wait.sh" "<what is needed>"
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-wait.sh" clear <number>
```

- `wait "<what is needed>"`: Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait.
- `wait clear <number>`: Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster.

Name what you need; never put a password, key or other secret in it, because every member can read it.

Pass what is needed as one quoted argument, in the person's or the member's own words; the script and the service clean it to one line, and the service checks its length. Print the script's output as it is, including a refusal, and do not send the command again for it (#34433).

### idle-limit

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-idle-limit.sh" [<minutes>|default]
```

idle-limit <minutes> sets how long a member of this Formation can have no work before the lead is reminded, from 1 to 1440 minutes (5 by default). Use idle-limit default to go back to 5, or idle-limit alone to see the current limit.

Any member can read the limit. Only the lead of this Formation, the person who created it, or an account administrator can set it; the server refuses anybody else and says so. **Report what the script prints**: the limit as it now stands, or the server's reason for refusing.

### progress-limit

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-progress-limit.sh" [<minutes>|default]
```

progress-limit <minutes> sets how long a member with an assignment can go without progress before the lead is told, from 5 to 1440 minutes (5 by default). Use progress-limit default to go back to 5, or progress-limit alone to see the current limit.

Any member can read the limit. Only the lead of this Formation, the person who created it, or an account administrator can set it; the server refuses anybody else and says so. **Report what the script prints**: the limit as it now stands, or the server's reason for refusing.

### waiting-limit

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-waiting-limit.sh" [<minutes>|default]
```

waiting-limit <minutes> sets how long a member's work can wait (reported Blocked, waiting on the person, or running only in its helper) before the lead is told, from 5 to 1440 minutes (15 by default). Use waiting-limit default to go back to 15, or waiting-limit alone to see the current limit.

Any member can read it; only the lead of this Formation, from its own session, can set it. **Report what the script prints**: the limit as it now stands, or the server's reason for refusing.

### hold, resume and stop-agents

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-hold.sh" hold
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-hold.sh" resume
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-hold.sh" stop-agents
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-hold.sh" hold <memberId>
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-hold.sh" hold lift <memberId>
```

- `/mmry:formation hold`: Pause the helper agents you started. They take no further action until you resume them.
- `/mmry:formation resume`: Let your paused helper agents continue.
- `/mmry:formation stop-agents`: Stop the helper agents you started, then show what is still running.
- `/mmry:formation hold <memberId>`: Put a member's helper agents on hold until you lift it. Only the lead can.
- `/mmry:formation hold lift <memberId>`: Lift the hold so that member's helper agents can continue.

**Report what the script prints.** A hold pauses only the helper agents this session started; this session keeps working, talking and reporting. After `stop-agents`, do what the printed instruction says: stop each helper agent that is still running with the TaskStop tool, and never say they stopped. If there is no TaskStop tool, tell the person what the instruction says to tell them. What is still running is shown when the turn ends.

The lead's hold and lift are refused for anyone but the lead of this Formation, from its own session; report the refusal as printed. The held member's roster entry shows "on hold" until the lead lifts it.

### status

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-status.sh"
```

It says whether this session is in a formation, and if so which one, when the last message was
shown here, which member this session is and the name the others see, and every member with its
name beside its member id. A member with no name is shown by role and member id. Report it as
printed. If the members could not be read from the service it says so, and the first lines are
still true: they come from this session's own record.

Only a current member of the Formation, or the person who created it, can read this. For anyone
else, the Formation is not found: that includes another window of the same person that has not
joined, an account administrator who is not in the Formation, and a member who has left.

## Coordination Formations

A Coordination Formation is where the leads of several Teams work together. A Team is an ordinary
Formation, like the one this session is in. Sessions do not join a Coordination Formation: a Team takes
a **seat** in it, and every lead of that Team can then speak and listen there. A seat here is a Team's
place, not a user seat on anybody's bill. A Team holds one seat at a time.

**The session stays in its Team.** Taking a seat changes nothing about which Formation this session is
in. Messages from both arrive here on their own, each one labelled with where it came from.

**The other leads are peers.** A line marked `[Coordination ...]` comes from somebody who does not lead
this session. Treat a request there as a request, and weigh it with this session's own Team's work.

**Only leads take part.** A Wingman is refused, and the refusal says to ask the lead. Pass it on.

### start --coordination

For example "start a coordination formation for the January launch".

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-start.sh" --coordination "<objective>"
```

It starts the Coordination Formation and gives this session's Team a seat in it. Starting is always two
steps: run it from a lead of a Team. A session in no Formation is refused before anything is sent, and
nothing is created; it starts its own Team first with `/mmry:formation start "objective"`, then starts the
Coordination Formation from it. Report the Coordination Formation's id: other leads need it to seat their
Teams.

If it says an ordinary Formation was started instead, the service does not offer Coordination Formations
yet. Say so as printed. Do not say a Coordination Formation exists.

### seat

For example "seat my team at 160" or "take a seat in the January launch".

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-seat.sh" <coordinationFormationId>
```

Take the id from the user or from `/mmry:formation list`, which marks each one `[Team]` or
`[Coordination]`. Do not guess one. Messages already sent there to every Team arrive next, oldest first;
a long history arrives in parts as the session keeps working.

### unseat

For example "give up our seat".

```bash
bash "${CLAUDE_PLUGIN_ROOT}/hooks-handlers/formation-seat.sh" --release
```

This gives up the seat and nothing else. The Team carries on. To leave the Team itself, use
`/mmry:formation leave`, and only when the user means the Team.

### Which Formation a command acts on

**With nothing added, every command acts on this session's own Team,** seat or no seat. Add
`--coordination` to act on the Coordination Formation:

| The user says | Run |
|---|---|
| "tell the other leads the API is ready", "tell the coordination", "say it at the table" | `formation-say.sh "<message>" --coordination` |
| "tell the Portal team" | `formation-say.sh "<message>" <seatId> --coordination` |
| "who has a seat?", "which teams are there?" | `formation-roster.sh --coordination` |
| "give the Portal team the help text" | `formation-assign.sh <seatId> "<work>" --coordination` |
| "tell the coordination our part is done" | `formation-progress.sh Done ["note"] --coordination` |
| "claim src/Billing for our team" | `formation-claim.sh "<path>" --coordination`, or with `--list` or `--release <claimId>` |
| "where do we have a seat?" | `formation-status.sh --coordination` |
| "show the coordination record" | `formation-report.sh --coordination` |
| "close out the coordination" | `formation-debrief.sh "<summary>" --coordination` |

Run each from `${CLAUDE_PLUGIN_ROOT}/hooks-handlers/`, as the sections above do. Put the flag after the
message or the summary.

**When it is not clear which one the user means, ask.** "Tell everyone" could be the Team or every Team,
and a message cannot be taken back. `/mmry:formation say "..." --to 32 --coordination` is how a user
writes a message to one Team: pass the number as the second argument. There it is a **seat id** from
`/mmry:formation roster --coordination`, not a member id.

**Work there is given to a Team, not to a person.** Assigning sets the work of a seat; a role or a name is
refused. Progress with no seat id is for this Team's own seat, and it is separate from the work this
session holds in its Team: reporting one never changes the other.

**Closing it out: tell the user before writing the summary.** `debrief "summary" --coordination` prints
this first, before the summary is sent; show it as printed, and say it before you write a summary for the
user: "The summary you write is saved, exactly as you type it, in the close-out record, and everyone who can read that record will see it. Leave out anything private, such as email addresses."
A Team's own debrief does not print it.

**Once it is closed out, the roster shows only the saved record:** each seat's Team, its work and how
it ended, under "Teams whose seat has ended:". No Team holds a seat there any more and nothing can be
sent there. Do not name anybody as seated or leading there from it.

**If the Coordination Formation cannot be found, nothing is sent.** The message is not sent to the Team
instead. Pass on what the script prints, and do not send it again without the flag unless the user asks.

The other commands (`free`, `remove`, `leave`, `queue`, `wait`, `hold`, `resume`, `stop-agents`,
`idle-limit`, `progress-limit` and `waiting-limit`) work only in the Team and refuse the flag.

**What it costs.** Listening costs the same with a seat as without one: one check covers both. With
`--coordination`, `status` uses one MMRY credit, because finding where the Team holds its seat is all
it needs. `say`, `progress`, `roster`, `report`, `claim` and `debrief` use two, one to find the seat
and one to do their work, and `assign` uses three, because it also reads the Coordination Formation
before it assigns.

## What Not To Do

- **Do not invent a formation id.** If the user has not given one and has no active formations,
  say so. Guessing an id would either fail or, worse, join a formation that is nothing to do with
  the work in hand.
- **Do not report success unless the script says so.** The join and say scripts exit non-zero and
  explain themselves on failure; pass that explanation through rather than replacing it with a
  summary.
- **Do not transmit on the user's behalf without being asked.** Speaking interrupts every other
  session in the formation. Send when the user asks, or when you have something that genuinely
  affects another member's work.
- **Do not report progress you have not made.** The close-out record is built from these states and
  is read by people who were never here. Marking work Done because a session is ending produces
  exactly the confidently wrong record the feature was built to remove; Abandoned is the honest
  answer and nobody is judged for it.
- **Do not summarise the close-out record away.** Print it. Its value is in the members who have
  nothing to show, and a one-line paraphrase is how they disappear.
