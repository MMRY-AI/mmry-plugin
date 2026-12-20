---
description: "Show a memory's full Perspectives: its synthesis and every reflection."
---

Show a memory's full Perspectives: its synthesis and every reflection, each under the position and mindset it was written from.

Usage: `/mmry:perspectives <memory id>`

## What This Does

When your account has Perspectives switched on, a recalled memory can carry a short synthesis, shown on a line beginning `Perspectives:` beside the memory. This command shows everything behind that line. It only reads: it never starts new Perspectives work.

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

3. Show what the script prints, as it prints it.

## Result Handling

- **Perspectives ready:** the script prints the synthesis, then each reflection under its position and mindset. Show them as a readable list. Do not add reflections, reorder them or rewrite them.
- **None ready yet:** the script prints "No Perspectives are ready for this memory yet." Relay that sentence. The memory itself is unaffected.
- **A memory the user cannot read:** the script prints "There is no memory with that id that you can read." Relay that sentence as it is, and do not guess why.
- **Other errors:** if the script reports a connection or sign-in problem, tell the user plainly that the Perspectives could not be shown and suggest trying again.
