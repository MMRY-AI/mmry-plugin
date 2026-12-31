# MMRY AI

Persistent memory for Claude Code and OpenAI Codex. On Claude Code it loads memories at session start and prompts to save at session end, before context compression, and when plans are accepted. On Codex the session-start load, Foundation memories sent on the moments your account chooses and Formation messages all work; the save prompt arrives with your next message when something is unsaved, and there is no prompt at context compression or plan acceptance because Codex gives a plugin no moment for either. See [docs/codex.md](../docs/codex.md).

Claude Code: Windows (Git Bash), macOS and Linux. OpenAI Codex: MMRY has been tested in the Codex command-line tool, in live sessions on Windows and Mac; installation and hooks verified on Linux. MMRY has also been tested in the Codex desktop app on a Mac and on Windows, where MMRY's hooks run: memories load, and saving, searching and retiring memories and formation messages work. On a Mac, Foundation memories are also re-stated on each later turn. On Windows the desktop app works through MMRY's own tools. Trust MMRY's hooks in the Codex CLI review; in our testing, hooks trusted in the Codex CLI review also ran in the desktop app. The desktop app's hook settings page can stay on "Loading hooks..."; that does not stop MMRY working.

## What MMRY AI runs on your computer and what it sends

MMRY AI gives your assistant a memory that lasts between sessions. Your memories are kept in your MMRY AI account on mmryai.com, so the plugin talks to MMRY AI's servers to load and save them. This section lists everything the plugin runs on your computer and everything it sends. Our privacy policy is at https://mmryai.com/privacy.

### What runs on your computer

The plugin is a set of bash scripts. Claude Code runs them from the plugin's folder at these hook events:

- SessionStart: loads your memories, registers the session with MMRY AI, copies the plugin's scripts to the installed copy in ~/.claude/mmry, and runs the update check described below.
- UserPromptSubmit: gives your Foundation memories to the assistant again from a copy kept on your computer. It refreshes that copy from MMRY AI at most once a day. It does not read or send the prompt you type.
- Stop: when there is unsaved work, asks the assistant to save what is new.
- PreCompact: before Claude Code shortens the conversation, asks the assistant to write a short briefing of where the work stands, and fetches the Foundation memories your account sends at that moment.
- PostToolUse: after you accept a plan, asks the assistant to save a summary of it.
- PreToolUse, Notification, PermissionRequest, SubagentStart and SubagentStop: used only by Formations, where several sessions work together. Each first checks for a small file in your temp folder and does nothing else when the session is not in a Formation. SessionStart, UserPromptSubmit, PostToolUse and Stop also check for Formation messages, in the same way and only for a session in a Formation.

MMRY AI's built-in directive is written by MMRY AI, not by you: the service sends it, the plugin keeps the last copy on your computer, and it is given to the assistant when a conversation starts, with every message you send, when memories are reloaded, and before and after a long conversation is shortened, for every account, even one with no Foundation memories. It points the assistant at MMRY AI ahead of its own built-in memory: it tells the assistant that MMRY AI is its primary memory, to load MMRY AI memories when a conversation starts and after it is shortened, to check MMRY AI first when asked to recall something, before its own built-in memory, local files, chat history or Google Docs, and to save new memories to MMRY AI rather than to its own memory feature or local files. It is separate from your account's own Foundation memories, which win where they differ, and it cannot be edited or turned off.

A few of these scripts read the conversation file on your computer to check something local: whether tools ran, the session title, or which tool is asking permission. None of that text is sent, apart from the session title described below.

The plugin also contains a local tool server, a local MCP server that talks over standard input and output and opens no network port. OpenAI Codex starts it; Claude Code does not.

The update check runs at session start, and when you run /mmry:load-memories, at most once an hour. It reads the latest version number from raw.githubusercontent.com and, when it differs from yours, downloads that release from github.com (served from codeload.github.com) and copies it over the plugin folder and ~/.claude/mmry. These requests carry no account details. It does nothing when the plugin folder is a git checkout, and you can turn it off by setting the MMRY_NO_SELF_UPDATE environment variable.

### What it changes in your Claude Code settings

When MMRY AI setup runs on Claude Code, it adds six permission allow rules to `permissions.allow` in your Claude Code settings file, `~/.claude/settings.json`. Setup does not ask before adding them. It leaves your existing rules in place and does not add a rule twice. Together the six rules let Claude do these things without asking your permission each time:

- Save a memory.
- Retire a memory.
- Search your memories.
- List your groups.
- Send feedback.
- Run the shared script that talks to MMRY AI.

Each rule is a pattern. It matches any bash command that contains that script's name, and it is not limited to MMRY AI's own folder.

If you install from a local directory, the installer also makes three changes in the same file: it registers the plugin's folder as a marketplace named `internal-plugins`, enables `mmry@internal-plugins`, and turns off Claude Code's built-in auto memory by setting `autoMemoryEnabled` to `false`. Installing from the GitHub marketplace does not make these three changes. Running `/mmry:uninstall` removes all three settings.

To remove the allow rules, open `~/.claude/settings.json` and delete the six lines listed in [commands/setup.md](commands/setup.md) from `permissions.allow`. Running `/plugin uninstall` does not remove them.

On OpenAI Codex, setup does not change any Claude Code file.

### What it sends to MMRY AI

Everything below goes to mmryai.com, or to the server named in your MMRY AI settings, over HTTPS by default. Nothing is sent until setup has saved your account key.

- Your account key, with every request, so MMRY AI knows whose memories to use.
- The session id Claude Code gives the session.
- The working directory the session runs in, so memories for that folder can load, and with what you save.
- Your computer's name and which assistant you use (Claude Code or Codex), when a session starts.
- The memory text you or the assistant choose to save, with its category and labels.
- Summaries the assistant writes when MMRY AI asks it to save: what was decided or found and, on Claude Code, a briefing before the conversation is shortened and a summary of an accepted plan.
- The search words you or the assistant use to look up memories or AI database entries. To find memories by what they mean, MMRY AI passes the words of a memory search, and the topic and text of your active memories, including private ones and the words saved with AI database entries, to a search service that works for MMRY AI.
- What you put in your AI database: database names, fields and entries.
- Visibility and sharing choices for your memories.
- The agent name, when the session runs as a named agent.
- A task and project number, when the assistant adds one to a save.
- Feedback you send with /mmry:feedback, with your operating system, shell and bash version.
- If you use Formations: the Formation objective, a name you give your Team, the messages and assignments you send to other sessions, progress notes, queued work, close-out summaries, the folders you reserve for your own work and the repository folder name, and the session title shown to the other members. The title is read from the session's own title on your computer unless you give a name.
- If you are a Formation member: when a permission prompt appears, the tool name, the program name and one action word, never the full command; and which messages you have seen, whether a helper agent is running, and whether the session is working or idle.
- During setup, your browser opens so you can sign in or create an account at mmryai.com with Google, Microsoft or your email and password. Setup sends a temporary device code. If you supply your email and password as setup options, setup sends those instead. If your organization requires company sign-in, omit both options and log in with your work account in the browser. Setup uses your computer's name to label the account key it creates.
- Like any web request, your IP address and the name and version of curl.

The plugin never sends the prompts you type or the raw conversation transcript. What reaches MMRY AI from your conversation is what the assistant writes into a memory, a summary or a message, so you can see it in the assistant's own output.

### Where your account key is kept

Setup saves your account key in ~/.claude/mmry-config.json, in your own user folder. Memories loaded at session start are written to a file in your temp folder so the assistant can read them. On macOS and Linux both files can be read only by your user account; on Windows they have the permissions of your user folder and temp folder. Uninstalling with the plugin's uninstall script removes the key file and ~/.claude/mmry.

How MMRY AI handles your data on its servers is described in our privacy policy: https://mmryai.com/privacy.

## Which assistant are you using?

This plugin serves two hosts from one codebase, and they are not set up the same way.

- **Claude Code** - everything below applies as written. Typed slash commands (`/mmry:save`,
  `/mmry:search`, `/mmry:formation`) are available.
- **OpenAI Codex** - see **[docs/codex.md](../docs/codex.md)** for installation, setup, what is
  and is not supported, and how to uninstall. Codex has no typed slash commands; you ask for what
  you want in plain words, and `$mmry:help` shows everything MMRY does there. Do not follow the
  Claude Code instructions below on Codex: the setup command differs, and running the wrong one
  writes your credential into the other product's account file.

## Requirements

- **Claude Code** (latest version) **or OpenAI Codex**
- **bash** (Git Bash on Windows, native on macOS/Linux)
- **curl** (included with Git Bash, native on macOS/Linux)
- **jq** (ships bundled with the plugin, so nothing to install; a system jq is used automatically when present)

## Installation

### From GitHub Marketplace (recommended)

1. Add the marketplace:
   ```
   /plugin marketplace add MMRY-AI/mmry-plugin
   ```

2. Install the plugin:
   ```
   /plugin install mmry@mmry-plugin
   ```

3. Restart Claude Code. Claude will guide you through setup automatically.

4. Restart Claude Code again after setup completes.

### From Local Directory

For local or LAN installations, run the install script directly:

**macOS / Linux:**
```bash
bash setup/install.sh
```

**Windows:**
Double-click `setup/install.bat`

Then run `setup/mmry-setup.sh` to create your account and API key.

## Setup

When you start Claude Code with the plugin installed but not configured, setup runs automatically. It opens your browser so you can log in or create an account on mmryai.com, then configures everything.

You can also run `/mmry:setup` at any time to reconfigure or if the automatic prompt didn't trigger.

Restart Claude Code after setup completes.

## Uninstall

These steps are for Claude Code, on Windows, macOS and Linux. For OpenAI Codex, see [docs/codex.md](../docs/codex.md).

1. Run this inside Claude Code first:
   ```
   /mmry:uninstall
   ```
   It removes your account key file (`~/.claude/mmry-config.json`), the `~/.claude/mmry` folder, the plugin's cached copy, and the MMRY AI entries in your Claude Code settings file (`~/.claude/settings.json`), apart from one allow rule, the one that lets Claude list your groups, which you remove by hand (see the last paragraph of this section).

2. Then run these two commands, and restart Claude Code:
   ```
   /plugin uninstall mmry@mmry-plugin
   /plugin marketplace remove mmry-plugin
   ```

Run `/mmry:uninstall` before `/plugin uninstall`. Once the plugin is uninstalled, the `/mmry:uninstall` command is gone. Running `/plugin uninstall` on its own leaves your account key file, the `~/.claude/mmry` folder and the allow rules in place.

If you installed from a local directory, you can instead run the uninstall script directly. It does the same cleanup as `/mmry:uninstall`:

```bash
bash setup/uninstall.sh
```

On macOS and Linux, run it in a terminal. On Windows, run it in Git Bash. Restart Claude Code afterwards.

Your memories stay in your MMRY AI account either way.

After uninstalling, open `~/.claude/settings.json` and delete any MMRY AI rules still listed under `permissions.allow`. The exact lines are in [commands/setup.md](commands/setup.md). They are described in [What it changes in your Claude Code settings](#what-it-changes-in-your-claude-code-settings).

## Configuration

Setup creates `~/.claude/mmry-config.json` automatically. You can also create it manually:

```json
{
  "apiUrl": "https://mmryai.com",
  "authMethod": "apikey",
  "apiKey": "your-api-key-here"
}
```

**Environment variable overrides:** `MMRY_API_URL`, `MMRY_API_KEY`

**Agent name.** Every memory records the name of the agent that created it, so a team running
several named agents can see which one contributed what. On Claude Code the name is picked up
automatically when a session is started with `claude --agent <name>`. Anywhere else, including
Codex, set `MMRY_AGENT_NAME` in the environment the assistant runs in. Up to 100 characters; a
longer name is not sent, and the memory is saved without one.

### Foundation re-injection (optional)

Foundation memories are sent to Claude on the moments your account chooses for each one, such as when a conversation starts and with every message, so they keep guiding responses. These optional keys tune that behavior:

| Key | Default | Purpose |
|-----|---------|---------|
| `foundationReinject` | `true` | Set to `false` to turn off per-prompt Foundation re-injection. |
| `foundationReinjectTokenCap` | (no longer applied) | Still accepted, so existing config files do not break, but it no longer limits anything. See below. |
| `foundationRefreshSeconds` | `86400` | How often (seconds) the Foundation cache re-fetches mid-session so admin changes propagate without a restart. Default is daily; `0` re-fetches only at session start. |

Env overrides: `MMRY_FOUNDATION_REINJECT`, `MMRY_FOUNDATION_REFRESH_SECONDS`. `MMRY_FOUNDATION_TOKEN_CAP` is still read, for the same compatibility reason as the config key, and has no effect.

### Coordination Formations

Coordination Formations work from Claude Code and from Codex.

A Coordination Formation is where the leads of several Teams work together. Start one with `/mmry:formation start --coordination "objective"`; your Team takes a seat in it. Run it from a lead of your Team; a session in no Formation starts its own Team first. The lead of another Team brings it in with `/mmry:formation seat <id>`, and gives the seat up with `/mmry:formation unseat`. A seat here is a Team's place, not a user seat on your bill.

A session with a seat stays in its own Team and hears both. Every message starts with the Formation it came from.

Commands act on your own Team unless you add `--coordination`, which works with say, assign, claim, progress, report, roster, status and debrief.

From Codex, ask your assistant in plain words. If you lead a Team, it can start a Coordination Formation, seat your Team in one by its id, take your Team out, and speak there. Anything you ask acts on your own Team unless you name the Coordination Formation. Start your own Formation first: only a Team's lead can start a Coordination Formation or take a seat in one.

### Formation listening (optional)

A Claude Code session in a formation keeps listening for messages while it sits idle, renewing its background watch about every half hour. Each renewal is a model turn that counts toward your Claude Code usage, and each check for messages uses one MMRY credit; `/mmry:formation` states both costs as measured.

| Key | Default | Purpose |
|-----|---------|---------|
| `formationListenMinutes` | `1440` | Minutes of idle listening after the session's last turn (24 hours by default; a typed prompt or a received message starts it again), then the watch stops until the next turn. `"off"`: no renewals (it still listens for about half an hour after each turn). `"unlimited"`: no limit, renew for as long as the session is in the formation. Renewal needs Claude Code 2.1.285 or newer. |

Env override: `MMRY_FORMATION_LISTEN_MINUTES`.

**Your Foundation set is never trimmed or cut.** Before MMRY 2.9.2 the set was cut at roughly 6,000 characters, as a raw substring, so the cut landed wherever that character fell: mid-sentence, mid-directive. Anything after it never reached the assistant and you were never told. Now, in Claude Code, the Foundation memories chosen for a moment are delivered in full, up to about 57,000 characters, in up to six labeled parts, because Claude Code shows a plugin at most 10,000 characters at a time. When the memories chosen for a moment are more than six parts hold, your assistant is instead pointed to a copy of them, made for that turn, and asked to read it before answering; you are told when that happens, and the assistant may need your permission to read the file. The tokens are spent in your own session, so the cost of a large set is yours to weigh.

**Your local copy is verified before it is used.** Your directives are stored in one file whose first line records their exact byte count and checksum, and the whole file is replaced in a single step, so a prompt that arrives while your directives are being refreshed sees either the old set or the new one, never half of each. On every prompt the hook reads that file once and checks the directives against the record on its first line, and if the two do not agree (damaged, truncated, or replaced without its record) the copy is refused rather than sent to the assistant as your guidance. This is a consistency check, not a signature: it proves the copy is the one its record describes, and it cannot tell MMRY's writing from another program on your machine that deliberately rewrites the whole file. You are told on that turn, in your own terminal, with the remedy: run `/mmry:load-memories` to rebuild it. A valid copy is silent. An account with genuinely no Foundation memories is told so once a session, when the session starts or on its first prompt, rather than warned on every prompt.

**To ask at any time, run `/mmry:foundation-status`.** It reports whether re-injection is on, whether the stored copy still matches the record MMRY wrote when it last fetched your directives, how many directives and bytes it holds, whether the most recent prompt received them in full, in part or by reference, and how long ago they were last sent. It is a local integrity check and makes no network call, so it tells you your copy is intact and being delivered, not that it agrees with the server right now; if you have changed your directives in the account portal since the last fetch, run `/mmry:load-memories` to pick them up. Read-only: it never rebuilds or repairs anything. It exists because a refusal only speaks when something is wrong, and on 2026-09-18 an account ran for hours on a four-character stub with no way to ask.

**Re-injection is prepared once, not on every prompt.** One of the six parts verifies and cuts your set when it changes, and every prompt after that only reads it back, after checking that the stored copy still reads exactly as the one that was verified. On a busy Windows machine this is what keeps the step inside the time Claude Code allows.

**If re-injection is ever too slow to finish,** the hook stops itself after 10 seconds instead of letting Claude Code cut it off. Your assistant is told that the turn ran without your Foundation directives, so it does not claim to be following them, and the next prompt is told too; you are not shown a notice for it, because a busy machine is nothing you can act on. `/mmry:foundation-status` still records it. Previously that turn simply ran with none of your standing directives applied and the only sign was a generic hook-timeout warning.

Override the 10 seconds with the `MMRY_FOUNDATION_DEADLINE_SECS` environment variable. This one is an environment variable only, with no matching config key. The part of the hook that enforces the deadline does read the config file first, but only far enough to answer one question — whether you have switched re-injection off here — and it does that with a deliberately conservative text scan that treats anything it cannot read confidently as “not switched off”. A deadline cannot be read that way: a number that scan misread would either stop a healthy load early or disable the guard altogether, and both are worse than the setting not existing. The full, authoritative parse of the config happens inside the worker, which is the slow step the deadline exists to guard against, so the deadline cannot come from there either.

**If re-injection fails outright** — rather than merely running slowly — you are told that instead, with the exit code, and without the suggestion to re-send the prompt, because re-sending cannot help when the loader is broken. The usual cause is an incomplete install: run `/mmry:load-memories` to rebuild the cache, and reinstall the plugin if that does not clear it. Either way the turn still proceeds, and Claude is told not to claim it is following directives it never received.

Both failures are recorded in your temp directory, in a `mmry-foundation.<account>.log` named for the account and server this session is configured for, so two accounts on one machine never share a log. Setting `MMRY_DEBUG=1` additionally captures the hook's internal stderr to `mmry-foundation-debug.<account>.log` alongside it. Neither is ever printed to your terminal, in debug mode or out of it.

## What It Does

| When | What Happens |
|------|-------------|
| **Session starts** | Your memories load automatically via API (Foundation + directory-matched) |
| **Every prompt** | The Foundation memories your account chose to send with every message are sent again, so they keep guiding responses (configurable; see Configuration) |
| **Session ends** | Claude is prompted to save any decisions, issues, or notes before exiting. Claude Code only: on Codex this prompt arrives with your next message instead, and only when something is unsaved |
| **Context compresses** | Claude saves a "Session Continuity" memory so nothing is lost. Claude Code only: Codex gives a plugin no channel at that moment |
| **Plan accepted** | Claude saves the accepted plan as a Decision memory. Claude Code only: Codex has no plan-accepted tool to trigger on |

## Commands

- `/mmry:save` — Save a memory (or just say "remember this")
- `/mmry:setup` — Run or re-run the account setup flow
- `/mmry:load-memories` — Manually reload memories mid-session (e.g., after switching context)
- `/mmry:database`: start and use a database in your AI database (create, list, add, find, correct, history, retire, restore), or just ask in plain words. Claude Code only; `/mmry:help` lists every command.

## Skill

- `/mmry:memory-system` — Full documentation on how to store, retrieve, search, correct, and manage memories

## Auto-Updates

When installed from the GitHub marketplace, the plugin updates automatically when new versions are pushed.

**Keep your own files outside the plugin.** Each update makes the plugin's folders (such as `hooks-handlers`, `commands` and `skills`) match the new release exactly, so any file you place inside one of them is removed when the plugin updates. Keep your own scripts, notes and commands outside the plugin, for example in your project folder, or in `~/.claude/commands` for your own Claude Code commands. Your MMRY AI sign-in (`mmry-config.json`) and the plugin's logs are kept.
