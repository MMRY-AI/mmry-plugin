---
description: "Run the MMRY AI uninstall script."
---

Run the MMRY AI uninstall script now:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/setup/uninstall.sh"
```

After the script completes, tell the user to run these two commands to finish removing the plugin, then restart Claude Code:

```
/plugin uninstall mmry@mmry-plugin
/plugin marketplace remove mmry-plugin
```
