#!/usr/bin/env python3
"""api-write-refusals.py [-v]: what the API must not change. Alone, on a fresh port (3018) with the tokens in its data: it changes the copy's
database. After each round of refusals the tables have to be as they were."""
import base64, hashlib, http.cookiejar, json, os, re, subprocess, sys, tempfile, urllib.error, urllib.parse, urllib.request
B = "http://localhost:3018"; S = os.path.expanduser("~/.cache/forgerbil-scratch"); T = json.load(open(S + "/tokens.json")); bad = count = 0; seen = set()
basic = lambda n, p="reference-Pass1": "Basic " + base64.b64encode(f"{n}:{p}".encode()).decode()
def ask(method, path, who=None, body=None, raw=None, ctype="application/json", opener=urllib.request.build_opener(), **headers):
    h = dict(headers); data = raw if raw is not None else json.dumps(body if body is not None else {}).encode() if method != "GET" else None
    if data is not None and ctype: h["Content-Type"] = ctype
    if who: h["Authorization"] = ("token " + T[who]) if who in T else who
    try: a = opener.open(urllib.request.Request(f"{B}/api/v1/{path}", method=method, headers=h, data=data), timeout=30)
    except urllib.error.HTTPError as e: a = e
    t = a.read().decode("utf8", "replace")
    try: v = json.loads(t)
    except ValueError: v = t
    return a.status, v
def ok(what, right, saw=""):
    global bad, count; count += 1
    if not right: bad += 1; print("FAILED ", what, str(saw)[:300])
    elif "-v" in sys.argv: print("ok     ", what)
def code(what, wanted, *a, **k): s = ask(*a, **k); ok(f"{what}: {wanted}", s[0] == wanted, s); return s[1]
db = lambda q: subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", S + "/copy/data/forgejo.db", q], check=True, capture_output=True, text=True).stdout
TABLES = "issue comment label milestone reaction issue_label issue_assignees issue_watch pull_request review branch notification action issue_content_history".split()
def state(): return hashlib.sha256(db(";".join(f"SELECT '{t}'; SELECT * FROM `{t}`" for t in TABLES)).encode()).hexdigest() + str(subprocess.run(["podman", "exec", "forgerbil-dev", "sh", "-c", "for r in /var/lib/gitea/git/repositories/*/*.git; do git -c safe.directory='*' -C $r for-each-ref; done"], capture_output=True, text=True).stdout)
def unchanged(name, was): ok("nothing changed: " + name, state() == was)

# every address that changes something: (method, address, a body that would do, who has to write there at least)
sample = "repos/drew/sample/"
def writes(r, i, pr, c, review, remark, label, mile):
    return [(m, r + p, b) for m, p, b in [("POST", "issues", {"title": "x"}), ("PATCH", f"issues/{i}", {"title": "x"}), ("DELETE", f"issues/{i}", None), ("POST", f"issues/{i}/deadline", {"due_date": "2030-01-01T00:00:00Z"}), ("PUT", f"issues/{i}/lock", {"reason": "Spam"}), ("DELETE", f"issues/{i}/lock", None), ("POST", f"issues/{i}/pin", None), ("DELETE", f"issues/{i}/pin", None), ("PATCH", f"issues/{i}/pin/1", None),
      ("POST", f"issues/{i}/labels", {"labels": [label]}), ("PUT", f"issues/{i}/labels", {"labels": [label]}), ("DELETE", f"issues/{i}/labels", None), ("DELETE", f"issues/{i}/labels/{label}", None), ("PUT", f"issues/{i}/subscriptions/drew", None), ("DELETE", f"issues/{i}/subscriptions/drew", None), ("POST", f"issues/{i}/reactions", {"content": "heart"}), ("DELETE", f"issues/{i}/reactions", {"content": "heart"}),
      ("POST", f"issues/{i}/comments", {"body": "x"}), ("PATCH", f"issues/comments/{c}", {"body": "x"}), ("DELETE", f"issues/comments/{c}", None), ("PATCH", f"issues/{i}/comments/{c}", {"body": "x"}), ("DELETE", f"issues/{i}/comments/{c}", None), ("POST", f"issues/comments/{c}/reactions", {"content": "heart"}), ("DELETE", f"issues/comments/{c}/reactions", {"content": "heart"}),
      ("POST", "labels", {"name": "x", "color": "#abc"}), ("PATCH", f"labels/{label}", {"name": "x"}), ("DELETE", f"labels/{label}", None), ("POST", "milestones", {"title": "x"}), ("PATCH", f"milestones/{mile}", {"title": "x"}), ("DELETE", f"milestones/{mile}", None),
      ("POST", "pulls", {"head": "feature", "base": "main", "title": "x"}), ("PATCH", f"pulls/{pr}", {"title": "x"}), ("POST", f"pulls/{pr}/merge", {"do": "merge"}), ("POST", f"pulls/{pr}/update", None), ("POST", f"pulls/{pr}/reviews", {"event": "COMMENT", "body": "x"}), ("POST", f"pulls/{pr}/reviews/{review}", {"event": "COMMENT", "body": "x"}), ("DELETE", f"pulls/{pr}/reviews/{review}", None),
      ("POST", f"pulls/{pr}/reviews/{review}/comments", {"path": "proposal.txt", "new_position": 1, "body": "x"}), ("DELETE", f"pulls/{pr}/reviews/{review}/comments/{remark}", None), ("POST", f"pulls/{pr}/reviews/{review}/dismissals", {"message": "x"}), ("POST", f"pulls/{pr}/reviews/{review}/undismissals", None), ("POST", f"pulls/{pr}/requested_reviewers", {"reviewers": ["robin"]}), ("DELETE", f"pulls/{pr}/requested_reviewers", {"reviewers": ["robin"]})]]

# all of them are here: as many as the port defines
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); src = "".join(open(f"{root}/src/server/{f}.ss").read() for f in ("api-write", "api-pulls"))
made = re.findall(r'\(define-repo-change! "(\w+)" "([^"]+)"', src) + [(m, "issues/:/labels") for m in re.findall(r'\(define-labels! "(\w+)"', src)] + [(m, "pulls/:" + p) for m, p in re.findall(r'\(define-pull-change! "(\w+)" "([^"]*)"', src)]
gone = lambda p: re.sub(r"/(issues|pulls|labels|milestones|comments|reviews|pin)/\d+", r"/\1/:", re.sub(r"/(issues|pulls|labels|milestones|comments|reviews|pin)/\d+", r"/\1/:", re.sub("subscriptions/drew", "subscriptions/:", p)))[len(sample):]
have = {(m, gone(p)) for m, p, _ in writes(sample, 1, 1, 1, 1, 1, 1, 1)}; ok("every address that changes something is tried", have == set(made) and len(made) == len(set(made)), have ^ set(made))

# what they are tried on: made by drew in drew/sample, where robin only reads
D = "all"; R = "robin-all"; made_id = lambda s: s["id"]
i = code("an issue", 201, "POST", sample + "issues", D, {"title": "Drew's", "body": "words"})["number"]; c = made_id(code("a comment", 201, "POST", f"{sample}issues/{i}/comments", D, {"body": "drew's"}))
label = made_id(code("a label", 201, "POST", sample + "labels", D, {"name": "one", "color": "#123456"})); mile = made_id(code("a milestone", 201, "POST", sample + "milestones", D, {"title": "one"}))
with tempfile.TemporaryDirectory(dir=S) as d:
    g = lambda *a: subprocess.run(["git", "-C", d, "-c", "user.name=Drew", "-c", "user.email=drew@example.test", *a], check=True, capture_output=True, env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0"))
    g("clone", "-q", "http://drew:reference-Pass1@localhost:3018/drew/sample.git", "."); g("checkout", "-q", "-b", "proposal"); open(d + "/proposal.txt", "w").write("one\ntwo\n"); g("add", "."); g("commit", "-q", "-m", "A proposal"); g("push", "-q", "origin", "proposal")
pr = code("a pull request", 201, "POST", sample + "pulls", D, {"head": "proposal", "base": "main", "title": "Drew's branch"})["number"]
path = "proposal.txt"; spot = {"path": path, "new_position": 1, "body": "here"}
r = code("a review", 200, "POST", f"{sample}pulls/{pr}/reviews", D, {"event": "COMMENT", "body": "words", "comments": [spot]})["id"]; m = ask("GET", f"{sample}pulls/{pr}/reviews/{r}/comments", D)[1][0]["id"]
W = writes(sample, i, pr, c, r, m, label, mile)
secret = [(a, p.replace("drew/sample", "drew/secret"), b) for a, p, b in W]; pulls = lambda p: "/pulls" in p

# who may change nothing at all
was = state()
for a, p, b in W:
    code(f"a visitor, {a} {p}", 401, a, p, None, b); code(f"a wrong token, {a} {p}", 401, a, p, "token " + "0" * 40, b)
    for who in ("read-repo", "read-issue", "read-user", "misc", "public", "robin-public", "user-and-repo"): code(f"{who}, {a} {p}", 403, a, p, who, b)
    code(f"the scope of the other half, {a} {p}", 403, a, p, "write-issue" if pulls(p) else "write-repo", b); code(f"a token for another repository, {a} {p}", 403, a, p, "one-write", b)
for a, p, b in secret:
    for who in ("robin-all", basic("robin"), "public-write"): code(f"{who[:12]} where it can't see, {a} {p}", 404, a, p, who, b)
    code(f"as robin by sudo, {a} {p}", 404, a, p, D, b, Sudo="robin")
unchanged("none of them may write", was)
code("a token for that repository", 201, "POST", "repos/drew/secret/issues", "one-write", {"title": "allowed"}); code("one for public things", 201, "POST", sample + "issues", "public-write", {"title": "allowed"}); code("one for issues", 201, "POST", sample + "issues", "write-issue", {"title": "allowed"})
jar = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar())); jar.open(B + "/user/login", urllib.parse.urlencode({"user_name": "drew", "password": "reference-Pass1"}).encode()).read(); was = state()
for a, p, b in W[:6]: code(f"the pages' cookie, {a} {p}", 401, a, p, None, b, opener=jar)

# robin, who only reads there
for what, wanted, a, p, b in [("edit an issue", 403, "PATCH", f"issues/{i}", {"title": "x"}), ("close one", 403, "PATCH", f"issues/{i}", {"state": "closed"}), ("set a milestone", 403, "PATCH", f"issues/{i}", {"milestone": mile}), ("delete one", 403, "DELETE", f"issues/{i}", None), ("a deadline", 403, "POST", f"issues/{i}/deadline", {}), ("lock", 403, "PUT", f"issues/{i}/lock", {"reason": "x"}), ("unlock", 403, "DELETE", f"issues/{i}/lock", None),
    ("pin", 403, "POST", f"issues/{i}/pin", None), ("unpin", 403, "DELETE", f"issues/{i}/pin", None), ("move a pin", 403, "PATCH", f"issues/{i}/pin/1", None), ("add labels", 403, "POST", f"issues/{i}/labels", {"labels": [label]}), ("replace labels", 403, "PUT", f"issues/{i}/labels", {"labels": [label]}), ("clear labels", 403, "DELETE", f"issues/{i}/labels", None), ("drop a label", 403, "DELETE", f"issues/{i}/labels/{label}", None),
    ("follow for drew", 403, "PUT", f"issues/{i}/subscriptions/drew", None), ("edit a comment", 403, "PATCH", f"issues/comments/{c}", {"body": "x"}), ("delete a comment", 403, "DELETE", f"issues/comments/{c}", None), ("make a label", 403, "POST", "labels", {"name": "x", "color": "#abc"}), ("change a label", 403, "PATCH", f"labels/{label}", {"name": "x"}), ("delete a label", 403, "DELETE", f"labels/{label}", None),
    ("make a milestone", 403, "POST", "milestones", {"title": "x"}), ("change one", 403, "PATCH", f"milestones/{mile}", {"title": "x"}), ("delete a milestone", 403, "DELETE", f"milestones/{mile}", None), ("edit a pull request", 403, "PATCH", f"pulls/{pr}", {"title": "x"}), ("retarget it", 403, "PATCH", f"pulls/{pr}", {"base": "feature"}), ("merge", 405, "POST", f"pulls/{pr}/merge", {"do": "merge"}), ("merge by hand", 405, "POST", f"pulls/{pr}/merge", {"do": "manually-merged"}),
    ("update", 403, "POST", f"pulls/{pr}/update", None), ("submit drew's review", 422, "POST", f"pulls/{pr}/reviews/{r}", {"event": "APPROVED"}), ("delete drew's review", 403, "DELETE", f"pulls/{pr}/reviews/{r}", None), ("delete a remark", 403, "DELETE", f"pulls/{pr}/reviews/{r}/comments/{m}", None), ("dismiss", 403, "POST", f"pulls/{pr}/reviews/{r}/dismissals", {}), ("undismiss", 403, "POST", f"pulls/{pr}/reviews/{r}/undismissals", None),
    ("ask for a review", 422, "POST", f"pulls/{pr}/requested_reviewers", {"reviewers": ["robin"]}), ("set another date", 403, "PATCH", f"issues/{i}", {"title": "x", "updated_at": "2027-01-01T00:00:00Z"})]: code("robin can't " + what, wanted, a, sample + p, R, b)
unchanged("robin only reads there", was)
mine = code("robin may open one, but not choose the rest", 201, "POST", sample + "issues", R, {"title": "Robin's", "labels": [label], "milestone": mile, "assignees": ["drew"], "due_date": "2030-01-01T00:00:00Z"})
ok("which is left out", not mine["labels"] and mine["milestone"] is None and mine["assignees"] is None and mine["due_date"] is None, mine); n = mine["number"]
again = code("nor afterwards", 201, "PATCH", f"{sample}issues/{n}", R, {"body": "new", "assignees": ["drew"], "due_date": "2030-01-01T00:00:00Z"}); ok("which does nothing either", again["assignees"] is None and again["due_date"] is None and again["body"] == "new", again)
code("robin's own comment", 201, "POST", f"{sample}issues/{n}/comments", R, {"body": "robin's"}); code("a milestone by itself", 403, "PATCH", f"{sample}issues/{n}", R, {"milestone": mile}); code("drew locks it", 204, "PUT", f"{sample}issues/{n}/lock", D, {"reason": "Spam"}); was = state()
for what, a, p, b in (("comment", "POST", f"issues/{n}/comments", {"body": "x"}), ("react", "POST", f"issues/{n}/reactions", {"content": "heart"}), ("take back", "DELETE", f"issues/{n}/reactions", {"content": "heart"}), ("retitle", "PATCH", f"issues/{n}", {"title": "x"}), ("close", "PATCH", f"issues/{n}", {"state": "closed"})): code("in a locked one robin can't " + what, 403, a, sample + p, R, b)
code("nor review a locked pull request", 204, "PUT", f"{sample}issues/{pr}/lock", D, {"reason": "Spam"}); code("a review there", 403, "POST", f"{sample}pulls/{pr}/reviews", R, {"event": "COMMENT", "body": "x"}); code("unlocked again", 204, "DELETE", f"{sample}issues/{pr}/lock", D)

# a review still being written is its writer's alone
q = code("robin begins one", 200, "POST", f"{sample}pulls/{pr}/reviews", R, {"event": "PENDING", "body": "thinking", "comments": [spot]}); ok("it is pending, and tells nobody", q["state"] == "PENDING" and q["html_url"] == "" and db("SELECT count(*) FROM comment WHERE type = 22 AND review_id = %d" % q["id"]).strip() == "0", q)
k = ask("GET", f"{sample}pulls/{pr}/reviews/{q['id']}/comments", R)[1][0]["id"]; was = state()
for who in (D, None): code("another doesn't see it", 404, "GET", f"{sample}pulls/{pr}/reviews/{q['id']}", who); ok("nor in the list", all(x["id"] != q["id"] for x in ask("GET", f"{sample}pulls/{pr}/reviews", who)[1]))
for a, p, b in (("GET", f"pulls/{pr}/reviews/{q['id']}/comments", None), ("POST", f"pulls/{pr}/reviews/{q['id']}", {"event": "APPROVED"}), ("DELETE", f"pulls/{pr}/reviews/{q['id']}", None), ("PATCH", f"issues/comments/{k}", {"body": "x"}), ("DELETE", f"issues/comments/{k}", None), ("POST", f"issues/comments/{k}/reactions", {"content": "heart"}), ("GET", f"issues/comments/{k}/reactions", None), ("DELETE", f"pulls/{pr}/reviews/{q['id']}/comments/{k}", None)): code(f"nor by {a} {p}", 404, a, sample + p, D, b)
unchanged("a pending review", was); code("robin sends it", 200, "POST", f"{sample}pulls/{pr}/reviews/{q['id']}", R, {"event": "COMMENT"}); code("only once", 422, "POST", f"{sample}pulls/{pr}/reviews/{q['id']}", R, {"event": "COMMENT", "body": "x"})

# what is somewhere else
talk = "repos/drew/talk/"; other = ask("GET", talk + "issues/comments", D)[1][0]["id"]; was = state()
for what, a, p, b in (("a label of another repository", "PATCH", "labels/1", {"name": "x"}), ("a milestone", "PATCH", "milestones/1", {"title": "x"}), ("deleting a milestone", "DELETE", "milestones/1", None), ("a comment", "PATCH", f"issues/comments/{other}", {"body": "x"}), ("deleting a comment", "DELETE", f"issues/comments/{other}", None), ("a comment of another issue", "PATCH", f"issues/{n}/comments/{c}", {"body": "x"}), ("a review", "POST", f"pulls/{pr}/reviews/1", {"event": "COMMENT"}), ("an issue as a pull request", "PATCH", f"pulls/{i}", {"title": "x"}), ("merging an issue", "POST", f"pulls/{i}/merge", {"do": "merge"})): code(what, 404, a, sample + p, D, b)
code("deleting a label of another repository does nothing", 204, "DELETE", sample + "labels/1", D); code("nor does adding one", 200, "POST", f"{sample}issues/{i}/labels", D, {"labels": [1]}); code("a milestone of another repository", 422, "PATCH", f"{sample}issues/{i}", D, {"milestone": 1}); code("no line there", 422, "POST", f"{sample}pulls/{pr}/reviews", D, {"event": "COMMENT", "body": "x", "comments": [{"path": "nothing.txt", "new_position": 1, "body": "x"}]}); code("no commit", 422, "POST", f"{sample}pulls/{pr}/reviews", D, {"event": "COMMENT", "body": "x", "commit_id": "--all"})
for h in ("--all", "main:README.md", "main^", "a..b", "../x", "drew/sample:main", "x" * 5000): ok(f"no branch: {h[:20]}", ask("POST", sample + "pulls", D, {"head": h, "base": "main", "title": "x"})[0] in (404, 422))

# what isn't a body
iss = sample + "issues"
for what, k in (("not JSON", {"raw": b"{"}), ("a list", {"raw": b"[]"}), ("a text", {"raw": b'"x"'}), ("a form", {"raw": b"title=x", "ctype": "application/x-www-form-urlencoded"}), ("no type", {"raw": b'{"title":"x"}', "ctype": "text/plain"}), ("broken UTF-8", {"raw": b'{"title":"\xff\xfe"}'}), ("very deep", {"raw": b'{"title":' + b"[" * 200000}), ("a huge number", {"raw": b'{"title":"x","milestone":1e400}'}), ("a huge whole number", {"raw": b'{"title":"x","milestone":' + b"9" * 5000 + b"}"}), ("nothing", {"raw": b""})): code("refused: " + what, 422, "POST", iss, D, **k)
for b in ({"title": 5}, {"title": None}, {"title": "x", "labels": "bug"}, {"title": "x", "labels": [1.5]}, {"title": "x", "labels": [10 ** 30]}, {"title": "x", "assignees": [1]}, {"title": "x", "assignees": {"a": 1}}, {"title": "x", "closed": "yes"}, {"title": "x", "due_date": "2027-02-30T00:00:00Z"}, {"title": "x", "due_date": 5}, {"title": "   "}, {"title": ""}): code(f"refused: {b}", 422, "POST", iss, D, b)
code("too large", 413, "POST", iss, D, {"title": "x", "body": "x" * 5000000}); code("a milestone without a name", 422, "POST", sample + "milestones", D, {"title": "  "}); code("main into main", 422, "POST", sample + "pulls", D, {"head": "drew:main", "base": "main", "title": "x"})
for p in ("0", "-1", "99999999999999999999", "x", "1%27", "%00"): code(f"issue {p}", 404, "PATCH", f"{iss}/{p}", D, {"title": "x"})
unchanged("what isn't there, or isn't right", was); code("the server is well", 200, "GET", "version")

# blocked by the owner
db("INSERT INTO forgejo_blocked_user (block_id, user_id, created_unix) SELECT 2, 1, 0"); was = state()
for what, a, p, b in (("open an issue", "POST", "issues", {"title": "x"}), ("open a pull request", "POST", "pulls", {"head": "main", "base": "feature", "title": "x"}), ("comment", "POST", f"issues/{i}/comments", {"body": "x"}), ("react", "POST", f"issues/{i}/reactions", {"content": "heart"}), ("react to a comment", "POST", f"issues/comments/{c}/reactions", {"content": "heart"}), ("review", "POST", f"pulls/{pr}/reviews", {"event": "COMMENT", "body": "x"})): code("blocked, robin can't " + what, 403, a, sample + p, R, b)
unchanged("a blocked user", was)

# archived
db("UPDATE repository SET is_archived = 1 WHERE id = 1"); was = state()
for a, p, b in W: code(f"archived, {a} {p}", 423, a, p, D, b)
unchanged("an archived repository", was); db("UPDATE repository SET is_archived = 0 WHERE id = 1")

# protected branches: their rules aren't checked yet
db("INSERT INTO protected_branch (repo_id, branch_name) VALUES (1, 'main')"); ask("POST", f"{sample}pulls/{pr}/merge", D, {"do": "merge"}); was = state(); code("no merge into a repository with protected branches", 405, "POST", f"{sample}pulls/{pr}/merge", D, {"do": "merge", "force_merge": True}); unchanged("a protected branch", was)
print(f"{count} checks: {bad} failed"); sys.exit(bad > 0)
