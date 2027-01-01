import subprocess,re,sys
H='mmry/hooks-handlers/'
S=H+'search-memories.sh'
T=[('explain is asked for',S,'"$SCOPE" "" explain; then','"$SCOPE"; then'),
('an array prints as it did',S,'then (.memories // []) else . end','then (.memories // []) else [] end'),
('the notes print',S,'then .notes[] | line | select(. != "") else empty','then empty else empty'),
('a control character cannot break a line',S,'gsub("[[:cntrl:][:space:]]+"; " ")','gsub("  +"; " ")'),
('a blank name is no name',S,'if $who == "" then by else','if false then by else'),
('the assistant is said with the person',S,'" with \\($with)"','""'),
('a date that is not one is left out',S,'type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}")','type == "string"'),
('no name: the assistant as before',S,'if $who == "" then by else','if $who == "" then "" else'),
('the sentence for the assistant',H+'mcp-server.sh',''' Pass the request in the user'"'"'s own words, with any person, time or kind of memory they name.''','')]
def run(files):
    o=subprocess.run(['./libs/bats-core/bin/bats']+files,cwd='mmry/tests',capture_output=True,text=True).stdout
    return len(re.findall(r'^ok ',o,re.M)),re.findall(r'^not ok \d+ (.*)',o,re.M),o
F=['handlers/search-who-when-32349.bats']
g,b,o=run(F); print('CLEAN',g,'ok',len(b),'not ok'); print(o if b else '')
bad=bool(b) or g==0
for n,f,a,c in T:
    s=open(f,encoding='utf-8').read(); assert s.count(a)==1,(n,s.count(a))
    open(f,'w',encoding='utf-8').write(s.replace(a,c)); g,b,o=run(F); open(f,'w',encoding='utf-8').write(s)
    print('RED' if b else 'NOT RED','|',n,'|',g,'ok,',len(b),'not ok |','; '.join(x[:90] for x in b)); bad|=not b
sys.exit(bad)
