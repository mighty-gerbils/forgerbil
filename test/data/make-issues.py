#!/usr/bin/env python3
"""make-issues.py: labels, milestones, issues, comments, pull requests and reviews on the reference Forgejo (localhost:3017), in a new repository drew/talk.
Run once, on a reference that has no drew/talk. A second user, robin, takes part."""
import base64, json, subprocess, sys, tempfile, os, urllib.error, urllib.request
BASE = "http://localhost:3017/api/v1"; PASS = "reference-Pass1"
def call(who, method, path, body=None, ok=True):
    r = urllib.request.Request(BASE + path, method=method, data=None if body is None else json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "Authorization": "Basic " + base64.b64encode(f"{who}:{PASS}".encode()).decode()})
    try:
        with urllib.request.urlopen(r, timeout=30) as a: t = a.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        print(method, path, e.code, e.read()[:200]); 
        if ok: sys.exit(1)
R = "/repos/drew/talk"
drew = lambda m, p, b=None, **k: call("drew", m, R + p, b, **k)
robin = lambda m, p, b=None, **k: call("robin", m, R + p, b, **k)
call("drew", "POST", "/admin/users", {"username": "robin", "email": "robin@example.test", "password": PASS, "must_change_password": False, "full_name": "Robin <b>Reviewer</b>"}, ok=False)
call("drew", "POST", "/user/repos", {"name": "talk", "description": "Issues and pull requests", "auto_init": True, "default_branch": "main", "readme": "Default"})
drew("PUT", "/collaborators/robin", {"permission": "write"})
labels = {n: drew("POST", "/labels", {"name": n, "color": c, "description": d, "exclusive": x})["id"] for n, c, d, x in (
    ("bug", "#ee0701", "Something is wrong", False), ("idea :bulb:", "#84b6eb", "", False), ("kind/small", "#fbca04", "One <i>of</i> these", True), ("kind/large", "#0e8a16", "", True), ("dark", "#111111", "", False))}
m1 = drew("POST", "/milestones", {"title": "First release", "description": "What it *needs*", "due_on": "2027-03-01T00:00:00Z"})["id"]
m2 = drew("POST", "/milestones", {"title": "Long done"})["id"]; drew("PATCH", f"/milestones/{m2}", {"state": "closed"})
issue = lambda w, t, b="", **k: w("POST", "/issues", {"title": t, "body": b, **k})["number"]
say = lambda w, i, b: w("POST", f"/issues/{i}/comments", {"body": b})["id"]
a = issue(drew, "It breaks when `code` is in the title", "Steps:\n\n1. Open it\n2. See **this**\n\n- [ ] one\n- [x] two\n\n```\nplain <b>text</b>\n```\n", labels=[labels["bug"], labels["kind/small"]], milestone=m1, assignees=["drew", "robin"])
b = issue(robin, "An idea <script>alert(1)</script> & more", "")
c = issue(drew, "Closed long ago", "It was nothing.", labels=[labels["dark"]])
d = issue(robin, "Locked :lock:", "Too much was said.")
say(robin, a, "I see it too.\n\n> quoted\n\n<script>alert(1)</script><b onclick=x>bold</b>"); k = say(drew, a, "Thanks @robin, see #2 and http://example.test/x")
drew("PATCH", f"/issues/comments/{k}", {"body": "Thanks @robin, see #2 and http://example.test/x (edited)"})
drew("PATCH", f"/issues/{b}", {"title": "An idea <script>alert(2)</script> & more"})
drew("POST", f"/issues/{b}/labels", {"labels": [labels["idea :bulb:"], labels["kind/large"]]}); drew("DELETE", f"/issues/{b}/labels/{labels['kind/large']}")
drew("PATCH", f"/issues/{b}", {"milestone": m1}); drew("PATCH", f"/issues/{b}", {"milestone": m2}); drew("PATCH", f"/issues/{b}", {"milestone": 0})
drew("PATCH", f"/issues/{b}", {"assignees": ["robin"]}); drew("PATCH", f"/issues/{b}", {"assignees": []}); drew("PATCH", f"/issues/{b}", {"due_date": "2027-02-02T00:00:00Z"})
say(robin, c, "Closing this."); drew("PATCH", f"/issues/{c}", {"state": "closed"}); drew("PATCH", f"/issues/{c}", {"state": "open"}); robin("PATCH", f"/issues/{c}", {"state": "closed"})
for w, r in ((drew, "+1"), (robin, "+1"), (robin, "heart")): w("POST", f"/issues/{a}/reactions", {"content": r}); w("POST", f"/issues/comments/{k}/reactions", {"content": r})
drew("POST", f"/issues/{a}/dependencies", {"owner": "drew", "repo": "talk", "index": d}, ok=False)
for i in range(1, 26): issue(drew, f"Number {i} of many", f"Text {i}", labels=[labels["bug"]] if i % 3 == 0 else [])
# the branches of the pull requests
t = tempfile.mkdtemp(dir=os.path.expanduser("~/.cache/forgerbil-scratch"), prefix="talk-")
env = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0", **{f"GIT_{x}_{y}": v for x in ("AUTHOR", "COMMITTER") for y, v in (("NAME", "Drew"), ("EMAIL", "drew@example.test"), ("DATE", "2026-12-01T12:00:00Z"))}}
git = lambda *x: subprocess.run(["git", "-C", t, *x], check=True, env=env, stdout=subprocess.DEVNULL)
def put(name, text): open(os.path.join(t, name), "w").write(text)
git("clone", "-q", f"http://drew:{PASS}@localhost:3017/drew/talk.git", ".")
put("poem.txt", "".join(f"Line {i}\n" for i in range(1, 41))); git("add", "."); git("commit", "-qm", "A poem"); git("push", "-q", "origin", "main")
def branch(name, *commits):
    git("checkout", "-q", "-b", name, "main")
    for title, f, change in commits:
        p = os.path.join(t, f); put(f, change(open(p).read() if os.path.exists(p) else "")); git("add", "."); git("commit", "-qm", title)
    git("push", "-q", "origin", name)
branch("clean", ("Better line 3", "poem.txt", lambda s: s.replace("Line 3\n", "Line three\n")), ("A new file\n\nWith more words.", "new.txt", lambda s: "one\ntwo\n"))
branch("clash", ("Another line 20", "poem.txt", lambda s: s.replace("Line 20\n", "Line twenty, theirs\n")))
branch("done", ("To be merged", "done.txt", lambda s: "done\n")); branch("squash", ("Part 1", "s.txt", lambda s: "1\n"), ("Part 2", "s.txt", lambda s: "1\n2\n")); branch("given-up", ("Never mind", "no.txt", lambda s: "no\n"))
git("checkout", "-q", "main"); put("poem.txt", open(os.path.join(t, "poem.txt")).read().replace("Line 20\n", "Line twenty, ours\n")); git("commit", "-qam", "Line 20 of main"); git("push", "-q", "origin", "main")
pull = lambda w, title, head, body="", **k: w("POST", "/pulls", {"title": title, "head": head, "base": "main", "body": body, **k})["number"]
p1 = pull(robin, "Better lines", "clean", f"Closes #{a}", labels=[labels["kind/small"]], milestone=m1); p2 = pull(drew, "WIP: a clash", "clash"); p3 = pull(drew, "Merge me", "done", "Please."); p4 = pull(drew, "Squash me", "squash"); p5 = pull(robin, "Given up", "given-up")
say(drew, p1, "Looks good so far.")
sha = drew("GET", f"/pulls/{p1}")["head"]["sha"]
drew("POST", f"/pulls/{p1}/requested_reviewers", {"reviewers": ["drew"]}, ok=False)
drew("POST", f"/pulls/{p1}/reviews", {"commit_id": sha, "event": "REQUEST_CHANGES", "body": "One thing.", "comments": [{"path": "poem.txt", "new_position": 3, "body": "Why *three*?"}, {"path": "new.txt", "new_position": 1, "body": "A new one"}]})
robin("POST", f"/pulls/{p2}/reviews", {"event": "APPROVED", "body": "Fine by me"}); robin("POST", f"/pulls/{p3}/reviews", {"event": "COMMENT", "body": "Just saying"})
import time
def merge(p, how):
    for _ in range(20):
        if drew("GET", f"/pulls/{p}")["mergeable"]: break
        time.sleep(0.5)
    drew("POST", f"/pulls/{p}/merge", {"Do": how, "delete_branch_after_merge": how == "squash"})
merge(p3, "merge"); merge(p4, "squash"); robin("PATCH", f"/pulls/{p5}", {"state": "closed"})
drew("PUT", f"/issues/{d}/lock", {"lock_reason": "Too heated"}, ok=False)
drew("POST", f"/issues/{a}/pin", ok=False)
subprocess.run(["rm", "-rf", t]); print("issues", a, b, c, d, "pulls", p1, p2, p3, p4, p5)
