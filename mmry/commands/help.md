---
description: "Show the MMRY AI quick reference."
---

Output the text below the line verbatim, exactly as written, and nothing else. Do not summarize it, shorten it, add to it or comment on it.

---

# MMRY AI Help

MMRY AI is your memory. It remembers your decisions, conventions, preferences, and context across every session, so you never have to repeat yourself.

## How It Works

You don't need to do anything special. MMRY AI runs quietly in the background:

- **When a session starts**, your memories load automatically. Claude already knows your context.
- **On the moments your account chooses**, your Foundation memories - your identity, values, and standards - are sent to Claude: when a conversation starts, with every message, when the assistant reloads memories, and before a long conversation is shortened. An account administrator ticks the moments for each one on the Foundation Memories page in the MMRY AI portal. One with nothing ticked is kept, but not sent.
- **MMRY AI's built-in directive** is sent when a conversation starts, with every message, when memories are reloaded and before a long conversation is shortened, for every account, even one with no Foundation memories of its own. It tells Claude that MMRY AI is its primary memory: load MMRY AI memories when a conversation starts and again after it is shortened, check MMRY AI first when asked to recall something, and save new memories to MMRY AI. It is sent separately from your account's own Foundation memories, and where those say otherwise, they win. It is set by MMRY AI and cannot be edited or turned off.
- **When a session ends**, Claude is prompted to save anything important before closing.
- **When context gets compressed**, Claude saves a continuity note so nothing is lost.
- **When a plan is accepted**, Claude saves it as a decision record.

## Commands

- `/mmry:help` shows this page.
- `/mmry:save [what to remember]` saves a memory, either what you describe or the most important takeaway from the conversation.
- `/mmry:search <question or words> [scope]` searches your memories and lists the matches.
- `/mmry:perspectives <memory id>` shows a memory's full Perspectives, its synthesis and every reflection, when your account has Perspectives switched on. Each time MMRY AI writes a memory's Perspectives in the background, it uses your team's shared credits: one for each reflection and one for the synthesis.
- `/mmry:load-memories` reloads your memories into this session, with the Foundation memories chosen for "When the assistant reloads memories".
- `/mmry:foundation-status` reports whether your Foundation directives are reaching this assistant right now.
- `/mmry:visibility [global | private | group ["NAME"]]` sets who can see the memories you save: your organization, only you, or one of your groups.
- `/mmry:feedback` sends a bug report or feature request to the MMRY AI team.
- `/mmry:setup` sets up MMRY AI, or reconfigures it for a different account.
- `/mmry:uninstall` removes MMRY AI from this computer.
- `/mmry:formation <subcommand>` coordinates several assistants on one job, as a Formation. The subcommands:
  - Formation is an optional add-on to your MMRY AI plan. If your account does not have it, an account administrator can add it on the account page at mmryai.com/account.
  - `/mmry:formation start "objective"` begins a Formation with this session as its lead.
  - `/mmry:formation join <id>` puts this session in a Formation.
  - Each member is given a rule for its role, and the lead is told which members have had no work for the idle limit, 5 minutes by default.
  - When a member reports Done, the lead is asked to give it its next job at once. The roster and the close-out record show how long each member has been idle in total; time spent waiting on a permission prompt is never counted.
  - `/mmry:formation roster` lists the members and the ids to address them by.
  - `/mmry:formation say "message" [--to <memberId>]` sends a message to the other members, or to one member.
  - `/mmry:formation assign <memberId> "work"` gives one member its work (the lead).
  - `/mmry:formation progress <state> "note"` tells the lead how your assigned work is going. `--work <n>`: Say which work this report is for. Without it, the report is for the work in your latest assignment.
  - `/mmry:formation free ["note"]`: free reports that you have finished and are free: MMRY AI records your current work as Done and tells the lead, so it can give you your next job. Saying you are free in a message does not do this.
  - `/mmry:formation report` shows what each member was asked to do and how it ended.
  - `/mmry:formation claim "<path>"` declares the area this session is about to work, so nobody collides with it.
  - `/mmry:formation debrief "summary"` closes the job out with a record that lasts (the lead).
  - `/mmry:formation leave` takes this session out of the Formation.
  - `/mmry:formation remove <memberId>` takes a member whose session has dropped off the Formation (the lead or an administrator).
  - `/mmry:formation status` shows which Formation this session is in.
  - `/mmry:formation start --coordination "objective"`: Start a Coordination Formation, where the leads of several Teams work together. Your Team takes a seat in it. Run it from a lead of your Team; a session in no Formation starts its own Team first.
  - `/mmry:formation seat <id>`: Take a seat for your Team in a Coordination Formation, so its leads can speak and listen there. Only a lead of the Team can do this. A seat here is a Team's place, not a user seat on your bill.
  - `/mmry:formation unseat`: Give up your Team's seat in its Coordination Formation. Messages from there stop arriving, and your Team carries on. Only a lead of the Team can do this.
  - `--coordination`: Act on the Coordination Formation where your Team holds a seat. Without it, the command acts on your own Team. Works with say, assign, claim, progress, report, roster, status and debrief.
  - `/mmry:formation debrief "summary" --coordination`: The summary you write is saved, exactly as you type it, in the close-out record, and everyone who can read that record will see it. Leave out anything private, such as email addresses.
  - `/mmry:formation queue add "description" [--host <host>]`: Queue a piece of work for this Formation (lead only). Name a host to offer it only to members on that host.
  - `/mmry:formation queue list`: Show the queue: each piece, the host it needs, who took it and when, and how and when it was closed.
  - `/mmry:formation queue take <piece>`: Take the queued piece you were offered. It becomes your assignment.
  - `/mmry:formation queue decline <piece>`: Turn down the queued piece you were offered. It goes back to the queue for the next member.
  - `/mmry:formation queue withdraw <piece>`: Withdraw a queued piece so it is not offered again. Only the lead can. If a member holds the piece, that member is told.
  - `/mmry:formation queue done <piece>`: Mark a queued piece done when its work was finished another way, so it is not offered again. Only the lead can.
  - `/mmry:formation wait "<what is needed>"`: Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait.
  - `/mmry:formation wait clear <number>`: Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster.
  - `/mmry:formation idle-limit [<minutes>|default]`: idle-limit <minutes> sets how long a member of this Formation can have no work before the lead is reminded, from 1 to 1440 minutes (5 by default). Use idle-limit default to go back to 5, or idle-limit alone to see the current limit.
  - `/mmry:formation progress-limit [<minutes>|default]`: progress-limit <minutes> sets how long a member with an assignment can go without progress before the lead is told, from 5 to 1440 minutes (5 by default). Use progress-limit default to go back to 5, or progress-limit alone to see the current limit.
  - `/mmry:formation waiting-limit [<minutes>|default]`: waiting-limit <minutes> sets how long a member's work can wait (reported Blocked, waiting on the person, or running only in its helper) before the lead is told, from 5 to 1440 minutes (15 by default). Use waiting-limit default to go back to 15, or waiting-limit alone to see the current limit.
  - `/mmry:formation hold`: Pause the helper agents you started. They take no further action until you resume them.
  - `/mmry:formation resume`: Let your paused helper agents continue.
  - `/mmry:formation stop-agents`: Stop the helper agents you started, then show what is still running.
  - `/mmry:formation hold <memberId>`: Put a member's helper agents on hold until you lift it. Only the lead can.
  - `/mmry:formation hold lift <memberId>`: Lift the hold so that member's helper agents can continue.
- `/mmry:database <subcommand>` starts and uses a database in your AI database. Asking in plain words does the same. The subcommands:
  - `/mmry:database create "what to keep track of"` sets up a database, with fields named in your words.
  - `/mmry:database list` lists your databases, or one database in full with its fields.
  - `/mmry:database add <database> "the entry"` saves a new entry.
  - `/mmry:database find <database> [field=value]` finds entries by the values in their fields.
  - `/mmry:database correct <database> <entry> "what changes"` corrects an entry already saved.
  - `/mmry:database batch <database> "what changes"` adds or corrects several entries in one request, up to 25 at a time. Each entry is saved or refused on its own, and Claude tells you which.
  - `/mmry:database history <database> <entry>` shows what an entry held before, and when it changed.
  - `/mmry:database retire <database>` stops a database collecting new entries. Nothing is deleted.
  - `/mmry:database restore <database>` starts a retired database collecting again.
  - You can also see your databases and correct any entry yourself at https://mmryai.com/databases.

## Your AI database

Claude can keep a database for anything you track again and again, such as your expenses, your migraines or your job applications. Each item in a database is an entry. Ask in plain words or use `/mmry:database`; both do the same. A new database is private unless you ask Claude to share it with everyone on your account. `/mmry:database list` shows each database's id.

- **Start a database:** "Keep track of my expenses for me: how much each one was, what it was for, and the date." Claude sets up an Expenses database with the fields Amount, What it was for and Date. Or: `/mmry:database create "job applications: the company, the role, the date I applied and where it stands"`.
- **Add an entry:** "I spent $42 on lunch with a client today." Claude saves it as an entry and tells you what it saved. Or: `/mmry:database add <database> "Applied to Globex for Senior Analyst on Monday"`.
- **Ask about your entries:** "Which of my expenses were over $20?" Claude answers from the values in your entries. Or: `/mmry:database find <database> status=interviewing`.
- **Correct an entry:** "That lunch was actually $48, not $42." Claude changes that entry, and the values you do not mention stay as they are. Or: `/mmry:database correct <database> <entry> "Globex invited me to interview"`.
- **Add or correct several entries at once:** "Renumber these thirteen entries." Each entry is saved or refused on its own, and Claude tells you which. Or: `/mmry:database batch <database> "renumber these entries so they run 1 to 13"`.
- **See an entry's history:** "Show me the history of the lunch entry." Claude lists every change, oldest first, with when it was made. Or: `/mmry:database history <database> <entry>`.
- **Stop a database:** "Stop keeping my expenses for now." Nothing is deleted: every entry stays readable and in your export. Or: `/mmry:database retire <database>`.
- **Start it again:** "Start keeping my expenses again." Or: `/mmry:database restore <database>`.
- **See your databases:** `/mmry:database list` lists them, and you can see every entry and correct it yourself at https://mmryai.com/databases.

## Things You Can Say

You can talk to Claude naturally about your memories:

- **"Remember this: we always use kebab-case for file names."** Claude saves it as a memory.
- **"Save a Foundation memory about our tech stack."**: Foundation memories are your standing guidance. Use them for things that define who you are.
- **"What do you remember about our deployment process?"** Claude searches your memories.
- **`/mmry:search <question or words> [scope]`** runs a search on demand, by meaning or by words, and lists the matches, optionally narrowed to one area of your work.
- **`/mmry:formation start "objective"`** begins a formation with this session as its lead. **`join <id>`** puts this session in a formation, a group of assistants coordinating on one job, so their messages are surfaced here automatically. **`say "message"`** sends one to the others, and **`say "message" --to <memberId>`** sends it to that one member and nobody else, which is what an instruction meant for one person wants. **`roster`** lists the members and the ids to address them by. **`debrief "summary"`** closes the job out with a record that lasts. **`remove <memberId>`** lets the lead or an administrator take off a member whose session has dropped; that member's other windows stay on. Also `leave` and `status`. Every member is told when it joins, and again with every assignment, to report to the lead at each stopping point (finished, blocked, waiting, or stopping with work still running) and to acknowledge an assignment, a brief or a question with what it understood, anything it cannot do and when to expect the result; `/mmry:formation` has the exact wording. Members receive a message on their next tool call, or within a minute while idle, by default for 24 hours of quiet after their last turn, or when that session next starts. Idle listening renews about every half hour, and each renewal is a model turn that re-reads the whole conversation (measured at about 30,000 tokens in a new session and 570,000 to 880,000 in a long one) and counts toward Claude Code usage, while each check for messages uses one MMRY credit (about 1,580 over a full day at the default 24 hours). Set `formationListenMinutes` in `~/.claude/mmry-config.json` to a number of minutes, `"off"` or `"unlimited"` (no limit) to change it; renewal needs Claude Code 2.1.285 or newer. A session that is closed or asleep may not receive until then, so if something has to be acted on now, ask that session to run `/mmry:formation status`. `roster` also shows whether each message you sent with `--to` has been read. Delivery while a session is idle needs Claude Code 2.1.64 or newer, and MMRY plugin 2.9.1 or newer. On an older client, or on a Mac running MMRY 2.9.0 or earlier, nothing breaks and nothing is lost, but a message waits for that member's next tool call, next prompt or next session start instead of arriving while they sit idle. On a Mac the plugin version is the more likely of the two, so check both before concluding a message was not sent.
- **`/mmry:foundation-status`** reports whether your Foundation directives are actually reaching this assistant right now: whether re-injection is on, whether the locally stored copy still matches the record MMRY wrote when it last fetched your directives, how many directives and bytes it holds, how many are chosen to be sent with every message (or that none is), whether the ones chosen for a moment come to more than about 57,000 characters, whether the most recent prompt received them in full, in part or by reference, and how long ago they were last sent. It is a local check and makes no network call. Read-only.
- **"Forget the memory about the old API endpoint."** Claude deactivates it.
- **"Load my memories."** Reloads your memories mid-session (same as `/mmry:load-memories`).
- **"Keep track of our bug reports, then save one."** Claude sets up a database for them with fields named in your words, saves each bug report as an entry, and can answer questions about the values or show an entry's history.
