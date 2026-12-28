#!/usr/bin/env python3
"""api-org-refusals.py [-v]: what organisations, teams and notifications must not let happen: by the API, by git and on pages. Alone, on a fresh
port (3018) with make-orgs.py's organisations and the tokens in its data: it changes the copy's database."""
import base64, hashlib, json, os, re, subprocess, sys, urllib.error, urllib.request
B = "http://localhost:3018"; S = os.path.expanduser("~/.cache/forgerbil-scratch"); T = json.load(open(S + "/tokens.json")); bad = count = 0
basic = lambda n, p="reference-Pass1": "Basic " + base64.b64encode(f"{n}:{p}".encode()).decode()
def send(method, path, who=None, body=None, **headers):
    h = dict(headers); data = None if method == "GET" else json.dumps(body if body is not None else {}).encode()
    if data is not None: h["Content-Type"] = "application/json"
    if who: h["Authorization"] = ("token " + T[who]) if who in T else who
    try: a = urllib.request.urlopen(urllib.request.Request(B + path, method=method, headers=h, data=data), timeout=30)
    except urllib.error.HTTPError as e: a = e
    return a.status, a.read().decode("utf8", "replace")
def ask(method, path, *a, **k):
    s, t = send(method, "/api/v1/" + path, *a, **k)
    try: return s, json.loads(t)
    except ValueError: return s, t
def ok(what, right, saw=""):
    global bad, count; count += 1
    if not right: bad += 1; print("FAILED ", what, str(saw)[:300])
    elif "-v" in sys.argv: print("ok     ", what)
def code(what, wanted, *a, **k):
    s = ask(*a, **k); ok(f"{what}: {wanted}", s[0] in (wanted if isinstance(wanted, tuple) else (wanted,)), s); return s[1]
db = lambda q: subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", S + "/copy/data/forgejo.db", q], check=True, capture_output=True, text=True).stdout
TABLES = "user org_user team team_user team_unit team_repo access collaboration watch label issue_label issue comment notification forgejo_blocked_user follow repository issue_assignees release branch".split()
state = lambda: hashlib.sha256(db(";".join(f"SELECT '{t}'; SELECT * FROM `{t}`" for t in TABLES)).encode()).hexdigest()
def unchanged(name, was): ok("nothing changed: " + name, state() == was)
D, R, K = "all", "robin-all", "kim-all"; teams = {n: int(i) for i, n in (l.split("|") for l in db("SELECT id, org_id || '/' || name FROM team").split())}
org = {n: int(i) for i, n in (l.split("|") for l in db("SELECT id, name FROM user WHERE type = 1").split())}; team = lambda o, n: teams[f"{org[o]}/{n}"]
db("UPDATE access_token SET scope = 'write:organization,write:repository,write:issue,write:notification' WHERE name = 'one-write'")
label = ask("GET", "orgs/guild/labels", D)[1][0]["id"]

def writes(o, t, r):  # every address that changes an organisation or a team of it
    return [("PATCH", f"orgs/{o}", {"description": "x"}), ("DELETE", f"orgs/{o}", None), ("DELETE", f"orgs/{o}/members/robin", None), ("POST", f"orgs/{o}/teams", {"name": "x", "units": ["repo.code"], "permission": "admin"}),
      ("POST", f"orgs/{o}/labels", {"name": "x", "color": "#abc"}), ("PATCH", f"orgs/{o}/labels/{label}", {"name": "x"}), ("DELETE", f"orgs/{o}/labels/{label}", None), ("PUT", f"orgs/{o}/block/kim", None), ("PUT", f"orgs/{o}/unblock/kim", None),
      ("PATCH", f"teams/{t}", {"name": "x", "permission": "admin"}), ("DELETE", f"teams/{t}", None), ("PUT", f"teams/{t}/members/kim", None), ("DELETE", f"teams/{t}/members/robin", None), ("PUT", f"teams/{t}/repos/{o}/{r}", None), ("DELETE", f"teams/{t}/repos/{o}/{r}", None)]
own = [("POST", "orgs", {"username": "fresh"}), ("PUT", "orgs/guild/public_members/drew", None), ("DELETE", "orgs/guild/public_members/drew", None)]
G = writes("guild", team("guild", "coders"), "open"); C = writes("cellar", team("cellar", "keepers"), "vault")
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); src = open(root + "/src/server/api-orgs.ss").read()
made = {(m, {"org": "orgs/:", "team": "teams/:", "api": ""}[k] + p) for k, m, p in re.findall(r'\(define-(org|team|api)! "(POST|PUT|PATCH|DELETE)" "([^"]*)"', src) if not p.startswith("user/")}   # one's own account: settings-refusals.py
plain = lambda p: re.sub(r"/repos/.+", "/repos/:/:", re.sub(r"^(orgs|teams)/[^/]+", r"\1/:", re.sub(r"/(members|public_members|labels|block|unblock)/[^/]+", r"/\1/:", p)))
ok("every address that changes something is tried", {(m, plain(p)) for m, p, _ in G + own} == made, {(m, plain(p)) for m, p, _ in G + own} ^ made)

# who may change nothing at all
was = state()
for a, p, b in G + own:
    code(f"a visitor, {a} {p}", 401, a, p, None, b); code(f"a wrong token, {a} {p}", 401, a, p, "token " + "0" * 40, b)
    for who in ("read-org", "write-repo", "write-issue", "read-user", "misc", "notify", "one-repo"): code(f"{who}, {a} {p}", 403, a, p, who, b)
    if p != "orgs": code(f"a token for one repository, {a} {p}", 403, a, p, "one-write", b)
code("a wrong password", 401, "DELETE", "orgs/guild", basic("drew", "x"))
for a, p, b in G:
    no = 404 if p.startswith("teams") else 403
    for who in (R, "write-org", K, basic("robin")): code(f"{who[:9]}, who isn't an owner, {a} {p}", (no, 403), a, p, who, b)
    code(f"as robin by sudo, {a} {p}", (no, 403), a, p, D, b, Sudo="robin")
for a, p, b in C:
    for who in (K, "robin-public"): code(f"{who} where it can't see, {a} {p}", (404, 403), a, p, who, b)
    code(f"robin, a member there, {a} {p}", (404, 403), a, p, R, b)
code("robin can't show drew", 403, "PUT", "orgs/guild/public_members/drew", R); code("nor hide", 403, "DELETE", "orgs/guild/public_members/drew", R); code("kim isn't one", (403, 404), "PUT", "orgs/hall/public_members/kim", K)
unchanged("none of them may write", was)

# what can't be done, even by an owner
o, t = "guild", team("guild", "Owners"); coders = team("guild", "coders"); short = {"name": "n", "units": ["repo.code"], "permission": "read"}; was = state()
for what, a, p, b in [("delete an organisation with repositories", "DELETE", "orgs/guild", None), ("rename the owners", "PATCH", f"teams/{t}", {"name": "x"}), ("delete the owners", "DELETE", f"teams/{t}", None), ("the last owner leaves", "DELETE", f"teams/{t}/members/drew", None), ("nor by leaving all", "DELETE", "orgs/guild/members/drew", None),
    ("a name that is taken", "POST", "orgs", {"username": "guild"}), ("by a person", "POST", "orgs", {"username": "Robin"}), ("a reserved one", "POST", "orgs", {"username": "api"}), ("a pattern", "POST", "orgs", {"username": "x.keys"}), ("none", "POST", "orgs", {}), ("a path", "POST", "orgs", {"username": "../x"}), ("dots", "POST", "orgs", {"username": ".."}), ("a long one", "POST", "orgs", {"username": "x" * 41}), ("a NUL", "POST", "orgs", {"username": "a\0b"}), ("a number", "POST", "orgs", {"username": 5}),
    ("who sees it", "POST", "orgs", {"username": "fresh", "visibility": "secret"}), ("an address that is a script", "PATCH", "orgs/guild", {"website": "javascript:alert(1)"}), ("a wrong e-mail", "PATCH", "orgs/guild", {"email": "x"}), ("too much", "PATCH", "orgs/guild", {"description": "x" * 256}), ("a NUL", "PATCH", "orgs/guild", {"description": "a\0b"}),
    ("a team without a name", "POST", f"orgs/{o}/teams", {**short, "name": ""}), ("with a wrong one", "POST", f"orgs/{o}/teams", {**short, "name": "a b"}), ("a taken one", "POST", f"orgs/{o}/teams", {**short, "name": "Coders"}), ("'new'", "POST", f"orgs/{o}/teams", {**short, "name": "new"}), ("Owners again", "POST", f"orgs/{o}/teams", {**short, "name": "owners"}), ("an unknown unit", "POST", f"orgs/{o}/teams", {**short, "units": ["repo.all"]}), ("an unknown right", "POST", f"orgs/{o}/teams", {**short, "permission": "owner"}),
    ("one in the map", "POST", f"orgs/{o}/teams", {"name": "n", "units_map": {"repo.code": "owner"}}), ("a unit in the map", "POST", f"orgs/{o}/teams", {"name": "n", "units_map": {"x": "read"}}), ("a map that is a list", "POST", f"orgs/{o}/teams", {"name": "n", "units_map": ["read"]}), ("a map of numbers", "POST", f"orgs/{o}/teams", {"name": "n", "units_map": {"repo.code": 4}}), ("no units", "POST", f"orgs/{o}/teams", {"name": "n"}),
    ("a team's taken name", "PATCH", f"teams/{coders}", {"name": "Triage"}), ("becoming owners", "PATCH", f"teams/{coders}", {"name": "Owners"}), ("an organisation as a member", "PUT", f"teams/{coders}/members/hall", None), ("nobody", "PUT", f"teams/{coders}/members/nobody", None), ("drew's own repository", "PUT", f"teams/{coders}/repos/drew/secret", None), ("another organisation's", "PUT", f"teams/{coders}/repos/cellar/safe", None), ("no repository", "PUT", f"teams/{coders}/repos/guild/none", None),
    ("a label without a name", "POST", f"orgs/{o}/labels", {"color": "#abc"}), ("a wrong colour", "POST", f"orgs/{o}/labels", {"name": "x", "color": "red;x"}), ("another's label", "PATCH", "orgs/hall/labels/%d" % label, {"name": "x"}), ("a repository's label", "PATCH", f"orgs/{o}/labels/1", {"name": "x"}), ("blocking an organisation", "PUT", f"orgs/{o}/block/hall", None), ("blocking nobody", "PUT", f"orgs/{o}/block/nobody", None),
    ("no organisation", "PATCH", "orgs/nobody", {"description": "x"}), ("a person", "PATCH", "orgs/drew", {"description": "x"}), ("no team", "PATCH", "teams/9999", {"name": "x"}), ("no number", "DELETE", "teams/x", None), ("a huge number", "DELETE", "teams/" + "9" * 30, None), ("a NUL in the address", "PATCH", "orgs/guild%00", {"description": "x"})]:
    code("no: " + what, (400, 403, 404, 409, 422), a, p, D, b)
code("another's label isn't deleted", (204, 404), "DELETE", f"orgs/hall/labels/{label}", D); code("nor a repository's", (204, 404), "DELETE", f"orgs/{o}/labels/1", D); unchanged("what can't be done", was)
ok("the owners stay owners", code("making them readers is overheard", 200, "PATCH", f"teams/{t}", D, {"permission": "read", "units": ["repo.code"]})["permission"] == "owner")

# hidden organisations are nowhere
places = lambda n, t: [f"orgs/{n}", f"orgs/{n}/repos", f"orgs/{n}/members", f"orgs/{n}/public_members", f"orgs/{n}/teams", f"orgs/{n}/teams/search", f"orgs/{n}/labels", f"orgs/{n}/list_blocked", f"orgs/{n}/members/robin", f"users/{n}", f"users/{n}/repos", f"users/robin/orgs/{n}/permissions", f"teams/{t}", f"teams/{t}/members", f"teams/{t}/repos"]
for n, who in (("cellar", None), ("cellar", K), ("cellar", "robin-public"), ("cellar", "public"), ("hall", None)):
    for p in places(n, team(n, "Owners")): code(f"{who}: hidden {p}", (401, 403, 404), "GET", p, who)
    for p in (f"/{n}", *(f"/{n}/{r}{x}" for r in ("vault", "safe", "table") for x in ("", "/issues", "/raw/branch/main/README.md", "/archive/main.zip", "/releases"))):
        if who in (None, K) and not (n == "hall" and who): ok(f"{who}: no page {p}", (s := send("GET", p, basic("kim") if who else None))[0] == 404, s[0])
    for p in ("orgs?limit=50", "users/robin/orgs", "users/drew/orgs", "user/orgs", "repos/search?limit=50", "users/search?q=" + n, "notifications?all=true"):
        s = ask("GET", p, who); ok(f"{who}: not named in {p}", s[0] in (401, 403) or f'"{n}' not in json.dumps(s[1]) and f'{n}/' not in json.dumps(s[1]), s)
ok("a visitor sees no private repository", all(r["name"] != "closed" for r in ask("GET", "orgs/guild/repos")[1])); ok("nor e-mail address", not ask("GET", "orgs/guild")[1].get("email"))
ok("nor who is in it by a search", all(r["owner"]["login"] != "guild" for m in ("", "&mode=collaborative") for r in ask("GET", "repos/search?limit=50&uid=1" + m)[1]["data"])); ok("a visitor sees who shows themselves", [m["login"] for m in ask("GET", "orgs/guild/public_members")[1]] == ["robin"])

# a team gives what it gives, and no more
def git(who, repo, *words, push=False):
    env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0"); url = f"http://{who}:reference-Pass1@localhost:3018/{repo}.git"
    if not push: return subprocess.run(["git", "ls-remote", url], capture_output=True, env=env).returncode == 0
    d = S + "/org-refusals"; subprocess.run(["git", "init", "-q", "-b", "main", d], check=True, env=env); subprocess.run(["git", "-C", d, "-c", "user.name=x", "-c", "user.email=x@example.test", "commit", "-q", "--allow-empty", "-m", "x"], check=True, env=env)
    return subprocess.run(["git", "-C", d, "push", "-q", url, f"HEAD:refs/heads/by-{who}"], capture_output=True, env=env).returncode == 0
closed, safe, opened = "repos/guild/closed/", "repos/cellar/safe/", "repos/guild/open/"
ok("kim, issues only: no fetch", not git("kim", "guild/closed")); ok("no push", not git("kim", "guild/closed", push=True)); ok("nor to the public one", git("kim", "guild/open") and not git("kim", "guild/open", push=True))
for p in ("contents", "contents/README.md", "raw/README.md", "commits", "branches", "tags", "releases", "languages", "pulls", "pulls/2", "pulls/2.diff", "pulls/2/files", "pulls/2/commits", "releases/1", "git/trees/main", "archive/main.zip"): code(f"kim, issues only: no {p}", (403, 404), "GET", closed + p, K)
for p in ("/src/branch/main", "/src/branch/main/README.md", "/raw/branch/main/README.md", "/raw/README.md", "/media/branch/main/README.md", "/commits/branch/main", "/archive/main.zip", "/pulls", "/pulls/2", "/pulls/2/files", "/releases", "/tags", "/compare/main...side", "/releases.rss"):
    s = send("GET", "/guild/closed" + p, basic("kim")); ok(f"kim, issues only: no page {p}", s[0] in (403, 404) or s[0] == 200 and p.startswith("/src"), s[0]); ok("and nothing of the code there", "closed of guild\n" not in s[1] and "side.txt" not in s[1], s)
was = state()
for a, p, b in (("POST", "contents/x.txt", {"content": "eA=="}), ("POST", "branches", {"new_branch_name": "x"}), ("POST", "tags", {"tag_name": "x"}), ("POST", "releases", {"tag_name": "x"}), ("POST", "pulls", {"head": "side", "base": "main", "title": "x"}), ("PATCH", "pulls/2", {"title": "x"}), ("POST", "pulls/2/merge", {"do": "merge"}), ("POST", "pulls/2/reviews", {"event": "COMMENT", "body": "x"}), ("PATCH", "issues/2", {"title": "x"}), ("POST", "issues/2/comments", {"body": "x"})):
    code(f"kim can't {a} {p}", (403, 404), a, closed + p, K, b)
for a, p, b in (("PATCH", "issues/1", {"title": "x"}), ("POST", "releases", {"tag_name": "x"}), ("POST", "issues/1/labels", {"labels": [label]}), ("PUT", "issues/1/lock", {"reason": "Spam"})):
    code(f"robin, who writes the code, can't {a} {p}", (403, 404), a, closed + p, R, b)
code("robin sees no releases there", (403, 404), "GET", closed + "releases", R); ok("reads the vault's neighbour", git("robin", "cellar/safe")); ok("but doesn't push", not git("robin", "cellar/safe", push=True))
for a, p, b in (("GET", "issues", None), ("GET", "issues/1", None), ("GET", "pulls", None), ("POST", "labels", {"name": "x", "color": "#abc"}), ("POST", "milestones", {"title": "x"}), ("POST", "issues", {"title": "x"}), ("POST", "contents/x.txt", {"content": "eA=="}), ("POST", "releases", {"tag_name": "x"}), ("DELETE", "releases/tags/v1", None)): code(f"robin, who only reads the code, can't {a} {p}", (403, 404), a, safe + p, R, b)
unchanged("rights by a team", was)
code("kim may write issues, though", 201, "PATCH", closed + "issues/1", K, {"title": "By kim"}); ok("and robin the code", git("robin", "guild/closed", push=True)); code("a team's rights through a token stay the token's", 403, "POST", closed + "contents/x.txt", "write-org", {"content": "eA=="})

# notifications are their owner's, and only of what they still see
hers = {w: [n["id"] for n in ask("GET", "notifications?all=true&limit=50", w)[1]] for w in (D, R, K)}; first = {w: v[0] for w, v in hers.items() if v}; was = state()
ok("robin and kim have some", R in first and K in first, hers)
for a, p in (("GET", "notifications"), ("PUT", "notifications"), ("GET", "notifications/new"), ("GET", f"notifications/threads/{first[R]}"), ("PATCH", f"notifications/threads/{first[R]}"), ("GET", opened + "notifications"), ("PUT", opened + "notifications")):
    code(f"a visitor, {a} {p}", 401, a, p); [code(f"{who}, {a} {p}", 403, a, p, who) for who in ("write-repo", "read-user", "write-org", "misc")]
    if a != "GET": code(f"one that only reads, {a} {p}", 403, a, p, "notify")
for w, other in ((K, first[R]), (R, first[K])):
    for a in ("GET", "PATCH"): code(f"{a} somebody else's", (403, 404), a, f"notifications/threads/{other}", w)
for i in ("0", "-1", "x", "9" * 30, "%00", "1%27"): code(f"no thread {i}", (400, 404, 422), "PATCH", f"notifications/threads/{i}", R)
for q in ("to-status=x", "status-types=x", "last_read_at=yesterday", "all=true&to-status="): ok(f"no crash: {q}", (s := ask("PUT", "notifications?" + q, "notify"))[0] == 403, s)
code("nor those of a repository out of sight", 404, "GET", safe + "notifications", K); unchanged("notifications", was)

# a team that may only read from now on: its units go down with it, though only the permission is sent (GHSA-x8c3)
ok("robin pushes as one of the coders", git("robin", "guild/closed", push=True)); less = code("the coders only read now", 200, "PATCH", f"teams/{coders}", D, {"permission": "read"})
ok("no unit is above that", set(less["units_map"].values()) <= {"read", "none"} and less["units_map"]["repo.code"] == "read", less); ok("nor does robin push any more", not git("robin", "guild/closed", push=True)); ok("but still reads", git("robin", "guild/closed"))
code("nor by the API", (403, 404), "POST", closed + "contents/less.txt", R, {"content": "eA==", "message": "x"})

# who is taken out has nothing left
code("drew writes to robin in the vault", 201, "POST", "repos/cellar/vault/issues", D, {"title": "For robin", "body": "@robin", "assignees": ["robin"]})
ok("robin has some of the cellar", any(n["repository"]["full_name"] == "cellar/vault" for n in ask("GET", "notifications?all=true&limit=50", R)[1]))
code("robin leaves the cellar", 204, "DELETE", "orgs/cellar/members/robin", D); ok("no fetch now", not git("robin", "cellar/safe"))
for p in places("cellar", team("cellar", "keepers")) + [safe[:-1], safe + "contents", "repos/cellar/vault"]: code(f"nor {p}", (403, 404), "GET", p, R)
ok("no word of it in the notifications", "cellar" not in json.dumps(ask("GET", "notifications?all=true&limit=50", R)[1])); ok("no access, watch or team left", db(f"SELECT count(*) FROM team_user WHERE org_id = {org['cellar']} AND uid = 3") .strip() == "0" and db(f"SELECT count(*) FROM org_user WHERE org_id = {org['cellar']} AND uid = (SELECT id FROM user WHERE name = 'robin')").strip() == "0")
code("the guild blocks kim", 204, "PUT", "orgs/guild/block/kim", D); code("who can't open an issue there", 403, "POST", opened + "issues", K, {"title": "x"})
ok("the server is well", ask("GET", "version")[0] == 200); subprocess.run(["rm", "-rf", S + "/org-refusals"])
print(f"{count} checks: {bad} failed"); sys.exit(bad > 0)
