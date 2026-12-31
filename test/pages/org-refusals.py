#!/usr/bin/env python3
"""org-refusals.py [modules | image]: what the organisations' own pages must not do: for visitors, strangers, members who own nothing, other
sites' forms and tokens; what a hidden organisation gives away; things of other organisations by their numbers; the last owner; wrong values; and
what ends when somebody loses a team. Alone: it starts the port (3018) anew for each set of settings, with guild, hall and cellar in the data."""
import concurrent.futures, importlib.util, os, re, sys, urllib.parse
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__)); src = open(os.path.join(HERE, "repo-refusals.py")).read().split("\nTABLES = ")[0]   # its tools: is_, db, sh, start, page, api
exec(compile(src, "repo-refusals.py", "exec"))
D, R, K, N = "drew", "robin", "kim", None
TABLES = 'team team_user team_unit team_repo team_invite org_user access label forgejo_blocked_user follow collaboration'.split()
def state(): return db(";".join(f"SELECT '{t}', * FROM {t} ORDER BY 1, 2, 3, 4" for t in TABLES if t != "access") + "; SELECT 'access', repo_id, user_id, mode FROM access ORDER BY 2, 3" + """; SELECT id, name, full_name, email, description, website, location, visibility, max_repo_creation, repo_admin_change_team_access, num_members, num_teams, num_followers, avatar FROM "user" ORDER BY id; SELECT id, name, is_private, num_watches FROM repository ORDER BY id""")
def unchanged(what):
    global was
    now = state(); is_("nothing changed: " + what, True, now == was)
    if now != was: print("    ", sorted(set(now.split("\n")) ^ set(was.split("\n")))[:4]); was = now
code = lambda *a, **k: page(*a, **k)[0]; num = lambda sql: db(sql).split("\n")[0] or "0"
def note(who, path, form):                   # what the next page says
    r = page(who, path, form); b = r[1] if r[0] == 200 else page(who, r[2])[1] if r[2] and r[2].startswith("/") else ""
    return re.sub(r"\s+", " ", re.sub("<[^>]*>", "", " ".join(re.findall(r'(?s)<div[^>]*flash-message[^>]*>.*?</div>', b)))) if "<!DOCTYPE" in b else b
start()
for who in (D, R, K): page(who, "/")
tid = lambda org, name: num(f"SELECT t.id FROM team t JOIN \"user\" u ON u.id = t.org_id WHERE u.lower_name = '{org}' AND t.lower_name = '{name}'")
rid = lambda name: num(f"SELECT id FROM repository WHERE lower_name = '{name}'"); G = "/org/guild"
db("INSERT INTO label (repo_id, org_id, name, exclusive, description, color, num_issues, num_closed_issues, created_unix, updated_unix, archived_unix) VALUES (0, 10, 'cellar label', FALSE, '', '#123456', 0, 0, 1, 1, 0); INSERT INTO team_invite (token, inviter_id, org_id, team_id, email, created_unix, updated_unix) VALUES ('t', 1, 10, 11, 'a@example.test', 1, 1)", True)
theirs = num("SELECT id FROM label WHERE name = 'cellar label'"); invite = num("SELECT max(id) FROM team_invite"); guilds = num("SELECT min(id) FROM label WHERE org_id = 8"); was = state()
settings = {"name": "guild", "full_name": "Taken", "visibility": "0", "max_repo_creation": "-1"}; team = {"team_name": "mine", "permission": "read", "repo_access": "all", "unit_1": "2"}
# every form there is, for whom it is
OWNER = [("/settings", settings), ("/settings/avatar", {"source": "local"}), ("/settings/avatar/delete", {}), ("/settings/delete", {"org_name": "guild"}), ("/settings/labels/new", {"title": "l", "color": "#aabbcc"}), ("/settings/labels/edit", {"id": guilds, "title": "l", "color": "#aabbcc"}), ("/settings/labels/delete", {"id": guilds}), ("/settings/labels/initialize", {"template_name": "Default"}),
         ("/settings/blocked_users/block", {"uname": "robin"}), ("/settings/blocked_users/unblock", {"user_id": "2"}), ("/teams/new", team), ("/teams/coders/edit", {**team, "team_name": "coders"}), ("/teams/coders/delete", {}), ("/teams/coders/action/join", {}), ("/teams/coders/action/add", {"uname": "kim"}), ("/teams/coders/action/remove", {"uid": "2"}),
         ("/teams/coders/action/remove_invite", {"iid": invite}), ("/teams/owners/action/add", {"uname": "robin"}), ("/teams/owners/action/join", {}), ("/teams/coders/action/repo/add", {"repo_name": "open"}), ("/teams/coders/action/repo/remove", {"repoid": rid("closed")}), ("/teams/coders/action/repo/addall", {}), ("/teams/coders/action/repo/removeall", {}),
         ("/members/action/remove", {"uid": "7"}), ("/members/action/add", {"uid": "1", "uname": "kim", "team_4": "on"})]
MEMBER = [("/members/action/leave", {"uid": "2"}), ("/members/action/private", {"uid": "2"}), ("/members/action/public", {"uid": "2"}), ("/teams/coders/action/leave", {})]
for p, f in OWNER + MEMBER:
    r = page(N, G + p, f); is_("a visitor is sent to sign in: " + p, (303, True), (r[0], "/user/login" in (r[2] or "")))
    is_("another site's form: " + p, 403, code(D, G + p, f, Sec_Fetch_Site="cross-site")); is_("another origin's: " + p, 403, code(D, G + p, f, Origin="http://evil.test"))
    is_("a link changes nothing: " + p, True, code(D, G + p + "?" + urllib.parse.urlencode(f)) in (200, 404, 405)); is_("a token opens no page: " + p, True, code(N, G + p, f, Authorization="token " + TOKENS["all"]) in (303, 401, 403))
for p, f in OWNER:
    for who in (R, K): is_(f"{who} doesn't own it: {p}", 404, code(who, G + p, f))
    is_("nor a stranger: " + p, 404, code(R, "/org/hall" + p.replace("coders", "owners"), f)); is_("nor a stranger of a hidden one: " + p, 404, code(K, "/org/cellar" + p.replace("coders", "keepers"), f))
for p, f in MEMBER: is_("a stranger isn't a member: " + p, 404, code(R, "/org/hall" + p.replace("coders", "owners"), f)); is_("nor there: " + p, 404, code(K, "/org/cellar" + p.replace("coders", "keepers"), f))
for u, p in ((R, "/teams/triage/action/leave"), (K, "/teams/coders/action/leave")): is_(f"{u} isn't in that team", 404, code(u, G + p, {}))
for who, uid in ((R, "7"), (R, "1"), (K, "2")):
    for a in ("public", "private"): is_(f"{who} says nothing about {uid}", 404, code(who, f"{G}/members/action/{a}", {"uid": uid}))
unchanged("who may not")
# what can be seen
for who, org, paths in [(N, "hall", ["/hall", "/org/hall/members"]), (N, "cellar", ["/cellar", "/org/cellar/members"]), (K, "cellar", ["/cellar", "/org/cellar/members", "/org/cellar/teams", "/org/cellar/teams/-/search", "/org/cellar/dashboard", "/org/cellar/settings", "/org/cellar/teams/keepers"])]:
    for p in paths:
        r, there = page(who, p), page(who, p.replace(org, "nobodyatall")); is_(f"{who} doesn't see {p}", there[0], r[0]); is_(f"nor is told that it is there: {p}", True, len(re.sub("cellar|hall", "", r[1])) - len(there[1].replace("nobodyatall", "")) in range(-60, 60))
    is_(f"{who} doesn't follow {org}", True, (lambda r: r[0] == 404 or "/user/login" in (r[2] or ""))(page(who, f"/{org}?action=follow", {})))
for who in (R, K):
    for p in ("/teams/new", "/teams/coders/edit", "/settings", "/settings/labels", "/settings/repos", "/settings/blocked_users", "/settings/delete"): is_(f"{who} sees no {p}", 404, code(who, G + p))
is_("kim sees no team of others", 404, code(K, G + "/teams/coders")); is_("nor its repositories", 404, code(K, G + "/teams/coders/repositories")); is_("nor its dashboard", 404, code(K, G + "/dashboard/coders"))
r = page(K, G + "/teams")[1]; is_("nor its name", (True, False), ("/teams/triage" in r, "/teams/coders" in r)); is_("nor by searching", False, "coders" in page(K, G + "/members")[1])
is_("a visitor sees only who says so", (True, False), (lambda b: ('href="/robin"' in b, 'href="/kim"' in b))(page(N, G + "/members")[1])); is_("also on its home", False, 'href="/kim"' in page(N, "/guild")[1])
is_("a visitor sees no private repository", False, "guild/closed" in page(N, "/guild?q=closed")[1]); is_("nor a sign of one", False, "guild/closed" in page(N, "/guild?private=true")[1]); is_("robin does", True, "guild/closed" in page(R, "/guild?q=closed")[1])
db("DELETE FROM team_unit WHERE team_id IN (SELECT team_id FROM team_user WHERE uid = 7)", True); page(K, "/"); is_("who has no units still sees the page", 200, code(K, "/guild"))
db("UPDATE \"user\" SET full_name = '<img src=x onerror=alert(1)>', description = '[x](javascript:alert(1)) <script>alert(2)</script>', website = 'javascript:alert(3)', location = '<b>there' WHERE id = 8; UPDATE team SET description = '<script>x</script>' WHERE org_id = 8", True)
for p in ("/guild", G + "/members", G + "/teams", G + "/teams/coders", G + "/teams/coders/repositories", G + "/teams/coders/edit", G + "/settings", G + "/settings/delete", G + "/dashboard"):
    b = page(D, p)[1]; is_("texts stay texts: " + p, [], re.findall(r'<img src=x|href="javascript:|<script>(?:alert|x)|<b>there', b))
was = state()
# things of other organisations, by their numbers and names
is_("another organisation's label isn't changed", 404, code(D, G + "/settings/labels/edit", {"id": theirs, "title": "l", "color": "#aabbcc"})); page(D, G + "/settings/labels/delete", {"id": theirs}); page(D, G + "/teams/coders/action/remove_invite", {"iid": invite})
page(D, G + "/teams/coders/action/repo/remove", {"repoid": rid("safe")}); is_("nor its repository given", True, "exist" in note(D, G + "/teams/coders/action/repo/add", {"repo_name": "cellar/safe"})); page(D, G + "/teams/coders/action/repo/add", {"repo_name": "drew/secret"})
is_("nor its team", 404, code(D, G + "/teams/keepers")); is_("nor joined", True, "team" in note(D, G + "/members/action/add", {"uid": "1", "uname": "kim", "team_" + tid("cellar", "keepers"): "on"}).lower()); unchanged("other organisations' things")
# the owners
is_("the last owner stays", True, (page(D, G + "/members/action/remove", {"uid": "1"}), "last" in page(D, G + "/members")[1])[1]); page(D, G + "/members/action/leave", {}); page(D, G + "/teams/owners/action/leave", {}); page(D, G + "/teams/owners/action/remove", {"uid": "1"}); page(D, G + "/teams/owners/delete", {})
page(D, G + "/teams/owners/edit", {"team_name": "nobodys", "permission": "read", "repo_access": "specified", "description": "<script>x</script>"}); unchanged("the owners' team")
page(D, G + "/teams/new", {**team, "team_name": "kings", "permission": "owner"}); is_("no second team of owners", "3", num("SELECT authorize FROM team WHERE lower_name = 'kings'")); page(D, G + "/teams/kings/delete", {})
page(D, G + "/teams/new", {**team, "team_name": "many", "unit_1": "4", "unit_2": "99", "unit_6": "2"}); is_("nor more than writing by a unit", "2 1", num("SELECT max(access_mode) || ' ' || (SELECT access_mode FROM team_unit WHERE type = 6 AND team_id = t.team_id) FROM team_unit t WHERE team_id = (SELECT id FROM team WHERE lower_name = 'many') GROUP BY team_id")); page(D, G + "/teams/many/delete", {})
unchanged("both are gone again")
# wrong values
for f in ({"team_name": ""}, {"team_name": "new"}, {"team_name": ".."}, {"team_name": "a/b"}, {"team_name": "<b>"}, {"team_name": "coders"}, {"team_name": "OWNERS"}, {"team_name": "x" * 256}, {"description": "x" * 256}):
    is_("no such team: " + str(f)[:40], 200, code(D, G + "/teams/new", {k: v for k, v in {**team, **f}.items() if v is not None}))
for f in ({"name": "drew"}, {"name": "../x"}, {"visibility": "3"}, {"visibility": "-1"}, {"website": "javascript:alert(1)"}, {"website": 'http://x/"onclick="y'}, {"email": "a@b\r\nBcc: c@d"}, {"email": "x"}, {"location": "x" * 51}, {"full_name": "x" * 101}, {"description": "x" * 256}):
    is_("the settings stay: " + str(f)[:40], False, "have been updated" in note(D, G + "/settings", {**settings, **f}))
for f in ({"title": "", "color": "#aabbcc"}, {"title": "x", "color": "red"}, {"title": "x", "color": '#fff" onload="x'}, {"title": "x" * 51, "color": "#aabbcc"}): is_("no such label: " + str(f)[:40], 303, code(D, G + "/settings/labels/new", f))
for n in ("../../etc/passwd", "nothing", ""): is_("no such set of labels", 303, code(D, G + "/settings/labels/initialize", {"template_name": n}))
for n in ("", "..", "a/b", "<b>", "drew", "GUILD", "api", "org", "assets", "user", "admin", "x" * 41, "a.git", "a.wiki", "a.atom", "-x", "a..b", "ü"):
    if n not in ("a.git", "a.wiki"): is_("no organisation of the name " + n, 200, code(D, "/org/create", {"org_name": n, "visibility": "0"}))
is_("nor one seen as nobody knows", 200, code(D, "/org/create", {"org_name": "eight", "visibility": "8"})); is_("nor for another site", 403, code(D, "/org/create", {"org_name": "evil", "visibility": "0"}, Origin="http://evil.test")); is_("nor a visitor", 303, code(N, "/org/create", {"org_name": "evil", "visibility": "0"}))
for p, f in OWNER + MEMBER:
    for k in f: is_(f"a NUL in {k}: {p}", True, code(D, G + p, {**f, k: f[k] + "\0"}) in (400, 404))
for p in ("/members/action/remove", "/teams/coders/action/remove"):
    for v in ("x", "", "1 OR 1=1", "-1", "9" * 40): is_(f"not a person: {p} {v[:9]}", True, code(D, G + p, {"uid": v}) in (200, 303))
for q in ("q=%27%20OR%201=1", "q=%25", "sort=name;DROP", "page=-1", "page=99999999999999999999", "language=%27", "q=" + "x" * 3000): is_("an odd search: " + q[:20], 200, code(N, "/guild?" + q))
for q in ("q=%27", "q=%25", "page=-1&limit=-1", "limit=99999999", "include_desc=x"): is_("an odd search of teams: " + q, 200, code(D, G + "/teams/-/search?" + q))
is_("a person isn't an organisation", (404, 404, 404), (code(D, "/org/drew/settings"), code(D, "/org/robin/members"), code(D, "/org/robin/settings/delete", {"org_name": "robin"})))
is_("guild isn't deleted while it has repositories", True, "repositories" in note(D, G + "/settings/delete", {"org_name": "guild"})); is_("nor with another name typed", True, code(D, "/org/hall/settings/delete", {"org_name": "hal"}) == 200 and code(D, "/org/hall/settings/delete", {"org_name": "guild"}) == 200); unchanged("wrong values")
# at the same time
with concurrent.futures.ThreadPoolExecutor(8) as pool: got = list(pool.map(lambda i: code(D, "/org/create", {"org_name": "race", "visibility": "0"}), range(8)))
is_("one of eight makes it", (1, "1"), (sum(c == 303 for c in got), num("SELECT count(*) FROM \"user\" WHERE lower_name = 'race'")))
page(D, "/org/race/teams/owners/action/add", {"uname": "robin"})
with concurrent.futures.ThreadPoolExecutor(2) as pool: list(pool.map(lambda w: page(w, "/org/race/members/action/leave", {}), (D, R)))
is_("one owner is left when both go at once", "1", num("SELECT count(*) FROM team_user WHERE team_id = (SELECT t.id FROM team t JOIN \"user\" u ON u.id = t.org_id WHERE u.lower_name = 'race' AND t.lower_name = 'owners')"))
# what ends with a team, a block, a wall
is_("robin sees guild/closed", 200, code(R, "/guild/closed")); page(D, G + "/members/action/remove", {"uid": "2"}); is_("no more", 404, code(R, "/guild/closed")); is_("nor by git", 401, page(N, "/guild/closed.git/info/refs?service=git-upload-pack")[0]); is_("nor its pages", 404, code(R, G + "/teams"))
is_("nor watches it", "0", num(f"SELECT count(*) FROM watch WHERE user_id = 2 AND repo_id = {rid('closed')} AND source <> 0")); page(R, "/guild?action=follow", {}); page(D, G + "/settings/blocked_users/block", {"uname": "robin"}); is_("who is blocked follows no more", "0", num("SELECT count(*) FROM follow WHERE user_id = 2 AND follow_id = 8"))
page(R, "/guild?action=follow", {}); is_("nor again", "0", num("SELECT count(*) FROM follow WHERE user_id = 2 AND follow_id = 8"))
page(D, G + "/settings", {**settings, "visibility": "2"}); is_("a hidden one is hidden", (404, 404, 404), (code(N, "/guild"), code(R, "/guild/open"), code(N, G + "/members"))); is_("its members see it", 200, code(K, "/guild"))
# other settings of the server
start("[admin]\nDISABLE_REGULAR_ORG_CREATION = true\n[service]\nADD_MEMBERS_BY_INVITATIONS = true\n")
is_("making one is switched off", (403, 403), (code(R, "/org/create"), code(R, "/org/create", {"org_name": "robins", "visibility": "0"}))); is_("not for administrators", 200, code(D, "/org/create")); is_("nothing was made", "0", num("SELECT count(*) FROM \"user\" WHERE lower_name = 'robins'"))
start("[service]\nADD_MEMBERS_BY_INVITATIONS = true\n"); db("UPDATE \"user\" SET is_admin = FALSE WHERE id = 1", True)
is_("taken in only by invitation", True, "nvit" in note(D, "/org/hall/members/action/add", {"uid": "1", "uname": "robin", "team_" + tid("hall", "owners"): "on"})); is_("nor by a team", True, "nvit" in note(D, "/org/hall/teams/owners/action/add", {"uname": "robin"})); is_("so robin isn't in", "0", num("SELECT count(*) FROM org_user WHERE uid = 2 AND org_id = 9"))
db("UPDATE \"user\" SET allow_create_organization = FALSE WHERE id = 7", True); is_("who may make none", (403, 403), (code(K, "/org/create"), code(K, "/org/create", {"org_name": "kims", "visibility": "0"})))
start("[service]\nREQUIRE_SIGNIN_VIEW = true\n"); basic = "Basic " + base64.b64encode(f"robin:{w.PASS}".encode()).decode(); refs = "/drew/sample.git/info/refs?service=git-upload-pack"
for p in ("/", "/-/help", "/-/help/tokens", "/guild", G + "/members", "/drew/sample", "/drew/sample/raw/branch/main/README.md", "/drew/sample/archive/main.zip", "/drew/talk/issues/1", "/repo/search?q=s", "/nothing", "/user/settings", "/attachments/x"): is_("only for who is signed in: " + p, (303, "/user/login"), (lambda r: (r[0], r[2]))(page(N, p)))
for p in ("/user/login", "/user/sign_up", "/user/forgot_password", "/assets/css/index.css", "/avatars/" + num("SELECT avatar FROM \"user\" WHERE id = 1"), "/api/healthz"): is_("not this: " + p, 200, code(N, p))
is_("nor the API", 403, api(None, "GET", "repos/drew/sample")); is_("git asks", 401, code(N, refs)); is_("and lets in who has a password", 200, code(N, refs, Authorization=basic)); is_("so do files", (200, 200), (code(N, "/drew/sample/raw/branch/main/README.md", Authorization=basic), code(N, "/drew/sample/archive/main.zip", Authorization=basic)))
is_("not with a wrong one", True, code(N, "/drew/sample/raw/branch/main/README.md", Authorization=basic[:-6] + "AAAA==") in (303, 401)); is_("robin sees all that is robin's", (200, 200), (code(R, "/hall/table"), code(R, "/drew/sample")))
# updating a pull request copies the target's code into its branch: not for who reads the pull requests there but not the code
start()
triage = tid("guild", "triage"); unit = lambda t: db(f"DELETE FROM team_unit WHERE team_id = {triage} AND type = {t}; INSERT INTO team_unit (org_id, team_id, type, access_mode) VALUES (8, {triage}, {t}, 1)", True)
unit(1); unit(3)
is_("kim forks", 202, api("kim-all", "POST", "repos/guild/closed/forks", {})); is_("a branch there", 201, api("kim-all", "POST", "repos/kim/closed/contents/kim.txt", {"content": b64("x\n"), "new_branch": "kims"}))
st, b = api("kim-all", "POST", "repos/guild/closed/pulls", {"head": "kim:kims", "base": "main", "title": "kim's"}, False); is_("a pull request", 201, st); n = json.loads(b)["number"]
is_("the target goes on", 201, api("all", "POST", "repos/guild/closed/contents/later.txt", {"content": b64("unread\n")}))
for _ in range(100):
    if num(f'SELECT commits_behind FROM pull_request WHERE base_repo_id = {rid("closed")} AND "index" = {n}') != "0": break
    time.sleep(.2)
P = f"/guild/closed/pulls/{n}"; offered = lambda: (lambda r: (r[0], f"/pulls/{n}/update" in r[1]))(page(K, P)); forks = lambda: sh("git -c safe.directory='*' -C kim/closed.git for-each-ref refs/heads")
is_("with the code, updating is offered", (200, True), offered()); had = forks()
db(f"DELETE FROM team_unit WHERE team_id = {triage} AND type = 1", True)
is_("without it, not", (200, False), offered())
for q in ("", "?style=rebase"):
    is_("API: not updated " + q, True, api("kim-all", "POST", f"repos/guild/closed/pulls/{n}/update{q}") in (403, 404)); is_("nothing moved by the API " + q, had, forks())
    page(K, P + "/update" + q, {}); is_("nothing moved by the page " + q, had, forks())
unit(1); is_("with the code again it updates", (200, True), (api("kim-all", "POST", f"repos/guild/closed/pulls/{n}/update"), forks() != had))
print(f"{count} checks: {bad} failed"); sys.exit(bad > 0)
