# Independent QA: _mcp_json_v of the head, given random texts through bash; its JSON read back by python must be the text itself.
import random,subprocess,json,os,sys,re
root=sys.argv[1]; r=random.Random(32349); os.makedirs('fz',exist_ok=True)
s=open(root+'/mmry/hooks-handlers/mcp-server.sh',encoding='utf-8').read(); m=re.search(r'^_mcp_json_v\(\) \{.*?^\}\n',s,re.S|re.M); assert m
open('fz/f.sh','w',encoding='utf-8',newline='\n').write(m[0]+'''for i in $(seq 1 "$1"); do IFS= read -r -d '' t < "fz/$i.in"; _mcp_json_v "$t"; printf '%s' "$MMRY_MCP_JSON" > "fz/$i.out"; done\n''')
bits=['\\','"','\n','\r','\r\n','\t','&','\\&','\\n','%s','$(x)','`','\x01','\x08','\x0c','\x1a','\x1b','\x1f','\x7f','é','あ','😀','\u2028','\\u0041','*','[',']','?','~','!',"'",'/',' ','a','0','\ufeff','\ue000']
texts=['','"','\\','\\'*5001,'"'*4097,'\n'*3]+[''.join(chr(c) for c in range(1,32))*300]
for n in range(300): texts.append(''.join(r.choice(bits)*r.choice([1,1,1,2,40]) for _ in range(r.choice([3,30,300,3000]))))
for p in range(4): texts.append('x'*(4094+p)+'😀é"\\'*2000)
for i,t in enumerate(texts,1): open(f'fz/{i}.in','wb').write(t.encode()+b'\0')
subprocess.run([next((b for b in ['C:/Program Files/Git/bin/bash.exe'] if os.path.exists(b)),'bash'),'fz/f.sh',str(len(texts))],check=True,env=dict(os.environ,**({'LC_ALL':sys.argv[2]} if len(sys.argv)>2 else {})))
bad=0
for i,t in enumerate(texts,1):
    o=open(f'fz/{i}.out','rb').read()
    try: ok=json.loads(o.decode())==t and b'\n' not in o
    except Exception as e: ok=False
    if not ok: bad+=1; print('WRONG',i,repr(t[:60]),o[:80])
lie=json.loads(open('fz/10.out','rb').read().decode())+'x'
import time
for name,t in (('plain',('word '*20)*1500),('a control character in every 100',('word '*19+'word\x1b')*1500)):
    open('fz/1.in','wb').write(t.encode()+b'\0'); a=time.time()
    subprocess.run([next((b for b in ['C:/Program Files/Git/bin/bash.exe'] if os.path.exists(b)),'bash'),'fz/f.sh','1'],check=True,env=dict(os.environ,**({'LC_ALL':sys.argv[2]} if len(sys.argv)>2 else {})))
    print('TIME',len(t),'characters,',name,round(time.time()-a,1),'s, right',json.loads(open('fz/1.out','rb').read().decode())==t)
print(len(texts),'texts,',sum(len(t) for t in texts),'characters, wrong',bad,'| control, a changed text seen:',lie!=texts[9]); sys.exit(bad>0)
