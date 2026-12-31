#!/usr/bin/env python3
"""protection-refusals.py: what rules for branches and tags must keep from happening, and who must not change them: by git, the API and the pages, and that
nothing moved. Alone, on a fresh port (3018) with the tokens of test/data/make-tokens.py: it changes the copy's database."""
import base64, importlib.util, json, os, re, subprocess, sys, tempfile, threading, time, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
B = w.OURS; TOKENS = json.load(open(f"{w.SCRATCH}/tokens.json")); bad = count = 0; T = "/drew/talk"; A = "repos/drew/talk/"; ROOT = f"{w.SCRATCH}/{w.FOLDER[B]}"; b64 = lambda s: base64.b64encode(s.encode()).decode()
def is_(name, want, got):
    global bad, count; count += 1
    if want != got: bad += 1; print(f"FAILED {name}: {str(got)[:300]}, not {want}")
def db(sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{ROOT}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
def refs(repo="drew/talk"): return subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", f"{ROOT}/git/repositories/{repo}.git", "for-each-ref"], capture_output=True, text=True, check=True).stdout
def state(): return "\n".join(db(f"SELECT * FROM {t} ORDER BY 1, 2, 3") for t in ("protected_branch", "protected_tag", "branch", "release", "pull_request", "review", "repository")) + refs() + refs("guild/closed")
def unchanged(what, was): now = state(); is_("nothing changed: " + what, [], [l for l in set(was.split("\n")) ^ set(now.split("\n"))][:4])
openers = {None: urllib.request.build_opener(w.Stay())}
def page(who, path, form=None, headers={}):
    o = openers.get(who) or openers.setdefault(who, w.signed(B, who)); h = {**({} if form is None else {"Origin": B, "Content-Type": "application/x-www-form-urlencoded"}), **headers}
    try: r = o.open(urllib.request.Request(B + path, None if form is None else urllib.parse.urlencode(form).encode(), h), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode("utf8", "replace")
def api(who, method, path, fields=None, status=True):
    h = {"Content-Type": "application/json", **({"Authorization": "token " + TOKENS[who]} if who else {})}
    try: r = urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/{path}", None if fields is None else json.dumps(fields).encode(), h, method=method), timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read().decode("utf8", "replace"); return r.status if status else (r.status, t)
work = tempfile.TemporaryDirectory(dir=w.SCRATCH); C = work.name + "/c"
def git(*a, check=True, where=None):
    env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0", GIT_AUTHOR_NAME="x", GIT_AUTHOR_EMAIL="x@example.test", GIT_COMMITTER_NAME="x", GIT_COMMITTER_EMAIL="x@example.test")
    r = subprocess.run(["git", *(["-C", where or C]), *a], env=env, capture_output=True, text=True, timeout=60)
    if check and r.returncode: raise RuntimeError(f"git {a}: {r.stderr}")
    return r
url = lambda who="drew", repo="drew/talk", secret=w.PASS: f"http://{who}:{secret}@{B[7:]}/{repo}.git"
def push(who, *specs, repo="drew/talk", secret=w.PASS): return git("push", "-q", url(who, repo, secret), *specs, check=False)
def commit(name, text, message="x"): os.makedirs(os.path.dirname(f"{C}/{name}"), exist_ok=True); open(f"{C}/{name}", "w").write(text); git("add", "-A"); git("commit", "-q", "-m", message)
def refused(name, words, who, *specs, **k):
    r = push(who, *specs, **k); is_("push: " + name, True, r.returncode != 0 and words in r.stderr and "Traceback" not in r.stderr or (r.returncode, r.stderr[:200]))
git("clone", "-q", url(), "c", where=work.name)

# who may not see or change rules
rule = {"rule_name": "main", "enable_push": False}
is_("a rule", 201, api("all", "POST", A + "branch_protections", rule)); is_("a tag's", 201, api("all", "POST", A + "tag_protections", {"name_pattern": "v*", "whitelist_usernames": ["robin"]}))
rid, tid = db("SELECT max(id) FROM protected_branch"), db("SELECT max(id) FROM protected_tag"); was = state()
ADDRESSES = [("GET", "branch_protections", None), ("GET", "branch_protections/main", None), ("POST", "branch_protections", {"rule_name": "z"}), ("PATCH", "branch_protections/main", {"enable_push": True}), ("DELETE", "branch_protections/main", None),
             ("GET", "tag_protections", None), ("GET", "tag_protections/" + tid, None), ("POST", "tag_protections", {"name_pattern": "z", "whitelist_usernames": ["robin"]}), ("PATCH", "tag_protections/" + tid, {"name_pattern": "z"}), ("DELETE", "tag_protections/" + tid, None)]
for m, p, f in ADDRESSES:
    for who, want in (("robin-all", 403), (None, 401), ("kim-all", 403), ("read-issue", 403), ("read-user", 403), ("misc", 403), ("one-repo", 403), ("one-write", 403)): is_(f"{who} {m} {p}", want, api(who, m, A + p, f))
    if m != "GET": is_(f"a token that reads: {m} {p}", 403, api("read-repo", m, A + p, f))
    is_(f"not another repository's: {m} {p}", 404 if ("/" in p) else 200 if m == "GET" else None, api("all", m, "repos/drew/sample/" + p, f) if "/" in p or m == "GET" else None)
    is_(f"a private one isn't there: {m} {p}", 404, api("robin-all", m, "repos/drew/secret/" + p, f)); is_(f"nor for a visitor: {m} {p}", 404, api(None, m, "repos/drew/secret/" + p, f))
is_("a session is no token", 401, page("drew", "/api/v1/" + A + "branch_protections")[0])
FORMS = [("/settings/branches", {"action": "default_branch", "branch": "clash"}), ("/settings/branches/edit", {"rule_name": "z", "enable_push": "all"}), ("/settings/branches/edit", {"rule_name": "main", "rule_id": rid, "enable_push": "all"}), (f"/settings/branches/{rid}/delete", {}),
         ("/settings/tags", {"name_pattern": "z"}), ("/settings/tags/" + tid, {"name_pattern": "z"}), ("/settings/tags/delete", {"id": tid})]
for p, f in FORMS:
    is_("robin's form " + p, 404, page("robin", T + p, f)[0]); is_("a visitor's " + p, 303, page(None, T + p, f)[0]); is_("another site's " + p, 403, page("drew", T + p, f, {"Sec-Fetch-Site": "cross-site"})[0]); is_("another origin's " + p, 403, page("drew", T + p, f, {"Origin": "http://evil.test"})[0])
    is_("a private repository's " + p, 404, page("robin", "/drew/secret" + p, f)[0])
    if "tag" in p and p != "/settings/tags" or "delete" in p: page("drew", "/drew/sample" + p, f)   # the number belongs to another repository
for p in ("", "/branches", "/branches/edit", "/branches/edit?rule_name=main", "/tags", "/tags/" + tid): is_("robin's page " + p, 404, page("robin", T + "/settings" + p)[0]); is_("a visitor's " + p, 303, page(None, T + "/settings" + p)[0])
unchanged("who may not", was)
# odd ones
for f, want in (({"rule_name": "x" * 300}, 422), ({"rule_name": "a\0b"}, 422), ({"rule_name": 5}, 422), ({"rule_name": "z", "required_approvals": "1"}, 422), ({"rule_name": "z", "push_whitelist_usernames": "robin"}, 422), ({"rule_name": "z", "push_whitelist_usernames": [1]}, 422), ({"rule_name": "z", "status_check_contexts": ["["]}, 422)): is_(f"no such rule {str(f)[:60]}", want, api("all", "POST", A + "branch_protections", f))
for f, want in (({"name_pattern": "/(/", "whitelist_usernames": ["robin"]}, 422), ({"name_pattern": "[", "whitelist_usernames": ["robin"]}, 422), ({"name_pattern": "x" * 300, "whitelist_usernames": ["robin"]}, 422)): is_(f"no such tag's {str(f)[:60]}", want, api("all", "POST", A + "tag_protections", f))
is_("nor changed into one", 422, api("all", "PATCH", f"{A}tag_protections/{tid}", {"name_pattern": "("[:0] + "["})); is_("by the page neither", True, "flash-error" in page("drew", T + "/settings/tags", {"name_pattern": "/(/"})[1]); unchanged("odd ones", was)
evil = "<img src=x onerror=alert(1)>\"'"; page("drew", T + "/settings/branches/edit", {"rule_name": evil, "protected_file_patterns": evil, "enable_status_check": "on", "status_check_contexts": evil}); page("drew", T + "/settings/tags", {"name_pattern": evil})
for p in ("/branches", "/branches/edit?rule_name=" + urllib.parse.quote(evil), "/tags", "/tags/" + db("SELECT max(id) FROM protected_tag")): t = page("drew", T + "/settings" + p)[1]; is_("no HTML of a rule's in " + p, (False, True), ("<img src=x" in t, "&lt;img" in t))
db(f"DELETE FROM protected_branch WHERE id > {rid}; DELETE FROM protected_tag WHERE id > {tid}", True)

# pushes
was = state(); git("checkout", "-q", "-B", "w", "origin/main"); commit("a.txt", "1\n"); no = "protected branch main"
for who in ("drew", "robin"): refused(who, no, who, "HEAD:main"); refused(who + " by force", no, who, "-f", "HEAD:main"); refused("another case", "protected branch Main", who, "HEAD:Main"); refused("and MAIN", "protected branch MAIN", who, "HEAD:refs/heads/MAIN")
refused("with a token", no, "drew", "HEAD:main", secret=TOKENS["all"]); refused("one of two takes both", no, "drew", "HEAD:other", "HEAD:main"); refused("without it", "cannot be deleted", "drew", ":main"); refused("all at once", no, "drew", "--atomic", "HEAD:other", "HEAD:main")
refused("a tag", "Tag v9 is protected", "drew", "HEAD:refs/tags/v9"); refused("for review, without a topic", "topic", "drew", "HEAD:refs/for/main"); refused("a pull request's", "", "drew", "HEAD:refs/pull/30/head"); refused("by options", no, "drew", "-o", "force-push=true", "HEAD:main"); refused("the repository's settings by options", "", "drew", "-o", "repo.private=true", "HEAD:other"); unchanged("pushes", was)
# rewritten or thrown away
rules = lambda **k: (db(f"DELETE FROM protected_branch", True), is_(f"rule {k}", 201, api("all", "POST", A + "branch_protections", {"enable_push": True, **k})))
rules(rule_name="k/**"); is_("a new one", 0, push("drew", "HEAD:k/a/b").returncode); was = state()
refused("back", "force push", "drew", "-f", "HEAD~1:k/a/b"); refused("another history", "force push", "drew", "-f", "origin/clash:k/a/b"); refused("gone", "protected from deletion", "drew", ":k/a/b"); is_("nor by the API", 403, api("all", "DELETE", A + "branches/k/a/b")); is_("nor renamed away", 403, api("all", "PATCH", A + "branches/k/a/b", {"name": "free"})); unchanged("a branch with a rule", was)
# lists: only for who may write
rules(rule_name="main", enable_push_whitelist=True, push_whitelist_usernames=["robin"]); db("UPDATE protected_branch SET whitelist_user_i_ds = '[2,7]', merge_whitelist_user_i_ds = '[7]', enable_merge_whitelist = 1", True); was = state()
refused("not in the list", no, "drew", "HEAD:main"); refused("in the list, without the right", "", "kim", "HEAD:main"); db("UPDATE access SET mode = 1 WHERE user_id = 2 AND repo_id = 5; UPDATE collaboration SET mode = 1 WHERE user_id = 2 AND repo_id = 5", True); refused("in the list, the right is gone", "", "robin", "HEAD:main")
is_("nor merge", 405, api("robin-all", "POST", A + "pulls/30/merge", {"do": "merge"})); db("UPDATE access SET mode = 2 WHERE user_id = 2 AND repo_id = 5; UPDATE collaboration SET mode = 2 WHERE user_id = 2 AND repo_id = 5", True); is_("not in the merging list", 405, api("all", "POST", A + "pulls/30/merge", {"do": "merge", "force_merge": True})); unchanged("lists", was)
# files
rules(rule_name="main", enable_push=False, protected_file_patterns="**.LOCK;/secret/**;.forgejo/**", unprotected_file_patterns="docs/**;**.lock"); was = state(); f = {"content": b64("x\n")}
for name in ("x.txt", "a.lock", "docs/../x.txt", "docs/a.lock", "docs", "Docs/A.LOCK"): is_("no file " + name, True, api("all", "POST", A + "contents/" + urllib.parse.quote(name), f) in (403, 404, 409, 422))
is_("nor moved out of the free ones", 403, api("all", "POST", A + "contents", {"files": [{"operation": "create", "path": "docs/ok.md", **f}, {"operation": "create", "path": "x.txt", **f}]})); is_("nor on a new branch with a rule", True, api("all", "POST", A + "contents/x.txt", {**f, "new_branch": "MAIN"}) in (403, 409, 422))
for name in ("deep/er/YARN.lock", ".forgejo/workflows/x.yml"): git("reset", "-q", "--hard", "origin/main"); commit(name, "1\n"); refused("a kept file " + name, "", "drew", "HEAD:main")
git("reset", "-q", "--hard", "origin/main"); commit("docs/a.md", "1\n"); commit("b.txt", "1\n"); refused("free and others", no, "drew", "HEAD:main"); git("reset", "-q", "--hard", "HEAD~1"); git("mv", "README.md", "docs/README.md"); git("commit", "-qm", "moved"); refused("a file moved among the free ones", no, "drew", "HEAD:main"); unchanged("files", was)
git("reset", "-q", "--hard", "HEAD~1"); is_("a free one", 0, push("drew", "HEAD:main").returncode)
# signatures can't be checked: nothing new goes in
rules(rule_name="main", require_signed_commits=True); time.sleep(1); was = state(); commit("docs/c.md", "1\n"); refused("unsigned", "unverified commit", "drew", "HEAD:main"); is_("nor by the API", 403, api("all", "POST", A + "contents/signed.txt", {"content": b64("x\n")})); is_("nor merged", 405, api("all", "POST", A + "pulls/30/merge", {"do": "merge", "force_merge": True})); is_("nor by the page", 400, page("drew", T + "/pulls/30/merge", {"do": "merge", "force_merge": "true"})[0]); unchanged("signatures", was)
# approvals: by those who count, of the last commits, not by the opener
rules(rule_name="main", required_approvals=1, apply_to_admins=True); time.sleep(1); merge = lambda who, **k: api(who, "POST", A + "pulls/30/merge", {"do": "merge", **k})
approve = lambda who, n=30: api(who, "POST", f"{A}pulls/{n}/reviews", {"event": "APPROVED", "body": "ok"})
is_("without one", 405, merge("all")); is_("its opener can't approve", 422, approve("robin-all")); is_("an administrator's token for public things can't force it", 405, merge("public-write", force_merge=True)); is_("one for another repository neither", 403, merge("one-write", force_merge=True)); is_("nor approve", 403, approve("one-write")); is_("kim can", 200, approve("kim-all")); is_("which doesn't count", 405, merge("robin-all")); is_("a writer can't force it", 405, merge("robin-all", force_merge=True)); is_("the page says so too", 400, page("robin", T + "/pulls/30/merge", {"do": "merge", "force_merge": "true"})[0])
db("UPDATE protected_branch SET enable_approvals_whitelist = 1, approvals_whitelist_user_i_ds = '[2]'", True); is_("drew can", 200, approve("all")); is_("which doesn't count where others are listed", 405, merge("robin-all")); db("UPDATE protected_branch SET enable_approvals_whitelist = 0", True)
is_("reviews of an opener by git's back door", True, api("robin-all", "POST", f"{A}pulls/30/reviews", {"event": "APPROVED", "official": True}) == 422)
# its own branch has a rule: not updated, not thrown away
db("INSERT INTO protected_branch (repo_id, branch_name, can_push, created_unix) SELECT 5, 'clean', FALSE, 1", True); was = state(); is_("not updated", 403, api("robin-all", "POST", A + "pulls/30/update")); is_("nor rebased", 403, api("all", "POST", A + "pulls/30/update?style=rebase")); page("robin", T + "/pulls/30/update"); unchanged("a branch with a rule isn't updated", was)
db("UPDATE protected_branch SET required_approvals = 0", True); is_("merged, its branch is to go", 403, merge("all", delete_branch_after_merge=True)); is_("it is merged", "1", db("SELECT has_merged FROM pull_request WHERE issue_id = (SELECT id FROM issue WHERE repo_id = 5 AND \"index\" = 30)")); page("drew", T + "/pulls/30/delete"); page("drew", T + "/pulls/30/cleanup"); is_("the branch is still there", True, "refs/heads/clean\n" in refs())
# renaming isn't a way around a rule
rules(rule_name="kept"); push("robin", "HEAD:kept", "HEAD:loose"); time.sleep(1); was = state(); is_("not by a writer", 403, api("robin-all", "PATCH", A + "branches/kept", {"name": "loose2"})); is_("nor the first branch", 403, api("robin-all", "PATCH", A + "branches/main", {"name": "loose2"}))
db("INSERT INTO protected_branch (repo_id, branch_name, can_push, created_unix) SELECT 5, 'shut/*', FALSE, 1", True); is_("nor into a closed name", 403, api("all", "PATCH", A + "branches/loose", {"name": "shut/x"})); is_("nor made there", 403, api("all", "POST", A + "branches", {"new_branch_name": "shut/x"})); db("DELETE FROM protected_branch WHERE branch_name = 'shut/*'", True); unchanged("renaming", was)
is_("an administrator can", 204, api("all", "PATCH", A + "branches/kept", {"name": "kept-2"})); is_("and the rule comes along", "kept-2", db("SELECT branch_name FROM protected_branch")); refused("so it still holds", "force push", "drew", "-f", "HEAD~1:kept-2")
# one commit in the place of another: refs/replace/ would have git show a harmless one to every question about the other
db("DELETE FROM protected_branch", True); git("fetch", "-q"); git("reset", "-q", "--hard", "origin/main"); commit("docs/harmless.md", "1\n"); Y = git("rev-parse", "HEAD").stdout.strip()
git("reset", "-q", "--hard", "origin/main"); commit("evil/in.txt", "1\n"); X = git("rev-parse", "HEAD").stdout.strip(); Z = git("commit-tree", X + "^{tree}", "-p", "origin/main~1", "-m", "another history").stdout.strip()
refused("a commit in another's place", "refs/replace/", "robin", f"{Y}:refs/replace/{X}"); refused("nor in a wiki", "", "robin", f"{Y}:refs/replace/{X}", repo="drew/talk.wiki")
is_("their objects are there", 0, push("drew", f"{Y}:refs/heads/harmless", f"{X}:refs/heads/evil", f"{Z}:refs/heads/elsewhere").returncode); time.sleep(1); bare = f"{ROOT}/git/repositories/drew/talk.git"
for x in (X, Z): subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", bare, "update-ref", "refs/replace/" + x, Y], check=True)   # as an older server let them in, or a mirror brought them
rules(rule_name="main"); refused("replaced: another history", "force push", "drew", "-f", Z + ":main"); rules(rule_name="main", protected_file_patterns="evil/**"); refused("replaced: a kept file", "", "drew", X + ":main")
rules(rule_name="main", enable_push=False, unprotected_file_patterns="docs/**"); refused("replaced: a file that isn't free", no, "robin", X + ":main"); rules(rule_name="main", require_signed_commits=True); refused("replaced: unsigned", "unverified commit", "drew", X + ":main")
is_("its page shows what it is", (True, False), (lambda x: ("evil/in.txt" in x, "harmless.md" in x))(page("drew", f"{T}/commit/{X}")[1])); is_("they can be taken away", 0, push("drew", ":refs/replace/" + X, ":refs/replace/" + Z).returncode)

# an approval is for what was seen, and for the branch it was given for. A pull request by robin, who writes here but merges nothing; drew's word counts
pull = lambda n, c="*": db(f'SELECT {c} FROM pull_request WHERE base_repo_id = 5 AND "index" = {n}'); issue = lambda n: db(f'SELECT id FROM issue WHERE repo_id = 5 AND "index" = {n}')
def later(name, want, look):                # what follows a push comes after the answer
    for _ in range(60):
        if (got := look()) == want: break
        time.sleep(.2)
    is_(name, want, got)
def opened(branch, base="main", start="origin/main"):
    git("fetch", "-q"); git("reset", "-q", "--hard", start); commit(f"{branch}.txt", "1\n"); push("robin", f"HEAD:refs/heads/{branch}"); st, b = api("robin-all", "POST", A + "pulls", {"head": branch, "base": base, "title": branch}, False); is_("opened: " + branch, 201, st)
    return json.loads(b)["number"], git("rev-parse", "HEAD").stdout.strip()
def more(branch, name="more"): commit(f"{branch}-{name}.txt", "2\n"); is_("pushed: " + branch, 0, push("robin", f"HEAD:refs/heads/{branch}").returncode); return git("rev-parse", "HEAD").stdout.strip()
into = lambda n, who="all", **k: api(who, "POST", f"{A}pulls/{n}/merge", {"do": "merge", **k}); head = lambda n: re.search(rf"^(\w+) commit\trefs/pull/{n}/head$", refs(), re.M)[1]
only_drew = dict(rule_name="main", enable_merge_whitelist=True, merge_whitelist_usernames=["drew"])
for how in ("dismiss_stale_approvals", "ignore_stale_approvals"):
    rules(**only_drew, required_approvals=1, apply_to_admins=True, **{how: True}); b = "shut-" + how[:7]; n, _ = opened(b); is_("approved", 200, approve("all", n)); is_("closed", 201, api("robin-all", "PATCH", f"{A}pulls/{n}", {"state": "closed"}))
    c = more(b); time.sleep(1); is_("open again", 201, api("robin-all", "PATCH", f"{A}pulls/{n}", {"state": "open"})); later("its head is the new one", c, lambda: head(n)); later("looked at", "2", lambda: pull(n, "status")); is_(how + ": not on the old approval", 405, into(n)); is_("a line says that commits came", "1", db(f"SELECT count(*) FROM comment WHERE type = 29 AND issue_id = {issue(n)} AND content LIKE '%{c}%'"))
# opened again after a reopening that was undone: its rows went back, git's ref didn't, so the head is the new one already. The old approval must not count
for how in ("dismiss_stale_approvals", "ignore_stale_approvals"):
    rules(**only_drew, required_approvals=1, apply_to_admins=True, **{how: True}); b = "undone-" + how[:7]; n, _ = opened(b); is_("approved", 200, approve("all", n)); approval = lambda: db(f"SELECT stale, dismissed FROM review WHERE type = 1 AND issue_id = {issue(n)}")
    for s in ("closed", "open"): is_(s, 201, api("robin-all", "PATCH", f"{A}pulls/{n}", {"state": s}))
    is_("nothing new: the approval stays", "0|0", approval()); is_("closed", 201, api("robin-all", "PATCH", f"{A}pulls/{n}", {"state": "closed"})); c = more(b); time.sleep(1)
    subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", bare, "update-ref", f"refs/pull/{n}/head", c], check=True); is_("open again", 201, api("robin-all", "PATCH", f"{A}pulls/{n}", {"state": "open"}))
    is_(how + ": it is of old commits", "1|1" if how[0] == "d" else "1|0", approval()); later("looked at", "2", lambda: pull(n, "status")); is_(how + ": not on the old approval", 405, into(n))
# main goes on, and the branch takes it in: that alone is nothing new. Taking back on the way what others did there is: held against the approved commits nothing shows
rules(**only_drew, required_approvals=1, apply_to_admins=True, dismiss_stale_approvals=True)
for how, want in (("merged", "0|0"), ("rebased", "0|0"), ("takes-back", "1|1"), ("rebased-takes-back", "1|1")):
    b = "on-" + how; git("fetch", "-q"); git("reset", "-q", "--hard", "origin/main"); commit("shared.txt", "".join(f"{i}\n" for i in range(40))); is_("main has a file", 0, push("drew", "HEAD:main").returncode); start = git("rev-parse", "HEAD").stdout.strip()
    n, _ = opened(b); commit("shared.txt", "mine\n" + "".join(f"{i}\n" for i in range(40))); push("robin", f"HEAD:refs/heads/{b}"); tip = git("rev-parse", "HEAD").stdout.strip(); later("its head", tip, lambda: head(n)); is_("approved", 200, approve("all", n)); approval = lambda: db(f"SELECT stale, dismissed FROM review WHERE type = 1 AND issue_id = {issue(n)}")
    git("reset", "-q", "--hard", start); commit("shared.txt", "".join(f"{i}\n" for i in range(40)) + "theirs\n"); commit(f"theirs-{how}.txt", "1\n"); is_("main goes on", 0, push("drew", "HEAD:main").returncode); git("fetch", "-q"); git("reset", "-q", "--hard", tip)
    git(*(["rebase", "-q", "origin/main"] if how.startswith("rebased") else ["merge", "-q", "--no-edit", "origin/main"]))
    if want == "1|1": git("rm", "-q", f"theirs-{how}.txt"); git("commit", "-q", "--amend", "--no-edit")
    c = git("rev-parse", "HEAD").stdout.strip(); is_("pushed: " + b, 0, push("robin", "-f", f"HEAD:refs/heads/{b}").returncode); later("its head moves", c, lambda: head(n)); time.sleep(1); is_(f"the approval, {how}", want, approval())
db("DELETE FROM protected_branch", True)
# planned: only what was there then
plan = lambda n: db(f"SELECT count(*) FROM pull_auto_merge WHERE pull_id = {pull(n, 'id')}"); green = lambda c: api("all", "POST", f"{A}statuses/{c}", {"state": "success", "context": "ci"})
rules(**only_drew, enable_status_check=True, status_check_contexts=["ci"], apply_to_admins=True); time.sleep(1)
n, _ = opened("planned"); later("looked at", "2", lambda: pull(n, "status")); is_("planned", 201, into(n, merge_when_checks_succeed=True)); is_("it is", "1", plan(n)); c = more("planned"); later("the poster's push ends it", "0", lambda: plan(n)); is_("a check says yes", 201, green(c)); time.sleep(2); is_("not merged", "0", pull(n, "has_merged")); is_("and it says so", "1", db(f"SELECT count(*) FROM comment WHERE type = 35 AND issue_id = {issue(n)}"))
# a plan is carried out later, by its maker's rights: a token that doesn't reach the fork can't have its branch deleted by one
r = urllib.request.Request(f"{B}/api/v1/users/drew/tokens", json.dumps({"name": "narrow", "scopes": ["write:repository", "write:issue"], "repositories": [{"owner": "drew", "name": "talk"}]}).encode(), {"Content-Type": "application/json", "Authorization": "Basic " + b64(f"drew:{w.PASS}")}); TOKENS["narrow"] = json.load(urllib.request.urlopen(r))["sha1"]
is_("a branch in the fork", 201, api("robin-all", "POST", "repos/robin/talk/contents/narrow.txt", {"content": b64("x"), "message": "narrow", "new_branch": "narrow-plan"})); st, b = api("robin-all", "POST", A + "pulls", {"head": "robin:narrow-plan", "base": "main", "title": "narrow"}, False); is_("opened from there", 201, st); n = json.loads(b)["number"]; later("looked at", "2", lambda: pull(n, "status"))
goes = lambda: db(f"SELECT delete_branch_after_merge FROM pull_auto_merge WHERE pull_id = {pull(n, 'id')}")
for who, wanted in (("narrow", "0"), ("all", "1")): is_(f"planned by {who}", 201, into(n, who, merge_when_checks_succeed=True, delete_branch_after_merge=True)); is_(f"the fork's branch goes: {who}", wanted, goes()); is_("called off", 204, api(who, "DELETE", f"{A}pulls/{n}/merge"))
n, c = opened("kept-plan"); later("looked at", "2", lambda: pull(n, "status")); is_("planned", 201, into(n, merge_when_checks_succeed=True)); commit("kept-plan-2.txt", "2\n"); push("drew", "HEAD:refs/heads/kept-plan"); c = git("rev-parse", "HEAD").stdout.strip(); later("who may merge pushes", c, lambda: head(n)); time.sleep(1); is_("so the plan stays", "1", plan(n)); green(c); later("and is done", "1", lambda: pull(n, "has_merged"))
n, c = opened("shut-plan"); later("looked at", "2", lambda: pull(n, "status")); is_("planned", 201, into(n, merge_when_checks_succeed=True)); api("robin-all", "PATCH", f"{A}pulls/{n}", {"state": "closed"}); is_("closing ends it", "0", plan(n)); api("robin-all", "PATCH", f"{A}pulls/{n}", {"state": "open"}); green(c); time.sleep(2); is_("open again: not merged", "0", pull(n, "has_merged"))
# another branch: who counts there
rules(rule_name="main", required_approvals=1, enable_approvals_whitelist=True, approvals_whitelist_username=["drew"], apply_to_admins=True); db("UPDATE protected_branch SET enable_approvals_whitelist = 1, approvals_whitelist_user_i_ds = '[1]'", True); git("fetch", "-q"); push("drew", "origin/main:refs/heads/free")
git("reset", "-q", "--hard", "origin/main"); commit("aimed.txt", "1\n"); push("drew", "HEAD:refs/heads/aimed"); st, b = api("all", "POST", A + "pulls", {"head": "aimed", "base": "free", "title": "aimed"}, False); n = json.loads(b)["number"]; is_("robin's word counts there", 200, approve("robin-all", n)); official = lambda: db(f"SELECT official FROM review WHERE type = 1 AND issue_id = {issue(n)}"); is_("it does", "1", official())
is_("now for main", 201, api("all", "PATCH", f"{A}pulls/{n}", {"base": "main"})); is_("where it doesn't", "0", official()); later("looked at", "2", lambda: pull(n, "status")); is_("so it lacks one", 405, into(n)); is_("back", 201, api("all", "PATCH", f"{A}pulls/{n}", {"base": "free"})); is_("there it does", "1", official())
# dismissing stale approvals: one sent afterwards for an older commit, as from a page opened before the push, doesn't count, restored neither
rules(**only_drew, required_approvals=1, apply_to_admins=True, dismiss_stale_approvals=True)
approvals = lambda n: db(f"SELECT stale, dismissed FROM review WHERE type = 1 AND issue_id = {issue(n)} ORDER BY id")
n, old = opened("late-approval"); c = more("late-approval"); later("its head", c, lambda: head(n)); later("looked at", "2", lambda: pull(n, "status"))
st, b = api("all", "POST", f"{A}pulls/{n}/reviews", {"event": "APPROVED", "body": "ok", "commit_id": old}, False); is_("approved the old commit", 200, st); rv = json.loads(b)["id"]
is_("it is stale", "1|0", approvals(n)); is_("not on a late approval of an old commit", 405, into(n))
is_("dismissed", 200, api("all", "POST", f"{A}pulls/{n}/reviews/{rv}/dismissals", {"message": "old"})); is_("restored", 200, api("all", "POST", f"{A}pulls/{n}/reviews/{rv}/undismissals")); is_("it is still stale", "1|0", approvals(n)); is_("nor on a restored one", 405, into(n))
is_("approved anew", 200, approve("all", n)); is_("that one counts", 200, into(n))
# another target brings commits nobody has seen: approvals are stale from then on, also after a force push back to what was approved
for how in ("dismiss_stale_approvals", "ignore_stale_approvals"):
    rules(**only_drew, required_approvals=1, apply_to_admins=True, **{how: True}); aim, b = "stage-" + how[:7], "retarget-" + how[:7]
    git("fetch", "-q"); git("reset", "-q", "--hard", "origin/main"); commit(f"{aim}.txt", "unseen\n"); is_("a branch with more", 0, push("drew", f"HEAD:refs/heads/{aim}").returncode)
    n, c = opened(b, aim, "origin/" + aim); later("looked at", "2", lambda: pull(n, "status")); is_("approved", 200, approve("all", n)); is_("it counts there", "0|0", approvals(n))
    is_("now for main", 201, api("all", "PATCH", f"{A}pulls/{n}", {"base": "main"})); is_(how + ": stale for another target", "1|0", approvals(n)); later("looked at", "2", lambda: pull(n, "status")); is_(how + ": not on an approval for another target", 405, into(n))
    d = more(b); later("its head", d, lambda: head(n)); is_("back to what was approved", 0, push("robin", "-f", f"{c}:refs/heads/{b}").returncode); later("its head is back", c, lambda: head(n)); time.sleep(1)
    is_(how + ": a force push back doesn't bring it back", "1|1" if how[0] == "d" else "1|0", approvals(n)); later("looked at", "2", lambda: pull(n, "status")); is_(how + ": still not", 405, into(n))
    is_("approved anew", 200, approve("all", n)); is_(how + ": that one counts", 200, into(n))
# nor does a review begun before the target changed and sent as an approval afterwards
rules(**only_drew, required_approvals=1, apply_to_admins=True, ignore_stale_approvals=True); aim, b = "stage-begun", "retarget-begun"
git("fetch", "-q"); git("reset", "-q", "--hard", "origin/main"); commit(f"{aim}.txt", "unseen\n"); is_("a branch with more", 0, push("drew", f"HEAD:refs/heads/{aim}").returncode)
n, _ = opened(b, aim, "origin/" + aim); later("looked at", "2", lambda: pull(n, "status"))
st, t = api("all", "POST", f"{A}pulls/{n}/reviews", {"event": "PENDING", "body": "begun", "comments": [{"path": f"{b}.txt", "new_position": 1, "body": "first"}]}, False); is_("a review begun", 200, st); rv = json.loads(t)["id"]
is_("then for main", 201, api("all", "PATCH", f"{A}pulls/{n}", {"base": "main"})); is_("sent as an approval", 200, api("all", "POST", f"{A}pulls/{n}/reviews/{rv}", {"event": "APPROVED"}))
is_("begun for another target: stale", "1|0", approvals(n)); later("looked at", "2", lambda: pull(n, "status")); is_("not on a review begun for another target", 405, into(n))
is_("approved anew", 200, approve("all", n)); is_("that one counts", 200, into(n))
# a merge planned for one target isn't carried out into another
db("DELETE FROM protected_branch", True); git("fetch", "-q"); is_("a target", 0, push("drew", "origin/main:refs/heads/aim-plan").returncode)
rules(**only_drew, enable_status_check=True, status_check_contexts=["ci"], apply_to_admins=True); is_("and for the other", 201, api("all", "POST", A + "branch_protections", {**only_drew, "rule_name": "aim-plan", "enable_push": True, "enable_status_check": True, "status_check_contexts": ["ci"], "apply_to_admins": True}))
n, c = opened("moved-plan", "aim-plan"); later("looked at", "2", lambda: pull(n, "status")); is_("planned", 201, into(n, merge_when_checks_succeed=True)); is_("it is", "1", plan(n))
is_("aimed at main", 201, api("all", "PATCH", f"{A}pulls/{n}", {"base": "main"})); is_("which ends the plan", "0", plan(n)); is_("a check says yes", 201, green(c)); time.sleep(2); is_("not merged into the new target", "0", pull(n, "has_merged"))
rules(rule_name="kept-2")
# a branch is renamed while it becomes the default one: whoever is first, the default branch is one that is there, for the database and for git
home = lambda: [db("SELECT default_branch FROM repository WHERE id = 5"), subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", bare, "symbolic-ref", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()]; push("drew", "origin/main:refs/heads/turn-0"); time.sleep(1)
for k in range(10):
    a = f"turn-{k}"; l = [threading.Thread(target=api, args=("all", "PATCH", A + "branches/" + a, {"name": f"turn-{k + 1}"})), threading.Thread(target=api, args=("all", "PATCH", A[:-1], {"default_branch": a}))]; l = l[::-1] if k % 2 else l
    [x.start() for x in l]; [x.join() for x in l]; h = home(); is_("renamed", True, f"refs/heads/turn-{k + 1}\n" in refs()); is_("the default branch is there", (True, h[0]), (f"refs/heads/{h[0]}\n" in refs(), h[1])); is_("main again", 200, api("all", "PATCH", A[:-1], {"default_branch": "main"}))
# a tag called refs/heads/x isn't the branch x
is_("such a tag", 0, push("drew", "origin/main:refs/tags/refs/heads/nowhere", "origin/main:refs/heads/somewhere").returncode); time.sleep(1); is_("no pull request for it", True, api("all", "POST", A + "pulls", {"head": "somewhere", "base": "nowhere", "title": "x"}) in (404, 422)); is_("nor from it", True, api("all", "POST", A + "pulls", {"head": "nowhere", "base": "clash", "title": "x"}) in (404, 422)); is_("nor led to it", 404, api("all", "PATCH", f"{A}pulls/{n}", {"base": "nowhere"})); push("drew", ":refs/tags/refs/heads/nowhere"); time.sleep(1)
# tags
db("DELETE FROM protected_tag", True); is_("for robin", 201, api("all", "POST", A + "tag_protections", {"name_pattern": "/^v\\d/", "whitelist_usernames": ["robin"]})); is_("robin's", 0, push("robin", "HEAD:refs/tags/v1").returncode); time.sleep(1); was = state()
refused("moved", "is protected", "drew", "-f", "HEAD~1:refs/tags/v1"); refused("gone", "is protected", "drew", ":refs/tags/v1"); refused("new", "is protected", "drew", "HEAD:refs/tags/v2"); is_("API: new", 422, api("all", "POST", A + "tags", {"tag_name": "v2"})); is_("API: gone", 422, api("all", "DELETE", A + "tags/v1")); is_("API: a release", 422, api("all", "POST", A + "releases", {"tag_name": "v2"}))
is_("the page: a release", True, "is protected" in page("drew", T + "/releases/new", {"tag_name": "v2", "tag_target": "main", "title": "x"})[1]); page("drew", T + "/releases/new", {"tag_name": "v2", "tag_target": "main", "title": "x", "tag_only": "1"}); page("drew", T + "/tags/delete", {"id": db("SELECT id FROM release WHERE tag_name = 'v1' AND repo_id = 5")}); unchanged("tags", was)
db("UPDATE protected_tag SET name_pattern = '/(/'", True); refused("a rule nobody can read lets nobody", "is protected", "drew", "HEAD:refs/tags/w1"); refused("not even who is named", "is protected", "robin", "HEAD:refs/tags/w1"); db("DELETE FROM protected_tag", True)
# the hook's own address
def internal(data, method="POST"):
    try: r = urllib.request.urlopen(urllib.request.Request(B + "/api/internal/push", data, method=method), timeout=20)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode()
zero = "0" * 40; is_("nobody's push", True, all(internal(d)[1] != "ok" for d in (b"", b"\n", b"x\n\n", (f"{'0' * 32}\n\n{zero} {'1' * 40} refs/heads/main\n").encode(), b"\0", b"\xff\xfe"))); is_("asked otherwise", 404, internal(None, "GET")[0])
# a hook in the repository, or a setting there, doesn't take the place of ours
hook = f"{ROOT}/git/repositories/drew/talk.git"; rules(rule_name="main", enable_push=False); subprocess.run(["podman", "unshare", "sh", "-c", f"mkdir -p {hook}/hooks; printf '#!/bin/sh\\nexit 0\\n' > {hook}/hooks/pre-receive; chmod +x {hook}/hooks/pre-receive; git -c safe.directory='*' -C {hook} config core.hooksPath {hook}/hooks"], check=True); git("fetch", "-q"); git("reset", "-q", "--hard", "origin/main"); commit("own.txt", "1\n"); refused("a hook of its own", no, "drew", "HEAD:main")
# many at once: no push gets another's answer
git("fetch", "-q"); git("reset", "-q", "--hard", "origin/main"); commit("many.txt", "1\n"); got = {}
def one(i): got[i] = push("drew" if i % 2 else "robin", "HEAD:main" if i % 3 == 0 else f"HEAD:many-{i}").returncode
l = [threading.Thread(target=one, args=(i,)) for i in range(18)]; [t.start() for t in l]; [t.join() for t in l]; is_("eighteen at once", [1 if i % 3 == 0 else 0 for i in range(18)], [got[i] for i in range(18)])
print(f"{count} tried, {bad} failed"); sys.exit(bad > 0)
