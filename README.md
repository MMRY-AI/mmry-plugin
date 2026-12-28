# MMRY AI Plugin for Claude Code and OpenAI Codex

Persistent memory system that gives your assistant long-term recall across sessions.

Using **OpenAI Codex**? Start at **[docs/codex.md](docs/codex.md)** - installation, setup, the
supported surface, and uninstall all differ from the Claude Code instructions below. MMRY has been
tested in the Codex command-line tool, and in the Codex desktop app on a Mac and on Windows, where
MMRY's hooks run: memories load, and saving, searching and retiring memories and formation messages
work. On a Mac, Foundation memories are also re-stated on each later turn. On Windows the desktop
app works through MMRY's own tools. Trust MMRY's hooks in the Codex CLI review; in our testing, hooks
trusted in the Codex CLI review also ran in the desktop app. The desktop app's hook settings page can stay on "Loading hooks..."; that does not
stop MMRY working.

| What happens | Claude Code | OpenAI Codex |
|---|---|---|
| Your memories load at session start | yes | yes |
| Foundation memories sent on the moments your account chooses | yes | yes |
| Formation messages delivered as you work | yes | yes |
| A message that arrives while your assistant is idle wakes it | yes | not available: it arrives with the next thing that happens in the session, so we recommend a Claude Code session lead a formation |
| A prompt to save what is new | at session end | on your next message, when something is unsaved |
| Continuity notes saved before the context is compressed | yes | not available: Codex gives plugins no moment before it compresses |
| An accepted plan saved as a decision record | yes | not available: Codex has no plan-accepted moment |
| Typed slash commands such as /mmry:save | yes | not available: ask in plain words, for example "save this" |
| Help listing everything MMRY does | `/mmry:help` | the help skill: type `$mmry:help`, or ask for the MMRY help |

[docs/codex.md](docs/codex.md) states each Codex gap and what you get instead.

## Setup (macOS)

Copy and paste each step into Terminal. Wait for each step to finish before moving to the next.

### 1. Install Xcode Command Line Tools

```bash
xcode-select --install
```

A popup will appear — click **Install** and wait for it to finish. If it says "already installed", move on.

### 2. Install Homebrew

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

Follow any prompts. If it says Homebrew is already installed, move on.

> **Important:** After install, Homebrew may tell you to run two commands to add it to your PATH. Copy and run those commands before continuing.

### 3. Install Node.js

```bash
brew install node
```

Verify:
```bash
node --version
```
Should show v22 or higher (anything 18+ is fine).

### 4. Install Claude Code

```bash
npm install -g @anthropic-ai/claude-code
```

Launch and sign in with your Anthropic account:
```bash
claude
```

Once signed in, type `/exit` to close.

### 5. Install the MMRY AI plugin

Launch Claude Code:
```bash
claude
```

Run these two commands inside Claude Code:
```
/plugin marketplace add MMRY-AI/mmry-plugin
/plugin install mmry@mmry-plugin
```

Type `/exit` to close.

### 6. Set up your account

Launch Claude Code:
```bash
claude
```

Claude will detect that MMRY AI is installed but not configured and run setup automatically. It opens your browser so you can log in or create an account on mmryai.com, then configures everything.

If the automatic prompt doesn't appear, type `/mmry:setup` to start manually.

### 7. Restart Claude Code

Type `/exit`, then:
```bash
claude
```

Done! MMRY AI is active. On your first session, Claude will help you create your initial memories. Type `/mmry:help` anytime for a quick reference.

## Setup (Windows)

### 1. Install Node.js

Download from [nodejs.org](https://nodejs.org/) (LTS version). Run the installer with default settings.

### 2. Install Git for Windows

Download from [git-scm.com](https://git-scm.com/download/win). Run the installer with default settings. This provides Git Bash, which the plugin requires.

### 3. Install Claude Code

Open a terminal and run:
```bash
npm install -g @anthropic-ai/claude-code
```

Then follow Steps 4–7 from the macOS instructions above.

## Setup (Existing Claude Code Users)

If you already have Claude Code installed:

```
/plugin marketplace add MMRY-AI/mmry-plugin
/plugin install mmry@mmry-plugin
```

Restart Claude Code. Claude will guide you through setup automatically. Restart again after setup completes. Done.

## Auto-Updates

When installed from the MMRY AI marketplace, the plugin updates itself when Claude Code or Codex starts, checking for a new version at most once an hour. On Claude Code no action is needed. On OpenAI Codex, restart the Codex command-line tool after an update. It asks you to review MMRY AI's hooks once for that release: choose **Trust all and continue**, the same way as the first time. To use a tool that is new in the update, such as the one that changes a Formation's waiting limit when you ask, quit Codex, run `codex app-server daemon restart` in a terminal, then open Codex again.

**Keep your own files outside the plugin.** Each update makes the plugin's folders (such as `hooks-handlers`, `commands` and `skills`) match the new release exactly, so any file you place inside one of them is removed when the plugin updates. Keep your own scripts, notes and commands outside the plugin, for example in your project folder, or in `~/.claude/commands` for your own Claude Code commands. Your MMRY AI sign-in (`mmry-config.json`) and the plugin's logs are kept.

## What MMRY AI runs and sends

The plugin runs bash scripts on your computer at ten Claude Code hook events and sends your memories, session details and anything you save to your MMRY AI account on mmryai.com. The full list of what runs and what is sent is in [mmry/README.md](mmry/README.md#what-mmry-ai-runs-on-your-computer-and-what-it-sends). Our privacy policy is at https://mmryai.com/privacy.

## Documentation

See the [plugin README](mmry/README.md) for full documentation on configuration, commands, and the memory skill.

## License

MIT
