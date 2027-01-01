# Independent QA of #32349: each new plugin rule broken once at dcbdab2, my own list.
import subprocess,re,sys
H='mmry/hooks-handlers/'; S=H+'search-memories.sh'
T=[('the client does not send explain',H+'mmry-client.sh','query+="&explain=true"','query+=""'),
('explain is always sent, by every caller',H+'mmry-client.sh','[[ "${4:-}" == "explain" ]] && query+','true && query+'),
('the object is not understood',S,'then (.memories // []) else . end','then [] else . end'),
('no memories at all stops it',S,'(.memories // [])','.memories'),
('only the first note',S,'then .notes[] |','then .notes[0:1][] |'),
('a note of no text stops it or prints',S,'def line: if type == "string" then','def line: if true then'),
('a blank note prints',S,'| line | select(. != "") else','| line else'),
('white space at the ends stays',S,'| gsub("^ +| +$"; "") else "" end;\n        \'','else "" end;\n        \''),
('line breaks in a name or note',S,'gsub("[[:cntrl:][:space:]]+"; " ")','.'),
('only line breaks, not escapes',S,'[[:cntrl:][:space:]]+','[\\n\\r\\t]+'),
('the notes before the count',S,'(memories | length),\n','"x", (memories | length),\n'),
('no name on the line',S,'\\(.topic)\\(saved)','\\(.topic)\\(by)'),
('no time on the line',S,' end) + $when end;',' end) end;'),
('the time without UTC',S,'\\(.[11:16]) UTC"','\\(.[11:16])"'),
('the assistant alone when there is a person',S,'if $who == "" then by else','if (.agentName | line) != "" then by else'),
('ids gone',S,'if $ids then "id \\(.id) | " else','if false then "" else'),
('the notes gone when nothing is found',S,'[[ "$head" == "$count" ]] ||','[[ "$head" == "$count" || "$count" == 0 ]] ||'),
('perspectives gone',S,'+ (mmry_perspective as $p','+ ("" as $p'),
('the command says nothing of it','mmry/commands/search.md','     Pass the request in the user\'s own words, with any person, time or kind of memory they name.\n',''),
('the skill says nothing of it','mmry/skills/memory-system/SKILL.md',' Pass the request in the user\'s own words, with any person, time or kind of memory they name.',''),
('the Codex skill says nothing of it','mmry/skills-codex/memory-system/SKILL.md','Pass the request in the user\'s own words, with any person, time or kind of memory they name.\n',''),
('the command does not explain the lines','mmry/commands/search.md','Lines right under the count say how the request was','The request was'),
('the version','mmry/.claude-plugin/plugin.json','"version": "2.28.0"','"version": "2.27.2"')]
F=['handlers/search-who-when-32349.bats','handlers/search-agent-name-32107.bats','handlers/search-memories.bats','structural/search-wording-35664.bats']
import glob,os
F+=[os.path.relpath(p,'mmry/tests').replace('\\','/') for p in glob.glob('mmry/tests/structural/*version*.bats')+glob.glob('mmry/tests/structural/*release*.bats')]
def run():
    o=subprocess.run(['./libs/bats-core/bin/bats']+F,cwd='mmry/tests',capture_output=True,text=True).stdout
    return len(re.findall(r'^ok ',o,re.M)),re.findall(r'^not ok \d+ (.*)',o,re.M),o
print('files:',F); g,b,o=run(); print('CLEAN',g,'ok',len(b),'not ok',b[:5]); clean=set(b); green=[]
for n,f,a,c in T:
    s=open(f,encoding='utf-8',newline='').read()
    if s.count(a)!=1: print('NOT APPLIED |',n,'|',s.count(a)); green.append(n); continue
    open(f,'w',encoding='utf-8',newline='').write(s.replace(a,c)); g,b,o=run(); open(f,'w',encoding='utf-8',newline='').write(s); b=[x for x in b if x not in clean]
    print('RED' if b else 'NOT RED','|',n,'|',g,'ok,',len(b),'new not ok |','; '.join(x[:80] for x in b[:3]),flush=True)
    if not b: green.append(n)
print('NOT RED OR NOT APPLIED:',green); sys.exit(g==0)
