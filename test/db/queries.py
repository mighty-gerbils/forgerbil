#!/usr/bin/env python3
"""queries.py [ROOT …]: every query that stands whole in the sources, translated as postgres.ss does and prepared by PostgreSQL; none is run.
After tools/pg.sh make. Queries put together of pieces aren't seen here: the tests that run on PostgreSQL find those."""
import re,sys,glob,os,subprocess
def psql(t): return subprocess.run(["podman","exec","-i","forgerbil-pg","psql","-U","gitea","-q","-At","gitea"],input=t,capture_output=True,text=True)
names={}
for l in psql("SELECT column_name || '|' || data_type FROM information_schema.columns WHERE table_schema = current_schema()").stdout.splitlines():
    a,b=l.split("|"); names.setdefault(a,set()).add(b)
booleans={a for a,b in names.items() if b=={"boolean"}}
def translate(q):
    n=1
    def boolean(rest):
        m=re.match(r"\s*(=|<>|!=)\s*([01])(?=[^0-9.]|$)",rest); return m
    pos=0; s=""
    while pos<len(q):
        x=re.match(r"""'[^']*'|"[^"]*"|\w+|.""",q[pos:],re.S)[0]; pos+=len(x); k=x.lower(); nxt=q[pos:].lstrip()
        if x=="?": s+=f"${n}"; n+=1; continue
        if k=="user": s+='"user"'; continue
        if k=="like": s+="ILIKE"; continue
        if k=="instr" and nxt[:1]=="(": s+="strpos"; continue
        if k in("max","min") and nxt[:1]=="(":
            d=0; two=False
            for c in nxt[1:]:
                if c=="(": d+=1
                elif c==")":
                    if d==0: break
                    d-=1
                elif c=="," and d==0: two=True; break
            s+=({"max":"greatest","min":"least"}[k] if two else x); continue
        s+=x
        if (k if x[0]!='"' else x[1:-1]) in booleans:
            m=boolean(q[pos:])
            if m: s+=f" {m[1]} "+("true" if m[2]=="1" else "false"); pos+=m.end()
    return s
failed=0
own=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","..","data","own-postgres.sql")).read()   # our own tables: Forgejo's database hasn't got them
OWN="".join(l.replace("CREATE TABLE","CREATE TEMP TABLE",1)+";\n" for l in own.splitlines() if l.startswith("CREATE TABLE"))
for root in sys.argv[1:] or [os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','..')]:
    todo=[]
    for f in sorted(glob.glob(root+"/src/server/*.ss")):
        t=open(f).read()
        for m in re.finditer(r'"((?:SELECT|UPDATE|INSERT|DELETE)\b(?:[^"\\]|\\.)*)"(.)',t):
            if m[2] not in " )\n]": continue
            if re.search(r'(?m)^\s*;[^\n]*$',t[t.rfind(chr(10),0,m.start())+1:m.start()]): continue
            whole=bool(re.search(r'\((?:row|rows|value|run!|total|count\*?)\s+$',t[max(0,m.start()-12):m.start()]))
            if whole: todo.append((f"{os.path.basename(f)}:{t[:m.start()].count(chr(10))+1}",m[1].replace('\\"','"').replace("\\n","\n")))
    have=set(psql(OWN+"".join(f"PREPARE q{i} AS {translate(q)};\n" for i,(w,q) in enumerate(todo))+"SELECT name FROM pg_prepared_statements;").stdout.split())
    bad=[i for i in range(len(todo)) if f"q{i}" not in have]
    failed+=len(bad); print(os.path.basename(os.path.abspath(root)),len(todo),"queries,",len(bad),"refused")
    for i in bad: e=psql(OWN+f"PREPARE q AS {translate(todo[i][1])};").stderr; print(todo[i][0],e.splitlines()[0][:140] if e else "?","|",todo[i][1][:170])
sys.exit(1 if failed else 0)
