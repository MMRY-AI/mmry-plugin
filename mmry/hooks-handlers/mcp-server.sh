#!/usr/bin/env bash
# mcp-server.sh - MMRY's own commands as MCP tools, for Codex (#31743).
#
# WHY THIS EXISTS. In Codex's default sandbox a command the assistant runs has no network, so every
# save, search and join the assistant ran itself failed until the customer approved "Internet access"
# for that conversation (#31245, measured on the Mac desktop app 2026-10-04). Codex offers that
# approval for a turn or a session only, so the customer was asked again in every conversation. A
# local MCP server is different: Codex starts it itself, outside the sandbox
# (codex-rs/rmcp-client/src/stdio_server_launcher.rs runs it as a plain child process), so its
# commands reach mmryai.com with no Internet access prompt at all.
#
# WHAT DECIDES WHETHER CODEX ASKS. Not the network: the tool's annotations
# (codex-rs/core/src/mcp_tool_call.rs, requires_mcp_tool_approval). Under the default "auto" mode a
# tool marked readOnlyHint, or marked neither destructive nor open-world, runs without a prompt; any
# other tool prompts once, and that prompt offers "always allow", which Codex records permanently.
# The annotations below are what each command really does, not what avoids a prompt: retiring a
# memory takes it out of recall, so it says destructive and the customer approves it once.
# The MCP specification itself names a memory tool as the example of a closed world, which is why
# no tool here says open-world: every one of them reaches only this customer's own MMRY account.
#
# THE LEAD'S TOOLS (#31789). formation_start, formation_assign, formation_report and
# formation_debrief were scripts until #31789, so a Codex lead met the Internet access prompt on
# the very first thing it did, starting the formation. They follow the same rules as the rest.
# Closing a formation out ends it for every member and cannot be undone, so formation_debrief says
# destructive, as memory_retire does, and Codex asks the customer once and offers to always allow
# it. Reading the close-out record changes nothing, so formation_report is read-only.
#
# REMOVING A MEMBER (#32270). formation_remove takes one member whose session has dropped off the
# formation, for the lead, the person who started it or an account administrator; the server
# decides which the caller is. It runs formation-remove.sh, the same DELETE
# /api/formations/{id}/members/{memberId} the Claude Code command uses. It says destructive, as a
# debrief does: the member it names stops receiving anything and cannot put itself back.
#
# A MEMBER'S AREAS (#36031). formation_claim, formation_release and formation_claims run
# formation-claim.sh, the handler /mmry:formation claim runs on Claude Code, so they make the same
# claim, release and claims calls through the plugin client, under this conversation's membership.
# Until #36031 they were a script only, which in Codex's sandbox failed with no network (the 1.42
# Mac proof, P8-C). The service's rules are unchanged: an area that overlaps another member's is
# declared, and both members are told, exactly as on Claude Code.
#
# WHICH CONVERSATION A CALL BELONGS TO. One server may serve several conversations, and the delivery
# hook keeps formation membership per conversation. Codex puts the conversation's identity on every
# tools/call it sends: params._meta.sessionId, the same value its hooks receive as session_id and
# its shell exports as CODEX_SESSION_ID (codex-rs/core/src/mcp_tool_call.rs,
# with_mcp_tool_call_ids_meta; codex-rs/core/src/hook_runtime.rs). So the identity is read from each
# call and handed to the handler as CODEX_SESSION_ID, and nothing about a conversation is kept in
# this process. A call that carries neither sessionId nor threadId is refused for the formation
# tools rather than guessed: two conversations silently sharing one membership is worse than an
# error.
#
# HOW IT WORKS. JSON-RPC 2.0, one message per line on stdin and stdout (the MCP stdio transport).
# Each tool runs the existing handler script, unchanged, exactly as the skill tells the assistant to
# run it, with stdin closed so a handler can never read the protocol stream. stdout carries nothing
# but protocol messages; anything else goes to stderr, which Codex logs.
#
# Started by codex-hook.sh (which sets MMRY_HOST=codex and the plugin root) through mcp/mmry-mcp on
# macOS and Linux and mcp/mmry-mcp.cmd on Windows, as registered in codex-mcp.json. Claude Code
# never reads that file and never starts this.

# The repository convention (structural/file-integrity.bats) holds for the start-up below, which
# must succeed or not run at all. -e is switched off once start-up is done; see "NO set -e".
set -euo pipefail

HANDLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "${HANDLER_DIR}/.." && pwd)"
export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"
export MMRY_HOST="${MMRY_HOST:-codex}"

# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-host.sh"

# WHAT THIS SERVER LEAVES BEHIND FOR THE CUSTOMER (#32602). A start, a failed start, a running
# process, and which conversation each process has served, so tools-check.sh can say in one step
# why a conversation has no MMRY tools, and the Formation delivery hook can say so instead of staying
# silent. Recorded before anything below can stop the start, so a failure after this line is named.
# The records are a diagnosis, never a condition of serving: if the library is missing or will not
# load, the same names do nothing and the tools are served exactly as before.
mmry_ts_record_launch() { return 0; }
mmry_ts_record_failure() { return 0; }
mmry_ts_record_running() { return 0; }
mmry_ts_record_exit() { return 0; }
mmry_ts_record_session() { return 0; }
if [[ -f "${HANDLER_DIR}/lib-tool-server.sh" ]]; then
    # shellcheck source=/dev/null
    source "${HANDLER_DIR}/lib-tool-server.sh" 2>/dev/null || true
fi
mmry_ts_record_launch "$PLUGIN_ROOT" || true

# The jq resolver only. lib-jq.sh refuses to load on Codex without a credential, which is right for a
# handler and wrong here: with no credential this server must still answer, so the assistant can be
# told to run setup. Each handler it starts makes that check for itself, unaffected by this.
MMRY_ALLOW_NO_CREDENTIAL=1
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-jq.sh"
unset MMRY_ALLOW_NO_CREDENTIAL
mmry_resolve_jq >/dev/null 2>&1 || true
# NO set -e, and it is switched off here because a library above may have switched it on. This is a
# long-lived server: a handler that exits 1 is an answer to report, not a reason for the whole
# server, and every later call in every conversation, to stop.
set +e
if [[ -z "${MMRY_JQ:-}" ]]; then
    echo "MMRY AI MCP server: no usable jq was found, so it cannot start." >&2
    mmry_ts_record_failure "no usable jq was found, so it could not start"
    exit 1
fi
JQ="$MMRY_JQ"

MMRY_MCP_VERSION="$("$JQ" -r '.version // "0"' "${PLUGIN_ROOT}/.claude-plugin/plugin.json" 2>/dev/null || echo 0)"
MMRY_MCP_VERSION="${MMRY_MCP_VERSION%$'\r'}"

# The protocol versions this server speaks. It answers with the client's own version when it is one
# of these, as the specification asks, and with the newest otherwise.
MMRY_MCP_PROTOCOLS="2025-06-18 2025-03-26 2024-11-05"

# How long one handler may run before it is stopped, in seconds. Codex's own per-call limit is set
# above this in codex-mcp.json, so the customer sees MMRY's message rather than a bare timeout.
MMRY_MCP_HANDLER_TIMEOUT="${MMRY_MCP_HANDLER_TIMEOUT:-100}"

_mcp_send() {
    printf '%s\n' "$1"
}

# NOTHING THAT CAN GROW IS AN ARGUMENT (#32349, LT-4). Windows refuses a command line over about 32,000
# characters, so jq never started for an answer of 50 ordinary memories, an empty line went out, and
# Codex waited for ever. What an answer carries goes to jq on its standard input, and as JSON, not as raw
# text (jq -R): a Windows jq reading raw text drops a CR before a newline and stops at a Ctrl-Z, and jq
# 1.7.1, the one we ship, breaks a character that lies across two of its 4,096-byte reads.

# $1 as a JSON string, into MMRY_MCP_JSON, with no process. In pieces, because replacing inside one long
# value takes bash time that grows with the square of its length. Bytes, not characters: a piece may end
# inside a character, and the next one completes it.
_mcp_json_v() {
    local LC_ALL=C text="$1" out='"' piece rest clean char i
    for (( i = 0; i < ${#text}; i += 4096 )); do
        piece="${text:i:4096}"
        piece="${piece//\\/\\\\}"
        piece="${piece//\"/\\\"}"
        piece="${piece//$'\n'/\\n}"
        piece="${piece//$'\r'/\\r}"
        piece="${piece//$'\t'/\\t}"
        if [[ "$piece" == *[[:cntrl:]]* ]]; then
            # Any other control character, rare: the piece is cut at each one. No list or range of them:
            # the Mac's bash 3.2 loses a \x01 that is written in a pattern.
            rest="$piece"; piece=""
            while [[ "$rest" == *[[:cntrl:]]* ]]; do
                clean="${rest%%[[:cntrl:]]*}"
                printf -v char '\\u%04x' "'${rest:${#clean}:1}"
                piece+="${clean}${char}"
                rest="${rest:${#clean}+1}"
            done
            piece+="$rest"
        fi
        out+="$piece"
    done
    MMRY_MCP_JSON="${out}\""
}

_mcp_answer() {
    # $1 id (JSON), $2 what the answer carries (JSON, jq's standard input), then jq's own arguments.
    # exec: the substitution's process becomes jq, so an answer is one process, as it always was.
    local id="$1" carries="$2" line rc
    shift 2
    line="$(exec "$JQ" -c --argjson id "$id" "$@" <<< "$carries")"
    rc=$?
    if (( rc != 0 )) || [[ -z "$line" ]]; then
        # Never silence: Codex waits for ever for an answer that does not come. Without jq, which is
        # what just failed; the id is JSON already.
        printf -v line '{"jsonrpc":"2.0","id":%s,"error":{"code":-32603,"message":"(no output, exit status %s)"}}' "$id" "$rc"
    fi
    _mcp_send "$line"
}

_mcp_error() {
    # $1 id (JSON), $2 code, $3 message
    _mcp_json_v "$3"
    _mcp_answer "$1" "$MMRY_MCP_JSON" --argjson code "$2" '{jsonrpc:"2.0", id:$id, error:{code:$code, message:.}}'
}

_mcp_result() {
    # $1 id (JSON), $2 result (JSON)
    _mcp_answer "$1" "$2" '{jsonrpc:"2.0", id:$id, result:.}'
}

_mcp_tool_text() {
    # $1 id, $2 text, $3 isError (true|false)
    _mcp_json_v "$2"
    _mcp_answer "$1" "$MMRY_MCP_JSON" --argjson e "$3" \
        '{jsonrpc:"2.0", id:$id, result:{content:[{type:"text", text:.}], isError:$e}}'
}

# ---------------------------------------------------------------------------------------------
# THE TOOLS. Names, descriptions, input schemas and annotations, as tools/list returns them.
#
# A COORDINATION FORMATION ON CODEX (#32011, DD-236 in MMRY-AI/mmry). A Codex customer has no typed
# commands, so "tell the coordination" or "seat my team" is turned into a call here by the model, from
# these titles and descriptions and the Codex skill. Eight tools take an optional coordination boolean
# (start, say, assign, progress, roster, status, report, debrief); without it, or with false, every
# call acts on the conversation's own Team exactly as before. formation_seat and formation_unseat give
# the Team a seat at a Coordination Formation, or give it up, through formation-seat.sh (#32010).
# Until #32011 the titles called a Formation by a name that was never the product's, and that name
# collided with the Coordination Formation: a model asked to "tell the coordination" matched every one of
# them. structural/codex-coordination-words.bats keeps it out of every file.
#
# Every title and description added or changed by #32011 below, the instructions and the refusals in
# MMRY_MCP_ARGV_JQ are cmo-mmry's approved text (plans/MMRY/v1.42/32011/wording-32011-cmo.md, W1 to
# W19k), word for word.
# ---------------------------------------------------------------------------------------------
MMRY_MCP_TOOLS='[
  {
    "name": "memory_save",
    "title": "Save a memory",
    "description": "Save something worth remembering to MMRY AI: a decision, a fix and its root cause, a convention, a fact. Write it as short declarative statements, as though briefing a new team member. MMRY classifies it. To correct a memory that is wrong, pass supersedes with that memory'"'"'s id (from memory_search): the new one replaces it. Prints one line saying MMRY AI received it; it does not return the new memory'"'"'s id.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "content": {"type": "string", "description": "What to remember."},
        "supersedes": {"type": "integer", "description": "Id of a memory this one corrects. It is retired, and this one replaces it."},
        "visibility": {"type": "string", "enum": ["Global", "Private", "Group"], "description": "Who can see it. Leave unset for the customer'"'"'s default."},
        "permission_group_id": {"type": "integer", "description": "The group, when visibility is Group."},
        "working_dir": {"type": "string", "description": "Absolute path of the project directory this is about."}
      },
      "required": ["content"]
    },
    "annotations": {"title": "Save a memory", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "memory_search",
    "title": "Search memories",
    "description": "Search MMRY AI memories by meaning or words, even those not loaded at session start. Pass the request in the user'"'"'s own words, with any person, time or kind of memory they name. Some matches may be loose. Each is printed with its id, scope and topic, then content. Use the id with memory_retire, or memory_save and supersedes; do not show ids to the customer unless they ask.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "query": {"type": "string", "description": "A question or words, up to 200 characters."},
        "scope": {"type": "string", "description": "Optional scope to narrow the search, for example backend."}
      },
      "required": ["query"]
    },
    "annotations": {"title": "Search memories", "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "memory_retire",
    "title": "Retire a memory",
    "description": "Retire (deactivate) a memory so it is no longer recalled. Nothing is deleted; the record is kept. To correct a memory, prefer memory_save with supersedes, which retires the old one and saves its replacement.",
    "inputSchema": {
      "type": "object",
      "properties": {"id": {"type": "integer", "description": "The memory id, from memory_search."}},
      "required": ["id"]
    },
    "annotations": {"title": "Retire a memory", "readOnlyHint": false, "destructiveHint": true, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "memory_load",
    "title": "Reload memories",
    "description": "Reload this conversation'"'"'s memories now, with the Foundation memories chosen for when the assistant reloads memories, and refresh those chosen for every message: after an administrator changed a Foundation memory, after moving to another project directory, or when MMRY AI reported Foundation directives could not be applied. Returns where the loaded memories were written; read that file.",
    "inputSchema": {
      "type": "object",
      "properties": {"working_dir": {"type": "string", "description": "Absolute path of the project directory, so memories matching it are loaded."}}
    },
    "annotations": {"title": "Reload memories", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "memory_perspectives",
    "title": "Show a memory'"'"'s Perspectives",
    "description": "Show a memory'"'"'s full Perspectives: its synthesis and every reflection, each under the position and mindset it was written from. Use it when the person asks for the details behind a Perspectives line, or for a memory'"'"'s reflections. Take the id from memory_search. It only reads; nothing is generated.",
    "inputSchema": {
      "type": "object",
      "properties": {"id": {"type": "integer", "description": "The memory id, from memory_search."}},
      "required": ["id"]
    },
    "annotations": {"title": "Show a memory'"'"'s Perspectives", "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_join",
    "title": "Join a Formation",
    "description": "Join this conversation to a Formation by its id. Messages from the other members then arrive on their own as you work. Use this tool, not the mmry_formation_* connector tools, to join: when MMRY AI recognizes that a conversation has this plugin, it refuses the connector join and nothing is joined. Joining prints the standing rules; follow them while in the Formation. The other members see this conversation by its Codex thread name unless name is given.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "formation_id": {"type": "integer"},
        "name": {"type": "string", "description": "Optional. The name the other members see beside the member id of this conversation. Leave unset to use the name of this Codex thread."},
        "working_dir": {"type": "string", "description": "Absolute path of the project directory."}
      },
      "required": ["formation_id"]
    },
    "annotations": {"title": "Join a Formation", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_say",
    "title": "Message your Formation",
    "description": "Send a message to this conversation'"'"'s own Team, the Formation it is in, recorded verbatim. Without to_member_id it goes to every member; with it, to that one member only. Member ids come from formation_roster. Report to the lead with a message directed to the lead. When the person names the Coordination Formation your Team holds a seat in, set coordination to true: the message then goes to every Team there, or with to_seat_id to one Team only.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "message": {"type": "string"},
        "to_member_id": {"type": "integer", "description": "Roster entry id of the one member this is for."},
        "confirm": {"type": "boolean", "description": "Optional: true to send a directed message that was held because it mentions another member or a task assigned to another member. Use it only when the recipient is right."},
        "coordination": {"type": "boolean", "description": "Optional. True only when the person names the Coordination Formation, for example the coordination, the table or all the Teams. Leave it unset to act on your own Team."},
        "to_seat_id": {"type": "integer", "description": "With coordination true: the seat id of the one Team this is for, from formation_roster with coordination true."}
      },
      "required": ["message"]
    },
    "annotations": {"title": "Message your Formation", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_progress",
    "title": "Report progress",
    "description": "Report how this conversation'"'"'s assigned work is going: Accepted, Done, Blocked, Abandoned or Free, with an optional note for the lead. Free records your current work as Done and tells the lead you are free, so it can give you your next job; with no work, it changes nothing. While your work is reported as Blocked, Free is refused. With coordination true, the report is for your Team'"'"'s seat at its Coordination Formation, or for the seat given by seat_id, and the leads of the Teams there are told; Free is not used there.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "state": {"type": "string", "enum": ["Accepted", "Done", "Blocked", "Abandoned", "Free"]},
        "note": {"type": "string"},
        "work_no": {"type": "integer", "description": "Say which work this report is for. Without it, the report is for the work in your latest assignment."},
        "coordination": {"type": "boolean", "description": "Optional. True only when the person names the Coordination Formation, for example the coordination, the table or all the Teams. Leave it unset to act on your own Team."},
        "seat_id": {"type": "integer", "description": "With coordination true: the seat id of another Team to report for, from formation_roster with coordination true. Leave it unset for your own Team'"'"'s seat."}
      },
      "required": ["state"]
    },
    "annotations": {"title": "Report progress", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_roster",
    "title": "Show your Formation'"'"'s roster",
    "description": "List the members of this conversation'"'"'s formation with the id to address each by, and which member is the lead. With coordination true, list the Teams with a seat at the Coordination Formation your Team sits at, each with its seat id and its leads.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "coordination": {"type": "boolean", "description": "Optional. True only when the person names the Coordination Formation, for example the coordination, the table or all the Teams. Leave it unset to act on your own Team."}
      }
    },
    "annotations": {"title": "Show your Formation'"'"'s roster", "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_start",
    "title": "Start a Formation",
    "description": "Start a Formation for a job, with this conversation as its lead, and get its id to give the other sessions so they can join. The reply also says how a lead on Codex hears its members; tell the customer what it says. To start a Coordination Formation, where the leads of several Teams work together, set coordination to true. This conversation must already lead its own Team, which takes the first seat; if it is in no Formation, start its own Formation first, then start the Coordination Formation from it.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "objective": {"type": "string", "description": "What the formation is for, in a sentence anyone joining will understand."},
        "task_id": {"type": "integer", "description": "Optional id of the task this work belongs to."},
        "name": {"type": "string", "description": "Optional. The name the other members see beside the member id of the lead. Leave unset to use the name of this Codex thread."},
        "working_dir": {"type": "string", "description": "Absolute path of the project directory."},
        "coordination": {"type": "boolean", "description": "Optional. True to start a Coordination Formation from the Team this conversation leads. Leave it unset to start an ordinary Formation."}
      },
      "required": ["objective"]
    },
    "annotations": {"title": "Start a Formation", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_assign",
    "title": "Assign work in your Formation",
    "description": "As the lead, set what one member of this conversation'"'"'s formation is working on, its role, or both. Only that member is told. Member ids come from formation_roster. Also renames a member with name: the lead may rename anybody, and any member may rename itself by giving name with no member_id. With coordination true, give one Team'"'"'s seat at the Coordination Formation its work instead: give seat_id and assignment. A role or a name cannot be given there.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "member_id": {"type": "integer", "description": "Roster entry id of the member. Leave unset, with name, to rename this conversation'"'"'s own member."},
        "assignment": {"type": "string", "description": "What they should work on. An assignment holds up to 500 characters; for longer work, put the brief in a file and give its path in the assignment."},
        "role": {"type": "string", "enum": ["Lead", "Wingman"], "description": "Optional new role."},
        "name": {"type": "string", "description": "Optional new name, shown beside the member id."},
        "coordination": {"type": "boolean", "description": "Optional. True only when the person names the Coordination Formation, for example the coordination, the table or all the Teams. Leave it unset to act on your own Team."},
        "seat_id": {"type": "integer", "description": "With coordination true: the seat id of the Team, from formation_roster with coordination true."}
      }
    },
    "annotations": {"title": "Assign work in your Formation", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_report",
    "title": "Read your Formation'"'"'s close-out record",
    "description": "Read the close-out record of this conversation'"'"'s formation, or of the formation given by formation_id: every member, the work it was given, and the state it ended in. Readable before and after the debrief. With coordination true, read the record of the Coordination Formation your Team sits at.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "formation_id": {"type": "integer", "description": "Optional. Leave unset for this conversation'"'"'s own formation."},
        "coordination": {"type": "boolean", "description": "Optional. True only when the person names the Coordination Formation, for example the coordination, the table or all the Teams. Leave it unset to act on your own Team."}
      }
    },
    "annotations": {"title": "Read your Formation'"'"'s close-out record", "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_debrief",
    "title": "Close out your Formation",
    "description": "As the lead, close out this conversation'"'"'s formation with a summary of what was accomplished, decided and learned. The summary and the close-out record are kept as lasting memories, except for the idle time of each member, which stays in the close-out record that members of the Formation read. The Formation then stops carrying messages. This ends the formation for every member. With coordination true, close out the Coordination Formation your Team sits at instead; your Team carries on as before.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "summary": {"type": "string", "description": "What was accomplished, what was decided, and what went wrong. At least 20 characters."},
        "coordination": {"type": "boolean", "description": "Optional. True only when the person names the Coordination Formation. The summary you write is saved, exactly as you type it, in the close-out record, and everyone who can read that record will see it. Leave out anything private, such as email addresses."}
      },
      "required": ["summary"]
    },
    "annotations": {"title": "Close out your Formation", "readOnlyHint": false, "destructiveHint": true, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_remove",
    "title": "Remove a member from your Formation",
    "description": "As the lead or an account administrator, take one member whose session has dropped off this conversation'"'"'s formation, or off the formation given by formation_id. It receives nothing further, and a message directed at it is refused. Member ids come from formation_roster. MMRY AI decides who may, and says so if it refuses.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "member_id": {"type": "integer", "description": "Roster entry id of the member to remove."},
        "formation_id": {"type": "integer", "description": "Optional. Leave unset for this conversation'"'"'s own formation."}
      },
      "required": ["member_id"]
    },
    "annotations": {"title": "Remove a member from your Formation", "readOnlyHint": false, "destructiveHint": true, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_idle_limit",
    "title": "Read or set the idle limit",
    "description": "Read or set how many minutes a member of this Formation can have no work before the lead is reminded. Any member can read it; only the lead of this Formation, the person who created it, or an account administrator can set it. 1 to 1440 minutes; leave it unset for the default of 5.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "minutes": {"type": "integer", "description": "Optional: the new idle limit in minutes, 1 to 1440. Omit to read the current limit."},
        "use_default": {"type": "boolean", "description": "Optional: true to go back to the default of 5 minutes."}
      }
    },
    "annotations": {"title": "Read or set the idle limit", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_progress_limit",
    "title": "Read or set the progress limit",
    "description": "Read or set how many minutes a member with an assignment can go without progress before the lead is told. Any member can read it; only the lead of this Formation, the person who created it, or an account administrator can set it. 5 to 1440 minutes; leave it unset for the default of 5.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "minutes": {"type": "integer", "description": "Optional: the new progress limit in minutes, 5 to 1440. Omit to read the current limit."},
        "use_default": {"type": "boolean", "description": "Optional: true to go back to the default of 5 minutes."}
      }
    },
    "annotations": {"title": "Read or set the progress limit", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_waiting_limit",
    "title": "Read or set the waiting limit",
    "description": "Read or set how many minutes a member'"'"'s work can wait (reported Blocked, waiting on the person, or running only in its helper) before the lead is told. Any member can read it; only the lead of this Formation, from its own session, can set it. 5 to 1440 minutes; leave it unset for the default of 15.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "minutes": {"type": "integer", "description": "Optional: the new waiting limit in minutes, 5 to 1440. Omit to read the current limit."},
        "use_default": {"type": "boolean", "description": "Optional: true to go back to the default of 15 minutes."}
      }
    },
    "annotations": {"title": "Read or set the waiting limit", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_queue_add",
    "title": "Queue a piece of work",
    "description": "Queue a piece of work in the Formation you lead, with an optional host it needs. Only the lead can add.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "description": {"type": "string", "description": "The piece of work, up to 500 characters."},
        "host": {"type": "string", "enum": ["codex", "claude-code"], "description": "Optional: codex or claude-code."}
      },
      "required": ["description"]
    },
    "annotations": {"title": "Queue a piece of work", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_queue_list",
    "title": "List the queued work",
    "description": "List the Formation'"'"'s queued work: each piece, the host it needs, who took it and when, and how and when it was closed.",
    "inputSchema": {"type": "object", "properties": {}},
    "annotations": {"title": "List the queued work", "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_queue_take",
    "title": "Take a queued piece",
    "description": "Take the queued piece you were offered; it becomes your assignment. If another member took it first, you are told and nothing changes.",
    "inputSchema": {
      "type": "object",
      "properties": {"piece_id": {"type": "integer", "description": "The piece id from the offer."}},
      "required": ["piece_id"]
    },
    "annotations": {"title": "Take a queued piece", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_queue_decline",
    "title": "Decline a queued piece",
    "description": "Decline the queued piece you were offered; it returns to the queue.",
    "inputSchema": {
      "type": "object",
      "properties": {"piece_id": {"type": "integer", "description": "The piece id from the offer."}},
      "required": ["piece_id"]
    },
    "annotations": {"title": "Decline a queued piece", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_queue_withdraw",
    "title": "Withdraw a queued piece",
    "description": "Withdraw a piece in this Formation'"'"'s queue so it is not offered again. Only the lead can, from its own session. A member holding a withdrawn piece is told.",
    "inputSchema": {
      "type": "object",
      "properties": {"piece_id": {"type": "integer", "description": "The piece id, from formation_queue_list."}},
      "required": ["piece_id"]
    },
    "annotations": {"title": "Withdraw a queued piece", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_queue_done",
    "title": "Mark a queued piece done",
    "description": "Mark a piece in this Formation'"'"'s queue done when its work was finished another way, so it is not offered again. Only the lead can, from its own session. A member holding the piece is told.",
    "inputSchema": {
      "type": "object",
      "properties": {"piece_id": {"type": "integer", "description": "The piece id, from formation_queue_list."}},
      "required": ["piece_id"]
    },
    "annotations": {"title": "Mark a queued piece done", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_wait",
    "title": "Mark your work as waiting on the person",
    "description": "Mark your work as waiting on the person, and say what you need from them. You are shown as free for other work while you wait.",
    "inputSchema": {
      "type": "object",
      "properties": {"need": {"type": "string", "description": "What you need from the person, in 1 to 500 characters."}},
      "required": ["need"]
    },
    "annotations": {"title": "Mark your work as waiting on the person", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_wait_clear",
    "title": "Clear a wait",
    "description": "Clear a wait when what was needed has arrived. The member who set it or the lead can clear it; the number is on the roster.",
    "inputSchema": {
      "type": "object",
      "properties": {"wait_id": {"type": "integer", "description": "The wait'"'"'s number, shown on the roster beside each wait."}},
      "required": ["wait_id"]
    },
    "annotations": {"title": "Clear a wait", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_hold",
    "title": "Pause your helper agents",
    "description": "Pause the helper agents you started. They take no further action until you resume them.",
    "inputSchema": {"type": "object", "properties": {}},
    "annotations": {"title": "Pause your helper agents", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_resume",
    "title": "Resume your helper agents",
    "description": "Let your paused helper agents continue.",
    "inputSchema": {"type": "object", "properties": {}},
    "annotations": {"title": "Resume your helper agents", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_stop_agents",
    "title": "Pause your helper agents, then stop them in Codex",
    "description": "Pause the helper agents you started so they take no further action. MMRY AI cannot stop them in Codex, so stop any that should not finish in the Codex window.",
    "inputSchema": {"type": "object", "properties": {}},
    "annotations": {"title": "Pause your helper agents, then stop them in Codex", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_hold_member",
    "title": "Hold the helper agents of a member",
    "description": "Put a member'"'"'s helper agents on hold, or lift the hold. While held, that member'"'"'s helper agents take no further action; the member itself keeps working. Only the lead can, from its own session.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "member_id": {"type": "integer", "description": "Roster entry id of the member, from formation_roster."},
        "lift": {"type": "boolean", "description": "Optional: true to lift the hold instead of setting it."}
      },
      "required": ["member_id"]
    },
    "annotations": {"title": "Hold the helper agents of a member", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_status",
    "title": "Show this conversation'"'"'s Formation status",
    "description": "Show which formation this conversation is in, its own member id and name, and every member with its name beside its member id. Reading it also delivers anything waiting. With coordination true, show the seat your Team holds and the Coordination Formation it is in.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "coordination": {"type": "boolean", "description": "Optional. True only when the person names the Coordination Formation, for example the coordination, the table or all the Teams. Leave it unset to act on your own Team."}
      }
    },
    "annotations": {"title": "Show this conversation'"'"'s Formation status", "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_leave",
    "title": "Leave your Formation",
    "description": "Release this conversation'"'"'s place in its formation, on the service and here, so it can join another. This takes the conversation out of its own Team. To take your Team out of a Coordination Formation, use formation_unseat instead.",
    "inputSchema": {"type": "object", "properties": {}},
    "annotations": {"title": "Leave your Formation", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_claim",
    "title": "Claim an area of the work",
    "description": "Claim a repository path for this conversation in its Formation. If a new claim overlaps another member'"'"'s claim, MMRY AI alerts both of you privately and lists each overlapping member'"'"'s ID. You can keep working. Agree on who will handle any shared files. Repeating the same claim sends no new alert.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "area": {"type": "string", "description": "The path you are working in, for example src/Billing. Use . for the whole repository."},
        "repository": {"type": "string", "description": "Optional. Repository name. If omitted, the tool uses the Git repository'"'"'s directory name or, outside Git, the working directory'"'"'s name."},
        "working_dir": {"type": "string", "description": "Absolute path of the project directory you are working in."}
      },
      "required": ["area"]
    },
    "annotations": {"title": "Claim an area of the work", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_release",
    "title": "Release an area you claimed",
    "description": "Release an area this conversation claimed in its Formation. Get the claim ID from formation_claims. You can release only your own claims. Leaving the Formation releases all of them.",
    "inputSchema": {
      "type": "object",
      "properties": {"claim_id": {"type": "integer", "description": "The claim ID from formation_claims."}},
      "required": ["claim_id"]
    },
    "annotations": {"title": "Release an area you claimed", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_claims",
    "title": "List the claimed areas",
    "description": "List the claimed areas in this conversation'"'"'s Formation. Each entry shows the member and claim ID. Use formation_release with a claim ID to release one of your own areas.",
    "inputSchema": {"type": "object", "properties": {}},
    "annotations": {"title": "List the claimed areas", "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  },
  {
    "name": "formation_seat",
    "title": "Seat your Team in a Coordination Formation",
    "description": "As a lead of this conversation'"'"'s Team, give the Team a seat in the Coordination Formation given by formation_id. Your Team is unchanged, and messages from the Coordination Formation then arrive here beside your Team'"'"'s own. Use this, not formation_join, to bring your Team into a Coordination Formation.",
    "inputSchema": {
      "type": "object",
      "properties": {"formation_id": {"type": "integer", "description": "The id of the Coordination Formation."}},
      "required": ["formation_id"]
    },
    "annotations": {"title": "Seat your Team in a Coordination Formation", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false}
  },
  {
    "name": "formation_unseat",
    "title": "Give up your Team'"'"'s seat in its Coordination Formation",
    "description": "As a lead of this conversation'"'"'s Team, give up the seat your Team holds in its Coordination Formation. Messages from there stop arriving here. Your Team, and this conversation'"'"'s place in it, are unchanged.",
    "inputSchema": {"type": "object", "properties": {}},
    "annotations": {"title": "Give up your Team'"'"'s seat in its Coordination Formation", "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false}
  }
]'

MMRY_MCP_INSTRUCTIONS="MMRY AI is this customer's persistent memory. These tools reach it directly and need no Internet access approval, so use them instead of running MMRY's bash scripts whenever a tool here does the job: saving, searching, correcting, retiring and reloading memories and reading a memory's Perspectives, and starting, joining, messaging, assigning work in, reporting progress in, reading the roster, the status and the close-out record of, closing out (debrief), removing a member from and leaving a Formation, claiming an area of the work, releasing it and listing the claimed areas, and seating your Team in a Coordination Formation or giving that seat up. Formation tools act on this conversation's Team by default. If the person names the Coordination Formation, use coordination=true only with tools that support it. Area claims apply to this Team. For anything without a tool here, follow the memory-system skill."

# ---------------------------------------------------------------------------------------------
# ONE TOOL CALL.
#
# $1 is the whole tools/call params object. One jq pass validates the arguments and turns them into
# the handler's command line, shell-quoted with @sh, so no argument value is ever interpreted by a
# shell: eval only ever sees single-quoted literals.
# ---------------------------------------------------------------------------------------------
# cmo-mmry item 9 (#34432), the approved answer for idle-limit minutes outside 1 to 1440, word for word
# as formation-idle-limit.sh's IDLE_LIMIT_RANGE. It is answered here, alone and before any handler runs,
# because the generic int() check would put "Nothing was done:" and other words around it. The handler
# keeps its own copy, since it runs without this server on Claude Code; mcp-server.bats pins the two
# copies equal so they cannot drift. #34521 (DD-202): the default of 5 minutes, cmo-mmry's item 4.
MMRY_MCP_IDLE_LIMIT_RANGE="The idle limit is between 1 and 1440 minutes. Leave it unset to use the default of 5 minutes."
# #34089 (DD-203): the same handling for the progress limit, 5 to 1440 minutes, with cmo-mmry's C4 sentence
# (Revision 1), word for word as formation-progress-limit.sh's PROGRESS_LIMIT_RANGE; mcp-server.bats pins
# the two copies equal.
MMRY_MCP_PROGRESS_LIMIT_RANGE="The progress limit is between 5 and 1440 minutes. Leave it unset to use the default of 5 minutes."
# #36175 (DD-256): the same handling for the waiting limit, 5 to 1440 minutes, with cmo-mmry's L1, word for
# word as formation-waiting-limit.sh's WAITING_LIMIT_RANGE; formation-idle-notice.bats pins the two equal.
MMRY_MCP_WAITING_LIMIT_RANGE="The waiting limit is between 5 and 1440 minutes. Leave it unset to use the default of 15 minutes."

# shellcheck disable=SC2016
MMRY_MCP_ARGV_JQ='
def str($k): (.arguments[$k] // null) | if . == null then null elif type == "string" then . else tostring end;
def int($k): (.arguments[$k] // null) | if . == null then null
    elif type == "number" and . == floor and . > 0 then tostring
    elif type == "string" and test("^[1-9][0-9]*$") then .
    else error("\($k) must be a positive whole number") end;
def idle_minutes: (.arguments.minutes // null) | if . == null then null
    elif type == "number" and . == floor and . >= 1 and . <= 1440 then tostring
    elif type == "string" and test("^[1-9][0-9]{0,3}$") and (tonumber <= 1440) then .
    else error($idle_range) end;
def progress_minutes: (.arguments.minutes // null) | if . == null then null
    elif type == "number" and . == floor and . >= 5 and . <= 1440 then tostring
    elif type == "string" and test("^[1-9][0-9]{0,3}$") and (tonumber >= 5) and (tonumber <= 1440) then .
    else error($progress_range) end;
def waiting_minutes: (.arguments.minutes // null) | if . == null then null
    elif type == "number" and . == floor and . >= 5 and . <= 1440 then tostring
    elif type == "string" and test("^[1-9][0-9]{0,3}$") and (tonumber >= 5) and (tonumber <= 1440) then .
    else error($waiting_range) end;
def need($k): if . == null or . == "" then error("\($k) is required") else . end;
def opt($flag; $v): if $v == null or $v == "" then [] else [$flag, $v] end;
# #32011: coordination true sends the call to the Coordination Formation the Team sits at. The flag goes
# LAST, after every positional argument, as the scripts read it (#32010). Anything else, false included,
# is the Team, exactly as before.
def coord: (.arguments.coordination // false) == true;
def cflag: if coord then ["--coordination"] else [] end;
def only_with_coord($k): if (coord | not) and int($k) != null then error("\($k) is used only with coordination true, for a Coordination Formation.") else . end;
def never_with_coord($k; $use): if coord and int($k) != null then error("\($k) is not used with coordination true. Give \($use), from formation_roster with coordination true.") else . end;
(.name // "") as $n
| (._meta // {}) as $m
| (($m.sessionId // $m.threadId // "") | tostring) as $sid
| (str("working_dir") // "") as $wd
# #32011: the scripts take --coordination ANYWHERE after the first argument (a message and a summary
# excepted), so a note, an assignment, an objective or a name that is exactly that text would switch the
# call to the Coordination Formation. Refused before any script runs.
| ([(.arguments // {}) | if type == "object" then to_entries[] else empty end
    | select(.value == "--coordination" and (.key | IN("message", "summary") | not)) | .key] | first // null) as $flagtext
| (if $flagtext != null then error("\($flagtext) cannot be the text --coordination.") else null end) as $_guard
| (if $n == "memory_save" then
      ["save-memory.sh", "--context", (str("content") | need("content")), "--source", "codex"]
      + opt("--supersedes"; int("supersedes"))
      + opt("--visibility"; str("visibility"))
      + opt("--permission-group-id"; int("permission_group_id"))
      + (if $wd != "" then ["--working-dir", $wd] else [] end)
   elif $n == "memory_search" then
      ["search-memories.sh", "--ids", (str("query") | need("query"))] + (if (str("scope") // "") != "" then [str("scope")] else [] end)
   elif $n == "memory_retire" then ["deactivate-memory.sh", (int("id") | need("id"))]
   elif $n == "memory_load" then ["session-start.sh", "--reload"]
   # #36125: a memory'"'"'s full Perspectives, read by the same script /mmry:perspectives runs.
   elif $n == "memory_perspectives" then ["memory-perspectives.sh", (int("id") | need("id"))]
   elif $n == "formation_join" then ["formation-join.sh", (int("formation_id") | need("formation_id"))]
      + (if (str("name") // "") != "" then ["--name", str("name")] else [] end)
   elif $n == "formation_say" then
      only_with_coord("to_seat_id") | never_with_coord("to_member_id"; "to_seat_id")
      | if coord then
          # A seat id, never a member id; --confirm has nothing to confirm there (#32010).
          ["formation-say.sh", (str("message") | need("message"))] + (if int("to_seat_id") == null then [] else [int("to_seat_id")] end) + cflag
        else
          ["formation-say.sh", (str("message") | need("message"))] + (if int("to_member_id") == null then [] else [int("to_member_id")] end)
          + (if (.arguments.confirm // false) == true then ["--confirm"] else [] end)
        end
   elif $n == "formation_progress" then
      only_with_coord("seat_id")
      | ["formation-progress.sh"]
      + (if coord and int("seat_id") != null then [int("seat_id")] else [] end)
      + [(str("state") | need("state") | if IN("Accepted","Done","Blocked","Abandoned","Free") then . else error("state must be Accepted, Done, Blocked, Abandoned or Free") end)]
      + (if (str("note") // "") != "" then [str("note")] else [] end)
      + opt("--work"; int("work_no"))
      + cflag
   elif $n == "formation_start" then
      ["formation-start.sh", (str("objective") | need("objective"))] + (if int("task_id") == null then [] else [int("task_id")] end)
      + (if (str("name") // "") != "" then ["--name", str("name")] else [] end)
      + cflag
   # #32011: a Team takes a seat at a Coordination Formation, or gives it up. Not a join: the conversation
   # stays in its Team, and the seat is the Team'"'"'s, asked for by this conversation (MMRY_SID below).
   elif $n == "formation_seat" then ["formation-seat.sh", (int("formation_id") | need("formation_id"))]
   elif $n == "formation_unseat" then ["formation-seat.sh", "--release"]
   elif $n == "formation_assign" and coord then
      # Work for one Team'"'"'s seat. A role or a name is passed on, and formation-assign.sh refuses it there
      # with the approved sentence before anything is sent (#32010).
      never_with_coord("member_id"; "seat_id")
      | ["formation-assign.sh", (int("seat_id") | need("seat_id")), (str("assignment") // "")]
      + (if (str("role") // "") != "" then [str("role")] else [] end)
      + (if (str("name") // "") != "" then ["--name", str("name")] else [] end)
      + cflag
   elif $n == "formation_assign" then
      only_with_coord("seat_id")
      | (str("role") // "") as $role
      | (str("assignment") // "") as $work
      | (str("name") // "") as $nm
      | if $role != "" and ($role | IN("Lead","Wingman") | not) then error("role must be Lead or Wingman")
        elif $work == "" and $role == "" and $nm == "" then error("assignment, role or name is required")
        elif int("member_id") == null and ($work != "" or $role != "") then error("member_id is required to assign work or a role")
        else ["formation-assign.sh"]
             + (if int("member_id") == null then [] else [int("member_id")] end)
             + (if $work != "" or $role != "" then [$work] + (if $role != "" then [$role] else [] end) else [] end)
             + (if $nm != "" then ["--name", $nm] else [] end) end
   elif $n == "formation_report" then ["formation-report.sh"] + (if int("formation_id") == null then [] else [int("formation_id")] end) + cflag
   elif $n == "formation_debrief" then ["formation-debrief.sh", (str("summary") | need("summary"))] + cflag
   elif $n == "formation_remove" then
      ["formation-remove.sh", (int("member_id") | need("member_id"))] + (if int("formation_id") == null then [] else [int("formation_id")] end)
   elif $n == "formation_idle_limit" then
      ["formation-idle-limit.sh"]
      + (if (.arguments.use_default // false) == true then ["default"]
         elif idle_minutes == null then []
         else [idle_minutes] end)
   elif $n == "formation_progress_limit" then
      ["formation-progress-limit.sh"]
      + (if (.arguments.use_default // false) == true then ["default"]
         elif progress_minutes == null then []
         else [progress_minutes] end)
   elif $n == "formation_waiting_limit" then
      ["formation-waiting-limit.sh"]
      + (if (.arguments.use_default // false) == true then ["default"]
         elif waiting_minutes == null then []
         else [waiting_minutes] end)
   elif $n == "formation_queue_add" then
      ["formation-queue.sh", "add", (str("description") | need("description"))]
      + (if (str("host") // "") != "" then ["--host", (str("host") | if IN("codex","claude-code") then . else error("host must be codex or claude-code") end)] else [] end)
   elif $n == "formation_queue_list" then ["formation-queue.sh", "list"]
   elif $n == "formation_queue_take" then ["formation-queue.sh", "take", (int("piece_id") | need("piece_id"))]
   # 34465 (DD-218): hold, resume and stop the helpers of this conversation; the lead holds a member.
   # None of the four is destructive (cmo-mmry 2026-11-29): a hold is lifted with one call, and on
   # Codex formation_stop_agents only holds and names the limit until the probe measures how Codex
   # stops sub-agents, so it ends nothing. A tool that really stops agents goes to cmo-mmry first.
   elif $n == "formation_hold" then ["formation-hold.sh", "hold"]
   elif $n == "formation_resume" then ["formation-hold.sh", "resume"]
   elif $n == "formation_stop_agents" then ["formation-hold.sh", "stop-agents"]
   elif $n == "formation_hold_member" then
      ["formation-hold.sh", "hold"] + (if (.arguments.lift // false) == true then ["lift"] else [] end)
      + [(int("member_id") | need("member_id"))]
   elif $n == "formation_queue_decline" then ["formation-queue.sh", "decline", (int("piece_id") | need("piece_id"))]
   elif $n == "formation_queue_withdraw" then ["formation-queue.sh", "withdraw", (int("piece_id") | need("piece_id"))]
   elif $n == "formation_queue_done" then ["formation-queue.sh", "done", (int("piece_id") | need("piece_id"))]
   # #34433: the same handler as /mmry:formation wait. The need goes as one argument; the handler cleans it
   # and the server counts it. A wait_id that is not a positive whole number keeps the existing refusal (A13, Codex).
   elif $n == "formation_wait" then ["formation-wait.sh", (str("need") | need("need"))]
   elif $n == "formation_wait_clear" then ["formation-wait.sh", "clear", (int("wait_id") | need("wait_id"))]
   elif $n == "formation_roster" then ["formation-roster.sh"] + cflag
   elif $n == "formation_status" then ["formation-status.sh"] + cflag
   elif $n == "formation_leave" then ["formation-leave.sh"]
   # #36031: a member'"'"'s areas, through formation-claim.sh, the handler /mmry:formation claim runs. An area
   # that begins with - would be read as one of the handler'"'"'s own switches (--list, --release), so it is
   # refused here before the handler runs.
   elif $n == "formation_claim" then
      (str("area") | need("area")) as $area
      | if ($area | startswith("-")) then error("Enter a repository path such as src/Billing. Paths here can'"'"'t start with a hyphen.") else . end
      | ["formation-claim.sh", $area] + (if (str("repository") // "") != "" then [str("repository")] else [] end)
   elif $n == "formation_release" then ["formation-claim.sh", "--release", (int("claim_id") | need("claim_id"))]
   elif $n == "formation_claims" then ["formation-claim.sh", "--list"]
   else error("unknown tool: \($n)") end) as $argv
| "MMRY_SID=\([$sid] | @sh); MMRY_WD=\([$wd] | @sh); MMRY_ARGV=(\($argv | @sh))"
'

_mcp_run_handler() {
    # Runs MMRY_ARGV with the conversation identity; sets MMRY_OUT and MMRY_RC.
    local script="${MMRY_ARGV[0]}"
    local -a rest=("${MMRY_ARGV[@]:1}")
    local dir="$PWD" payload=""
    if [[ -n "$MMRY_WD" && -d "$MMRY_WD" ]]; then
        dir="$MMRY_WD"
    fi
    if [[ "$script" == "session-start.sh" ]]; then
        # The reload is the session-start hook run by hand, and that script reads its hook payload
        # from stdin. It is given the payload Codex itself would give it, so it learns this
        # conversation's id instead of reporting an unreadable payload.
        payload="$("$JQ" -cn --arg s "$MMRY_SID" --arg c "$dir" \
            '{session_id:$s, hook_event_name:"SessionStart", source:"resume", cwd:$c}')"
    fi
    MMRY_OUT="$(
        cd "$dir" 2>/dev/null || cd "$PLUGIN_ROOT" || exit 1
        if [[ -n "$MMRY_SID" ]]; then
            export CODEX_SESSION_ID="$MMRY_SID" CODEX_THREAD_ID="$MMRY_SID"
        else
            unset CODEX_SESSION_ID CODEX_THREAD_ID
        fi
        unset CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID
        if [[ -n "$payload" ]]; then
            printf '%s\n' "$payload" | _mcp_timeout bash "${HANDLER_DIR}/${script}" ${rest[@]+"${rest[@]}"} 2>&1
        else
            _mcp_timeout bash "${HANDLER_DIR}/${script}" ${rest[@]+"${rest[@]}"} </dev/null 2>&1
        fi
    )"
    MMRY_RC=$?
}

# A handler that hangs must not hang the server, which serves every later call too. No `timeout`
# binary is assumed: macOS has none. The handler runs in the background and a watcher stops it.
_mcp_timeout() {
    local limit="$MMRY_MCP_HANDLER_TIMEOUT" pid watcher rc
    # <&0 is load-bearing. A background job's stdin defaults to /dev/null when job control is off,
    # and bash 3.2, the macOS bash, applies that even inside a pipeline, so the reload's hook
    # payload never reached session-start.sh there (macOS CI, 2026-10-10). Naming stdin keeps it.
    "$@" <&0 &
    pid=$!
    ( sleep "$limit" && kill "$pid" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
    watcher=$!
    wait "$pid"
    rc=$?
    kill "$watcher" 2>/dev/null || true
    wait "$watcher" 2>/dev/null || true
    return "$rc"
}

_mcp_tools_call() {
    local id="$1" params="$2" setup name
    name="$("$JQ" -r '.name // ""' <<< "$params" 2>/dev/null)"
    name="${name%$'\r'}"
    if ! setup="$("$JQ" -r --arg idle_range "$MMRY_MCP_IDLE_LIMIT_RANGE" --arg progress_range "$MMRY_MCP_PROGRESS_LIMIT_RANGE" --arg waiting_range "$MMRY_MCP_WAITING_LIMIT_RANGE" "$MMRY_MCP_ARGV_JQ" <<< "$params" 2>&1)"; then
        setup="${setup#jq: error (at <stdin>:*): }"
        setup="${setup%$'\r'}"
        if [[ "$setup" == unknown\ tool:* ]]; then
            _mcp_error "$id" -32602 "$setup"
        elif [[ "$setup" == "$MMRY_MCP_IDLE_LIMIT_RANGE" || "$setup" == "$MMRY_MCP_PROGRESS_LIMIT_RANGE" || "$setup" == "$MMRY_MCP_WAITING_LIMIT_RANGE" ]]; then
            # #34432, #34089, #36175: the approved sentence is the whole answer, with nothing in front of it.
            _mcp_tool_text "$id" "$setup" true
        else
            _mcp_tool_text "$id" "Nothing was done: ${setup}" true
        fi
        return 0
    fi
    MMRY_SID="" MMRY_WD=""
    MMRY_ARGV=()
    eval "$setup"
    # Which conversation this process serves, so the Formation delivery hook can tell whether that
    # conversation still has its tools (#32602). Once per conversation per process.
    mmry_ts_record_session "$MMRY_SID"
    if [[ "$name" == formation_*|| "$name" == memory_load ]] && [[ -z "$MMRY_SID" ]]; then
        # #31743: no script is offered here. The script would run in the sandbox and need Internet
        # access approval, which is the prompt this server exists to remove, and every Codex release
        # this was built against sends the conversation id on each call.
        _mcp_tool_text "$id" "Nothing was done: Codex did not say which conversation this call came from, and a Formation is joined by one conversation. Tell the person, and suggest updating Codex." true
        return 0
    fi
    _mcp_run_handler
    local out="$MMRY_OUT" rc="$MMRY_RC" is_error=false
    if [[ "$name" == memory_load ]]; then
        # The hook's answer is JSON for Codex; the assistant wants the sentence inside it.
        local ctx
        ctx="$("$JQ" -r '.hookSpecificOutput.additionalContext // empty' <<< "$out" 2>/dev/null || true)"
        [[ -n "$ctx" ]] && out="$ctx"
    fi
    if (( rc == 3 )) && [[ "$name" == memory_save ]]; then
        out="${out}"$'\n'"(Saved, but the memory it was meant to replace may still be active. Say so; do not claim it was replaced.)"
    elif (( rc != 0 )); then
        is_error=true
    fi
    [[ -n "$out" ]] || out="(no output, exit status ${rc})"
    _mcp_tool_text "$id" "$out" "$is_error"
}

_mcp_initialize() {
    local id="$1" params="$2" want version="" v
    want="$("$JQ" -r '.protocolVersion // ""' <<< "$params" 2>/dev/null)"
    want="${want%$'\r'}"
    for v in $MMRY_MCP_PROTOCOLS; do
        [[ -z "$version" ]] && version="$v"
        if [[ "$v" == "$want" ]]; then version="$v"; break; fi
    done
    _mcp_result "$id" "$("$JQ" -cn --arg pv "$version" --arg ver "$MMRY_MCP_VERSION" --arg ins "$MMRY_MCP_INSTRUCTIONS" \
        '{protocolVersion:$pv, capabilities:{tools:{listChanged:false}}, serverInfo:{name:"mmry", title:"MMRY AI", version:$ver}, instructions:$ins}')"
}

# ---------------------------------------------------------------------------------------------
# THE LOOP. One request in, one response out, in order. Notifications get no answer.
# ---------------------------------------------------------------------------------------------
_mcp_dispatch() {
    local line="$1" head method="" id="null" params="{}" has_id="false"
    # One jq process per message, its answer shell-quoted with @sh so eval sees only literals.
    # shellcheck disable=SC2016
    head="$("$JQ" -r 'if type == "object" then
            "method=\((.method // "") | tostring | @sh); has_id=\(has("id")); id=\((.id // null) | tojson | @sh); params=\((.params // {}) | tojson | @sh)"
        else "has_id=false" end' <<< "$line" 2>/dev/null)" && [[ -n "$head" ]] || {
        # jq may have failed rather than the line (#32349), and an error without the request's id is one
        # Codex cannot match to its call. Codex writes the id second, so it is read from there.
        local id_second='^\{"jsonrpc":"2\.0","id":([0-9]+|"[^"\\]*"),'
        [[ "${line:0:300}" =~ $id_second ]] && id="${BASH_REMATCH[1]}"
        _mcp_error "$id" -32700 "Parse error"
        return 0
    }
    eval "$head"
    if [[ "$has_id" != "true" ]]; then
        return 0
    fi
    case "$method" in
        initialize) _mcp_initialize "$id" "$params" ;;
        ping) _mcp_result "$id" '{}' ;;
        tools/list) _mcp_result "$id" "$("$JQ" -c '{tools: .}' <<< "$MMRY_MCP_TOOLS")" ;;
        tools/call) _mcp_tools_call "$id" "$params" ;;
        resources/list) _mcp_result "$id" '{"resources":[]}' ;;
        prompts/list) _mcp_result "$id" '{"prompts":[]}' ;;
        *) _mcp_error "$id" -32601 "Method not found: ${method}" ;;
    esac
}

# Running from here on, and no longer once this process ends, however the loop ends (#32602).
mmry_ts_record_running "$MMRY_MCP_VERSION"
trap 'mmry_ts_record_exit' EXIT

while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -n "${line//[[:space:]]/}" ]] || continue
    _mcp_dispatch "$line"
done
exit 0
