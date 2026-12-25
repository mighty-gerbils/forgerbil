# same.py NAME ONE OTHER: compares two dumps, without what may differ
import sys,re
name,a,b=sys.argv[1:]
def lines(f):
    out=[]
    for l in open(f):
        l=re.sub(r'( --)+\s*$','',l)  # pg_dump's, after the last row
        l=re.sub(r';( --)+\s*$',';',l); l=re.sub(r"\b1[789]\d{8}\b",'TIME',re.sub(r' +$','',l))
        l=re.sub(r"(b'(\\x|[^'])*'|'\\x[0-9a-f]{40,}'|b\"[^\"]*\")",'SEALED',l) if re.match(r'(webhook row|INSERT INTO public.webhook )',l) else l
        out.append(l.rstrip())
    return sorted(out)
x,y=lines(a),lines(b); from collections import Counter
p,q=Counter(x),Counter(y); d=[('Forgejo',l) for l in (p-q).elements()]+[('ours   ',l) for l in (q-p).elements()]
print('%s  %s: %d lines, %d differ'%('FAILED' if d or len(x)<200 else 'ok    ',name,len(x),len(d)))
for w,l in d[:20]: print('   ',w,l[:400])
