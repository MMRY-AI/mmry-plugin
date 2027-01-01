#!/usr/bin/env bats
# Independent QA of the last fixes of #32349: the start of a conversation, this plugin beside the one before (QA_OLD), whole output by whole output.
load '../helpers/test-helper'
load '../helpers/mock-config'
load '../helpers/foundation-set'

setup() {
    setup_mock_curl
    create_test_config "http://localhost:5291" "test-api-key" "apikey" >/dev/null
    export MMRY_NO_SELF_UPDATE=1 MMRY_HOOK_READ_TIMEOUT=2
    unset CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID MMRY_HOST CODEX_HOME CODEX_SESSION_ID CODEX_THREAD_ID || true
    SEEN=0
}

# The words, typed from words-cleared-3.md by me.
NEW='MMRY AI loaded no memories at the start of this conversation. The user may still have some, older or about other work, so search before answering about anything earlier, and never say there are none without searching. If the user is new to MMRY AI, help them create their first Foundation memories through natural conversation. Ask them to tell you about themselves'

_world() {
    rm -f "$TEST_TMPDIR/mock-moments.json"; unset MOCK_FOUNDATION_DIRECTIVE_TEXT MOCK_CURL_RESPONSE MOCK_CURL_HTTP_CODE || true
    case "$1" in
        empty*) printf '[]' > "$TEST_TMPDIR/mock-moments.json" ;;
        full*) jq -n '[range(1;23) | {id: ., memoryTier: (if . < 4 then "Foundation" else "Strategic" end), scope: "global", category: "Fact", topic: "T\(.)", content: "C\(.)", moments: ["conversation-start","every-message","reload","before-shortening"]}]' > "$TEST_TMPDIR/mock-moments.json" ;;
        others*) jq -n '[{id: 1, memoryTier: "Foundation", scope: "global", category: "Fact", topic: "T", content: "C", moments: ["before-shortening"]}]' > "$TEST_TMPDIR/mock-moments.json" ;;
        down*) export MOCK_CURL_HTTP_CODE=500 MOCK_CURL_RESPONSE='{"error":"x"}' ;;
        unpaid*) export MOCK_CURL_HTTP_CODE=402 MOCK_CURL_RESPONSE='{"error":"x"}' ;;
    esac
    [[ "$1" != *-directive* ]] || export MOCK_FOUNDATION_DIRECTIVE_TEXT='Say "MMRY" first. A back\slash stays.'
}

# one root, one host, one world: the raw output, then what the status says after it, from a clean folder
_one() {
    local root="$1" host="$2" world="$3" out="$4" payload
    find "$TEST_TMPDIR" -maxdepth 1 \( -name '.mmry*' -o -name 'mmry-*' \) ! -name 'mmry-config.json' -exec rm -rf {} +
    payload='{"session_id":"qa-ss-1","hook_event_name":"SessionStart","source":"startup","cwd":"'"$TEST_TMPDIR"'"}'
    [[ "$world" != *-compact* ]] || payload="${payload/startup/compact}"
    [[ "$world" != *-fault* ]] || payload='not json at all'
    local e=(env CLAUDE_PLUGIN_ROOT="$root" PLUGIN_ROOT="$root"); [[ "$host" != codex ]] || { mkdir -p "$TEST_TMPDIR/cx"; cp "$MMRY_CONFIG_FILE" "$TEST_TMPDIR/cx/mmry-config.json"; e+=(MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/cx"); }
    if [[ "$world" == *-reload* ]]; then CLAUDE_CODE_SESSION_ID=qa-ss-1 "${e[@]}" bash "$root/hooks-handlers/session-start.sh" --reload </dev/null > "$out" 2>/dev/null
    else printf '%s' "$payload" | "${e[@]}" bash "$root/hooks-handlers/session-start.sh" > "$out" 2>/dev/null; fi
    "${e[@]}" CLAUDE_CODE_SESSION_ID=qa-ss-1 bash "$root/hooks-handlers/foundation-status.sh" > "$out.status" 2>&1 || true
    sed -e "s#$root#ROOT#g" -e 's/[0-9][0-9]*:[0-9][0-9]*:*[0-9]*/CLOCK/g' -e 's/[0-9]* seconds* ago/AGO/g' "$out.status" > "$out.status2"
}

_both() {
    local host="$1" world="$2" o="$TEST_TMPDIR/out-old" n="$TEST_TMPDIR/out-new"
    _world "$world"; _one "$QA_OLD" "$host" "$world" "$o"; _one "$PLUGIN_ROOT" "$host" "$world" "$n"
    python3 -I - "$o" "$n" "$host" "$world" "$NEW" <<'P' || return 1
import json,sys
o,n,host,world,new=sys.argv[1:6]
a,b=[open(p,'rb').read().decode('utf-8') for p in (o,n)]
x,y=json.loads(a),json.loads(b)
old='Welcome to MMRY AI. This is a fresh start \u2014 no memories yet. Help the user create their first Foundation memories through natural conversation. Ask them to tell you about themselves'
if world.startswith('empty'):
    c=y['hookSpecificOutput']['additionalContext']
    assert a.count(old)==1, ('the commit before does not say it', a[:300])
    want=a.replace(old,new).replace('Keep it conversational \u2014 not a checklist.','Keep it conversational, not a checklist.')
    assert b==want, (world,host,b[:900])
    assert c.count(new)==1 and all(w not in b.lower() for w in ('fresh start','no memories yet','welcome')), c
    assert '\u2014' not in c and '\u2013' not in c
    if 'fault' not in world: assert c.startswith(new)
    else: assert not c.startswith(new), 'no fault note to keep'
    if 'directive' in world: assert c.endswith('Say "MMRY" first. A back\\slash stays.'), c[-200:]
    assert ('mmry_plugin memory_save' in c)==(host=='codex') and ('save-memory.sh' in c)==(host!='codex')
else:
    assert a==b, (world,host,a[:400],b[:400])
    assert new[:40] not in b
    if world.startswith('full'): assert 'loaded 22 memories' in b or 'loaded' in b, b[:200]
print('# %-24s %-6s valid JSON, %4d characters, %s; system message %s' % (world,host,len(b),'only the cleared words differ' if world.startswith('empty') else 'byte for byte the same','kept' if x.get('systemMessage')==y.get('systemMessage')!=None else 'none'))
P
    cmp "$o.status2" "$n.status2" || { diff "$o.status2" "$n.status2" | head -5; return 1; }
    [[ -s "$n.status2" ]] || { echo "the status said nothing"; return 1; }
    SEEN=$((SEEN + 1))
}

@test "QA the start, old beside new, Claude Code" {
    local w; for w in empty empty-directive empty-fault empty-fault-directive empty-compact empty-reload-directive full full-directive full-fault others others-directive down unpaid; do _both claude "$w" >&3 || { echo "FAILED at $w"; return 1; }; done; [ "$SEEN" = 13 ]
}
@test "QA the start, old beside new, Codex" {
    local w; for w in empty empty-directive empty-fault empty-compact full full-directive others down unpaid; do _both codex "$w" >&3 || { echo "FAILED at $w"; return 1; }; done; [ "$SEEN" = 9 ]
}
