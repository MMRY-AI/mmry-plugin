# MMRY AI on OpenAI Codex

MMRY gives Codex the same thing it gives Claude Code: your memories, loaded automatically at the
start of every session, and saved back as you work. This page is the honest version of what that
means on Codex, including the four things you do not get here, and what you get instead.

---

## Installing

You need the Codex CLI, and a bash on your machine.

**On Windows, run the setup command from the Git Bash window, not from PowerShell or the Command
Prompt.** If you have the Windows Subsystem for Linux installed, typing `bash` in PowerShell starts
the Linux one, which cannot see your Windows files and fails with "Failed to translate" followed by
`execvpe(/bin/bash) failed`. Git Bash is installed with
[Git for Windows](https://gitforwindows.org) and appears in the Start menu.

**1. Add the MMRY marketplace and install the plugin.**

```
codex plugin marketplace add MMRY-AI/mmry-plugin
codex plugin add mmry@mmry-plugin
```

**2. Restart Codex, and trust the hooks.**

Codex runs a plugin's hooks only once you have trusted them, and MMRY does nothing without its
hooks: no memories load and nothing is saved.

MMRY has been tested in the Codex command-line tool, and in the Codex desktop app on a Mac and on
Windows. In the desktop app, MMRY's hooks run: your memories load when a conversation starts, and
saving, searching and retiring memories and formation messages work. On a Mac, your Foundation
memories are also re-stated on each later turn. Trust MMRY's hooks in the Codex CLI review below;
in our testing, hooks trusted in the Codex CLI review also ran in the desktop app. The desktop app's own hook settings
page can stay on "Loading hooks..." or show "No hooks found"; that does not stop MMRY working.
In the desktop app on Windows, MMRY's scripts do not start inside the app's sandbox, so MMRY works
there through its own tools; for anything that still runs as a script, such as changing who can
see a memory, use the Codex CLI.

The first time the Codex CLI starts after installing, it shows a hook review listing MMRY's
handlers. Choose **Trust all and continue**. If you chose "Continue without trusting" by accident,
remove and re-add the plugin to see the review again.

**To check that they are trusted,** open `config.toml` in your Codex home
(`${CODEX_HOME:-$HOME/.codex}/config.toml`). Codex records each trusted hook there as a table named
`[hooks.state."mmry@mmry-plugin:hooks/codex-hooks.json:..."]` holding a `trusted_hash`. If there are
none for `mmry@mmry-plugin`, the hooks are not trusted yet. Codex writes these itself; do not edit them.
After an update, these entries stay in place while Codex waits for your review, so they do not show
that the review is done. Restart the Codex CLI and see whether it asks for one.

**After an update.** Codex asks you to review MMRY's hooks again after each MMRY update, even when
no hook has changed. Restart the Codex CLI and choose **Trust all and continue**, the same way as
the first time. MMRY's hooks do not work until you do, so your memories do not load.

**To use a tool that is new in an update,** such as `formation_waiting_limit`, which changes a
Formation's waiting limit when you ask, there is one more step. Quit Codex, run
`codex app-server daemon restart` in a terminal, then open Codex again. Codex keeps a background
server running after you quit, and this restarts it so that it loads the new tool. We tested this
on Windows and on a Mac with Codex CLI 0.179.0.

If your organisation has set `allow_managed_hooks_only = true` in its Codex requirements policy,
MMRY's hooks cannot be installed at all. Ask your administrator.

**3. Sign in.**

Run MMRY setup yourself, in a terminal:

```
bash "${CODEX_HOME:-$HOME/.codex}/mmry/setup/mmry-setup.sh"
```

Running it in a terminal is the simplest way. You can also ask Codex to run it, but in the Codex
desktop app's default sandbox a command the assistant runs cannot reach mmryai.com: setup stops
with "could not reach MMRY AI" and changes nothing until you approve the assistant's request for
access (see [What MMRY's commands need from Codex](#what-mmrys-commands-need-from-codex)).

If you are on Windows and would rather not open Git Bash, this runs the same thing from PowerShell.
It finds Git for Windows' bash from your Git install (`git --exec-path` points into it whichever
`git.exe` is on your PATH) and follows `CODEX_HOME` the same way, so it cannot pick the wrong shell
or the wrong folder:

```
& (Join-Path (Split-Path (Split-Path (Split-Path (git --exec-path)))) 'bin\bash.exe') "$(if ($env:CODEX_HOME) { $env:CODEX_HOME } else { "$env:USERPROFILE\.codex" })\mmry\setup\mmry-setup.sh"
```

Your browser opens so you can sign in or create an account at [mmryai.com](https://mmryai.com) with Google, Microsoft or your email and password. If your organization requires company sign-in, use your company's Google or Microsoft account.

Setup then writes your credential to `${CODEX_HOME:-$HOME/.codex}/mmry-config.json`. If the browser does not open, the script prints a URL to paste.

**Why the command is written that way.** Codex reads `CODEX_HOME` to find its own configuration and
MMRY follows it, so your files are under `$CODEX_HOME` if you have set it and under `~/.codex` if
you have not. `"${CODEX_HOME:-$HOME/.codex}"` resolves to the right one either way, which is why
every bash command on this page is written with it, and the PowerShell one makes the same
choice with $env:CODEX_HOME - paste any of them as they are. MMRY's own
hooks and handlers work this out for themselves and need no help from you.

**4. Restart Codex once more.** Your memories load on the next session start.

### On Windows

The steps are identical. You need **Git for Windows** installed, because MMRY's hooks are shell
scripts and that is where Windows gets a shell. Install it with its default options; you do not
need to change how it sets up your PATH.

On Windows, Codex starts every MMRY hook through a small launcher, `codex-hook.cmd`, that finds
Git for Windows' own shell for itself: beside the `git` on your PATH, from the location the Git
installer records, or in the standard install folders. It never uses a bare `bash`, because Windows
ships a `bash.exe` in System32 when the Windows Subsystem for Linux is installed, and that one
cannot see your Windows files.

If Git for Windows cannot be found at all, your assistant is told "MMRY AI could not start on this
Windows machine: Git for Windows was not found" and asked to tell you, and the session carries on
without your memories rather than failing. To check from PowerShell:

```
git --version
```

If that prints an error rather than a version, install Git for Windows from
[gitforwindows.org](https://gitforwindows.org) and start a new session.

### What MMRY's commands need from Codex

**Saving, searching and coordinating need no approval.** MMRY brings its own tools to Codex: save,
search, correct, retire and reload memories, and start, join, message, assign work in,
report progress in, see the roster and the status of, read the close-out record of, close out, remove a member from
and leave a Formation. Codex starts them itself, outside the sandbox that keeps your
assistant's own commands off the internet, so they reach mmryai.com without asking you for Internet
access, in every conversation.

Three of them ask once: **retiring a memory**, because it takes a memory out of recall, **closing a
Formation out**, because it ends the Formation for everyone in it, and **removing a member**
from one, because that member stops receiving anything. Codex offers to always allow each one;
choose that and you are not asked again.

**Everything else is a script.** Changing who can see a memory, the other
formation operations, setup and feedback still run as one of MMRY's scripts. Those reach mmryai.com
over the network and write in the `mmry` folder of your Codex home, which is outside your project,
and Codex's default sandbox allows neither (seen in the desktop app on macOS, 2026-10-04). MMRY's
hooks are not affected, because Codex runs those itself.

**What happens then:** the first time a script is blocked in a conversation, your assistant asks
Codex for network access and write access to that folder, and Codex asks you to approve it. Approve
it for the conversation, and every MMRY script after it works. A new conversation asks again.

**If you would rather not be asked,** you can allow it permanently in `config.toml` in your Codex
home. This widens the sandbox for everything the assistant runs, not only MMRY:

```toml
[sandbox_workspace_write]
network_access = true
writable_roots = ["/absolute/path/to/your/codex/home/mmry"]
```

Use the absolute path of your own Codex home (`~/.codex` unless you have set `CODEX_HOME`).

**Where the credential is read from.** MMRY reads its credential from `mmry-config.json` in your
Codex home, and never falls back to Claude Code's. One exception: if `MMRY_CONFIG_FILE` is set in
Codex's environment, MMRY reads that file instead, wherever it points. That includes Claude Code's
`~/.claude/mmry-config.json`, if you point it there. Leave it unset unless you mean it.

---

## What you get

| | |
|---|---|
| **Memories at session start** | Your Foundation memories, your account's shared knowledge, and anything matching the directory you are working in, loaded before you type anything. |
| **Foundation memories on the moments your account chooses** | The ones your account chose for every message are sent with each prompt, so your standing guidance stays in effect through a long session instead of fading. |
| **Formation messages as you work** | When you are in a formation, messages from other people's assistants reach you on their own, marked so you can tell a message meant for you from one sent to everybody. |
| **A prompt to save what is new** | When you send your next message and something is still unsaved, Codex is reminded to record it. If you have just saved, it stays quiet. |
| **The memory operations** | Save, search, correct, retire, change who can see a memory, and the formation operations listed under [What is the same](#what-is-the-same). |
| **Reloading your memories mid-session** | Ask your assistant to reload and it calls MMRY AI's `memory_load` tool, which loads your memories again, with the Foundation memories chosen for "When the assistant reloads memories", and refreshes those chosen for "With every message". This is the Codex equivalent of Claude Code's `/mmry:load-memories`. |

---

## Where this works

MMRY is a Codex plugin. MMRY has been tested in the Codex command-line tool, and in the Codex desktop
app on a Mac and on Windows.

| Surface | MMRY |
|---|---|
| Codex CLI | yes, tested on Windows and Mac, and what the instructions above install |
| Codex in the ChatGPT desktop app, on a Mac | yes. MMRY's hooks run: memories load when a conversation starts, Foundation memories are re-stated on each later turn, and saving, searching and retiring memories and formation messages work. Trust MMRY's hooks in the Codex CLI review; in our testing, hooks trusted in the Codex CLI review also ran in the desktop app. The app's hook settings page can stay on "Loading hooks..." or show "No hooks found"; that does not stop MMRY working |
| Codex in the ChatGPT desktop app, on Windows | yes, through MMRY's own tools. MMRY's hooks run: memories load when a conversation starts, and saving, searching and retiring memories and formation messages work. MMRY's scripts do not start inside the app's sandbox, so for anything that still runs as a script, such as changing who can see a memory, use the Codex CLI. Trust MMRY's hooks in the Codex CLI review; in our testing, hooks trusted in the Codex CLI review also ran in the desktop app. The app's hook settings page can stay on "Loading hooks..." or show "No hooks found"; that does not stop MMRY working |
| The Codex IDE extension | no. OpenAI's plugin documentation states plainly that "the IDE extension doesn't support plugins", so no plugin reaches it, not only ours. Use the Codex CLI in a terminal beside your editor instead |
| Codex cloud tasks | not established. OpenAI's plugin documentation does not name it either way, and we have not run a cloud task to find out. Treat it as unsupported until we say otherwise |

Source: OpenAI's plugin documentation at
[learn.chatgpt.com/docs/plugins](https://learn.chatgpt.com/docs/plugins), read 2026-09-21, which
says "Plugins work in Chat and Work across ChatGPT on the web, desktop, and mobile, and in Codex
in the ChatGPT desktop app" and "The IDE extension doesn't support plugins".

## What is NOT available on Codex, and what you get instead

These are real limitations of the platform, not things we have not got round to. They are listed
here so you find out from us rather than from a session that quietly did not do what you expected.

### 1. There are no slash commands to type

On Claude Code you type `/mmry:save`, `/mmry:search`, `/mmry:formation`. **On Codex you cannot type
any of these.** Codex does not give plugins typed slash commands at all: it converts a plugin's
commands into *skills*, which the assistant chooses to use rather than you invoking them.

**What you get instead:** ask in plain words. "Remember this." "What do you know about the refund
flow?" "Make that last one private." "Start a formation for the checkout work." The assistant has a
skill describing every operation and reaches for it. In practice this is how most people already use
MMRY on Claude Code; what you lose is the certainty of typing an exact command.

**To see everything MMRY does on Codex,** call the help skill by name: type `$mmry:help`, or ask
"show me the MMRY help". It is the Codex counterpart of `/mmry:help`, and it also names the Foundation
status check, which tells you whether your Foundation directives reached your assistant on your most
recent prompt.

### 2. There is no prompt before your conversation is trimmed

When a Claude Code conversation is about to be compacted, MMRY interrupts and asks the assistant to
record the session's state first. **Codex has no equivalent moment that a plugin can reach**. The
event exists, but it has no channel to the assistant, so nothing we send would arrive.

**What you get instead:** the save prompt arrives with your next message, and only when there is
unsaved work to record: if you have just saved, it stays quiet. It carries an added warning that
this is the last reliable point before context may be trimmed. It fires more often and earlier than
the Claude Code compaction prompt, so in practice less is at risk, but it is a different moment, and
if you have just done something you would hate to lose, say "remember this" rather than relying on
it.

### 3. A message will not wake an idle session

On Claude Code, a session sitting idle can be woken by a formation message arriving minutes later.
**Codex has no mechanism for this.** A hook that runs in the background there cannot deliver
anything to the assistant, and one that waits would hold up the end of every turn.

**What you get instead:** messages are delivered the next time anything happens: the next tool the
assistant runs, the next thing you type, or the next time you open a session. Nothing is lost; it
arrives later. If you are coordinating something time-sensitive, the person waiting should expect
delivery on activity rather than instantly.

**This is why we recommend you lead a formation from Claude Code.** A lead has to hear its members
while nobody is typing, or someone has to keep prompting it. A Codex lead hears its members only on
its next action. So Codex is a good place to join a formation and not a good place to lead one:
start the formation from a Claude Code session, give the other sessions its id, and join from
Codex. Your assistant tells you this when you start a formation in Codex.

If you do lead from Codex, every lead operation listed under [What is the same](#what-is-the-same)
works there. Check in while the work runs: ask for the roster, which shows where each member is
and delivers anything waiting, or send any message to the lead conversation.

### 4. There is no plan-accepted prompt

Claude Code tells MMRY when you accept a plan, which is a good moment to record the decision.
**Codex has no equivalent tool**, so there is nothing to trigger on.

**What you get instead:** nothing automatic. Say "remember this plan" and it is saved as a Decision
memory.

---

## What is the same

- **Your memories are the same memories.** One account, one store. A memory saved from Codex is
  there in Claude Code and in any connected assistant, and vice versa.
- **Privacy controls are the same.** Global, Private and Group visibility all work, and re-scoping
  is still restricted to whoever saved the memory.
- **Formations work, for the operations tested on Codex.** Start a formation and share its id,
  join one by its id, message the formation or one member, see the roster, assign work to a member,
  report progress, read the close-out record, close the formation out with a debrief, claim an area of the work, see who holds each area, release your claim, and leave. When an area you add overlaps another member's area, MMRY AI alerts you both privately, and you can both keep working.
  Messages reach you as you work, on the next thing that happens in the session, which is why we
  recommend a Claude Code session lead (see
  [3. A message will not wake an idle session](#3-a-message-will-not-wake-an-idle-session)).
  Listing the formations on your account has not been tested from Codex yet, so this page does not
  list it.
- **Memory types are the same.** Nothing about how your memories are kept differs by platform.

---

## Removing MMRY from Codex

Both uninstaller scripts in this plugin remove the **Claude Code** installation, and both refuse
to run when they are started from a Codex directory - so there is no single command here. Removing
it from Codex is three steps:

1. **Remove the plugin through Codex**, the same way you added it:
   ```bash
   codex plugin remove mmry@mmry-plugin
   ```
2. **Delete the MMRY directory** inside your Codex home:
   ```bash
   rm -rf "${CODEX_HOME:-$HOME/.codex}/mmry"
   ```
3. **Delete the credential file**, which is what disconnects this machine from your account:
   ```bash
   rm -f "${CODEX_HOME:-$HOME/.codex}/mmry-config.json"
   ```

Your memories are stored on your account, not on this machine, so none of this deletes anything you
have saved. Setting Codex up again restores access to all of it.

If you also use Claude Code, this leaves that installation completely untouched - the two keep
separate credentials and separate directories on purpose.

---

## If something is not working

| Symptom | First thing to check |
|---|---|
| No memories at session start | MMRY's hooks are probably not trusted yet, or an update is waiting for your review. Restart the Codex CLI and choose **Trust all and continue** in the hook review. If no review appears, see step 2. In our testing, hooks trusted in the Codex CLI review also ran in the desktop app. |
| The desktop app's hook settings for MMRY AI stay on "Loading hooks..." or show "No hooks found" | That page can do this while MMRY's hooks are running; it does not stop MMRY working. Start a new conversation: if your memories load, the hooks are trusted and running. If they do not, trust MMRY's hooks in the review the Codex CLI shows on start. |
| In the desktop app on Windows, an MMRY script fails with exit code -1073741502 or 0xC0000142 | MMRY's scripts do not start inside the desktop app's sandbox on Windows. Ask your assistant to use MMRY's own tools instead; for anything that still runs as a script, use the Codex CLI. |
| Setup says "could not reach MMRY AI" | Run it yourself in a terminal, not through the assistant: an assistant's sandbox may have no network access. If it fails in a terminal too, check that this machine can open mmryai.com. |
| "MMRY AI is installed but needs to be set up" | Run `bash "${CODEX_HOME:-$HOME/.codex}/mmry/setup/mmry-setup.sh"`. |
| Your assistant says "MMRY needs Git for Windows", or nothing at all happens on Windows | Git for Windows is not installed, or not where MMRY looks for it. Install it from [gitforwindows.org](https://gitforwindows.org) with its default options and start a new session. To check, run `git --version` in PowerShell; an error there means the same thing. |
| Saving, searching or joining a group fails with "HTTP 000" or a permission error | Your assistant ran one of MMRY's scripts instead of MMRY's own tools, and Codex's sandbox blocked it. Ask it to use MMRY's tools. If it says they are not available, see the next row. |
| The MMRY tools are missing from a conversation, or a Formation message says they are | Find out why in one step: ask your assistant, or run in a terminal, `bash "${CODEX_HOME:-$HOME/.codex}/mmry/hooks-handlers/tools-check.sh"`. It changes nothing and needs no network. Its first line says `running` or `not started`, the next line says why, and the rest says what to do. To get the tools back and keep the conversation's place in a Formation: do what the check names, quit Codex completely, then reopen the same conversation (in the desktop app, from the conversation list; in a terminal, `codex resume` with the id the check prints). Do not start a new conversation for it, leave and rejoin the Formation, or use the `mmry_formation_*` connector tools: each of those joins as someone else. If the check says MMRY's launcher is not executable, run the same command with `--recover` added. |
| A new MMRY AI tool is missing after an update, and the other MMRY tools work | Quit Codex, run `codex app-server daemon restart` in a terminal, then open Codex again. For example, this brings in the tool that changes a Formation's waiting limit when you ask. We tested this on Windows and on a Mac with Codex CLI 0.179.0. |
| Setup says "Failed to translate" or `execvpe(/bin/bash) failed` | You ran it in PowerShell and it picked the Linux subsystem's bash. Use the Git Bash window, or the explicit PowerShell form above. |
| Memories load but nothing saves | Ask the assistant to save with MMRY's `memory_save` tool and show you what it returns. If it says the tool is not available, see the row above on missing MMRY tools. |
| Your session is not in your session list | Codex sessions are listed as `codex`. Your list shows your own sessions only. |
| A Foundation memory you just changed is not being applied | Ask your assistant to reload your memories. It calls MMRY's `memory_load` tool, which repeats the session-start load and refreshes the Foundation cache, which otherwise refreshes daily. |
| Your assistant says your Foundation directives were not applied to a turn because loading was cut short | The machine was too busy to load them in the time a prompt allows, so that turn ran without them. MMRY no longer shows you a notice for this; your assistant is told, and the next prompt applies them again. If it keeps happening, ask your assistant to check Foundation status. |
| "Your Foundation directives were NOT applied to this turn - " followed by a reason about the stored copy | The local copy of your Foundation memories failed its check, so it was not used rather than trusted. Ask your assistant to reload your memories, then to check Foundation status; the notice names MMRY's `memory_load` tool for the first and the Foundation status script for the second. |
| "The Foundation memories your account chose to send with every message are larger than Codex lets a plugin show on each prompt" | The memories your account chose to send with every message are too large to show in full, so each turn your assistant is pointed at the complete copy and asked to read it first. That works, but relies on the assistant opening the file. Keeping the set smaller has it applied directly. |
| "Your Foundation directives were NOT applied to this turn, the loader exited with code N" | That one is a failure, not a slow load, and the notice says so: re-sending will not help. The usual cause is an incomplete install, so reinstall the plugin. |
| You lead a group from Codex and members' reports seem late | They are waiting for the lead conversation's next action: a Codex conversation is not woken while it sits idle. Ask the lead for the roster, or send it any message, and they arrive. For a job where the lead must hear members while nobody is typing, start the group from Claude Code and join it from Codex. |
| You joined a Formation but no message ever arrives | Send the conversation any message first: Codex does not wake an idle conversation, so waiting messages arrive with the next thing it does. If nothing comes, ask your assistant to use MMRY's own `formation_status` tool. If it says the conversation is not in a Formation, you most likely joined through the MMRY connector, where messages do not arrive on their own. Ask your assistant to leave with the connector's `mmry_formation_leave` tool first, and then join with MMRY's own `formation_join` tool and the Formation's id. Keep that order, because after you join with `formation_join`, the connector's leave releases that place instead. If MMRY's own tools are not available, see the row above on missing MMRY tools before you leave or join. |

To report a problem, ask the assistant to submit feedback (it has a script for it) or write to us
through [mmryai.com](https://mmryai.com).
