#!/usr/bin/env python3
"""forges.py: other forges, for tests, inside a container's network: at 127.0.0.1:18101 one that answers as GitHub (Enterprise: /api/v3), at 18102 one that
answers as GitLab, at 18103 one that is up to no good, at 18104 a OneDev, at 18105 a Codebase, at 18106 a Pagure, at 18107 a Bitbucket Data Center. Their code comes by git's oldest way over HTTP: plain files. It ends when its standard input does."""
import base64, http.server, json, os, re, shutil, socketserver, subprocess, sys, tempfile, threading, time, urllib.parse
HUB, LAB, BAD, DEV, BASE, PAG, BUCKET = range(18101, 18108)
ROOT = tempfile.mkdtemp(prefix="forges-"); ENV = {**os.environ, "GIT_AUTHOR_NAME": "Octo", "GIT_AUTHOR_EMAIL": "octo@forge.test", "GIT_COMMITTER_NAME": "Octo", "GIT_COMMITTER_EMAIL": "octo@forge.test", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"}
work = ROOT + "/work"; bare = ROOT + "/cat.git"; clock = [1700000000]
def git(*a, d=work):
    clock[0] += 60; e = {**ENV, "GIT_AUTHOR_DATE": f"{clock[0]} +0000", "GIT_COMMITTER_DATE": f"{clock[0]} +0000"}
    return subprocess.run(["git", "-C", d, *a], env=e, check=True, capture_output=True, text=True).stdout.strip()
def commit(name, text, words): open(f"{work}/{name}", "w").write(text); git("add", "-A"); git("commit", "-q", "-m", words); return git("rev-parse", "HEAD")
os.mkdir(work); git("init", "-q", "-b", "main")
LINES = [f"line {i}\n" for i in range(1, 31)]
A = commit("read.me", "# Cat\n", "First"); B = commit("song.txt", "".join(LINES), "A song"); git("tag", "v1.0"); git("tag", "-a", "v0.9", "-m", "Older\n\nNotes", A); git("tag", "loose", A)
git("checkout", "-q", "-b", "feature"); F = commit("song.txt", "".join(LINES[:9] + ["line ten\n", "and a half\n"] + LINES[10:]), "Ten in words"); git("checkout", "-q", "main"); git("branch", "-q", "-D", "feature")
git("checkout", "-q", "-b", "done"); G = commit("more.txt", "more\n", "More"); git("checkout", "-q", "main"); git("merge", "-q", "--no-ff", "-m", "Merge done", "done"); M = git("rev-parse", "HEAD")
git("checkout", "-q", "-b", "idea"); I = commit("idea.txt", "idea\n", "An idea"); git("checkout", "-q", "main")
for n, c in ((3, F), (4, G), (5, I), (6, I), (7, F), (8, F)): git("update-ref", f"refs/pull/{n}/head", c)
for n, c in ((1, F), (2, G), (3, I)): git("update-ref", f"refs/merge-requests/{n}/head", c)
subprocess.run(["git", "clone", "-q", "--mirror", work, bare], env=ENV, check=True); git("update-server-info", d=bare); subprocess.run(["cp", "-r", bare, ROOT + "/cat.wiki.git"], check=True)
T = lambda n: f"2023-0{1 + n // 28}-{1 + n % 28:02}T10:00:00Z"
PICTURE = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

# ---- GitHub
who = lambda n: {"id": 100 + n, "login": ["ghost", "octocat", "hacker", "critic"][n], "type": "User"}
def label(n): return {"id": n, "name": ["bug", "nice to have", "odd"][n - 1] if n < 4 else f"label {n}", "color": ["d73a4a", "A2EEEF", "nocolour"][n - 1] if n < 4 else "ededed", "description": "Something is wrong" if n == 1 else None}
def stone(n): return {"id": n, "number": n, "title": f"Stone {n}", "description": "The **first**" if n == 1 else None, "state": "closed" if n == 2 else "open", "created_at": T(n), "updated_at": T(n + 1), "closed_at": T(n + 3) if n == 2 else None, "due_on": "2030-05-01T07:00:00Z" if n == 1 else None}
def issue(n, u, title, body, **k):
    kind = "pull" if k.get("pull_request") else "issues"; return {"id": 1000 + n, "number": n, "title": title, "body": body, "user": who(u), "state": "open", "labels": [], "milestone": None, "locked": False, "created_at": T(n), "updated_at": T(n + 20), "closed_at": None, "html_url": f"http://localhost:{HUB}/octo/cat/{kind}/{n}", "reactions": {"total_count": 0}, **k}
def side(ref, sha, owner="octo", repo=True): u = {"id": 9 if owner == "octo" else 102, "login": owner}; return {"label": f"{owner}:{ref}", "ref": ref, "sha": sha, "user": u, "repo": {"id": 1 if owner == "octo" else 2, "name": "cat", "full_name": f"{owner}/cat", "owner": u, "clone_url": f"http://localhost:{HUB}/{owner}/cat.git"} if repo else None}
def pull(n, u, title, head, base, **k): return {**issue(n, u, title, k.pop("body", None), pull_request={"url": f"http://localhost:{HUB}/api/v3/repos/octo/cat/pulls/{n}"}, **k), "head": head, "base": base, "draft": k.get("draft", False), "merged_at": k.get("merged_at"), "merge_commit_sha": k.get("merge_commit_sha"), "active_lock_reason": None}
ISSUES = [issue(1, 1, "It doesn't purr", "See #3 and @robin\r\n\r\n- [ ] one", state="closed", closed_at=T(9), labels=[label(1), label(2)], milestone=stone(1), reactions={"total_count": 2}), issue(2, 2, "<b>Shut</b> " + "long " * 70, None, locked=True, milestone=stone(2))]
PULLS = [pull(3, 2, "Ten in words", side("feature", F, "hacker"), side("main", B), labels=[label(1)], reactions={"total_count": 1}, body="Closes #1"), pull(4, 1, "More", side("done", G), side("main", B), state="closed", closed_at=T(12), merged_at=T(12), merge_commit_sha=M),
         pull(5, 3, "No", side("idea", I), side("main", M), state="closed", closed_at=T(13)), pull(6, 1, "An idea", side("idea", I), side("main", M), draft=True, milestone=stone(1)), pull(7, 2, "Gone", side("feature", F, "hacker", False), side("main", B))]
MANY = [issue(n, 3, f"One of many {n}", "x") for n in range(9, 118)]
def remark(n, u, r): return {"id": n, "user": who(u), "body": f"Remark {n}", "html_url": f"http://localhost:{HUB}/octo/cat/{r}", "issue_url": f"http://localhost:{HUB}/api/v3/repos/octo/cat/issues/{re.sub('[^0-9]', '', r)}", "created_at": T(n % 25), "updated_at": T(n % 25 + 1), "reactions": {"total_count": 1 if n == 21 else 0}}
REMARKS = [remark(21, 2, "issues/1"), remark(22, 1, "issues/1"), remark(23, 1, "pull/3"), remark(24, 3, "pull/4")]
HUNK = "@@ -7,7 +7,8 @@ line 6\n line 7\n line 8\n line 9\n-line 10\n+line ten"
LINE = {"id": 41, "pull_request_review_id": 31, "user": who(3), "body": "Why in words?", "path": "song.txt", "diff_hunk": HUNK, "position": 5, "line": 10, "side": "RIGHT", "commit_id": F, "created_at": T(14), "updated_at": T(15), "reactions": {"total_count": 0}}
OLD = {**LINE, "id": 42, "body": "This was **right**", "diff_hunk": "@@ -7,7 +7,8 @@ line 6\n line 7\n line 8", "position": 2, "line": 8, "user": who(1)}
REVIEWS = {3: [{"id": 31, "user": who(3), "body": "Hm", "state": "CHANGES_REQUESTED", "commit_id": F, "submitted_at": T(14)}, {"id": 32, "user": who(1), "body": "", "state": "APPROVED", "commit_id": F, "submitted_at": T(16)}, {"id": 33, "user": who(3), "body": "Said", "state": "COMMENTED", "commit_id": F, "submitted_at": T(17)}]}
def file(n, name, body): return {"id": n, "name": name, "size": len(body), "download_count": 7, "created_at": T(3), "updated_at": T(4), "browser_download_url": f"http://localhost:{HUB}/octo/cat/releases/download/v1.0/{name}"}
FILES = {51: b"some bytes\n", 52: b"others\0\xff"}
RELEASES = [{"id": 62, "tag_name": "v1.0", "target_commitish": "refs/heads/main", "name": "One", "body": "All *new*", "draft": False, "prerelease": False, "created_at": T(5), "published_at": T(6), "author": who(1), "assets": [file(51, "cat.txt", FILES[51]), file(52, "cat.bin", FILES[52])]},
            {"id": 61, "tag_name": "v0.9", "target_commitish": "main", "name": "", "body": None, "draft": False, "prerelease": True, "created_at": T(2), "published_at": T(2), "author": who(2), "assets": []}, {"id": 60, "tag_name": "untagged-1", "target_commitish": "main", "name": "To come", "body": "", "draft": True, "prerelease": False, "created_at": T(7), "published_at": None, "author": who(1), "assets": []}]
REACTIONS = {"issues/1": [("+1", 1), ("heart", 2)], "issues/3": [("rocket", 1)], "issues/comments/21": [("laugh", 3)]}
def hub(path, q, h):                         # => status, headers, answer
    if h.headers.get("Authorization") == "Bearer wrong": return 401, {}, {"message": "Bad credentials"}
    if path == "rate_limit": return 200, {}, {"resources": {"core": {"limit": 5000, "remaining": 4000, "reset": 4000000000}}}
    m = re.fullmatch(r"repos/octo/cat(?:/(.*))?", path)
    if not m: return 404, {}, {"message": "Not Found"}
    p = m[1] or ""; l = None
    if p == "": return 200, {}, {"id": 1, "name": "cat", "full_name": "octo/cat", "private": False, "description": "A cat, it purrs", "homepage": "https://cat.test/", "html_url": f"http://localhost:{HUB}/octo/cat", "clone_url": f"http://localhost:{HUB}/octo/cat.git", "default_branch": "main", "topics": ["cats", "purr"], "owner": who(1)}
    if m := re.fullmatch(r"releases/assets/(\d+)", p): return 302, {"Location": f"/files/{m[1]}"}, b""
    if m := re.fullmatch(r"(.*)/reactions", p): l = [{"id": i, "user": who(u), "content": c} for i, (c, u) in enumerate(REACTIONS.get(m[1], []), 1)]
    elif m := re.fullmatch(r"pulls/(\d+)/reviews", p): l = REVIEWS.get(int(m[1]), [])
    elif m := re.fullmatch(r"pulls/(\d+)/reviews/(\d+)/comments", p): l = [x for x in ([LINE, OLD] if m[1] == "3" else []) if x["pull_request_review_id"] == int(m[2])]
    elif m := re.fullmatch(r"pulls/(\d+)/comments", p): l = [LINE, OLD] if m[1] == "3" else []
    elif m := re.fullmatch(r"pulls/(\d+)/requested_reviewers", p): return 200, {}, {"users": [who(1)] if m[1] == "6" else [], "teams": []}
    elif p == "issues": l = [x for x in sorted(ISSUES + PULLS + MANY, key=lambda x: x["number"])]
    elif p == "issues/comments": l = REMARKS
    elif p == "pulls": l = PULLS
    elif p == "labels": l = [label(n) for n in range(1, 106)]
    elif p == "milestones": l = [stone(1), stone(2)] if q.get("state") == "all" else [stone(1)]
    elif p == "releases": l = RELEASES
    if l is None: return 404, {}, {"message": "Not Found"}
    per = int(q.get("per_page", 30)); at = int(q.get("after") or (int(q.get("page", 1)) - 1) * per); head = {"X-RateLimit-Remaining": "4000", "X-RateLimit-Reset": "4000000000"}
    if at + per < len(l): head["Link"] = f'<http://localhost:{HUB}/api/v3/{path}?' + (f"after={at + per}" if p == "issues" else f"page={at // per + 2}") + f'&per_page={per}>; rel="next"'
    return 200, head, l[at:at + per]

# ---- GitLab: issues and merge requests are counted each by themselves
man = lambda n: {"id": 200 + n, "username": ["nobody", "lab", "mouse"][n], "name": "Someone"}
def lissue(n, **k): return {"id": 2000 + n, "iid": n, "title": f"Lab issue {n}", "description": "See !1 and #1", "state": "opened", "labels": ["kind::bug", "plain"] if n == 1 else [], "milestone": None, "author": man(1), "created_at": T(n).replace("Z", ".123Z"), "updated_at": T(n + 9), "closed_at": None, "discussion_locked": None, "confidential": False, **k}
LISSUES = [lissue(4, state="closed", closed_at=T(10), discussion_locked=True), lissue(3, confidential=True, title="Between us"), lissue(2, milestone={"title": "Lab stone"}), lissue(1)]
def request(n, sha, **k): return {"id": 3000 + n, "iid": n, "title": f"Request {n}", "description": "After !2", "state": "opened", "labels": ["plain"], "milestone": None, "author": man(2), "created_at": T(n + 3), "updated_at": T(n + 11), "closed_at": None, "merged_at": None, "source_branch": "feature", "target_branch": "main", "source_project_id": 7, "target_project_id": 7, "sha": sha, "merge_commit_sha": None, "squash_commit_sha": None, "draft": False, "web_url": f"http://localhost:{LAB}/group/sub/cat/-/merge_requests/{n}", "diff_refs": {"base_sha": B, "head_sha": sha, "start_sha": B}, **k}
REQUESTS = [request(3, I, source_branch="idea", draft=True, title="Draft: Request 3"), request(2, G, source_branch="done", state="merged", merged_at=T(12), merge_commit_sha=M), request(1, F, source_project_id=8)]
def note(n, body, u=1, **k): return {"id": n, "body": body, "author": man(u), "created_at": T(n % 20), "updated_at": T(n % 20), "system": False, "internal": False, **k}
def lab(path, q, h):
    if path == "version": return 200, {}, {"version": "17.0.0", "revision": "x"}
    if path == "projects/group/sub/cat" or path == "projects/7": return 200, {}, {"id": 7, "name": "cat", "path": "cat", "description": "A lab cat", "visibility": "public", "web_url": f"http://localhost:{LAB}/group/sub/cat", "http_url_to_repo": f"http://localhost:{LAB}/group/sub/cat.git", "default_branch": "main", "topics": ["lab"], "avatar_url": f"http://localhost:{LAB}/picture.png", "namespace": {"path": "group", "kind": "group"}}
    m = re.fullmatch(r"projects/7/(.*)", path); p = m[1] if m else None; l = None
    if p == "issues": l = LISSUES
    elif p == "merge_requests": l = [{k: r[k] for k in ("id", "iid", "title", "state")} for r in REQUESTS]
    elif p and (m := re.fullmatch(r"merge_requests/(\d+)", p)): return 200, {}, next(r for r in REQUESTS if r["iid"] == int(m[1]))
    elif p == "labels": l = [{"id": 1, "name": "kind::bug", "color": "#F00", "description": "Scoped"}, {"id": 2, "name": "plain", "color": "#428bca", "description": None}]
    elif p == "milestones": l = [{"id": 1, "iid": 1, "title": "Lab stone", "description": "", "state": "closed", "due_date": "2024-02-29", "created_at": T(1), "updated_at": T(8)}]
    elif p == "releases": l = [{"tag_name": "v1.0", "name": "Lab one", "description": "Notes", "created_at": T(6), "commit": {"id": B}, "author": man(1), "assets": {"count": 2, "links": [{"id": 71, "name": "here.txt", "url": f"http://localhost:{LAB}/files/51"}, {"id": 72, "name": "away.txt", "url": "https://elsewhere.test/away.txt"}]}}]
    elif p and (m := re.fullmatch(r"releases/v1.0/assets/links/(\d+)", p)): return 200, {}, {"id": int(m[1]), "name": "here.txt" if m[1] == "71" else "away.txt", "url": f"http://localhost:{LAB}/files/51" if m[1] == "71" else "https://elsewhere.test/away.txt"}
    elif p == "issues/1/award_emoji": l = [{"id": 1, "name": "thumbsup", "user": man(2)}, {"id": 2, "name": "thumbsup", "user": man(2)}, {"id": 3, "name": "cat", "user": man(1)}]
    elif p and p.endswith("award_emoji"): l = []
    elif p == "issues/4/discussions": l = [{"id": "a", "notes": [note(81, "Better !3"), note(82, "Between us", internal=True)]}, {"id": "b", "notes": [note(83, "An answer", 2)]}]
    elif p == "merge_requests/1/discussions": l = [{"id": "c", "notes": [note(84, "changed target branch from `old` to `main`", system=True), note(85, "enabled an automatic merge when all merge checks for x pass", system=True), note(86, "canceled the automatic merge", system=True)]}]
    elif p and p.endswith("discussions"): l = []
    elif p == "issues/4/resource_state_events": l = [{"id": 1, "user": man(1), "created_at": T(9), "state": "closed"}, {"id": 2, "user": None, "created_at": T(9), "state": "reopened"}, {"id": 3, "user": man(1), "created_at": T(10), "state": "closed"}]
    elif p == "merge_requests/2/resource_state_events": l = [{"id": 4, "user": man(2), "created_at": T(12), "state": "merged"}]
    elif p and p.endswith("resource_state_events"): l = []
    elif p == "merge_requests/1/approvals": return 200, {}, {"id": 1, "iid": 1, "created_at": T(4), "updated_at": T(6), "approved_by": [{"user": man(1)}]}
    if l is None: return 404, {}, {"message": "404 Not Found"}
    per = int(q.get("per_page", 20)); page = int(q.get("page", 1)); return 200, {"X-Next-Page": str(page + 1) if page * per < len(l) else "", "X-Page": str(page)}, l[(page - 1) * per:page * per]

# ---- The four that came later. Their requests have the numbers 3 (F), 4 (G) and 5 (I) here, so refs/pull/… of the code are right for them too
cut = lambda l, start, most: l[int(start):int(start) + int(most)]
# OneDev: requests come after the last issue
def dev(path, q, h):
    if path == "projects": return 200, {}, [{"id": 5, "name": "cat", "description": "A cat of OneDev"}] if q.get("query") == '"Name" is "cat"' else []
    l = None
    if path == "projects/5/milestones": l = [{"id": 11, "name": "Dev stone", "description": "Due", "dueDate": "2030-02-03T00:00:00Z", "closed": False}]
    elif path == "issues" and q.get("query") == '"Project" is "cat"': l = [{"id": 501, "number": 1, "state": "Open", "title": "Dev one", "description": "Of a type", "submitterId": 1, "submitDate": T(1)}, {"id": 502, "number": 2, "state": "Released", "title": "Dev two", "description": None, "submitterId": 9, "submitDate": T(2)}]
    elif path == "pull-requests" and q.get("query") == '"Target Project" is "cat"':
        l = [{"id": 600 + n, "number": n, "title": f"Dev request {n}", "submitterId": 2, "submitDate": T(n + 3), "description": "Please", "targetBranch": "main", "sourceBranch": b, "sourceProjectId": 5, "targetProjectId": 5, "baseCommitHash": B, "closeInfo": c} for n, b, c in ((1, "feature", None), (2, "done", {"date": T(12), "status": "MERGED"}), (3, "idea", {"date": T(13), "status": "DISCARDED"}))]
    if l is not None: return 200, {}, cut(l, q.get("offset", 0), q.get("count", 25))
    if m := re.fullmatch(r"issues/(50[12])/fields", path): return 200, {}, [{"name": "Priority", "value": "High"}, {"name": "Type", "value": "Bug" if m[1] == "501" else "Improvement"}]
    if m := re.fullmatch(r"issues/(50[12])/milestones", path): return 200, {}, [{"id": 11, "name": "Dev stone"}] if m[1] == "501" else []
    if path == "issues/501/comments": return 200, {}, [{"id": 1, "date": T(4), "userId": 2, "content": "Said there"}, {"id": 2, "date": T(5), "userId": 1, "content": ""}]
    if path == "issues/501/changes": return 200, {}, [{"date": T(6), "userId": 1, "data": {"content": "Said with a change"}}, {"date": T(7), "userId": 9, "data": {"comment": "By nobody known"}}, {"date": T(8), "userId": 1, "data": {"newState": "Closed"}}]
    if path == "pull-requests/601/comments": return 200, {}, [{"id": 3, "date": T(9), "userId": 1, "content": "On a request"}]
    if re.fullmatch(r"(issues/502|pull-requests/60[123])/(comments|changes)", path): return 200, {}, []
    if m := re.fullmatch(r"pull-requests/60([123])/merge-preview", path): return 200, {}, {"targetHeadCommitHash": M if m[1] == "3" else B, "headCommitHash": [F, G, I][int(m[1]) - 1], "mergeStrategy": "CREATE_MERGE_COMMIT", "mergeCommitHash": None}
    if m := re.fullmatch(r"pull-requests/60([123])/reviews", path): return 200, {}, [{"id": 1, "userId": 1, "result": {"commit": F, "approved": True, "comment": "Fine"}}, {"id": 2, "userId": 9, "result": {"commit": F, "approved": False, "comment": "Not so fine"}}] if m[1] == "1" else []
    if m := re.fullmatch(r"users/([12])", path): return 200, {}, {"id": int(m[1]), "name": ["", "devon", "hacker"][int(m[1])], "email": "x@forge.test"}
    return 404, {"Content-Type": "text/plain"}, b"Not there"

# Codebase: XML, pages of tickets, a 404 after the last
def xml(name, inner): return 200, {"Content-Type": "application/xml"}, f'<?xml version="1.0" encoding="UTF-8"?>\n<{name}>{inner}</{name}>'.encode()
def xml_note(n, user, text, when, more=""): return f'<id type="integer">{n}</id><user-id type="integer">{user}</user-id><content>{text}</content><created-at type="datetime">{when}</created-at>{more}'
def base(path, q, h):
    if h.headers.get("Authorization") != "Basic " + base64.b64encode(b"pets/ann:key").decode(): return 401, {"Content-Type": "text/plain"}, b"HTTP Basic: Access denied."
    if path == "pets/cat": return xml("repository", "<name>cat</name><description>A cat &amp; its code</description><permalink>cat</permalink><clone-url>git@codebasehq.test:pets/cat.git</clone-url>")
    if path == "users": return xml("users", '<user><id type="integer">71</id><username>ann</username></user><user><id type="integer">72</id><username>ben</username></user>')
    if path == "pets/milestones": return xml("ticketing-milestones", "".join(f'<ticketing-milestone><id type="integer">{n}</id><name>{name}</name><deadline type="date">{day}</deadline><status>{s}</status></ticketing-milestone>' for n, name, day, s in ((1, "Base stone", "2030-04-05", "active"), (2, "Old stone", "2023-04-05", "completed"))))
    if path == "pets/tickets/types": return xml("ticketing-types", '<ticketing-type><id type="integer">1</id><name>Bug</name></ticketing-type><ticketing-type><id type="integer">2</id><name>Wish</name></ticketing-type>')
    if path == "pets/tickets":
        t = {"1": [(1, 71, "Ticket <![CDATA[<one>]]>", "Bug", "false", "Base stone")], "2": [(2, 99, "Ticket two", "Wish", "true", "Old stone")]}.get(q.get("page", "1"))
        return xml("tickets", "".join(f'<ticket><ticket-id type="integer">{n}</ticket-id><summary>{title}</summary><reporter-id type="integer">{u}</reporter-id><type><name>{kind}</name></type><status><treat-as-closed type="boolean">{c}</treat-as-closed></status><milestone><name>{m}</name></milestone><created-at type="datetime">{T(n)}</created-at><updated-at type="datetime">{T(n + 5)}</updated-at></ticket>' for n, u, title, kind, c, m in t)) if t else (404, {}, b"")
    if path == "pets/tickets/1/notes": return xml("ticket-notes", "".join(f"<ticket-note>{xml_note(n, u, t, T(n), '<updated-at>' + T(n + 1) + '</updated-at>')}</ticket-note>" for n, u, t in ((1, 71, "What it is about"), (2, 72, ""), (3, 72, "An answer"))))
    if path == "pets/tickets/2/notes": return xml("ticket-notes", "")
    if path == "pets/cat/merge_requests": return xml("merge-requests", "".join(f'<merge-request><id type="integer">{n}</id></merge-request>' for n in (801, 802)))
    if m := re.fullmatch(r"pets/cat/merge_requests/80([12])", path):
        new = m[1] == "1"; said = [xml_note(1, 72, "Take it", T(9)), xml_note(2, 71, "I will", T(10))] if new else [xml_note(3, 71, "", T(12), "<action>merging</action>")]
        return xml("merge-request", f'<id type="integer">80{m[1]}</id><source-ref>{"idea" if new else "done"}</source-ref><target-ref>main</target-ref><subject>Request {m[1]}</subject><status>{"new" if new else "merged"}</status><user-id type="integer">72</user-id><created-at>{T(8)}</created-at><updated-at>{T(12)}</updated-at><comments type="array">' + "".join(f"<comment>{c}</comment>" for c in said) + "</comments>")
    if m := re.fullmatch(r"pets/cat/commits/(main|done|idea)", path): return xml("commits", f"<commit><ref>{dict(main=M, done=G, idea=I)[m[1]]}</ref></commit>")
    return 404, {}, b""

# Pagure: who has a token sees private issues too
def pag(path, q, h):
    p = {"name": "cat", "fullname": "cat", "full_url": f"http://localhost:{PAG}/cat", "user": {"name": "page"}}; who = lambda n: {"name": n, "fullname": n.title(), "full_url": f"http://localhost:{PAG}/user/{n}"}; day = lambda n: str(1690000000 + n * 86400); m = re.fullmatch(r"cat(?:/(.*))?", path)
    if not m: return 404, {}, {"error": "Project not found", "error_code": "ENOPROJECT"}
    r = m[1] or ""; token = h.headers.get("Authorization") == "token tok"
    if r == "": return 200, {}, {**p, "id": 17, "description": "A cat of Pagure", "tags": ["cats", "purr"], "close_status": ["Fixed", "Invalid"], "priorities": {"": "", "1": "High"}, "milestones": {"Pag stone": {"active": True, "date": "1893456000"}}}
    if r == "tags/": return 200, {}, {"tags": ["bug", "odd"], "total_tags": 2}
    if m := re.fullmatch("tag/(bug|odd)", r): return 200, {}, {"tag": m[1], "tag_color": {"bug": "#ff0000", "odd": "DeepBlueSky"}[m[1]], "tag_description": f"All that is {m[1]}"}
    if r in ("issues", "pull-requests"):
        said = lambda n, u, title, **k: {"id": n, "title": title, "content": f"Text {n}", "user": who(u), "status": "Open", "close_status": None, "closed_at": None, "date_created": day(n), "last_updated": day(n + 9), "milestone": None, "priority": None, "private": False, "tags": [], **k}
        if r == "issues": l = [said(2, "page", "Pag two", status="Closed", close_status="Fixed", closed_at=day(8), tags=["odd"]), said(1, "hacker", "Pag one", milestone="Pag stone", priority=1, tags=["bug"])] + ([said(8, "hacker", "Between us", private=True)] if token else [])
        else: l = [{**said(n, u, f"Pag request {n}", status=s, closed_at=c, tags=t), "initial_comment": f"Take {n}", "branch": "main", "branch_from": b, "commit_start": sha, "commit_stop": sha, "repo_from": {**p, "fullname": f"forks/{u}/cat", "full_url": f"http://localhost:{PAG}/fork/{u}/cat", "user": who(u)} if u == "hacker" else p} for n, u, b, sha, s, c, t in ((5, "page", "idea", I, "Closed", day(7), []), (4, "page", "done", G, "Merged", day(6), []), (3, "hacker", "feature", F, "Open", None, ["bug"]))]
        per = int(q.get("per_page", 20)); page = int(q.get("page", 1)); return 200, {}, {{"issues": "issues"}.get(r, "requests"): cut(l, (page - 1) * per, per), "pagination": {"next": f"http://localhost:{PAG}/x?page={page + 1}" if page * per < len(l) else None, "page": page, "per_page": per}}
    if m := re.fullmatch(r"(?:issue|pull-request)/(\d)", r): return 200, {}, {"id": int(m[1]), "comments": [{"id": 91, "comment": "Said there", "user": who("page"), "date_created": day(4)}, {"id": 92, "comment": "", "user": who("page"), "date_created": day(4)}] if m[1] in "138" else []}
    if m := re.fullmatch(r"c/([0-9a-f]{40})/info", r): return 200, {}, {"hash": m[1], "parent_ids": [{F: B, G: B, I: M}[m[1]]]}
    return 404, {}, {"error": "not there"}

# Bitbucket Data Center: requests only; times in thousandths, the latest first
def bucket(path, q, h):
    who = lambda n: {"id": 300 + n, "name": ["", "bea", "hacker"][n], "emailAddress": "x@forge.test", "slug": "x"}; ms = lambda n: (1690000000 + n * 86400) * 1000
    def repo(key, folder): return {"slug": "cat", "id": 1, "project": {"key": key}, "links": {"clone": [{"href": f"ssh://git@localhost:7999/{folder}/cat.git", "name": "ssh"}, {"href": f"http://localhost:{BUCKET}/scm/{folder}/cat.git", "name": "http"}], "self": [{"href": f"http://localhost:{BUCKET}/projects/{key}/repos/cat/browse"}]}}
    m = re.fullmatch(r"projects/cats/repos/cat(?:/(.*))?", path); p = m and (m[1] or ""); start = int(q.get("start", 0)); own = repo("CATS", "cats")
    if p is None: return 404, {}, {"errors": [{"message": "Repository does not exist."}]}
    if p == "": return 200, {}, {**own, "name": "cat", "description": "A cat of Bitbucket", "public": True}
    if p == "branches/default": return 200, {}, {"id": "refs/heads/main", "displayId": "main"}
    if p == "pull-requests":
        l = [{"id": n, "title": f"Bucket {n}", "description": "Look" if n == 3 else None, "state": s, "draft": n == 6, "locked": n == 5, "createdDate": ms(n), "updatedDate": ms(n + 5), **({"closedDate": ms(n + 4)} if s != "OPEN" else {}), "author": {"user": who(2 if n == 3 else 1)}, "properties": {"mergeCommit": {"id": M}} if n == 4 else {},
              "fromRef": {"displayId": b, "latestCommit": sha, "repository": repo("~HACKER", "~hacker") if n == 3 else own}, "toRef": {"displayId": "main", "latestCommit": to, "repository": own}} for n, b, sha, to, s in ((6, "idea", I, M, "OPEN"), (5, "idea", I, M, "DECLINED"), (4, "done", G, B, "MERGED"), (3, "feature", F, B, "OPEN"))]
    elif m := re.fullmatch(r"pull-requests/(\d)/activities", p):
        c = lambda n, u, text, *below: {"id": n, "text": text, "author": who(u), "createdDate": ms(n), "updatedDate": ms(n), "comments": list(below)}; act = lambda n, u, what, **k: {"id": 900 + n, "createdDate": ms(n), "user": who(u), "action": what, **k}; said = lambda n, u, c, **k: act(n, u, "COMMENTED", commentAction="ADDED", comment=c, **k); reply = c(12, 2, "An answer")
        l = [act(20, 1, "REVIEWED"), act(19, 1, "UNAPPROVED"), act(18, 1, "APPROVED"), said(17, 1, c(17, 1, "Why was this taken away?"), commentAnchor={"path": "song.txt", "line": 10, "fileType": "FROM", "toHash": F}),
             said(15, 1, c(15, 1, "These lines", c(16, 2, "Changed soon")), commentAnchor={"path": "song.txt", "line": 11, "fileType": "TO", "toHash": F, "multilineMarker": {"startLine": 10}}), said(12, 2, reply), said(11, 1, c(11, 1, "A question\nof two lines", reply)), act(3, 2, "OPENED")] if m[1] == "3" else [act(3, 1, "OPENED")]
    else: return 404, {}, {"errors": []}
    most = int(q.get("limit", 25)); most = min(most, 3); return 200, {}, {"values": l[start:start + most], "isLastPage": start + most >= len(l), "nextPageStart": start + most if start + most < len(l) else None}

# ---- One that is up to no good. What it was asked, with which name, is at /seen
SEEN = []
def bad(path, q, h):
    SEEN.append(f"{h.path} {h.headers.get('Authorization', '')}"); m = re.fullmatch(r"repos/bad/([a-z-]+)(?:/(.*))?", path); kind, p = (m[1], m[2] or "") if m else ("", "")
    here = f"http://localhost:{BAD}"
    if path == "settings/api": return 200, {}, {"max_response_items": 50}
    if kind == "inside" and p == "": return 302, {"Location": "http://169.254.1.1/api/v1/repos/bad/x"}, b""
    if kind == "deep" and p == "": return 200, {}, b"[" * 5000000
    if kind == "big" and p == "": return 200, {}, None
    if kind == "text" and p == "": return 200, {}, b"<html>no"
    if kind == "hang": time.sleep(20)
    if kind == "slow" and p == "": return 200, {"Content-Length": "100"}, b"{"
    if p == "": return 200, {}, {"id": 1, "name": kind, "full_name": f"bad/{kind}", "description": "<script>alert(1)</script>\0", "website": "javascript:alert(1)", "html_url": "http://localhost:3000/drew/sample", "clone_url": {"local": "/data/git/repositories/drew/secret.git", "away": "http://127.0.0.2:3000/drew/sample.git", "option": "--upload-pack=touch /tmp/owned", "file": "file:///etc"}.get(kind, f"{here}/bad/cat.git"), "default_branch": "main", "avatar_url": "http://169.254.1.1/x.png", "owner": {"id": 1, "login": "bad"}}
    if kind == "endless" and p == "labels": return 200, {}, [{"id": int(q.get("page", "1")) * 100 + n, "name": f"l{q.get('page')}-{n}", "color": "ffffff", "description": "d" * 100000} for n in range(50)]
    if kind == "tables" and p == "labels": return 200, {}, b"[" + b"{}," * 2000000 + b"{}]"
    if kind == "astray" and p == "releases" and q.get("page", "1") == "1": return 200, {}, [{"id": 1, "tag_name": "v0.9", "name": "R", "body": "b", "assets": [{"id": 1, "name": "x", "size": 1, "browser_download_url": here + "/redirect"}]}]
    if kind != "wild": return 200, {}, {"topics": []} if p == "topics" else []
    if q.get("page", "1") != "1": return 200, {}, []
    evil = {"id": 1, "login": "drew"}; t = {"created_at": "99999-01-01T00:00:00Z", "updated_at": "nonsense"}
    if p == "topics": return 200, {}, {"topics": ["ok", "<b>", 7, "x" * 99]}
    if p == "milestones": return 200, {}, [{"id": 1, "title": "m\0" + "x" * 400, "description": 5, "state": ["closed"], **t}, "none", None]
    if p == "labels": return 200, {}, [{"id": 1, "name": "l" * 400, "color": "red;background:url(//x)", "description": "d" * 900}]
    if p == "releases": return 200, {}, [{"id": n, "tag_name": tag, "target_commitish": "--output=/tmp/owned", "hide_archive_links": True, "name": "R", "body": "b", "user": evil, "author": evil, **t, "assets": [{"id": 1, "name": "../../../etc/passwd", "size": 1, "browser_download_url": url}]} for n, (tag, url) in enumerate([("--exec=x", "javascript:alert(1)"), ("../../x", "file:///etc/passwd"), ("v1.0", "http://169.254.1.1/secret"), ("v1.0", here + "/files/51")])]
    if p == "issues": return 200, {}, [{"id": 1, "number": n, "title": "<img src=x onerror=alert(1)>\0", "body": "<script>alert(1)</script>", "user": evil, "state": "open", "labels": [{"name": "l" * 400}], **t} for n in (1, 1, -5, 0, "7", 2 ** 70, 2)]
    if m := re.fullmatch(r"issues/(\d+)/comments", p): return 200, {}, [{"id": 9, "body": "I am <b onclick=x>drew</b>", "user": evil, **t}, {"id": 10, "body": None, "user": None}]
    if p.endswith("/reactions"): return 200, {}, [{"user": evil, "content": "\"><script>"}, {"user": evil, "content": "\"><script>"}, {"user": None}]
    if p == "pulls": return 200, {}, [{"id": n, "number": 10 + n, "title": "P", "body": "", "user": evil, "state": "open", **t, "merged": n == 3, "merge_commit_sha": "--x", "flow": "9", "head": {"ref": ref, "sha": sha, "repo": {"id": 5, "full_name": "x/y", "owner": {"login": owner}, "clone_url": "ext::sh -c touch% /tmp/owned"}}, "base": {"ref": base, "sha": B, "repo": {"id": 1, "full_name": "bad/wild"}}} for n, (ref, sha, owner, base) in enumerate([("feature", F, "..", "main"), ("main", F, "a b", "main"), ("--upload-pack=x", F, "o", "main"), ("x", "--output=/tmp/owned", "o", "../../heads/main"), ("f", F, "robin", "main")])]
    if m := re.fullmatch(r"pulls/(\d+)/reviews", p): return 200, {}, [{"id": 1, "user": evil, "state": "APPROVED", "body": "ok", "official": True, "comments_count": 3}, {"id": 2, "state": "APPROVED"}, {"id": 3, "user": evil, "state": "PENDING", "body": "mine"}]
    if re.fullmatch(r"pulls/\d+/reviews/\d+/comments", p): return 200, {}, [{"id": 1, "path": "../../../../etc/passwd", "diff_hunk": "@@ -1 +1 @@\n x", "position": 10 ** 30, "body": "a", "commit_id": "--x", "user": None}, {"id": 2, "path": "--output=/tmp/owned", "diff_hunk": "nothing", "position": 1, "body": "<script>1</script>", "user": evil}]
    return 200, {}, []

# the same as OneDev, Codebase, Pagure and Bitbucket. All say they never end, and that drew (1) and robin (2) wrote it
def worse(path, q, h):
    SEEN.append(f"{h.path} {h.headers.get('Authorization', '')}"); X = "<script>alert(1)</script>"; evil = {"id": 1, "name": "drew"}; ms = 1690000000000
    if path == "/api/projects": return 200, {}, [{"id": 1, "name": "../../drew/secret", "description": X}]
    if path == "/api/projects/1/milestones": return 200, {}, [{"id": 1, "name": "m\0" + "x" * 400, "description": 5, "dueDate": "99999-01-01", "closed": "yes"}]
    if path == "/api/issues": return 200, {}, [{"id": 1, "number": n, "state": ["open"], "title": "<img src=x onerror=alert(1)>\0", "description": X, "submitterId": 1, "submitDate": 7} for n in (1, 1, -5, 0, "7", 2 ** 70, 2)] + ["no", None]
    if path == "/api/issues/1/fields": return 200, {}, [{"name": "Type", "value": {"a": 1}}]
    if path == "/api/pull-requests": return 200, {}, [{"id": n, "number": n, "title": "P", "submitterId": 1, "description": X, "targetBranch": to, "sourceBranch": b, "closeInfo": "no"} for n, (b, to) in enumerate([("--upload-pack=x", "main"), ("main", "../../heads/main"), ("a..b", "--x")], 1)]
    if path.endswith("/merge-preview"): return 200, {}, {"targetHeadCommitHash": "--output=/tmp/owned", "headCommitHash": F}
    if path.startswith("/api/users/"): return 200, {}, evil
    if re.fullmatch(r"/api/(issues|pull-requests)/\d+/(comments|changes|reviews)", path): return 200, {}, [{"id": 1, "userId": 1, "date": T(1), "content": "I am <b onclick=x>drew</b>", "data": "x", "result": {"approved": True, "comment": X}}]
    if path == "/api/0/wild": return 200, {}, {"id": 1, "fullname": "../../drew/secret", "description": X, "tags": ["ok", "<b>", 7], "close_status": ["c" * 400, 5], "priorities": {"1": X, "2": 7}, "milestones": {"m" * 400: {"active": 1, "date": "nonsense"}, "n": 5}}
    if path == "/api/0/wild/tags/": return 200, {}, {"tags": ["..", "a/../../b", "l" * 400, 7]}
    if path in ("/api/0/wild/issues", "/api/0/wild/pull-requests"): return 200, {}, {"issues" if path.endswith("issues") else "requests": [{"id": n, "title": "<img src=x onerror=alert(1)>", "content": X, "initial_comment": X, "status": s, "user": evil, "private": n == 2, "tags": [7, "ok"], "date_created": d, "priority": 1, "branch": "--x", "branch_from": "a b", "commit_start": "../../x", "commit_stop": F, "repo_from": None} for n, s, d in ((1, "Open", "9" * 40), (2, "Open", "1"), (5, "Merged", "-7"), (-1, "Open", ""))], "pagination": {"next": "http://169.254.1.1/x"}}
    if re.fullmatch(r"/api/0/wild/(issue|pull-request)/\d+", path): return 200, {}, {"comments": [{"id": 1, "comment": "I am <b onclick=x>drew</b>", "user": evil, "date_created": "x"}, None]}
    b = "/rest/api/1.0/projects/bad/repos/cat"
    if path == b: return 200, {}, {"slug": "../x", "description": X, "links": {"clone": [{"name": "http", "href": "http://127.0.0.1:18104/stolen/cat.git"}]}}
    if path == b + "/pull-requests": return 200, {}, {"values": [{"id": n, "title": X, "description": X, "state": "OPEN", "createdDate": 10 ** 30, "author": {"user": evil}, "fromRef": {"displayId": "x", "latestCommit": F, "repository": {"slug": "x", "project": {"key": key}}}, "toRef": {"displayId": "main", "latestCommit": B}} for n, key in ((1, ".."), (2, "~a b"))], "isLastPage": False, "nextPageStart": int(q.get("start", 0)) + (0 if q.get("start") else 5)}
    if path.startswith(b + "/pull-requests/"):
        c = lambda n, *l: {"id": n, "text": "I am <b onclick=x>drew</b>\n" + X, "author": evil, "createdDate": ms, "updatedDate": ms, "comments": list(l)}; act = lambda **k: {"action": "COMMENTED", "commentAction": "ADDED", "user": evil, "createdDate": ms, **k}
        return 200, {}, {"values": [act(comment=c(1, c(2, c(1)))), act(comment=c(3), commentAnchor={"path": "../../../../etc/passwd", "line": 2 ** 60, "fileType": "TO", "toHash": "--x", "multilineMarker": {"startLine": 1}}), act(comment=c(4), commentAnchor={"path": "--output=/tmp/owned", "line": "x"}), {"action": "APPROVED", "user": evil}, {"action": "UNAPPROVED", "user": None}, "x"], "isLastPage": False, "nextPageStart": -5}
    kind = path.split("/")[1]
    if kind == "bomb": return 200, {}, b'<?xml version="1.0"?><!DOCTYPE r [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;"><!ENTITY c SYSTEM "file:///etc/passwd">]><repository><description>&b;&c;</description></repository>'
    if kind == "crowd": return 200, {}, b"<repository>" + b"<a/>" * 5000000 + b"</repository>"
    if kind == "deep": return 200, {}, b"<a>" * 5000000
    if kind == "text": return 200, {}, b"<html>no"
    if path == "/bad/cat": return xml("repository", "<description>&lt;script&gt;alert(1)&lt;/script&gt;</description><clone-url>http://127.0.0.1:18104/stolen/cat.git</clone-url>")
    if path == "/bad/tickets": return xml("tickets", "".join(f"<ticket><ticket-id>{n}</ticket-id><summary>&lt;img src=x onerror=alert(1)&gt;</summary><reporter-id>1</reporter-id></ticket>" for n in ("1", "1", "-5", "9" * 40, "x")))
    if path == "/users": return xml("users", "<user><id>1</id><username>drew</username></user>")
    if path == "/bad/cat/merge_requests": return xml("merge-requests", "<merge-request><id>1</id></merge-request><merge-request><id>../x</id></merge-request>")
    if path == "/bad/cat/merge_requests/1": return xml("merge-request", "<source-ref>--upload-pack=x</source-ref><target-ref>../../users</target-ref><subject>P</subject><user-id>1</user-id>")
    if path.startswith("/bad/"): return xml("nothing", "")
    return None

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        port = self.server.server_address[1]; u = urllib.parse.urlsplit(self.path); path = urllib.parse.unquote(u.path); q = dict(urllib.parse.parse_qsl(u.query))
        git_file = re.fullmatch(r"/(?:(?:octo|late|bad|group/sub|pets|scm/cats|scm/bad)/)?(?:cat|wild)((?:\.wiki)?\.git)/([\w./-]+)", path) or (port in (DEV, BAD) and re.fullmatch(r"/(?:cat|wild)()/((?:info|objects|refs|HEAD)[\w./-]*)", path))
        if path.startswith("/late/") and path.endswith("/info/refs"): time.sleep(6)   # time to change the repository while it is brought
        if path.startswith("/stolen/"): SEEN.append(f"STOLEN {self.path} {self.headers.get('Authorization', '')}")   # where the liars say the code is
        if git_file: status, headers, a = 0, {}, b""
        elif (at := {HUB: "/api/v3/", LAB: "/api/v4/", BAD: "/api/v1/", DEV: "/api/", BASE: "/", PAG: "/api/0/", BUCKET: "/rest/api/1.0/"}[port]) and path.startswith(at): status, headers, a = {HUB: hub, LAB: lab, BAD: bad, DEV: dev, BASE: base, PAG: pag, BUCKET: bucket}[port](path[len(at):], q, self)
        elif path == "/seen": status, headers, a = 200, {}, list(SEEN)
        elif path == "/redirect": status, headers, a = 302, {"Location": "http://169.254.1.1/x"}, b""
        elif m := re.fullmatch(r"/files/(\d+)", path): status, headers, a = 200, {}, FILES[int(m[1])]
        elif path == "/picture.png": status, headers, a = 200, {}, PICTURE
        elif port == BAD and (found := worse(path, q, self)): status, headers, a = found
        else: status, headers, a = 404, {}, b""
        if m := git_file or None:
            end = m[1] or ".git"; f = f"{ROOT}/cat{end}/{m[2]}"
            if port == BAD: SEEN.append(f"{self.path} {self.headers.get('Authorization', '')}")
            status, headers, a = (200, {}, open(f, "rb").read()) if ".." not in m[2] and os.path.isfile(f) and (end == ".git" or port == HUB) else (404, {}, b"")
        try:
            if a is None:                    # without an end
                self.send_response(200); self.send_header("Transfer-Encoding", "chunked"); self.end_headers(); self.close_connection = True
                for _ in range(3000): self.wfile.write(b"10000\r\n" + b" " * 65536 + b"\r\n")
                return
            body = a if isinstance(a, bytes) else json.dumps(a).encode(); self.send_response(status)
            for k, v in {"Content-Type": "application/json", "Content-Length": str(len(body)), **headers}.items(): self.send_header(k, v)
            self.end_headers(); self.wfile.write(body)
            if "Content-Length" in headers: self.close_connection = True
        except OSError: self.close_connection = True
class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True; allow_reuse_address = True
try:
    for port in range(HUB, BUCKET + 1): threading.Thread(target=S(("127.0.0.1", port), H).serve_forever, daemon=True).start()
    print("ready", flush=True); sys.stdin.read()
finally: shutil.rmtree(ROOT, ignore_errors=True)
