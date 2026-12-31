#!/usr/bin/env python3
"""source-refusals.py [modules | image]: accounts from elsewhere: who may not touch the sources, names and passwords a directory must not be asked, coming back
from a service without having been sent there, twice, by somebody else's browser or with a token that isn't right, taking over an account that is here, second
factors, people shut out, passwords that aren't here, pictures at addresses inside, closed registration, two at once. Alone: it starts the port (3018)."""
import http.cookiejar, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import authenticator as auth

def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), f"{HERE}/test/pages/{name}.py"); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
S = load("source-writes"); enc = urllib.parse.urlencode; running = []; INI = "[service]\nENABLE_CAPTCHA = false\n[cron.sync_external_users]\nENABLED = true\nRUN_AT_START = false\n"
def begin(ini=INI):
    for p in running: p.stdin.close()
    running.clear(); start(ini); c = os.environ.get("PORT_CONTAINER", "forgerbil-dev"); pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip()
    p = subprocess.Popen(["podman", "unshare", "nsenter", "-t", pid, "-n", sys.executable, "-I", HERE + "/test/pages/elsewhere.py"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); is_("the other servers are there", "ready", p.stdout.readline().strip()); running.append(p)
atexit.register(lambda: [p.stdin.close() for p in running])
class V:                                     # a browser
    def __init__(self, who=None): self.o = w.signed(B, who) if who else urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()), w.Stay())
    def ask(self, path, form=None, **h):
        try: r = self.o.open(urllib.request.Request(B + path, None if form is None else enc(form).encode(), {**({} if form is None else {"Origin": B}), **h}), timeout=40)
        except urllib.error.HTTPError as e: r = e
        return r.status, r.headers.get("Location"), r.read().decode("utf8", "replace")
    def me(self): m = re.search(r'<input[^>]*name="name"[^>]*>', self.ask("/user/settings")[2]); m = m and re.search(r'value="([^"]*)"', m[0]); return m[1] if m else None
    def login(self, name, password): self.ask("/user/login", {"user_name": name, "password": password}); return self.me()
    def there(self, source="house", more=""): st, to, _ = self.ask(f"/user/oauth2/{source}{more}"); self.to = to or ""; return dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(self.to).query))
    def back(self, who, q, source="house", **k): return self.ask(f"/user/oauth2/{source}/callback?" + enc({"code": f"{who}:{q.get('code_challenge', '')}", "state": q.get("state", ""), **k}))
    def trip(self, who, source="house"): return self.back(who, self.there(source), source)
def source(**k): s, to, t = admin.ask("/admin/auths/new", {"is_active": "on", **{a: str(b) for a, b in k.items()}}); return db("SELECT max(id) FROM login_source")
def edit(id, **k): return admin.ask(f"/admin/auths/{id}", {"id": id, **({} if k.get("is_active") == "" else {"is_active": "on"}), **{a: str(b) for a, b in k.items() if a != "is_active"}})
def git_as(who, password):                    # a public repository is shown to all, but not to a wrong password
    try: return urllib.request.urlopen(urllib.request.Request(B + "/drew/sample.git/info/refs?service=git-upload-pack", headers={"Authorization": "Basic " + b64(who + ":" + password)}), timeout=30).status == 200
    except urllib.error.HTTPError: return False
people = lambda: db("SELECT id, name, login_type, login_source, login_name FROM user ORDER BY id"); linked = lambda: db("SELECT external_id, user_id, login_source_id FROM external_login_user ORDER BY 1, 3"); sources = lambda: db("SELECT id, type, name, is_active, cfg FROM login_source ORDER BY id"); D1 = "directory-Pass1"
begin(); admin = V("drew")

# whose sources
d, simple, house, tea = source(**S.BIND), source(**S.SIMPLE), source(**S.OPEN), source(**S.TEA); is_("four sources", ["1", "2", "3", "4"], [d, simple, house, tea]); was = sources(); is_("the directory's password is sealed", False, D1 in was); is_("it can be used", "alice", V().login("alice", D1))
for who in ("robin", None):
    v = V(who)
    for p, f in (("/admin/auths", None), ("/admin/auths/new", None), ("/admin/auths/1", None), ("/admin/auths/new", {**S.SIMPLE, "name": "mine"}), ("/admin/auths/1", {**S.BIND, "id": "1", "host": "evil.test"}), ("/admin/auths/1/delete", {})): st, to, _ = v.ask(p, f); is_(f"{who}: {p}", True, st in (403, 404) or "/user/login" in (to or ""))
is_("from another site", {403}, {page("drew", p, f, **other_site)[0] for p, f in (("/admin/auths/new", {**S.SIMPLE, "name": "mine"}), ("/admin/auths/1", {**S.BIND, "id": "1", "host": "evil.test"}), ("/admin/auths/2/delete", {}))})
is_("by a link", True, {admin.ask(p)[0] for p in ("/admin/auths/2/delete", "/admin/auths/99", "/admin/auths/x", "/admin/auths/-1", "/admin/auths/" + "9" * 30)} <= {404, 405}); is_("sources stay as they were", was, sources())
for f in ({**S.BIND, "name": "b1", "port": "x"}, {**S.BIND, "name": "b2", "port": "99999"}, {**S.BIND, "name": "b3", "host": ""}, {**S.BIND, "name": "b4", "filter": ""}, {**S.BIND, "name": "b5", "security_protocol": "9"}, {**S.OPEN, "name": "b6", "oauth2_provider": "nothing"}, {**S.OPEN, "name": "b7", "oauth2_provider": "../x"}, {**S.OPEN, "name": "b8", "open_id_connect_auto_discovery_url": "file:///etc/passwd"}, {**S.OPEN, "name": "b9", "type": "99"}, {**S.OPEN, "name": "b10", "type": "4"}):
    st, _, _ = admin.ask("/admin/auths/new", {"is_active": "on", **{a: str(b) for a, b in f.items()}}); is_(f"not a source: {f['name']}", (True, was), (st < 500, sources()))
is_("a name is a text", False, "<script>x" in (source(**{**S.SIMPLE, "name": "<script>x", "is_active": ""}), admin.ask("/admin/auths")[2], V().ask("/user/login")[2])[1]); admin.ask(f"/admin/auths/{db('SELECT max(id) FROM login_source')}/delete", {}); is_("one that is used stays", True, (admin.ask("/admin/auths/1/delete", {}), db("SELECT count(*) FROM login_source WHERE id = 1"))[1] == "1")
is_("robin gives nobody a source", 403, api("robin-all", "POST", "admin/users", {"username": "sneak", "email": "sneak@example.test", "source_id": 1, "login_name": "boss"})); is_("nor themselves", 403, api("robin-all", "PATCH", "admin/users/robin", {"source_id": 1, "login_name": "boss"}))

# a directory is asked for a name, not for a pattern or a filter
before = people()
for n in ("*", "al*", "alice)(uid=*", "*)(uid=*))(|(uid=*", "alice\\2a", "\\61lice", "(uid=alice)", "alice,ou=people,dc=example,dc=test", "alice\x00", "bo\x00ss", "alice+uid=boss", "nobody", "a" * 300, "uid=alice", " ", "robin", "drew"): is_(f"nobody comes in as {n!r}", None, V().login(n, D1))
is_("and no account came of it", before, people())
for p in ("", " ", "wrong", D1 + "\x00", D1 + " "): is_(f"not with {p!r}", None, V().login("boss", p))
is_("here robin has a password of their own", "robin", V().login("robin", w.PASS)); alice = db("SELECT id FROM user WHERE name = 'alice'")
is_("the API: a wrong password", 401, api("alice:wrong", "GET", "user")); is_("none", 401, api("alice:", "GET", "user")); is_("the right one", 200, api("alice:" + D1, "GET", "user")); is_("git", (True, False), (git_as("alice", D1), git_as("alice", "wrong")))
a = V(); a.login("alice", D1); had = db(f"SELECT passwd, email FROM user WHERE id = {alice}"); a.ask("/user/settings/account", {"old_password": D1, "password": "other-Pass-1", "retype": "other-Pass-1"}); a.ask("/user/settings/account", {"old_password": "", "password": "other-Pass-1", "retype": "other-Pass-1"}); is_("no password of the directory's people is kept here", had, db(f"SELECT passwd, email FROM user WHERE id = {alice}"))
is_("nor does the old one stop", ("alice", None), (V().login("alice", D1), V().login("alice", "other-Pass-1"))); a.ask("/user/settings", {"name": "another", "full_name": "x", "visibility": "0"}); is_("their name is the directory's", "alice", db(f"SELECT name FROM user WHERE id = {alice}"))
for i in range(12): V().ask("/user/login", {"user_name": "little", "password": "wrong"})
is_("wrong passwords are counted", (None, 429), (V().login("little", D1), V().ask("/user/login", {"user_name": "little", "password": D1})[0]))
db(f"UPDATE user SET prohibit_login = 1 WHERE id = {alice}", True); is_("shut out", (None, 401, False), (V().login("alice", D1), api("alice:" + D1, "GET", "user"), git_as("alice", D1))); is_("also who was in", None, a.me()); db(f"UPDATE user SET prohibit_login = 0 WHERE id = {alice}", True)
a = V(); a.login("alice", D1); T = "/user/settings/security/two_factor"; phone = auth.Phone(re.search(r"\b[A-Z2-7]{64}\b", a.ask(T + "/enroll")[2])[0]); a.ask(T + "/enroll", {"passcode": auth.code(phone.secret, int(time.time()) // 30)}); is_("with a second factor", "1", db(f"SELECT count(*) FROM two_factor WHERE uid = {alice}"))
v = V(); is_("a password isn't enough", (303, "/user/two_factor", None), (*v.ask("/user/login", {"user_name": "alice", "password": D1})[:2], v.me())); is_("nor by the API or git", (401, False), (api("alice:" + D1, "GET", "user"), git_as("alice", D1)))
edit(d, **S.BIND, skip_local_two_fa="on"); is_("unless the source says so", ("alice", 200), (V().login("alice", D1), api("alice:" + D1, "GET", "user"))); is_("git wants a token all the same", False, git_as("alice", D1))
# the directory has a robin too, who isn't the one here
edit(d, **{**S.BIND, "filter": "(&(objectClass=person)(|(uid=%[1]s)(mail=%[1]s)))"}, skip_local_two_fa="on"); was = people(); is_("by an address: another's account isn't theirs", (None, 401, was), (V().login("robin@directory.test", D1), api("robin@directory.test:" + D1, "GET", "user"), people())); is_("their own is", "alice", V().login("alice@directory.test", D1)); edit(d, **S.BIND)
edit(d, **S.BIND, is_active=""); edit(simple, **S.SIMPLE, is_active=""); is_("a source switched off", (None, 401), (V().login("alice", D1), api("alice:" + D1, "GET", "user"))); edit(d, **{**S.BIND, "port": 1}); t = time.time(); is_("a directory that isn't there", (None, True), (V().login("boss", D1), time.time() - t < 15)); is_("doesn't keep robin out", "robin", V().login("robin", w.PASS)); edit(d, **S.BIND)

# somebody comes back from a service
nobody = (people(), linked()); L = "/user/login"
def out(name, r, v): is_(name, (303, L, None), (r[0], r[1], v.me())); is_("and is sent on nowhere: " + name, L, v.ask("/user/link_account")[1])
v = V(); out("never sent", v.back("zoe", {}), v); out("a state made up", v.back("zoe", {"state": "x" * 43}), v); q = v.there(); is_("the address it leads to", ("forge", "code", True, True), (q.get("client_id"), q.get("response_type"), len(q.get("state", "")) >= 40, v.to.startswith(S.AT + "/authorize?")))
o_ = V(); o_.there(); out("somebody else's state", o_.back("zoe", q), o_); out("another service's", v.back("zoe", q, "Tea%20%26%20biscuits"), v); out("a state is good once", v.back("zoe", q), v)
q = v.there(); q2 = v.there(); out("the one before", v.back("zoe", q), v); out("and then neither", v.back("zoe", q2), v); q = v.there(); out("without a code", v.back("zoe", q, code=""), v); q = v.there(); out("a code of another trip", v.back("zoe", {**q, "code_challenge": "x" * 43}), v)
for x in ("issuer", "audience", "old", "subject"): v = V(); q = v.there(); out(f"a token with another {x}", v.back("zoe!" + x, q), v)
v = V(); q = v.there(more="?" + enc({"prompt": "none&client_id=evil"})); is_("nothing is added to the address", ("forge", False), (q.get("client_id"), "evil" in v.to)); v.there(more="?redirect_uri=https://evil.test/"); is_("nor changed in it", False, "evil" in v.to); q = v.there(); is_("a refusal is said, not shown", False, "<b>x" in v.back("zoe", q, error="<b>x", error_description="<b>x")[2] + v.ask(L)[2])
is_("nobody came in", nobody, (people(), linked())); is_("without having been sent", {(303, L)}, {V().ask("/user/link_account" + x, f)[:2] for x, f in (("", None), ("_signin", {"user_name": "robin", "password": w.PASS}), ("_signup", {"user_name": "new", "email": "new@example.test"}))})
is_("from another site", 403, (v.trip("zoe"), v.ask("/user/link_account_signup", {"user_name": "zoe", "email": "zoe@service.test"}, **other_site)[0])[1])

# taking over an account that is here
v = V(); is_("robin's name there", (303, "/user/link_account"), v.trip("rob")[:2]); is_("isn't robin here", None, v.me()); is_("nor without robin's password", (None, None), ((v.ask("/user/link_account_signin", {"user_name": "robin", "password": "wrong"}), v.me())[1], (v.ask("/user/link_account_signup", {"user_name": "robin", "email": "rob@service.test"}), v.me())[1]))
for n, e in (("drew", "a@example.test"), ("guild", "a@example.test"), ("admin", "a@example.test"), ("new", "drew@example.test"), ("new", db("SELECT email FROM user WHERE id = 1")), ("../x", "a@example.test"), ("new", "x"), ("", "a@example.test"), ("new", ""), ("n" * 41, "a@example.test"), ("new", "a@example.test\nBcc: x@example.test")): v.ask("/user/link_account_signup", {"user_name": n, "email": e}); is_(f"nobody new as {n}, {e}", (None, nobody), (v.me(), (people(), linked())))
r = V("robin"); r.trip("rob"); is_("robin links it", (True, "robin"), ("|2|3" in linked(), (lambda x: (x.trip("rob"), x.me())[1])(V()))); k = V("kim"); k.trip("rob"); is_("then it's robin's, not kim's", (False, "|2|3" in linked()), ("|7|3" in linked(), True)); is_("which signs in as robin", "robin", k.me()); k = V("kim"); k.ask("/user/settings/security/account_link", {"id": house}); is_("nor can kim unlink it", True, "|2|3" in linked()); is_("a visitor neither", True, (V().ask("/user/settings/security/account_link", {"id": house}), "|2|3" in linked())[1])
is_("from another site", 403, r.ask("/user/settings/security/account_link", {"id": house}, **other_site)[0]); q = V().there(); r2 = V("robin"); r2.back("max", q); is_("nobody can have robin link theirs", False, "|2|3" in linked().replace(next((l for l in linked().split("\n") if "|2|3" in l), "-"), "", 1))
# what was brought here from a service is only theirs who come from that very one: not from another of its kind
rows_ = db("SELECT DISTINCT repo_id FROM issue ORDER BY 1 LIMIT 2").split("\n"); there, evil = rows_; own = source(**{**S.TEA, "name": "gitea"}); num = load("elsewhere").number("max"); keep = db("SELECT id, original_url, original_service_type FROM repository WHERE id IN (%s, %s)" % (there, evil)); first = {n: db(f"SELECT min(id) FROM issue WHERE repo_id = {n}") for n in (there, evil)}; was_by = {n: db(f"SELECT poster_id FROM issue WHERE id = {first[n]}") for n in first}
for n, u in ((there, S.AT + "/max/one"), (evil, "http://evil.test/max/one")): db(f"UPDATE repository SET original_service_type = 3, original_url = '{u}' WHERE id = {n}; UPDATE issue SET poster_id = -1, original_author = 'max', original_author_id = {num} WHERE id = {first[n]}", True)
r = V("robin"); r.trip("max", "gitea"); is_("robin links it", "2", db(f"SELECT user_id FROM external_login_user WHERE login_source_id = {own}")); is_("from there: theirs; from elsewhere: nobody's here", ("2", "-1"), tuple(db(f"SELECT poster_id FROM issue WHERE id = {first[n]}") for n in (there, evil)))
for n in first: db(f"UPDATE repository SET original_service_type = 0, original_url = '' WHERE id = {n}; UPDATE issue SET poster_id = {was_by[n]}, original_author = '', original_author_id = 0 WHERE id = {first[n]}", True)
r.ask("/user/settings/security/account_link", {"id": own}); admin.ask(f"/admin/auths/{own}/delete", {})
v = V(); v.trip("ann"); is_("with kim's password it's kim", "kim", (v.ask("/user/link_account_signin", {"user_name": "kim", "password": w.PASS}), v.me())[1]); v = V(); v.trip("zoe"); v.ask("/user/link_account_signup", {"user_name": "zoe", "email": "zoe@service.test"}); is_("somebody new", ("zoe", "0"), (v.me(), db("SELECT is_admin FROM user WHERE name = 'zoe'")))
for p in ("", " ", "zoe", D1, w.PASS): is_(f"who has no password here can't come with {p!r}", (None, 401), (V().login("zoe", p), api("zoe:" + p, "GET", "user")))
is_("nor by git", False, git_as("zoe", "x")); v = V(); is_("nor get one by mail", ("", ""), (v.ask("/user/forgot_password", {"email": "zoe@service.test"}) and db("SELECT passwd FROM user WHERE name = 'zoe'"), db("SELECT id FROM forgejo_auth_token WHERE uid = (SELECT id FROM user WHERE name = 'zoe') AND purpose <> 'long_term_authorization'")))
z = db("SELECT id FROM user WHERE name = 'zoe'"); db(f"UPDATE user SET prohibit_login = 1 WHERE id IN ({z}, 2)", True)
for who, name in (("zoe", "zoe"), ("rob", "robin")): v = V(); v.trip(who); is_(f"{name} is shut out", None, v.me())
v = V(); v.trip("silent"); v.ask("/user/link_account_signin", {"user_name": "robin", "password": w.PASS}); is_("nor by linking", (None, 1), (v.me(), linked().count("|2|"))); db(f"UPDATE user SET prohibit_login = 0 WHERE id IN ({z}, 2)", True)
a = V(); a.trip("silent"); a.ask("/user/link_account_signin", {"user_name": "alice", "password": D1}); is_("a second factor is asked when linking", (None, False), (a.me(), f"|{alice}|" in linked())); a.ask("/user/two_factor", {"passcode": "000000"}); is_("a wrong one links nothing", (None, False), (a.me(), f"|{alice}|" in linked()))
time.sleep(max(0, 30.5 - time.time() % 30)); a.ask("/user/two_factor", {"passcode": auth.code(phone.secret, int(time.time()) // 30)}); is_("the right one does", ("alice", True), (a.me(), f"|{alice}|" in linked())); v = V(); is_("and is asked each time", ("/user/two_factor", None), (v.trip("silent")[1], v.me()))
edit(house, **S.OPEN, is_active=""); is_("a service switched off", (404, 404), (V().ask("/user/oauth2/house")[0], V().ask("/user/oauth2/house/callback?code=zoe&state=x")[0])); edit(house, **S.OPEN); is_("no such service", {404}, {V().ask("/user/oauth2/" + n)[0] for n in ("nothing", "directory", "..%2fx", "house%00", "x" * 3000)} - {400, 414})
v = [V() for _ in range(6)]; [x.trip("max") for x in v]; many(6, lambda i: v[i].ask("/user/link_account_signup", {"user_name": f"max{i % 2}", "email": f"max{i}@service.test"})[0]); is_("six at once make one", "1", db("SELECT count(*) FROM user WHERE name LIKE 'max%'"))

# closed, by itself, and pictures
begin(INI.replace("[service]\n", "[service]\nALLOW_ONLY_INTERNAL_REGISTRATION = true\n")); admin = V("drew"); source(**S.OPEN); was = people(); v = V(); v.trip("zoe"); is_("nobody new from outside", (403, None, was), (v.ask("/user/link_account_signup", {"user_name": "zoe", "email": "zoe@service.test"})[0], v.me(), people()))
begin(INI.replace("[service]\n", "[service]\nDISABLE_REGISTRATION = true\n") + "[oauth2_client]\nENABLE_AUTO_REGISTRATION = false\n"); admin = V("drew"); source(**S.OPEN); was = people(); v = V(); v.trip("zoe"); is_("nobody new when it's closed", (403, None, was), (v.ask("/user/link_account_signup", {"user_name": "zoe", "email": "zoe@service.test"})[0], v.me(), people()))
begin(INI + "[oauth2_client]\nENABLE_AUTO_REGISTRATION = true\nACCOUNT_LINKING = auto\nUSERNAME = nickname\n"); admin = V("drew"); source(**S.OPEN)
v = V(); is_("an address the service doesn't vouch for opens nobody's account", ((303, "/user/link_account"), None, ""), (v.trip("claims")[:2], v.me(), linked())); v.ask("/user/link_account_signup", {"user_name": "robin", "email": "x@service.test"}); is_("nor does a name typed there", (None, ""), (v.me(), linked()))
for who, what in (("namesake", "a name with another address isn't enough"), ("unsaid", "an address the service says nothing of opens nothing")): v = V(); is_(what, ((303, "/user/link_account"), None, ""), (v.trip(who)[:2], v.me(), linked()))
source(**S.HUB); v = V(); v.trip("shown", "github"); is_("nor does the address GitHub's profile shows: the primary one counts", ("shown", "shown@service.test", "0"), (v.me(), db("SELECT email FROM user WHERE name = 'shown'"), db("SELECT count(*) FROM external_login_user WHERE user_id = (SELECT id FROM user WHERE name = 'kim')")))
confirmed = lambda n: db(f"UPDATE email_address SET is_activated = {n} WHERE lower_email = 'kim@example.test'", True)
confirmed(0); v = V(); is_("an address not confirmed here opens nothing", ((303, "/user/link_account"), None, ""), (v.trip("kimmy")[:2], v.me(), linked())); confirmed(1)
v = V(); v.trip("kimmy"); is_("one it does, as app.ini wants", "kim", v.me())
begin(INI + "[oauth2_client]\nENABLE_AUTO_REGISTRATION = true\nUPDATE_AVATAR = true\nUSERNAME = nickname\n"); admin = V("drew"); source(**S.OPEN)
v = V(); v.trip("max"); is_("by itself", "max", v.me()); was = (people(), linked())
for who in ("odd", "rob", "kimmy", "silent"): v = V(); is_(f"{who} is asked, not taken in", ("/user/link_account", None), (v.trip(who)[1], v.me())) if who != "kimmy" or db("SELECT count(*) FROM email_address WHERE email = 'kim@example.test'") != "0" else None
is_("no account came of it", was, (people(), linked())); picture = lambda n: db(f"SELECT use_custom_avatar, avatar FROM user WHERE name = 'p-{n}'")
for n in ("pic", "inside", "name", "away", "file", "text", "big"): v = V(); v.trip("p-" + n); is_(f"p-{n} comes in", "p-" + n, v.me())
is_("the service's own picture is taken", True, picture("pic")[:2] == "1|"); own = picture("pic")
for n in ("inside", "name", "away", "file", "text", "big"): is_(f"nothing is fetched for p-{n}", (True, False), (picture(n)[:2] in ("0|", "|", ""), picture(n) == own))
v = [V() for _ in range(6)]; q = [x.there() for x in v]; many(6, lambda i: v[i].back("new", q[i])[0]); is_("six browsers of one person at once make one", ("1", ["new"] * 6), (db("SELECT count(*) FROM user WHERE name LIKE 'new%'"), [x.me() for x in v]))
# the task that brings everybody over opens again only what it closed itself
begin(); admin = V("drew"); d = source(**S.BIND); active = lambda: [db(f"SELECT is_active FROM user WHERE name = '{n}'") for n in ("alice", "little")]
def sync(): admin.ask("/admin", {"op": "sync_external_users"}); time.sleep(3)
sync(); is_("everybody is brought over", ["1", "1"], active())
is_("an administrator switches alice off", 200, api("all", "PATCH", "admin/users/alice", {"active": False})); sync(); is_("the task leaves her off", (["0", "1"], None), (active(), V().login("alice", D1)))
edit(d, **{**S.BIND, "filter": "(&(objectClass=person)(uid=%s)(!(uid=little)))"}); sync(); is_("who isn't there any more is closed", ["0", "0"], active())
edit(d, **S.BIND); sync(); is_("and opened when back, she isn't", ["0", "1"], active())
edit(d, **{**S.BIND, "filter": "(&(objectClass=person)(uid=%s)(!(uid=little)))"}); sync(); is_("closed by the task once more", ["0", "0"], active())
is_("an administrator switches off what is closed already", 200, api("all", "PATCH", "admin/users/little", {"active": False})); edit(d, **S.BIND); sync(); is_("which the task leaves off too", ["0", "0"], active())
done()
