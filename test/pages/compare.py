#!/usr/bin/env python3
"""compare.py [path…]: asks the reference Forgejo (3017) and the port (3018) for the same pages and shows each difference.
As a visitor, and signed in as the test user. Tags and text are compared one by one: only white space between them doesn't count."""
import concurrent.futures, difflib, http.cookiejar, re, sys, urllib.error, urllib.parse, urllib.request
from html.parser import HTMLParser
REF, OURS = "http://localhost:3017", "http://localhost:3018"
PAGES = ["/", "/user/login", "/drew/sample", "/drew/sample/src/branch/main", "/drew/sample/src/branch/feature", "/drew/sample/src/tag/v1.0", "/drew/secret", "/nobody", "/drew/nothing", "/drew/markdown/src/branch/main/many"]
MARKDOWN = [f"/drew/markdown/src/branch/main/{n}" for n in "01-basic 02-links 03-images 04-tasks 05-table 06-code 07-notes 08-html 09-math 10-alerts 11-escape 12-colour 13-unicode 14-front 20-xss-tags 21-xss-attrs 22-xss-svg 23-xss-parse 30-plain 31-txt".split()]

class Pieces(HTMLParser):
    def __init__(self): super().__init__(convert_charrefs=True); self.out = []
    def handle_starttag(self, tag, attrs):
        self.out.append("<" + tag + "".join(f' {k}="{" ".join((v or "").split())}"' for k, v in sorted(attrs)) + ">")
    def handle_endtag(self, tag): self.out.append(f"</{tag}>")
    def handle_data(self, data):
        data = " ".join(data.split())
        if data: self.out.append(data)

def opener(base, user=None):
    o = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
    if user: o.open(base + "/user/login", urllib.parse.urlencode({"user_name": user[0], "password": user[1]}).encode(), timeout=30).read()
    return o
def fetch(o, base, path):
    try: r = o.open(urllib.request.Request(base + path, headers={"Accept": "text/html"}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.headers.get("Content-Type"), r.read()
def pieces(kind, body):
    if "html" not in (kind or ""): return body.decode("utf8", "replace").splitlines()
    p = Pieces(); p.feed(body.decode("utf8", "replace")); p.close()
    return [re.sub(r"\b\d+ms\b", "Nms", re.sub(r"localhost:301[78]", "HOST", x)) for x in p.out]

def main():
    quiet = "-q" in sys.argv; paths = [a for a in sys.argv[1:] if a.startswith("/")] or (MARKDOWN if "-m" in sys.argv else PAGES)
    jobs = []
    for who, user in (("visitor", None), ("drew", ("drew", "reference-Pass1"))):
        if "-v" in sys.argv and user: continue
        a, b = opener(REF, user), opener(OURS, user)
        jobs += [(who, p, a, b) for p in paths]
    def one(job):
        who, p, a, b = job; x, y = fetch(a, REF, p), fetch(b, OURS, p)
        d = [l for l in difflib.unified_diff(pieces(x[1], x[2]), pieces(y[1], y[2]), "forgejo", "port", lineterm="", n=1)][2:]
        return who, p, x, y, d
    bad = 0
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for who, p, x, y, d in pool.map(one, jobs):
            lines = sum(1 for l in d if l[0] in "+-"); same = x[:2] == y[:2] and not d; bad += not same
            print(f"{'same' if same else 'DIFFERS'} {who} {p} {x[0]}/{y[0]} {lines} pieces" + ("" if x[1] == y[1] else f" type {x[1]} / {y[1]}"))
            if d and not quiet and x[0] == y[0]: print("\n".join("    " + l[:220] for l in d))
    print(f"{len(jobs) - bad} of {len(jobs)} the same"); sys.exit(bad > 0)
main()
