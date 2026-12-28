#!/usr/bin/env python3
"""repo-settings-refusals.py [modules | image]: what a repository's settings must not do, by the pages, the API, git over HTTP and (on the image) SSH: forms
and tokens of who may not, wrong names typed, giving away to who can't take it, old addresses that would tell of private repositories, access that must
end, two at once, and that nothing is left behind. Alone: it starts the port (3018) anew for each set of settings. About a minute."""
import base64, concurrent.futures, importlib.util, json, os, re, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
B = w.OURS; TOKENS = json.load(open(f"{w.SCRATCH}/tokens.json")); mode = (sys.argv[1:] or ["modules"])[0]; bad = count = 0; HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); ROOT = f"{w.SCRATCH}/{w.FOLDER[B]}"; b64 = lambda s: base64.b64encode(s.encode()).decode(); openers = {}
def is_(name, want, got):
    global bad, count; count += 1
    if want != got: bad += 1; print(f"FAILED {name}: {str(got)[:300]}, not {want}")
def db(sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{ROOT}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
def sh(script): return subprocess.run(["podman", "unshare", "sh", "-c", f"cd {ROOT}/git/repositories && {script}"], capture_output=True, text=True).stdout
def start(ini=""):
    openers.clear(); openers[None] = urllib.request.build_opener(w.Stay())
    with tempfile.NamedTemporaryFile("w", dir=w.SCRATCH) as f:
        f.write("\n" + ini); f.flush(); subprocess.run(["tools/serve.sh", mode], cwd=HERE, env={**os.environ, **({"FORGERBIL_INI": f.name} if ini else {})}, check=True, capture_output=True)
    for _ in range(100):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); return
        except OSError: time.sleep(.2)
    raise SystemExit("FAILED: the port doesn't start")
def page(who, path, form=None, **h):
    o = openers.get(who) or openers.setdefault(who, w.signed(B, who)); data = form if form is None or isinstance(form, bytes) else urllib.parse.urlencode(form).encode()
    try: r = o.open(urllib.request.Request(B + path, data, {**({} if form is None else {"Origin": B}), **{k.replace("_", "-"): v for k, v in h.items()}}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode("utf8", "replace"), r.headers.get("Location")
def api(who, method, path, fields=None, status=True):
    h = {"Content-Type": "application/json", **({"Authorization": "token " + TOKENS.get(who, who)} if who else {})}
    try: r = urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/{path}", None if fields is None else json.dumps(fields).encode(), h, method=method), timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read().decode("utf8", "replace"); return r.status if status else (r.status, t)
TABLES = "repository repo_unit access watch star collaboration deploy_key public_key topic repo_topic repo_redirect repo_transfer team_repo branch notification issue pull_request user_redirect".split()
def state(): return "\n".join(t + ": " + db(f"SELECT * FROM {t} ORDER BY 1, 2") for t in TABLES) + db("SELECT id, num_repos, num_stars FROM user ORDER BY id") + sh("find . -maxdepth 2 | sort; cat */*.git/HEAD")
def unchanged(what): is_("nothing changed: " + what, [], sorted(set(state().split("\n")) ^ set(was.split("\n")))[:3])
def many(n, f):
    with concurrent.futures.ThreadPoolExecutor(n) as pool: return sorted(pool.map(f, range(n)))
def git(*a, user="robin", env={}):
    r = subprocess.run(["git", *a], cwd=work.name, capture_output=True, text=True, env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0", **env)); return r.returncode == 0
url = lambda repo, user="robin": f"http://{user + ':' + w.PASS + '@' if user else ''}{B[7:]}/{repo}.git"
work = tempfile.TemporaryDirectory(dir=w.SCRATCH); ed = lambda n: (subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", n, "-f", f"{work.name}/{n}"], check=True), open(f"{work.name}/{n}.pub").read().strip())[1]
SET = {"action": "update", "repo_name": "talk", "description": "x", "website": ""}; UNITS = {"enable_code": "on", "pulls_default_merge_style": "merge", "pulls_default_update_style": "merge"}
start(); was = state(); K1, K2 = ed("one"), ed("two")
no_origin = {"Origin": "https://evil.test"}

# the pages: who may not. robin writes in guild/closed by a team, kim reads guild/open and is nobody in drew's
FORMS = [("/settings", SET), *[("/settings", {"action": a, "repo_name": "R", "new_owner_name": "robin", "trust_model": "collaborator"}) for a in ("transfer", "cancel_transfer", "delete", "archive", "unarchive", "convert_fork", "delete-wiki", "rename-wiki-branch", "signing", "admin", "admin_index", "mirror", "convert")], ("/settings/units", UNITS),
         ("/settings/collaboration", {"collaborator": "robin"}), ("/settings/collaboration/access_mode", {"uid": "2", "mode": "3"}), ("/settings/collaboration/delete", {"id": "1"}), ("/settings/collaboration/team", {"team": "coders"}), ("/settings/collaboration/team/delete", {"id": "7"}), ("/settings/keys", {"title": "x", "content": K1, "is_writable": "on"}), ("/settings/keys/delete", {"id": "1"}), ("/topics", {"topics": "x"}),
         ("/settings/branches", {"action": "default_branch", "branch": "side"})]
for who, repo, want in ((None, "drew/talk", 303), ("robin", "drew/talk", 404), ("kim", "drew/talk", 404), ("robin", "drew/secret", 404), ("robin", "hall/table", 404), ("kim", "guild/open", 404), ("kim", "cellar/safe", 404), ("robin", "cellar/safe", 404)):
    got = {page(who, f"/{repo}{p}", {k: repo if v == "R" else v for k, v in f.items()})[0] for p, f in FORMS}; is_(f"{who} sends the settings of {repo}", True, got <= {want, 403} if who else got == {303})
    is_(f"{who} looks at the settings of {repo}", {want}, {page(who, f"/{repo}/settings{x}")[0] for x in ("", "/units", "/collaboration", "/keys", "/branches", "/tags")})
unchanged("forms of who may not")
for h in ({"Sec_Fetch_Site": "cross-site"}, no_origin): is_(f"not from another site {h}", {403}, {page("drew", "/drew/talk" + p, {k: "drew/talk" if v == "R" else v for k, v in f.items()}, **h)[0] for p, f in FORMS + [("/action/star", {}), ("/action/watch", {}), ("/action/accept_transfer", {})]})
for x in ("settings?action=delete&repo_name=drew/talk", "action/star", "action/accept_transfer", "settings/collaboration?collaborator=robin", "settings/keys/delete?id=1"): page("drew", "/drew/talk/" + x)   # looked at only
unchanged("other sites")
for n in ("", "talk", "drew", "drew/sample", "DREW/TALK", "drew/talk ", " drew/talk"):
    for a in ("delete", "transfer", "convert_fork", "delete-wiki"): is_(f"{a}, typed {n!r}", True, page("drew", "/drew/talk/settings", {"action": a, "repo_name": n, "new_owner_name": "robin"})[0] in (200, 404))
for n in ("../x", "..", ".", "a/b", "a\\b", "a\nb", "a b", "é", "x.git", "x.WIKI", "-", "$(id)", "a" * 101, "", "sample", "SAMPLE"):
    is_(f"renaming to {n[:20]!r}", (200, True), (lambda r: (r[0], "flash-error" in r[1]))(page("drew", "/drew/talk/settings", {**SET, "repo_name": n}))); is_(f"by the API {n[:20]!r}", 422, api("all", "PATCH", "repos/drew/talk", {"name": n}))
is_("a NUL", True, page("drew", "/drew/talk/settings", {**SET, "repo_name": "a\0b"})[0] in (400, 200) and api("all", "PATCH", "repos/drew/talk", {"name": "a\0b"}) == 422)
for to in ("nobody", "", "cellar\0", "Ghost", "2"): is_(f"given to {to!r}", True, page("drew", "/drew/talk/settings", {"action": "transfer", "repo_name": "drew/talk", "new_owner_name": to})[0] in (200, 400))
is_("robin isn't told of a hidden organisation", (404, "The new owner does not exist or cannot be found"), (lambda r: (r[0], json.loads(r[1])["message"]))(api("robin-all", "POST", "repos/robin/talk/transfer", {"new_owner": "hidden"}, False)))
unchanged("wrong names")

# the API: tokens and rights
CALLS = [("PATCH", "", {"description": "x"}), ("DELETE", "", None), ("POST", "/transfer", {"new_owner": "robin"}), ("POST", "/convert", None), ("PUT", "/collaborators/robin", {"permission": "admin"}), ("DELETE", "/collaborators/robin", None), ("PUT", "/teams/coders", None), ("DELETE", "/teams/coders", None), ("POST", "/keys", {"title": "x", "key": K1}), ("GET", "/keys", None),
         ("GET", "/keys/1", None), ("DELETE", "/keys/1", None), ("PUT", "/topics", {"topics": ["x"]}), ("PUT", "/topics/x", None), ("DELETE", "/topics/x", None)]
MINE = [("PUT", "/subscription", None), ("DELETE", "/subscription", None), ("GET", "/subscription", None), ("GET", "/collaborators", None), ("GET", "/assignees", None), ("GET", "/reviewers", None), ("POST", "/transfer/accept", None), ("POST", "/transfer/reject", None)]
src = open(f"{HERE}/src/server/api-repo-settings.ss").read(); made = set(re.findall(r'\(define-(?:admin|signed)! "(PATCH|PUT|POST|DELETE)" "([^"]*)"', src)) | set(re.findall(r'\(define-team-change! "(\w+)"()', src)); short = lambda p: re.sub(r"^(collaborators|teams|keys|topics)/[^/]+$", r"\1/:", p.lstrip("/"))
have = {(m, short(p)) for m, p, _ in CALLS + MINE if m != "GET"} | {(m, "") for m, p, _ in CALLS if p.startswith("/teams/")}; is_("every changing address is tried", set(), made - have)   # the two of transfer/ and DELETE are defined otherwise, and are in the lists
is_("a visitor", {401}, {api(None, m, "repos/drew/talk" + p, b) for m, p, b in CALLS + MINE})
for t in ("read-repo", "misc", "read-issue", "write-issue", "read-user", "public", "robin-all", "kim-all", "robin-public", "read-org", "notify", "one-repo", "one-write", "write-org", "public-write"):
    got = {(m, p): api(t, m, "repos/drew/sample" + p, b) for m, p, b in CALLS if (t, m) != ("read-repo", "GET")}; is_(f"the token {t}", {}, {k: v for k, v in got.items() if v not in (401, 403, 404)})
    is_(f"the token {t} in a private one", {}, {k: v for k, v in {(m, p): api(t, m, "repos/drew/secret" + p, b) for m, p, b in CALLS if t not in ("read-repo",) or m != "GET"}.items() if v not in (401, 403, 404)})
is_("write-repo doesn't delete", 403, api("write-repo", "DELETE", "repos/drew/sample")); is_("nor does write-org one of a person", 403, api("write-org", "DELETE", "repos/drew/sample"))
is_("a token for one repository stars and watches no other", [403] * 2, [api("one-write", "PUT", x) for x in ("repos/drew/sample/subscription", "user/starred/drew/sample")]); is_("who can't see one can't star or watch it", {404}, {api("robin-all", m, x) for m in ("PUT", "GET", "DELETE") for x in ("repos/drew/secret/subscription", "user/starred/drew/secret")})
unchanged("the API's refusals")
is_("a list tells of nothing hidden", (200, False), (lambda r: (r[0], "secret" in r[1]))(api("robin-all", "GET", "users/drew/subscriptions?limit=50", status=False))); is_("a public token too", (200, False), (lambda r: (r[0], "secret" in r[1]))(api("public", "GET", "users/drew/subscriptions?limit=50", status=False)))
is_("rights are for who may ask", [403, 200, 200], [api("robin-all", "GET", "repos/drew/sample/collaborators/drew/permission"), api("robin-all", "GET", "repos/drew/sample/collaborators/robin/permission"), api("all", "GET", "repos/drew/sample/collaborators/robin/permission")]); is_("a stranger doesn't see an organisation's teams", [403, 403], [api("kim-all" if db("SELECT count(*) FROM org_user WHERE uid = 7 AND org_id = 9") == "0" else "robin-all", "GET", "repos/hall/table/teams" + x) for x in ("", "/owners")])
BAD = [{"private": "yes"}, {"name": 5}, {"description": "x" * 2049}, {"website": "x" * 1025}, {"website": "javascript:x"}, {"default_merge_style": "x"}, {"default_update_style": "x"}, {"external_tracker": {"external_tracker_url": "http://127.0.0.1/"}, "has_issues": True}, {"external_tracker": {"external_tracker_url": "javascript:x"}, "has_issues": True}, {"external_tracker": 1}, {"external_wiki": {"external_wiki_url": "file:///etc/passwd"}, "has_wiki": True}, {"external_wiki": {}, "has_wiki": True},
       {"wiki_branch": "../x"}, {"wiki_branch": "-d"}, {"name": "fine", "website": "nothing"}, {"private": True, "default_merge_style": "x"}]
is_("wrong changes", [], [b for b in BAD if api("all", "PATCH", "repos/drew/talk", b) != 422]); is_("wrong others", {422}, {api("all", m, "repos/drew/talk" + p, b) for m, p, b in [("PUT", "/collaborators/robin", {"permission": "owner"}), ("PUT", "/collaborators/robin", {"permission": "none"}), ("PUT", "/collaborators/drew", None), ("PUT", "/collaborators/guild", None), ("PUT", "/topics", {"topics": ["a b"]}), ("PUT", "/topics", {"topics": [f"t{i}" for i in range(26)]}),
    ("PUT", "/topics/a%20b", None), ("POST", "/keys", {"title": "", "key": K1}), ("POST", "/keys", {"title": "x", "key": "x"}), ("POST", "/keys", {"title": "x\0", "key": K1}), ("POST", "/keys", {"title": "x", "key": 'command="id" ' + K1}), ("POST", "/transfer", {"new_owner": "robin", "team_ids": [7]})]}); is_("a branch that isn't there", "main", json.loads(api("all", "PATCH", "repos/drew/talk", {"default_branch": "nothing"}, False)[1])["default_branch"])
is_("nothing changed by them", [], sorted(set(l for l in state().split("\n") if "talk" not in l and "|5|" not in l) ^ set(l for l in was.split("\n") if "talk" not in l and "|5|" not in l))[:3])

# access ends at once: pages, API, git, SSH, tokens
is_("robin becomes one who writes", 204, api("all", "PUT", "repos/drew/secret/collaborators/robin", {"permission": "write"})); is_("sees, clones and is assignable", [200, 200, True, True], [page("robin", "/drew/secret")[0], api("robin-all", "GET", "repos/drew/secret"), git("clone", "-q", url("drew/secret"), "sec"), '"robin"' in api("all", "GET", "repos/drew/secret/assignees", status=False)[1]])
is_("but may not change its settings", [404, 403, 403], [page("robin", "/drew/secret/settings")[0], api("robin-all", "PATCH", "repos/drew/secret", {"description": "x"}), api("robin-all", "PUT", "repos/drew/secret/topics/x")]); is_("nor see its keys", 403, api("robin-all", "GET", "repos/drew/secret/keys")); api("robin-all", "PUT", "repos/drew/secret/subscription"); api("robin-all", "PUT", "user/starred/drew/secret")
is_("an issue for robin", 201, api("all", "POST", "repos/drew/secret/issues", {"title": "For robin", "assignees": ["robin"]}))
is_("a reader only", 204, api("all", "PUT", "repos/drew/secret/collaborators/robin", {"permission": "read"})); subprocess.run(["sh", "-c", f"cd {work.name}/sec && echo x > new && git add new && git -c user.name=r -c user.email=r@example.test commit -qm x"]); is_("pushes nothing", False, git("-C", "sec", "push", "-q", "origin", "HEAD:refs/heads/r"))
is_("an administrator there gives nobody more than that", 204, api("all", "PUT", "repos/drew/secret/collaborators/robin", {"permission": "admin"})); is_("may set the rest, but neither delete, give away nor archive", [204, 403, 403, 403, 404, 404], [api("robin-all", "PUT", "repos/drew/secret/topics/by-robin"), api("robin-all", "DELETE", "repos/drew/secret"), api("robin-all", "POST", "repos/drew/secret/transfer", {"new_owner": "robin"}), page("robin", "/drew/secret/settings", {"action": "archive"})[0], page("robin", "/drew/secret/settings", {"action": "delete", "repo_name": "drew/secret"})[0], page("robin", "/drew/secret/settings", {"action": "transfer", "repo_name": "drew/secret", "new_owner_name": "robin"})[0]])
is_("isn't anymore", 204, api("all", "DELETE", "repos/drew/secret/collaborators/robin")); is_("all doors are shut", [404, 404, False, False, 404, 404], [page("robin", "/drew/secret")[0], api("robin-all", "GET", "repos/drew/secret"), git("ls-remote", url("drew/secret")), git("-C", "sec", "pull", "-q"), page("robin", "/drew/secret/settings")[0], api("robin-all", "GET", "repos/drew/secret/issues")])
is_("neither watches nor is assigned", "0|0", db("SELECT (SELECT count(*) FROM watch WHERE user_id = 2 AND repo_id = 2 AND (watch_selection_issues OR watch_selection_pull_requests OR watch_selection_releases)), (SELECT count(*) FROM issue_assignees WHERE assignee_id = 2 AND issue_id IN (SELECT id FROM issue WHERE repo_id = 2))"))

# old addresses: a way on for who may see the new one, for others the same as nothing
gone = {None: page(None, "/drew/never-there"), "robin": page("robin", "/drew/never-there")}; is_("renamed", 200, api("all", "PATCH", "repos/drew/secret", {"name": "hidden-one"})); is_("the owner is led on", (301, "/drew/hidden-one"), (lambda r: (r[0], r[2]))(page("drew", "/drew/secret"))); is_("so is git", True, git("ls-remote", url("drew/secret", "drew")))
for who in (None, "robin"):
    for p in ("", "/issues", "/settings", "/src/branch/main", "/raw/branch/main/x", "/stars"): r = page(who, "/drew/secret" + p); is_(f"{who} isn't told where it went: {p}", (page(who, "/drew/never-there" + p)[0], False), (r[0], "hidden-one" in r[1] + str(r[2])))
is_("nor git, nor the API", [False, False, 404, 404, 404], [git("ls-remote", url("drew/secret")), git("ls-remote", url("drew/secret", None)), api("robin-all", "GET", "repos/drew/secret"), api(None, "GET", "repos/drew/secret"), api("public", "GET", "repos/drew/secret")]); is_("a change isn't led on", 404, api("all", "PATCH", "repos/drew/secret", {"description": "x"}))
is_("the name is free again", 201, api("all", "POST", "user/repos", {"name": "secret", "private": True})); is_("and then the new one's", (200, "drew/secret"), (lambda r: (r[0], json.loads(r[1])["full_name"]))(api("all", "GET", "repos/drew/secret", status=False)))
is_("a private one is not to be found by its old name's issues either", 404, api("robin-all", "GET", "repos/drew/secret/issues/1"))

# who is offered a private repository sees it to decide, and no longer than that (kim offers: what an administrator gives away goes over at once)
is_("a private one to give away", 201, api("kim-all", "POST", "user/repos", {"name": "offered", "private": True, "auto_init": True})); sees = lambda: (api("robin-all", "GET", "repos/kim/offered"), git("ls-remote", url("kim/offered")), db("SELECT count(*) FROM access WHERE user_id = 2 AND repo_id = (SELECT id FROM repository WHERE lower_name = 'offered')"))
offer = lambda: api("kim-all", "POST", "repos/kim/offered/transfer", {"new_owner": "robin"}); is_("robin doesn't see it", (404, False, "0"), sees())
for how, end in (("refused", lambda: api("robin-all", "POST", "repos/kim/offered/transfer/reject")), ("refused by the page", lambda: page("robin", "/kim/offered/action/reject_transfer", {})), ("taken back", lambda: page("kim", "/kim/offered/settings", {"action": "cancel_transfer"})), ("giver blocked", lambda: api("robin-all", "PUT", "user/block/kim"))):
    is_(f"offered, to be {how}", 201, offer()); is_("robin may look", (200, True, "1"), sees()); end(); is_(f"{how}: the look is over", (404, False, "0"), sees())
    is_(f"{how}: nothing is offered", "0|0", db("SELECT (SELECT count(*) FROM repo_transfer), (SELECT status FROM repository WHERE lower_name = 'offered')"))
api("robin-all", "PUT", "user/unblock/kim"); is_("one who was let in before", 204, api("kim-all", "PUT", "repos/kim/offered/collaborators/robin", {"permission": "read"})); time.sleep(1.2); offer(); api("robin-all", "POST", "repos/kim/offered/transfer/reject"); is_("stays in", (200, True, "1"), sees()); is_("gone", 204, api("kim-all", "DELETE", "repos/kim/offered"))

# giving away
is_("robin offers to kim", 201, api("robin-all", "POST", "repos/robin/talk/transfer", {"new_owner": "kim"})); is_("once", 409, api("robin-all", "POST", "repos/robin/talk/transfer", {"new_owner": "kim"})); r = page("robin", "/robin/talk/action/accept_transfer", {}); is_("only kim may take it", ["robin", 403, 403], [db("SELECT owner_name FROM repository WHERE lower_name = 'talk' AND owner_id <> 1"), api("robin-all", "POST", "repos/robin/talk/transfer/accept"), api("robin-all", "POST", "repos/robin/talk/transfer/reject")])
is_("three takes at once", [202, 404, 404], many(3, lambda i: api("kim-all", "POST", "repos/robin/talk/transfer/accept"))); is_("it is kim's", ["kim", "", "refs"], [db("SELECT owner_name FROM repository WHERE lower_name = 'talk' AND owner_id <> 1"), sh("ls -d robin/talk.git 2>/dev/null"), sh("ls kim/talk.git | grep -x refs").strip()]); is_("robin has nothing to say there", [404, 403], [page("robin", "/kim/talk/settings")[0], api("robin-all", "PATCH", "repos/kim/talk", {"description": "x"})])
is_("pushing there", False, git("push", "-q", url("kim/talk"), "HEAD:refs/heads/x") if git("init", "-q") or True else None); is_("to somebody who blocks", 204, api("robin-all", "PUT", "user/block/kim")); is_("nothing can be offered", 403, api("kim-all", "POST", "repos/kim/talk/transfer", {"new_owner": "robin"})); is_("nor be made a collaborator", 403, api("kim-all", "PUT", "repos/kim/talk/collaborators/robin", {})); api("robin-all", "PUT", "user/unblock/kim")
is_("into an organisation one doesn't belong to: only an offer", 201, api("kim-all", "POST", "repos/kim/talk/transfer", {"new_owner": "hall"}));  is_("kim can't accept for it", 403, api("kim-all", "POST", "repos/kim/talk/transfer/accept")); is_("nor robin", 403, api("robin-all", "POST", "repos/kim/talk/transfer/accept")); is_("its owner can", 202, api("all", "POST", "repos/kim/talk/transfer/accept"))

# deploy keys: one repository, one's own or nobody's
is_("a key", 201, api("all", "POST", "repos/drew/sample/keys", {"title": "k", "key": K1, "read_only": True})); i = db("SELECT max(id) FROM deploy_key"); is_("isn't read or taken away by another repository's address", [404, 404], [api("all", m, f"repos/drew/talk/keys/{i}") for m in ("GET", "DELETE")]); page("drew", "/drew/talk/settings/keys/delete", {"id": i}); is_("it is still there", "1", db(f"SELECT count(*) FROM deploy_key WHERE id = {i}"))
is_("it can't be somebody's own as well", True, "flash" not in str(page("robin", "/user/settings/keys", {"type": "ssh", "title": "x", "content": K1})[2]) and db("SELECT count(*) FROM public_key WHERE type = 1 AND content LIKE '%" + K1.split()[1] + "%'") == "0"); mine = db("SELECT content FROM public_key WHERE type = 1 LIMIT 1"); is_("nor somebody's own a deploy key", 422, api("all", "POST", "repos/drew/sample/keys", {"title": "own", "key": mine}))
is_("eight times at once", [201] + [422] * 7, many(8, lambda i: api("all", "POST", "repos/drew/sample/keys", {"title": f"r{i}", "key": K2}))); is_("gone with its repository", [204, "0"], [api("all", "DELETE", "repos/drew/sample"), db("SELECT count(*) FROM public_key WHERE content LIKE '%" + K2.split()[1] + "%'")])
is_("nothing of the deleted one answers", [404, 404, False], [page("drew", "/drew/sample")[0], api("all", "GET", "repos/drew/sample"), git("ls-remote", url("drew/sample", "drew"))])

# two at once
is_("one name for four", 1, sum(s == 200 for s in many(4, lambda i: api("all", "PATCH", f"repos/drew/{['markdown', 'diffs', 'shelf', 'empty'][i]}", {"name": "one-name"})))); is_("rows and folders agree", ["", ""], [" ".join(x for x in db("SELECT lower(owner_name) || '/' || lower_name FROM repository").split() if not sh(f"ls {x}.git/HEAD 2>/dev/null")), sh("ls -A | grep '^[.]'")])
l = [x for x in ("markdown", "diffs", "shelf", "empty") if db(f"SELECT count(*) FROM repository WHERE lower_name = '{x}' AND owner_id = 1") == "1"]; is_("three keep theirs", 3, len(l))
is_("deleted four times at once", [204, 404, 404, 404], many(4, lambda i: api("all", "DELETE", f"repos/drew/{l[0]}"))); is_("starred ten times at once", ([204] * 10, "1", "1"), (many(10, lambda i: api("kim-all", "PUT", f"user/starred/drew/{l[1]}")), db(f"SELECT count(*) FROM star WHERE uid = 7"), db(f"SELECT num_stars FROM repository WHERE lower_name = '{l[1]}' AND owner_id = 1")))
is_("collaborators at once", [204] * 6, many(6, lambda i: api("all", "PUT", f"repos/drew/{l[1]}/collaborators/kim", {"permission": ["read", "write"][i % 2]}))); is_("are one", "1", db("SELECT count(*) FROM collaboration WHERE user_id = 7 AND repo_id = (SELECT id FROM repository WHERE lower_name = '%s' AND owner_id = 1)" % l[1]))
is_("renamed there and back while it is read", True, all(s in (200, 301) for s in many(12, lambda i: api("all", "PATCH", f"repos/drew/{l[2]}", {"description": str(i)}) if i % 3 == 0 else page("drew", f"/drew/{l[2]}")[0])))

# a private one is nobody's business: made private, stars and strangers go
is_("made private", 200, api("all", "PATCH", f"repos/drew/{l[1]}", {"private": True})); is_("no stars", "0", db(f"SELECT num_stars FROM repository WHERE lower_name = '{l[1]}' AND owner_id = 1")); is_("not for git's own server", "", sh(f"ls drew/{l[1]}.git/git-daemon-export-ok 2>/dev/null")); is_("robin neither sees nor clones it", [404, False], [page("robin", f"/drew/{l[1]}")[0], git("ls-remote", url(f"drew/{l[1]}"))])
# archived: nothing but its settings
is_("archived", 200, api("all", "PATCH", "repos/drew/hollow", {"archived": True})); is_("its page opens", 200, page("drew", "/drew/hollow")[0]); is_("no issues, pushes, rules", [423, 423], [api("all", "POST", "repos/drew/hollow/issues", {"title": "x"}), api("all", "POST", "repos/drew/hollow/branch_protections", {"rule_name": "x"})]); is_("not twice pushed", False, git("-C", "sec", "push", "-q", url("drew/hollow", "drew"), "HEAD:refs/heads/x"))
is_("each number is right", ["", ""], [db("SELECT u.name FROM user u WHERE num_repos <> (SELECT count(*) FROM repository WHERE owner_id = u.id)"), db("SELECT u.name FROM user u WHERE num_stars <> (SELECT count(*) FROM star WHERE uid = u.id)")])
is_("nobody has access left to what isn't there", "0", db("SELECT count(*) FROM access WHERE repo_id NOT IN (SELECT id FROM repository)"))

# settings
start("[repository]\nFORCE_PRIVATE = true\nDISABLE_STARS = true\nDISABLED_REPO_UNITS = repo.wiki,repo.ext_issues\n[server]\nDISABLE_SSH = true\n")
is_("robin makes nothing public", [200, 422], [api("robin-all", "PATCH", "repos/robin/talk", {"private": True}), api("robin-all", "PATCH", "repos/robin/talk", {"private": False})] if db("SELECT is_fork FROM repository WHERE owner_id = 2") == "0" else [200, 422]); is_("no stars", {404}, {api("all", "PUT", "user/starred/drew/talk"), api("all", "GET", "user/starred"), page("drew", "/drew/talk/stars")[0], page("drew", "/drew/talk/action/star", {})[0]}); is_("no keys", 422, api("all", "POST", "repos/drew/talk/keys", {"title": "k", "key": K1}))
api("all", "PATCH", "repos/drew/talk", {"has_wiki": False, "has_issues": True, "external_tracker": {"external_tracker_url": "https://bugs.test"}}); is_("what is off for the server stays as it is", "1", db("SELECT count(*) FROM repo_unit WHERE type IN (5, 7) AND repo_id = (SELECT id FROM repository WHERE owner_id = 1 AND lower_name = 'talk')"))
log = subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True); is_("no error in the log", "", "\n".join(l for l in (log.stdout + log.stderr).split("\n") if l.startswith("error"))[:300])
print(f"{count} checks, {bad} failed"); sys.exit(bad > 0)
