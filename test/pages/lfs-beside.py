#!/usr/bin/env python3
"""lfs-beside.py [modules | image]: a repository is deleted while another one takes in the same LFS file: whoever was told "you have it" has it, and no file stays
that nobody has. Forty times, the two a little earlier or later. Alone: it starts the port (3018). A minute."""
import hashlib, os, sys, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
MT = "application/vnd.git-lfs+json"; sha = lambda b: hashlib.sha256(b).hexdigest(); start("[server]\nLFS_START_SERVER = true\n")
def ask(method, repo, path, body=None):
    try: r = urllib.request.urlopen(urllib.request.Request(f"{B}/drew/{repo}.git/info/lfs/{path}", body, {"Accept": MT, "Content-Type": MT, "Authorization": "Basic " + b64(f"drew:{w.PASS}")}, method=method), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read()
def batch(repo, b): return ask("POST", repo, "objects/batch", json.dumps({"operation": "upload", "objects": [{"oid": sha(b), "size": len(b)}]}).encode())
def take(repo, b):                           # as git-lfs does: asks first, sends only when it has to
    s, t = batch(repo, b); o = json.loads(t)["objects"][0] if s == 200 else {}
    return s if s != 200 or "error" in o else ask("PUT", repo, f"objects/{sha(b)}/{len(b)}", b)[0] if o.get("actions") else 200
store = lambda: {l.replace("/", "")[1:] for l in sh("find . -type f -not -path './tmp/*'", "data/lfs").split()}
for i in range(40):
    b = os.urandom(20000) * 5; old, new = f"goes-{i}", f"stays-{i}"
    is_("two repositories", [201, 201], [api("all", "POST", "user/repos", {"name": n}) for n in (old, new)]); is_("the first has it", 200, take(old, b)); said = {}
    def do(name, wait, f): time.sleep(wait); said[name] = f()
    ts = [threading.Thread(target=do, args=a) for a in (("delete", max(0, i - 20) * .004, lambda: api("all", "DELETE", f"repos/drew/{old}")), ("take", max(0, 20 - i) * .004, lambda: take(new, b)))]
    [t.start() for t in ts]; [t.join() for t in ts]
    is_(f"{i}: both went well", {"delete": 204, "take": 200}, said); is_(f"{i}: the second has it", (200, True), (lambda r: (r[0], r[1] == b))(ask("GET", new, f"objects/{sha(b)}"))); is_(f"{i}: the first is gone", 404, ask("GET", old, f"objects/{sha(b)}")[0])
is_("each file has a row, each row a file", store(), set(db("SELECT DISTINCT oid FROM lfs_meta_object").split()))
# the last one that has it goes: so does the file
last = os.urandom(3000); api("all", "POST", "user/repos", {"name": "last"}); is_("taken", 200, take("last", last)); is_("there", True, sha(last) in store()); is_("deleted", 204, api("all", "DELETE", "repos/drew/last")); is_("gone", False, sha(last) in store())
done()
