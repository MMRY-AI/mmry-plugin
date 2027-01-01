---
description: "Search your MMRY AI memories by meaning or by words, on demand, during a session."
---

Search your MMRY AI memories by meaning or by words, on demand, during a session.

Usage: `/mmry:search <question or words> [scope]`

## What This Does

Runs a live search of your memories, by what they mean or by the words in them, and shows the matches. Use it any
time you want to confirm what MMRY AI already knows about a topic before acting on it.

## How to Search

1. Take the user's input from `$ARGUMENTS` and split it into two parts:
   - **query** - the question or keywords to search for, in the user's own words, up to 200
     characters. If it is longer, shorten it and keep every exact word, number and code.
     Pass the request in the user's own words, with any person, time or kind of memory they name.
   - **scope** - an optional single trailing token that narrows results to one area of
     work (for example a project or directory name). If the user did not clearly ask to
     narrow to a scope, leave scope empty and treat the entire input as the query.

   If `$ARGUMENTS` is empty, do not run a blank search. Ask the user what they want to
   search for and stop.

2. Run the existing search hook with the Bash tool, passing the query as the first
   argument and scope as the second (omit or pass an empty string when there is no
   scope). Prefer the plugin path; fall back to the installed runtime copy:

   ```bash
   HOOK="${CLAUDE_PLUGIN_ROOT:+$CLAUDE_PLUGIN_ROOT/hooks-handlers/search-memories.sh}"
   [ -f "$HOOK" ] || HOOK="${HOME}/.claude/mmry/hooks-handlers/search-memories.sh"
   bash "$HOOK" "QUERY" "SCOPE"
   ```

3. Present the results the hook returns. Lines right under the count say how the request was
   read; use them in your answer. Each match is formatted as `tier | scope | topic`, followed by its
   content. When the request names whose memories it wants, a match that person saved can also show
   their name and when it was saved. Show them as a readable list and lead
   with the count line the hook prints (for example, "Found 3 memories").

## Result Handling

- **Matches found:** show the count and the formatted list. Do not invent, reorder, or
  add memory IDs; present what the hook returned. Some matches may be only loosely related
  to the search, so do not present every one as an answer. If exactly 50 come back, there
  may be more: say so, and offer a more specific search.
- **No matches:** the hook prints "Found 0 memories". Relay that as a friendly note that
  nothing matched, and suggest different words or dropping the scope.
- **Empty search:** the hook exits with "Keywords required". Do not surface a raw
  error; ask the user what they would like to search for.
- **Errors:** if the hook reports an error (for example a connection or auth problem),
  tell the user plainly that the search could not be completed and suggest trying again.

## Guidelines

- Search the way the user would say it. A short question and a few meaningful words both work.
  Always keep an exact word, number or code the user gave.
- Only pass a scope when the user clearly wants to narrow to one area; otherwise search
  everything.
- This is a read-only lookup. It never changes or saves memories.
