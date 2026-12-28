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
TABLES = "issue comment label milestone reaction issue_label issue_assignees issue_watch pull_request review branch notification action issue_content_history release attachment renamed_branch repository".split()
def state(): return hashlib.sha256(db(";".join(f"SELECT '{t}'; SELECT * FROM `{t}`" for t in TABLES)).encode()).hexdigest() + str(subprocess.run(["podman", "exec", "forgerbil-dev", "sh", "-c", "for r in /var/lib/gitea/git/repositories/*/*.git; do git -c safe.directory='*' -C $r for-each-ref; done"], capture_output=True, text=True).stdout)
def unchanged(name, was): ok("nothing changed: " + name, state() == was)

# every address that changes something: (method, address, a body that would do, who has to write there at least)
sample = "repos/drew/sample/"; README = ask("GET", sample + "contents/README.md")[1]["sha"]; is_code = lambda p: re.search("/(contents|branches|tags|releases)", p)
def writes(r, i, pr, c, review, remark, label, mile, rel=1, file=1):
    return [(m, r + p, b) for m, p, b in [("POST", "issues", {"title": "x"}), ("PATCH", f"issues/{i}", {"title": "x"}), ("DELETE", f"issues/{i}", None), ("POST", f"issues/{i}/deadline", {"due_date": "2030-01-01T00:00:00Z"}), ("PUT", f"issues/{i}/lock", {"reason": "Spam"}), ("DELETE", f"issues/{i}/lock", None), ("POST", f"issues/{i}/pin", None), ("DELETE", f"issues/{i}/pin", None), ("PATCH", f"issues/{i}/pin/1", None),
      ("POST", f"issues/{i}/labels", {"labels": [label]}), ("PUT", f"issues/{i}/labels", {"labels": [label]}), ("DELETE", f"issues/{i}/labels", None), ("DELETE", f"issues/{i}/labels/{label}", None), ("PUT", f"issues/{i}/subscriptions/drew", None), ("DELETE", f"issues/{i}/subscriptions/drew", None), ("POST", f"issues/{i}/reactions", {"content": "heart"}), ("DELETE", f"issues/{i}/reactions", {"content": "heart"}),
      ("POST", f"issues/{i}/comments", {"body": "x"}), ("PATCH", f"issues/comments/{c}", {"body": "x"}), ("DELETE", f"issues/comments/{c}", None), ("PATCH", f"issues/{i}/comments/{c}", {"body": "x"}), ("DELETE", f"issues/{i}/comments/{c}", None), ("POST", f"issues/comments/{c}/reactions", {"content": "heart"}), ("DELETE", f"issues/comments/{c}/reactions", {"content": "heart"}),
      ("POST", "labels", {"name": "x", "color": "#abc"}), ("PATCH", f"labels/{label}", {"name": "x"}), ("DELETE", f"labels/{label}", None), ("POST", "milestones", {"title": "x"}), ("PATCH", f"milestones/{mile}", {"title": "x"}), ("DELETE", f"milestones/{mile}", None),
      ("POST", "pulls", {"head": "feature", "base": "main", "title": "x"}), ("PATCH", f"pulls/{pr}", {"title": "x"}), ("POST", f"pulls/{pr}/merge", {"do": "merge"}), ("DELETE", f"pulls/{pr}/merge", None), ("POST", f"pulls/{pr}/update", None), ("POST", f"pulls/{pr}/reviews", {"event": "COMMENT", "body": "x"}), ("POST", f"pulls/{pr}/reviews/{review}", {"event": "COMMENT", "body": "x"}), ("DELETE", f"pulls/{pr}/reviews/{review}", None),
      ("POST", f"pulls/{pr}/reviews/{review}/comments", {"path": "proposal.txt", "new_position": 1, "body": "x"}), ("DELETE", f"pulls/{pr}/reviews/{review}/comments/{remark}", None), ("POST", f"pulls/{pr}/reviews/{review}/dismissals", {"message": "x"}), ("POST", f"pulls/{pr}/reviews/{review}/undismissals", None), ("POST", f"pulls/{pr}/requested_reviewers", {"reviewers": ["robin"]}), ("DELETE", f"pulls/{pr}/requested_reviewers", {"reviewers": ["robin"]}),
      ("POST", "contents", {"files": [{"operation": "create", "path": "x.txt", "content": "eA=="}]}), ("POST", "contents/x.txt", {"content": "eA=="}), ("PUT", "contents/README.md", {"content": "eA==", "sha": README}), ("DELETE", "contents/README.md", {"sha": README}),
      ("POST", "branches", {"new_branch_name": "x"}), ("PATCH", "branches/feature", {"name": "x"}), ("DELETE", "branches/feature", None), ("POST", "tags", {"tag_name": "x"}), ("DELETE", "tags/loose", None),
      ("POST", "releases", {"tag_name": "x"}), ("PATCH", f"releases/{rel}", {"name": "x"}), ("DELETE", f"releases/{rel}", None), ("DELETE", "releases/tags/one", None), ("POST", f"releases/{rel}/assets?name=x", None), ("PATCH", f"releases/{rel}/assets/{file}", {"name": "x"}), ("DELETE", f"releases/{rel}/assets/{file}", None)]]

# all of them are here: as many as the port defines
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); src = "".join(open(f"{root}/src/server/{f}.ss").read() for f in ("api-write", "api-pulls", "api-code", "api-releases"))
plain_name = lambda p: re.sub(r"(?<!releases)/(contents|branches|tags)/.+", r"/\1/*", re.sub("releases/tags/.+", "releases/tags/:", re.sub(r"/(releases|assets)/\d+", r"/\1/:", p.partition("?")[0])))
made = re.findall(r'\(define-repo-change! "(\w+)" "([^"]+)"', src) + [(m, "issues/:/labels") for m in re.findall(r'\(define-labels! "(\w+)"', src)] + [(m, "pulls/:" + p) for m, p in re.findall(r'\(define-pull-change! "(\w+)" "([^"]*)"', src)]
gone = lambda p: plain_name(re.sub(r"/(issues|pulls|labels|milestones|comments|reviews|pin)/\d+", r"/\1/:", re.sub(r"/(issues|pulls|labels|milestones|comments|reviews|pin)/\d+", r"/\1/:", re.sub("subscriptions/drew", "subscriptions/:", p))))[len(sample):]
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
rel = made_id(code("a release", 201, "POST", sample + "releases", D, {"tag_name": "one", "name": "One"})); file = code("its file", 201, "POST", f"{sample}releases/{rel}/assets?name=page.html", D, raw=b"<script>alert(1)</script>", ctype="application/octet-stream")
code("a tag", 201, "POST", sample + "tags", D, {"tag_name": "loose"}); W = writes(sample, i, pr, c, r, m, label, mile, rel, file["id"])
secret = [(a, p.replace("drew/sample", "drew/secret"), b) for a, p, b in W]; pulls = lambda p: "/pulls" in p or is_code(p)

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
for a, p, b in W[:6] + W[-6:]: code(f"the pages' cookie, {a} {p}", 401, a, p, None, b, opener=jar)

# robin, who only reads there
for what, wanted, a, p, b in [("edit an issue", 403, "PATCH", f"issues/{i}", {"title": "x"}), ("close one", 403, "PATCH", f"issues/{i}", {"state": "closed"}), ("set a milestone", 403, "PATCH", f"issues/{i}", {"milestone": mile}), ("delete one", 403, "DELETE", f"issues/{i}", None), ("a deadline", 403, "POST", f"issues/{i}/deadline", {}), ("lock", 403, "PUT", f"issues/{i}/lock", {"reason": "x"}), ("unlock", 403, "DELETE", f"issues/{i}/lock", None),
    ("pin", 403, "POST", f"issues/{i}/pin", None), ("unpin", 403, "DELETE", f"issues/{i}/pin", None), ("move a pin", 403, "PATCH", f"issues/{i}/pin/1", None), ("add labels", 403, "POST", f"issues/{i}/labels", {"labels": [label]}), ("replace labels", 403, "PUT", f"issues/{i}/labels", {"labels": [label]}), ("clear labels", 403, "DELETE", f"issues/{i}/labels", None), ("drop a label", 403, "DELETE", f"issues/{i}/labels/{label}", None),
    ("follow for drew", 403, "PUT", f"issues/{i}/subscriptions/drew", None), ("edit a comment", 403, "PATCH", f"issues/comments/{c}", {"body": "x"}), ("delete a comment", 403, "DELETE", f"issues/comments/{c}", None), ("make a label", 403, "POST", "labels", {"name": "x", "color": "#abc"}), ("change a label", 403, "PATCH", f"labels/{label}", {"name": "x"}), ("delete a label", 403, "DELETE", f"labels/{label}", None),
    ("make a milestone", 403, "POST", "milestones", {"title": "x"}), ("change one", 403, "PATCH", f"milestones/{mile}", {"title": "x"}), ("delete a milestone", 403, "DELETE", f"milestones/{mile}", None), ("edit a pull request", 403, "PATCH", f"pulls/{pr}", {"title": "x"}), ("retarget it", 403, "PATCH", f"pulls/{pr}", {"base": "feature"}), ("merge", 405, "POST", f"pulls/{pr}/merge", {"do": "merge"}), ("merge by hand", 405, "POST", f"pulls/{pr}/merge", {"do": "manually-merged"}),
    ("update", 403, "POST", f"pulls/{pr}/update", None), ("submit drew's review", 422, "POST", f"pulls/{pr}/reviews/{r}", {"event": "APPROVED"}), ("delete drew's review", 403, "DELETE", f"pulls/{pr}/reviews/{r}", None), ("delete a remark", 403, "DELETE", f"pulls/{pr}/reviews/{r}/comments/{m}", None), ("dismiss", 403, "POST", f"pulls/{pr}/reviews/{r}/dismissals", {}), ("undismiss", 403, "POST", f"pulls/{pr}/reviews/{r}/undismissals", None),
    ("ask for a review", 422, "POST", f"pulls/{pr}/requested_reviewers", {"reviewers": ["robin"]}), ("set another date", 403, "PATCH", f"issues/{i}", {"title": "x", "updated_at": "2027-01-01T00:00:00Z"})]: code("robin can't " + what, wanted, a, sample + p, R, b)
for a, p, b in W:
    if is_code(p): code(f"robin can't {a} {p}", 403, a, p, R, b)
unchanged("robin only reads there", was)
mine = code("robin may open one, but not choose the rest", 201, "POST", sample + "issues", R, {"title": "Robin's", "labels": [label], "milestone": mile, "assignees": ["drew"], "due_date": "2030-01-01T00:00:00Z"})
ok("which is left out", not mine["labels"] and mine["milestone"] is None and mine["assignees"] is None and mine["due_date"] is None, mine); n = mine["number"]
again = code("nor afterwards", 201, "PATCH", f"{sample}issues/{n}", R, {"body": "new", "assignees": ["drew"], "due_date": "2030-01-01T00:00:00Z"}); ok("which does nothing either", again["assignees"] is None and again["due_date"] is None and again["body"] == "new", again)
own = code("robin's own comment", 201, "POST", f"{sample}issues/{n}/comments", R, {"body": "robin's"})["id"]; code("a milestone by itself", 403, "PATCH", f"{sample}issues/{n}", R, {"milestone": mile}); code("drew locks it", 204, "PUT", f"{sample}issues/{n}/lock", D, {"reason": "Spam"}); was = state()
for what, a, p, b in (("comment", "POST", f"issues/{n}/comments", {"body": "x"}), ("react", "POST", f"issues/{n}/reactions", {"content": "heart"}), ("take back", "DELETE", f"issues/{n}/reactions", {"content": "heart"}), ("retitle", "PATCH", f"issues/{n}", {"title": "x"}), ("close", "PATCH", f"issues/{n}", {"state": "closed"}), ("change a comment", "PATCH", f"issues/comments/{own}", {"body": "x"}), ("delete one", "DELETE", f"issues/comments/{own}", None)): code("in a locked one robin can't " + what, 403, a, sample + p, R, b)
poster = db(f"SELECT poster_id FROM issue WHERE repo_id = 1 AND `index` = {pr}").strip(); db(f"UPDATE issue SET poster_id = 2 WHERE repo_id = 1 AND `index` = {pr}"); ok("robin's pull request: no date by who only reads", code("robin changes it", 201, "PATCH", f"{sample}pulls/{pr}", R, {"due_date": "2030-01-01T00:00:00Z"})["due_date"] is None)
given = code("robin's review", 200, "POST", f"{sample}pulls/{pr}/reviews", R, {"event": "COMMENT", "body": "seen"})["id"]
code("nor review a locked pull request", 204, "PUT", f"{sample}issues/{pr}/lock", D, {"reason": "Spam"}); code("a review there", 403, "POST", f"{sample}pulls/{pr}/reviews", R, {"event": "COMMENT", "body": "x"}); code("nor delete one", 403, "DELETE", f"{sample}pulls/{pr}/reviews/{given}", R); code("nor retitle it", 403, "PATCH", f"{sample}pulls/{pr}", R, {"title": "x"}); code("nor lead it elsewhere", 403, "PATCH", f"{sample}pulls/{pr}", R, {"base": "x"}); db(f"UPDATE issue SET poster_id = {poster} WHERE repo_id = 1 AND `index` = {pr}"); code("unlocked again", 204, "DELETE", f"{sample}issues/{pr}/lock", D)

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

# code: names and contents that aren't any
was = state(); files = sample + "contents"
for p in (".git/config", "a/.git/x", ".GIT/x", "a/%2e%2e/%2e%2e/x", "%2e%2e/x", "a%00b", "README.md/x", "docs%0a/../x"): ok(f"no file {p}", ask("POST", f"{files}/{p}", D, {"content": "eA=="})[0] in (400, 404, 422))
for p in (".git/config", "../x", "/", "", ".", "a/../b", "x\0y", "x" * 501, 5, None): ok(f"nor among several: {str(p)[:12]!r}", (s := ask("POST", files, D, {"files": [{"operation": "create", "path": "fine.txt", "content": "eA=="}, {"operation": "create", "path": p, "content": "eA=="}]}))[0] == 422, s)
for what, b in (("not base64", {"content": "e"}), ("nor this", {"content": "eA=!"}), ("nor this", {"content": "=eA="}), ("a number", {"content": 5}), ("an author that is a text", {"content": "eA==", "author": "drew"}), ("a wrong time", {"content": "eA==", "dates": {"author": "yesterday"}}), ("a branch that isn't there", {"content": "eA==", "branch": "nowhere"}), ("no body", None)):
    ok(what, (s := ask("POST", files + "/new.txt", D, b, **({"raw": b"", "ctype": None} if b is None else {})))[0] in (404, 422), s)
code("an old sha", 409, "PUT", files + "/README.md", D, {"content": "eA==", "sha": "0" * 40}); code("deleting with one", 400, "DELETE", files + "/README.md", D, {"sha": "0" * 40}); code("no sha", 422, "PUT", files + "/README.md", D, {"content": "eA=="})
odd = ("--all", "-d", "a b", "a..b", "x.lock", "a//b", "/a", "a/", "a~1", "a^", "a:b", "a\\b", "a?", "a*", "a[", "@{-1}", "x\n", "x\0", ".a", "a.", "x" * 300, "")
for n in odd:
    for what, p, b in (("branch", "branches", {"new_branch_name": n}), ("branch by a file", "contents/new.txt", {"content": "eA==", "new_branch": n or ".."}), ("new name", None, {"name": n}), ("tag", "tags", {"tag_name": n}), ("release", "releases", {"tag_name": n})):
        ok(f"no {what} {n[:9]!r}", (s := ask("POST", sample + p, D, b) if p else ask("PATCH", sample + "branches/feature", D, b))[0] in (400, 422), s)
for n in ("--all", "main^{tree}", "main:README.md", "a..b", "nowhere", "0" * 40, README, "main\0x", "main\n"):
    for what, p, b in (("branch", "branches", {"new_branch_name": "x", "old_ref_name": n}), ("tag", "tags", {"tag_name": "x", "target": n}), ("release", "releases", {"tag_name": "x", "target_commitish": n})): ok(f"no {what} at {n[:14]}", (s := ask("POST", sample + p, D, b))[0] in (404, 422), s)
code("the home branch stays", 403, "DELETE", sample + "branches/main", D); code("a release's tag stays", 409, "DELETE", sample + "tags/one", D); code("a release twice", 409, "POST", sample + "releases", D, {"tag_name": "one"})
unchanged("what isn't a name or a content", was)
for what, p, b in (("a file's words", "contents/nul.txt", {"content": "eA==", "new_branch": "nul", "message": "a\0b"}), ("a tag's", "tags", {"tag_name": "nul", "message": "a\0b"}), ("a release's", "releases", {"tag_name": "nul-2", "name": "a\0b", "body": "a\0b"})): ok(f"a NUL in {what} is no crash", (s := ask("POST", sample + p, D, b))[0] in (201, 422), s)
for p in ("releases/tags/a%00b", "tags/a%00b", "branches/a%00b", "releases?q=a%00b", "contents/a%00b"): code(f"nor is {p}", 404, "GET", sample + p, D)
evil = "Ann\ncommitter Eve <eve@example.test> 1 +0000\n\nx"; s = code("an author with lines in the name", 201, "POST", files + "/evil.txt", D, {"content": "eA==", "new_branch": "evil", "author": {"name": evil, "email": "a@b.test>\nx"}})
ok("is one line", "\n" not in s["commit"]["author"]["name"] + s["commit"]["author"]["email"] and s["commit"]["message"].strip() == "Add evil.txt" and len(s["commit"]["parents"]) == 1, s["commit"])

# releases: drafts are for those who may write, files for who may read, and what is sent is never a page of ours
def page(p, who=None):
    try: a = urllib.request.urlopen(urllib.request.Request(B + p, headers={"Authorization": "token " + T[who]} if who else {}), timeout=30)
    except urllib.error.HTTPError as e: a = e
    a.read(); return a.status, a.headers
kept = lambda: int(subprocess.run(["podman", "unshare", "sh", "-c", f"find {S}/copy/data/attachments -type f 2>/dev/null | wc -l"], capture_output=True, text=True).stdout) - int(db("SELECT count(*) FROM attachment WHERE external_url = '' OR external_url IS NULL")); before = kept()
draft = made_id(code("a draft", 201, "POST", sample + "releases", D, {"tag_name": "two", "draft": True})); hidden = code("with a file", 201, "POST", f"{sample}releases/{draft}/assets?name=d.txt", D, raw=b"d"); own = "repos/drew/secret/"
code("a first file there", 201, "POST", own + "contents/a.txt", D, {"content": "eA=="}); private = made_id(code("one in a private repository", 201, "POST", own + "releases", D, {"tag_name": "p1"})); theirs = code("with a file", 201, "POST", f"{own}releases/{private}/assets?name=p.txt", D, raw=b"p"); was = state()
for who in (None, "robin-all", "public"):
    for p in (f"releases/{draft}", "releases/tags/two", f"releases/{draft}/assets", f"releases/{draft}/assets/{hidden['id']}"): ok(f"{who}: no draft at {p}", (s := ask("GET", sample + p, who))[0] == 404 or who == "public" and s[0] in (200, 404), s)
    if who != "public": ok(f"{who}: not in the list", all(x["id"] != draft for x in ask("GET", sample + "releases", who)[1])); code(f"{who}: no private release", 404, "GET", f"{own}releases/{private}", who)
    if who != "public": ok(f"{who}: nor its file", page("/attachments/" + hidden["uuid"], who)[0] == 404 and page("/attachments/" + theirs["uuid"], who)[0] == 404 and page("/drew/sample/releases/download/two/d.txt", who)[0] == 404 and page("/drew/secret/releases/download/p1/p.txt", who)[0] == 404)
for who in ("public", "read-user", "read-issue", "misc", "one-write"): ok(f"{who}: a token that doesn't reach a private file", (s := page("/attachments/" + theirs["uuid"], who))[0] in (403, 404) or who == "one-write", s[0])
s = page("/attachments/" + file["uuid"]); ok("a file of HTML isn't shown as a page", s[0] == 200 and ("html" not in s[1]["Content-Type"] or "sandbox" in (s[1]["Content-Security-Policy"] or "")), dict(s[1])); ok("nor guessed at", s[1]["X-Content-Type-Options"] == "nosniff", dict(s[1]))
for u in ("..%2f..%2fdata%2fforgejo.db", "%2e%2e", "x", file["uuid"].upper() + "x", file["uuid"][:-1], "0" * 36): ok(f"no file {u[:12]}", page("/attachments/" + u)[0] == 404)
db(f"UPDATE attachment SET download_count = 0"); was = state()
for a, p, b in (("GET", f"releases/{rel}/assets/{hidden['id']}", None), ("PATCH", f"releases/{rel}/assets/{hidden['id']}", {"name": "x"}), ("DELETE", f"releases/{rel}/assets/{theirs['id']}", None), ("DELETE", f"releases/{private}", None), ("PATCH", f"releases/{private}", {"name": "x"}), ("POST", f"releases/{private}/assets?name=x", None)): code(f"somewhere else, {a} {p}", 404, a, sample + p, D, b)
up = f"{sample}releases/{rel}/assets"; F = "multipart/form-data; boundary=XyZ"; part = lambda n, d, f=None: b'--XyZ\r\nContent-Disposition: form-data; name="' + n.encode() + (b'"; filename="' + f.encode() if f else b"") + b'"\r\n\r\n' + d + b"\r\n"; end = b"--XyZ--\r\n"
for what, wanted, k in (("no name", 400, {"raw": b"x"}), ("a form that ends early", 400, {"raw": part("attachment", b"x", "a.txt"), "ctype": F}), ("one without its boundary", 400, {"raw": end, "ctype": "multipart/form-data"}), ("an empty one", 400, {"raw": end, "ctype": F}), ("two files", 400, {"raw": part("attachment", b"x", "a") + part("attachment", b"y", "b") + end, "ctype": F}),
    ("a file and an address", 400, {"raw": part("attachment", b"x", "a") + part("external_url", b"https://example.test/") + end, "ctype": F}), ("too many parts", 400, {"raw": part("x", b"") * 50 + end, "ctype": F}), ("a very long name", 400, {"raw": part("name", b"x" * 9999) + part("attachment", b"x", "a") + end, "ctype": F})): code(what, wanted, "POST", up, D, **k)
for u in ("javascript:alert(1)", "data:text/html,x", "/etc/passwd", "file:///etc/passwd", "x"): code(f"no address {u}", 400, "POST", up, D, raw=part("external_url", u.encode()) + end, ctype=F)
code("an address for a file", 400, "PATCH", f"{up}/{file['id']}", D, {"browser_download_url": "https://example.test/"}); unchanged("releases", was); ok("no file is left behind", kept() == before == 0, (kept(), before))

# a refusal arrives even when nobody read what was sent
for _ in range(40): code("refused with 300 kB on the way", 401, "POST", sample + "contents/x.txt", None, raw=b"x" * 300000)

# archived
db("UPDATE repository SET is_archived = 1 WHERE id = 1"); was = state()
for a, p, b in W: code(f"archived, {a} {p}", 423, a, p, D, b)
unchanged("an archived repository", was); db("UPDATE repository SET is_archived = 0 WHERE id = 1")

# rules that let nobody
db("INSERT INTO protected_branch (repo_id, branch_name, enable_merge_whitelist) VALUES (1, '**', TRUE); INSERT INTO protected_tag (repo_id, name_pattern) VALUES (1, '*')"); ask("POST", f"{sample}pulls/{pr}/merge", D, {"do": "merge"}); was = state(); code("no merge into a repository with protected branches", 405, "POST", f"{sample}pulls/{pr}/merge", D, {"do": "merge", "force_merge": True}); unchanged("a protected branch", was)
for a, p, b in W:
    if is_code(p) and "/assets" not in p and a + p.split("/")[3] not in ("PATCHreleases", "DELETEreleases"): code(f"protected, {a} {p}", 422 if "/tags" in p or "/releases" in p else 403, a, p, D, b)
unchanged("a repository with protected branches", was)
print(f"{count} checks: {bad} failed"); sys.exit(bad > 0)
