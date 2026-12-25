import sys,json,urllib.request,urllib.error,base64
U='http://localhost:%s'%sys.argv[1]
def c(m,p,b=None,u='drew',raw=None):
    r=urllib.request.Request(U+'/api'+p if not p.startswith('/api') else U+p, raw if raw is not None else json.dumps(b).encode() if b is not None else None, {'Authorization':'Basic '+base64.b64encode((u+':reference-Pass1').encode()).decode(),'Content-Type':'application/json'}, method=m)
    try: a=urllib.request.urlopen(r,timeout=60); t=a.read(); 
    except urllib.error.HTTPError as e: print(m,p,e.code,e.read()[:200]); return None
    try: return json.loads(t)
    except Exception: return t
c('POST','/v1/orgs',{'username':'guild'}); 
for n in ('one','two'): c('POST','/v1/user/repos',{'name':n,'auto_init':True})
c('POST','/v1/orgs/guild/repos',{'name':'tools','auto_init':True,'private':True})
for u in ('robin','kim'): c('PUT','/v1/repos/drew/one/subscription',{},u)
c('DELETE','/v1/repos/drew/one/subscription',None,'kim')
for i in range(5): c('POST','/v1/repos/drew/one/issues',{'title':'issue %d'%i,'body':'text'})
c('POST','/v1/repos/drew/one/issues/1/comments',{'body':'a remark'},'robin')
c('POST','/v1/users/drew/tokens',{'name':'t','scopes':['read:repository']}); c('POST','/v1/users/robin/tokens',{'name':'all','scopes':['all']},'robin')
c('POST','/v1/repos/migrate',{'clone_addr':'http://localhost:3000/drew/one.git','repo_name':'glass','mirror':True,'auth_username':'drew','auth_password':'reference-Pass1'})
c('POST','/v1/repos/drew/one/hooks',{'type':'forgejo','config':{'url':'http://127.0.0.1:9/','content_type':'json'},'events':['push'],'authorization_header':'Bearer something secret'}); c('POST','/v1/repos/drew/two/hooks',{'type':'forgejo','config':{'url':'http://127.0.0.1:9/','content_type':'json'},'events':['push']})
c('GET','/v1/admin/runners/registration-token'); c('GET','/v1/repos/drew/one/actions/runners/registration-token'); c('GET','/v1/orgs/guild/actions/runners/registration-token')
for v in ('1','2'): c('PUT','/packages/drew/generic/box/%s/a.bin'%v,raw=b'x'*100*int(v)); c('PUT','/packages/drew/generic/box/%s/b.bin'%v,raw=b'y'*7)
urllib.request.urlopen(urllib.request.Request(U+'/api/packages/drew/generic/box/1/a.bin',headers={'Authorization':'Basic '+base64.b64encode(b'drew:reference-Pass1').decode()})).read()
c('POST','/v1/repos/drew/one/contents/.forgejo/workflows/a.yml',{'message':'work','content':base64.b64encode(b'on:\n  push:\n  schedule:\n    - cron: "5 4 * * *"\n    - cron: "7 4 * * 1"\njobs:\n  a:\n    runs-on: docker\n    steps:\n      - run: echo hi\n').decode()})
