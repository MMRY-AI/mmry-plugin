# Independent QA of the last fixes of #32349, plugin: each changed rule broken once.
import subprocess,re,sys
S='mmry/hooks-handlers/session-start.sh'; C='mmry/hooks-handlers/mmry-client.sh'; M='mmry/hooks-handlers/mcp-server.sh'
T=[('the old words',S,'MMRY AI loaded no memories at the start of this conversation. The user may still have some, older or about other work, so search before answering about anything earlier, and never say there are none without searching. If the user is new to MMRY AI, help them create','Welcome to MMRY AI. This is a fresh start, no memories yet. Help the user create'),
('search first is gone',S,' so search before answering about anything earlier, and never say there are none without searching.',' and that is all.'),
('may still have some is gone',S,' The user may still have some, older or about other work, so search',' Search'),
('a long dash again',S,'Keep it conversational, not a checklist.','Keep it conversational \u2014 not a checklist.'),
('the fault note is lost',S,'"additionalContext":"%sMMRY AI loaded no memories','"additionalContext":"%.0sMMRY AI loaded no memories'),
('the directive is lost',S,'let them know %s.%s"}%s}\'','let them know %s.%.0s"}%s}\''),
('the system message is lost',S,'let them know %s.%s"}%s}\'','let them know %s.%s"}%.0s}\''),
('an account whose Foundation is for other moments is told the same',S,' && ! "${MMRY_FND_ACCOUNT_FOUNDATION:-}" =~ ^[1-9] ]]',' ]]'),
('said whatever loaded',S,'if (( _mmry_fresh == 1 )); then','if true; then'),
('the command does not explain the lines','mmry/commands/search.md','Lines right under the count say how the request was','The request was'),
('the command does not say to use them','mmry/commands/search.md','read; use them in your answer.','read.'),
('the Mac fix taken out',C,"| LC_ALL=C tr '\\377' '\\000'","| tr '\\377' '\\000'"),
('long: the text is an argument again',M,'''    _mcp_json_v "$2"
    _mcp_answer "$1" "$MMRY_MCP_JSON" --argjson e "$3" \\
        '{jsonrpc:"2.0", id:$id, result:{content:[{type:"text", text:.}], isError:$e}}\'''','''    _mcp_answer "$1" null --arg t "$2" --argjson e "$3" \\
        '{jsonrpc:"2.0", id:$id, result:{content:[{type:"text", text:$t}], isError:$e}}\''''),
('long: silence when it cannot be built',M,'''    if (( rc != 0 )) || [[ -z "$line" ]]; then''','''    if false; then'''),
('long: a result is an argument again',M,'''    _mcp_answer "$1" "$2" '{jsonrpc:"2.0", id:$id, result:.}\'''','''    _mcp_answer "$1" null --argjson r "$2" '{jsonrpc:"2.0", id:$id, result:$r}\''''),
('long: a backslash is not escaped',M,'''        piece="${piece//\\\\/\\\\\\\\}"\n''',''),
('long: a CR is not escaped',M,'''        piece="${piece//$'\\r'/\\\\r}"\n''',''),
('long: control characters are dropped',M,'''/$hex}"''','''/}"'''),
('long: characters, not bytes',M,'''local LC_ALL=C text=''','''local text='''),
('long: the error has no id of its own',M,'''&& id="${BASH_REMATCH[1]}"''','''&& :'''),
('long: an empty answer of the reader is taken',M,''' 2>/dev/null)" && [[ -n "$head" ]] || {''',''' 2>/dev/null)" || {''')]
F=['handlers/codex-tools-first-output.bats','handlers/session-start.bats','handlers/foundation-31597-edges.bats','handlers/foundation-directive.bats','structural/search-wording-35664.bats']
import glob,os
F+=[os.path.relpath(p,'mmry/tests').replace('\\','/') for p in glob.glob('mmry/tests/handlers/*moment*.bats')]
ONLY=sys.argv[1:]
if ONLY==['long']: F=['handlers/mcp-server-long-answers.bats']
elif ONLY: F+=['handlers/session-start-macos.bats','handlers/session-start-reload.bats']
def run():
    o=subprocess.run(['./libs/bats-core/bin/bats','-j','4']+F,cwd='mmry/tests',capture_output=True,text=True).stdout
    return len(re.findall(r'^ok ',o,re.M)),re.findall(r'^not ok \d+ (.*)',o,re.M)
print('files:',F); g,b=run(); print('CLEAN',g,'ok',len(b),'not ok',b[:5],flush=True); clean=set(b); green=[]
for n,f,a,c in T:
    if ONLY and not any(o in n for o in ONLY): continue
    s=open(f,encoding='utf-8',newline='').read()
    if s.count(a)!=1: print('NOT APPLIED |',n,'|',s.count(a)); green.append(n); continue
    open(f,'w',encoding='utf-8',newline='').write(s.replace(a,c)); g,b=run(); open(f,'w',encoding='utf-8',newline='').write(s); b=[x for x in b if x not in clean]
    print('RED' if b else 'NOT RED','|',n,'|',g,'ok,',len(b),'new not ok |','; '.join(x[:90] for x in b[:3]),flush=True)
    if not b: green.append(n)
print('NOT RED OR NOT APPLIED:',green); sys.exit(g==0)
