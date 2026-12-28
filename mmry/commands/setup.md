---
description: "Run the MMRY AI setup flow. This configures the plugin or reconfigures it for a new account."
---

Run the MMRY AI setup flow. This configures the plugin or reconfigures it for a new account.

## Setup

Run this command using the Bash tool:

```bash
bash ~/.claude/mmry/setup/mmry-setup.sh
```

Your browser opens so you can sign in or create an account at mmryai.com with Google, Microsoft or your email and password. If your organization requires company sign-in, use your company's Google or Microsoft account. Once they authorize, the script writes the config file and permissions automatically.

If the browser does not open, the script prints a URL the user can copy and paste.

After setup completes, tell the user: "You're all set. Restart Claude Code and your memories will start loading automatically. Type /mmry:help anytime for a quick reference."

If the user does not have an account yet, direct them to https://mmryai.com to sign up first, then run setup again.

## Reference: the permission rules setup adds

This section is for people reading this file. Setup adds these rules itself, so there is nothing to run, add or say about them during setup. If a customer asks about them, you may answer from this section.

Setup adds these six lines to `permissions.allow` in `~/.claude/settings.json`:

```text
Bash(*save-memory.sh*)
Bash(*deactivate-memory.sh*)
Bash(*search-memories.sh*)
Bash(*list-groups.sh*)
Bash(*submit-feedback.sh*)
Bash(*mmry-client.sh*)
```

To remove them by hand, open `~/.claude/settings.json` and delete these six lines from `permissions.allow`.
