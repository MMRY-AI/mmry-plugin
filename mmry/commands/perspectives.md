---
description: "Show a memory's full Perspectives: its synthesis and every reflection."
---

Show a memory's full Perspectives: its synthesis and every reflection, each under the position and mindset it was written from.

Usage: `/mmry:perspectives <memory id>`

## What This Does

When your account has Perspectives switched on, a recalled memory can carry a short synthesis, shown on a line beginning `Perspectives:` beside the memory. This command shows everything behind that line. It only reads and never starts new Perspectives work. Like any other request to MMRY AI, it uses one credit.

## How to Run It

1. Take the memory id from `$ARGUMENTS`. If the user named a memory rather than an id, find its id first with a search that prints ids, and use the id of the memory they mean:

   ```bash
   HOOK="${CLAUDE_PLUGIN_ROOT:+$CLAUDE_PLUGIN_ROOT/hooks-handlers/search-memories.sh}"
   [ -f "$HOOK" ] || HOOK="${HOME}/.claude/mmry/hooks-handlers/search-memories.sh"
   bash "$HOOK" --ids "KEYWORDS"
   ```

   If `$ARGUMENTS` is empty and the conversation does not make clear which memory they mean, ask which memory and stop.

2. Run the details script with the id:

   ```bash
   HOOK="${CLAUDE_PLUGIN_ROOT:+$CLAUDE_PLUGIN_ROOT/hooks-handlers/memory-perspectives.sh}"
   [ -f "$HOOK" ] || HOOK="${HOME}/.claude/mmry/hooks-handlers/memory-perspectives.sh"
   bash "$HOOK" "ID"
   ```

3. Show what the script prints. Do not add to it, reorder it or rewrite it.

## Result Handling

- **Perspectives ready:** the script prints the synthesis, then each reflection under its position and mindset. Show them as a readable list. Do not add reflections, reorder them or rewrite them.
- **None ready yet:** the script prints "No Perspectives are ready for this memory yet." Relay that sentence. The memory itself is unaffected.
- **A memory the user cannot read:** the script prints "No Perspectives can be shown: no memory with that id is available to you. It may never have existed, may have been forgotten, or may not be one you can see. Name the memory by what it says, and your assistant can find its id." Relay that as it is, and do not guess why.
- **Other errors:** pass on the script's message in plain words. Suggest trying again only for a connection problem. For a sign-in or credits message, tell the user what it says to do.
