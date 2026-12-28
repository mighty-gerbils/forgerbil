#!/usr/bin/env python3
"""advisories.py: security flaws published for Forgejo and its relatives that nobody has held against our code yet. Before each release, and none may be left:
read each, look at our own code (not at a claim), repair what is missing with a test in test/pages/*-refusals.py, then add it to data/advisories.txt with `--seen ID …`.
Asks Gitea's advisories (GitHub), Forkejo's tracker and the CVE database; tells them nothing of us. Exit 1: there is something to look at."""
import json, os, re, sys, urllib.request
FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "advisories.txt")
def ask(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "advisories", "Accept": "application/json"}), timeout=60) as r: return json.loads(r.read()), r.headers.get("Link") or ""
def pages(url):
    while url:
        l, link = ask(url); yield from l
        url = (re.search(r'<([^>]+)>; rel="next"', link) or [None, None])[1]
def published():
    for a in pages("https://api.github.com/repos/go-gitea/gitea/security-advisories?per_page=100"): yield a["ghsa_id"], a["published_at"][:10], a["severity"], a["summary"]
    for i in pages("https://forkejo.org/api/v1/repos/forkejo/forkejo/issues?state=all&type=issues&limit=50"): yield f"forkejo#{i['number']}", i["created_at"][:10], "-", i["title"]
    for v in ask("https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=forgejo&resultsPerPage=2000")[0]["vulnerabilities"]:
        c = v["cve"]; yield c["id"], c["published"][:10], "-", next(d["value"] for d in c["descriptions"] if d["lang"] == "en")
seen = {l.split()[0] for l in open(FILE) if l.strip() and l[0] != ";"} if os.path.exists(FILE) else set()
if sys.argv[1:2] == ["--seen"]:
    with open(FILE, "a") as f: f.writelines(i + "\n" for i in sys.argv[2:] if i not in seen)
    sys.exit()
clean = lambda s: "".join(c if c.isprintable() else " " for c in s)
new = [x for x in published() if x[0] not in seen]
for x in sorted(new, key=lambda x: x[1]): print(*(clean(p)[:160] for p in x), sep="  ")
print(f"{len(seen)} looked at, {len(new)} new"); sys.exit(bool(new))
