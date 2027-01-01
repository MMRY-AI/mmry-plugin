# Independent QA: the count of memories in session-start.sh, new beside old beside the truth. Usage: count.py <new root> <old root>
import random,subprocess,sys,os,re,json,time
r=random.Random(13); os.makedirs('cz',exist_ok=True); bash=next((b for b in ['C:/Program Files/Git/bin/bash.exe'] if os.path.exists(b)),'bash'); K='"memoryTier":'
def fn(root):
    s=open(root+'/mmry/hooks-handlers/session-start.sh',encoding='utf-8').read(); m=re.search(r'^    _mmry_count_tier\(\) \{.*?(?:; \}\n|^    \}\n)',s,re.S|re.M); assert m; return m[0]
for n,root in (('new',sys.argv[1]),('old',sys.argv[2])):
    open(f'cz/{n}.sh','w',encoding='utf-8',newline='\n').write(fn(root)+'''while read -r f; do IFS= read -r -d '' MMRY_RESPONSE < "$f"; count=x; _mmry_count_tier; echo "$f $count"; done < "$1"\n''')
T=[]
for at in range(4070,4125): T.append('x'*at+K+'y'*50+K)                      # every place across the first edge
for at in range(8165,8215): T.append('é'*(at//2)+'x'*(at%2)+K+'"Operational"}]')  # the second edge, two bytes a letter
T+=['[]','','['+K*3+']',K*2000,(K[:-1]+'x')*900,'"memoryTier" : 1'*400,K[:12]*700]
def mem(i,c): return dict(id=i,memoryTier=r.choice(['Operational','Foundation']),scope='s',topic='t',content=c)
bits=['word ','é','あ','😀','"memoryTier":','\\','"','\n','x'*97,'{"memoryTier":1}']
for _ in range(120): T.append(json.dumps([mem(i,''.join(r.choice(bits) for _ in range(r.choice([1,30,400])))) for i in range(r.choice([0,1,2,50]))],ensure_ascii=r.random()<.5,separators=(',',':')))
fs=[]
for i,t in enumerate(T): open(f'cz/{i}.in','wb').write(t.encode()+b'\0'); fs.append(f'cz/{i}.in')
def run(n,files,limit=900):
    open('cz/list','w',newline='\n').write('\n'.join(files)+'\n'); a=time.time()
    o=subprocess.run([bash,f'cz/{n}.sh','cz/list'],capture_output=True,text=True,timeout=limit); return dict(l.rsplit(' ',1) for l in o.stdout.splitlines()),time.time()-a,o.stderr[:300]
new,tn,e=run('new',fs); print('stderr new',repr(e)); wrong=[i for i,t in enumerate(T) if new.get(f'cz/{i}.in')!=str(t.count(K))]
ok=T[:110]; small=[f for f,t in zip(fs,T) if len(t)<30000]; old,to,e=run('old',small); diff=[f for f in small if old.get(f)!=new.get(f)]
print(f'COUNT {len(T)} answers, {sum(t.count(K) for t in T)} keys in them, new wrong {len(wrong)} {wrong[:5]}; old beside new on {len(small)}: different {len(diff)}')
half=open('cz/new.sh').read().replace(':4108}',':4096}'); open('cz/lie.sh','w',newline='\n').write(half); lie,_,_=run('lie',fs); print('CONTROL pieces without the 12 bytes, seen in',sum(lie.get(f'cz/{i}.in')!=str(t.count(K)) for i,t in enumerate(T)),'answers')
for kb in (150,1500,6000):
    t=json.dumps([mem(i,'plain words in a memory '*40) for i in range(kb)],separators=(',',':')); open('cz/big.in','wb').write(t.encode()+b'\0'); a,s,_=run('new',['cz/big.in']); print('TIME',len(t),'bytes, new',round(s,1),'s, right',a.get('cz/big.in')==str(t.count(K)),end='')
    try: b,s,_=run('old',['cz/big.in'],60); print('; old',round(s,1),'s')
    except subprocess.TimeoutExpired: print('; old over 60 s')
sys.exit(bool(wrong or diff))
