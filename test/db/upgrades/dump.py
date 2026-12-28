# dump.py sqlite FILE | pg NAME: the tables and rows, one line each, so that two databases can be compared
import sys,sqlite3,subprocess,re
if sys.argv[1]=='sqlite':
    c=sqlite3.connect('file:%s?mode=ro'%sys.argv[2],uri=True); c.text_factory=lambda b:b.decode('utf8','replace')
    for (t,) in sorted(c.execute("select name from sqlite_master where type='table'")):
        if t.startswith(('sqlite_','forgerbil_')): continue   # ours: Forgejo has none
        for r in c.execute(f'PRAGMA table_info("{t}")'): print(t,'column',*r[1:])
        for r in sorted(c.execute(f'PRAGMA foreign_key_list("{t}")').fetchall(),key=str): print(t,'refers',*r[2:])
        for r in sorted(c.execute(f'PRAGMA index_list("{t}")').fetchall(),key=lambda r:r[1]): print(t,'index',r[1],r[2],*[x[2] for x in c.execute(f'PRAGMA index_info("{r[1]}")')])
        for r in sorted(map(repr,c.execute(f'select * from "{t}"'))): print(t,'row',r)
else:
    o=subprocess.run(['podman','exec','forgerbil-oldpg','pg_dump','-U','gitea','--inserts','--column-inserts',sys.argv[2]],capture_output=True,text=True).stdout
    print('\n'.join(sorted(l for l in re.sub(r'\n[ \t]+',' ',o).split('\n') if l and not l.startswith('--') and 'restrict' not in l and 'forgerbil_' not in l)))
