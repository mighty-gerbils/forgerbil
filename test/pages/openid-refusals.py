#!/usr/bin/env python3
"""openid-refusals.py [modules | image]: OpenID 2: addresses this server must not ask, answers that aren't to be believed (never asked for, somebody else's, twice, too old,
not signed, from another provider or about another account there), taking over an account or an address, second factors, people shut out, closed registration,
the lists, other sites, two at once, and that it is off unless app.ini says otherwise. Alone: it starts the port (3018). The provider is openids.py."""
import http.cookiejar, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import authenticator as auth, openids as O
A = O.AT; enc = urllib.parse.urlencode; running = []; LOG = work.name + "/asked"; L = "/user/login/openid"; SEC = "/user/settings/security"; HOSTS = "ALLOWED_HOST_LIST = 127.0.0.1\n"; ON = "[service]\nENABLE_CAPTCHA = false\n[openid]\nENABLE_OPENID_SIGNIN = true\n"
def begin(ini):
    for p in running: p.stdin.close()
    running.clear(); start(ini); c = os.environ.get("PORT_CONTAINER", "forgerbil-dev"); pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip(); open(LOG, "w").close()
    p = subprocess.Popen(["podman", "unshare", "nsenter", "-t", pid, "-n", sys.executable, "-I", HERE + "/test/pages/openids.py", LOG], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); is_("the provider is there", "ready", p.stdout.readline().strip()); running.append(p)
atexit.register(lambda: [p.stdin.close() for p in running])
asked = lambda: open(LOG).read().splitlines()
class V:                                     # a browser
    def __init__(self, who=None): self.o = w.signed(B, who) if who else urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()), w.Stay())
    def ask(self, path, form=None, **h):
        try: r = self.o.open(urllib.request.Request(B + path, None if form is None else enc(form).encode(), {**({} if form is None else {"Origin": B}), **h}), timeout=60)
        except urllib.error.HTTPError as e: r = e
        return r.status, r.headers.get("Location"), r.read().decode("utf8", "replace")
    def me(self): m = re.search(r'<input[^>]*name="name"[^>]*>', self.ask("/user/settings")[2]); m = m and re.search(r'value="([^"]*)"', m[0]); return m[1] if m else None
    def there(self, address, at=L): st, to, self.body = self.ask(at, {"openid": address}); self.to = to or ""; self.q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(self.to).query)); return self.q.get("openid.return_to")
    def back(self, return_to, fields, more=""): u = urllib.parse.urlsplit(return_to or B + L); return self.ask(u.path + "?" + (u.query + "&" if u.query else "") + enc(fields) + more)
    def trip(self, address, claimed=None, identity=None, at=L, **k): r = self.there(address, at); return self.back(r, O.answer(r or "", claimed or address, identity, **k))
ids = lambda: db("SELECT uid, uri FROM user_open_id ORDER BY id"); people = lambda: db("SELECT id, name, email FROM user ORDER BY id")
def give(uid, address): db(f"INSERT INTO user_open_id (uid, uri, show) VALUES ({uid}, '{address}', FALSE)", True)
id_of = lambda name: db(f"SELECT id FROM user WHERE name = '{name}'")

# off unless app.ini says so
begin("[service]\nENABLE_CAPTCHA = false\n"); give(2, A + "/html/robin")
is_("off", {403}, {V().ask(p, f)[0] for p in (L, "/user/openid/connect", "/user/openid/register") for f in (None, {"openid": A + "/html/robin", "user_name": "x", "password": "x"})}); is_("nor in the settings", {403}, {V("robin").ask(SEC + "/openid" + x, {"openid": A + "/html/robin", "id": "1"})[0] for x in ("", "/delete", "/toggle_visibility")})
is_("no button", False, "login/openid" in V().ask("/user/login")[2] + V().ask("/user/sign_up")[2] + V("robin").ask(SEC)[2]); v = V(); v.back(None, O.answer(B + L, A + "/html/robin")); is_("no way in", None, v.me()); is_("nobody was asked", [], asked())

# whom this server asks: nobody inside unless app.ini says so
begin(ON)
for a in (A + "/html/x", "127.0.0.1:18092/html/x", "http://localhost:18092/html/x", "http://[::1]:18092/", "http://[::ffff:127.0.0.1]:18092/html/x", "http://0.0.0.0:18092/html/x", "http://2130706433:18092/html/x", "http://127.1:18092/html/x", "http://169.254.169.254/latest/meta-data/", "http://10.0.0.1/", "file:///etc/passwd", "gopher://127.0.0.1:18092/x", "http://a:b@127.0.0.1:18092/html/x", "http://127.0.0.1:18092\\@example.com/", "http://127.0.0.1:18092/html/x\r\nX: y", "=x", "xri://x", "http://", "http://" + "a" * 300):
    v = V(); is_(f"not asked: {a[:60]!r}", (None, 200, True), (v.there(a), v.ask(L, {"openid": a})[0], "refused" not in v.body))
is_("nothing came to the servers inside", [], asked()); r = V("robin"); r.there(A + "/html/x", SEC + "/openid"); is_("nor by the settings", [], asked())

begin(ON + HOSTS)
for k in ("nothing", "body", "away", "awayxrds", "loop", "script", "bomb", "deep", "big"): t = time.time(); v = V(); is_(f"no provider at {k}", (None, True), (v.there(f"{A}/{k}/x"), time.time() - t < 25))
is_("127.0.0.2 was never asked", [], [l for l in asked() if "127.0.0.2" in l]); is_("a loop ends", True, len([l for l in asked() if "/loop/" in l]) <= 24); is_("the server lives", 200, V().ask("/user/login")[0])

# answers that aren't to be believed
R = A + "/html/robin"; give(2, R); give(2, A + "/own/robin"); before = (ids(), people())
v = V(); v.trip(R); is_("robin comes in", "robin", v.me())
def out(name, v): is_("not in: " + name, (None, before), (v.me(), (ids(), people()))); is_("nothing is remembered: " + name, L, v.ask("/user/openid/connect")[1])
n = len(asked()); v = V(); v.back(None, O.answer(B + L, R)); out("never sent there", v); v.back(None, O.answer(B + L + "?s=x", R), "&s=x"); out("with a state made up", v)
o_ = V(); q = V().there(R); o_.there(R); o_.back(q, O.answer(q, R)); out("somebody else's answer", o_); v = V(); q = v.there(R); v.there(R); v.back(q, O.answer(q, R)); out("the one before", v)
v = V(); q = v.there(R); a = O.answer(q, R); v.back(q, a); is_("once", "robin", v.me()); v.ask("/user/logout", {}); v.back(q, a); out("the same again", v); v = V(); q = v.there(R); v.back(q, {**a, "openid.return_to": q}); out("its number again, sent to another", v)
r = V("robin"); q = r.there(A + "/html/further", SEC + "/openid"); is_("robin is sent to the provider", True, SEC + "?" in (q or "")); v = V(); v.there(R); v.back(q, O.answer(q, R)); out("an answer for the settings", v); v.back(q.replace(SEC, L), O.answer(q.replace(SEC, L), R)); out("the settings' number for signing in", v); r.back(q.replace(SEC, L), O.answer(q.replace(SEC, L), R)); is_("nor by robin", before, (ids(), people()))
for name, k in (("another seal", {"sig": "x"}), ("no seal", {"sig": ""}), ("another return_to", {"return_to": "http://evil.test/"}), ("canceled", {"mode": "cancel"}), ("an error", {"mode": "error"}), ("another version", {"ns": "http://openid.net/signon/1.1"}), ("another provider", {"op_endpoint": A + "/yes"}), ("one inside", {"op_endpoint": O.OTHER + "/op"}), ("changed afterwards", {"claimed_id": A + "/html/drew"}),
                ("too old", {"before": {"response_nonce": O.now(4000) + "x"}}), ("from the future", {"before": {"response_nonce": O.now(-4000) + "x"}}), ("no number", {"before": {"response_nonce": "x"}}), ("a provider's own address", {"before": {"claimed_id": A + "/", "identity": A + "/"}}), ("nobody's", {"before": {"claimed_id": "", "identity": ""}}), ("whoever", {"before": {"claimed_id": O.V2 + "/identifier_select", "identity": O.V2 + "/identifier_select"}})): v = V(); v.trip(R, **k); out(name, v)
for s in O.SIGNED[1:7]: v = V(); v.trip(R, signed=[x for x in O.SIGNED if x != s]); out(f"{s} isn't signed", v)
v = V(); q = v.there(R); v.back(q, O.answer(q, A + "/html/zoe"), "&openid.claimed_id=" + urllib.parse.quote(R, "")); out("two addresses in one answer", v)
v = V(); v.trip(A + "/own/robin", A + "/own/robin", A + "/html/evil"); out("robin's own page, by another account of the same provider", v); v = V(); v.trip(A + "/own/robin", A + "/own/robin", R); is_("by robin's", "robin", v.me())
v = V(); q = v.there(A + "/lead/x"); v.back(q, O.answer(q, A + "/lead/x", before={"op_endpoint": A + "/yes307"})); out("a provider that has another say yes", v); is_("it wasn't asked", [], [l for l in asked() if l.endswith(" /yes")]); is_("127.0.0.2 neither", [], [l for l in asked() if "127.0.0.2" in l])
v = V(); q = v.there(R); v.back(q, {**O.answer(q, R), "openid.x": "\x00"}); out("a NUL", v)

# an address nobody has: names and e-mail addresses give nobody an account
v = V(); mail = db("SELECT email FROM user WHERE id = 1"); v.trip(A + "/html/evil", nick="", email=mail); b = v.ask("/user/openid/connect")[2]; is_("who has this address isn't told", False, 'value="drew"' in b); out_ = V(); out_.trip(A + "/html/evil", nick="drew", email=mail); is_("drew's name isn't drew", None, out_.me())
is_("nor without the password", None, (out_.ask("/user/openid/connect", {"user_name": "drew", "password": "wrong", "openid": R}), out_.me())[1])
for n, e in (("drew", "a@example.test"), ("guild", "a@example.test"), ("admin", "a@example.test"), ("new", mail), ("../x", "a@example.test"), ("new", "x"), ("", "a@example.test"), ("new", ""), ("n" * 41, "a@example.test"), ("new", "a@example.test\nBcc: x@example.test")): out_.ask("/user/openid/register", {"user_name": n, "email": e}); is_(f"nobody new as {n}, {e}", (None, before), (out_.me(), (ids(), people())))
is_("from another site", {403}, {out_.ask(p, {"user_name": "new", "email": "new@example.test", "password": "x", "openid": R}, **other_site)[0] for p in ("/user/openid/register", "/user/openid/connect", L)}); v = V(); v.trip(A + "/html/<b>x"); is_("nothing is written into the page", False, "<b>x" in v.body + v.ask("/user/openid/register")[2])
u = V(); u.trip(A + "/html/new"); u.ask("/user/openid/register", {"user_name": "new", "email": "new@example.test", "openid": R, "password": "short"}); is_("the address is the one shown, not the form's", ("new", True, False), (u.me(), f"|{A}/html/new" in ids(), db(f"SELECT uid FROM user_open_id WHERE uri = '{R}'") != "2")); is_("nobody knows its password", None, (lambda x: (x.ask("/user/login", {"user_name": "new", "password": "short"}), x.me())[1])(V()))
u = [V() for _ in range(6)]; [x.trip(A + "/html/six") for x in u]; many(6, lambda i: u[i].ask("/user/openid/register", {"user_name": f"six{i}", "email": f"six{i}@example.test"})[0]); is_("six at once make one", ("1", "1"), (db("SELECT count(*) FROM user WHERE name LIKE 'six%'"), db(f"SELECT count(*) FROM user_open_id WHERE uri = '{A}/html/six'")))
u = V(); u.trip(A + "/html/late"); r = V("robin"); r.trip(A + "/html/late", at=SEC + "/openid"); u.ask("/user/openid/connect", {"user_name": "kim", "password": w.PASS}); is_("robin was faster", ("2", None), (db(f"SELECT uid FROM user_open_id WHERE uri = '{A}/html/late'"), u.me()))

# shut out, waiting, a new password, a second factor
db("UPDATE user SET prohibit_login = 1 WHERE id = 2", True); v = V(); v.trip(R); is_("shut out", None, v.me()); v = V(); v.trip(A + "/html/free"); v.ask("/user/openid/connect", {"user_name": "robin", "password": w.PASS}); is_("nor by linking", (None, "0"), (v.me(), db(f"SELECT count(*) FROM user_open_id WHERE uri = '{A}/html/free'"))); db("UPDATE user SET prohibit_login = 0, is_active = 0 WHERE id = 2", True)
v = V(); v.trip(R); is_("not active yet", None, v.me()); db("UPDATE user SET is_active = 1, must_change_password = 1 WHERE id = 2", True); v = V(); v.trip(R); is_("a new password first", "/user/settings/change_password", v.ask("/user/settings")[1]); db("UPDATE user SET must_change_password = 0 WHERE id = 2", True)
k = V("kim"); K = id_of("kim"); give(K, A + "/html/kim"); T = SEC + "/two_factor"; phone = auth.Phone(re.search(r"\b[A-Z2-7]{64}\b", k.ask(T + "/enroll")[2])[0]); k.ask(T + "/enroll", {"passcode": auth.code(phone.secret, int(time.time()) // 30)}); is_("kim has a second factor", "1", db(f"SELECT count(*) FROM two_factor WHERE uid = {K}"))
v = V(); is_("an address isn't enough", ("/user/two_factor", None), (v.trip(A + "/html/kim")[1], v.me())); v.ask("/user/two_factor", {"passcode": "000000"}); is_("nor with a wrong code", None, v.me())
x = V(); x.trip(A + "/html/kim2"); x.ask("/user/openid/connect", {"user_name": "kim", "password": w.PASS}); has = lambda: f"{A}/html/kim2" in ids(); is_("nor for linking", (None, False), (x.me(), has())); time.sleep(max(0, 30.5 - time.time() % 30)); x.ask("/user/two_factor", {"passcode": auth.code(phone.secret, int(time.time()) // 30)}); is_("with the right one", ("kim", True), (x.me(), has()))

# the settings: one's own only
was = ids(); num = db(f"SELECT id FROM user_open_id WHERE uri = '{A}/html/kim'"); r = V("robin")
for x in ("delete", "toggle_visibility"):
    for i in (num, "0", "-1", "x", "9" * 30): r.ask(f"{SEC}/openid/{x}", {"id": i})
    is_(f"from another site: {x}", 403, k.ask(f"{SEC}/openid/{x}", {"id": num}, **other_site)[0]); is_(f"a visitor: {x}", False, V().ask(f"{SEC}/openid/{x}", {"id": num})[0] == 200); is_(f"by a link: {x}", 404, k.ask(f"{SEC}/openid/{x}?id={num}")[0])
is_("kim's stay", (was, "0"), (ids(), db(f"SELECT show FROM user_open_id WHERE id = {num}"))); r.trip(A + "/html/kim", at=SEC + "/openid"); is_("kim's isn't robin's", was, ids()); is_("from another site: a new one", 403, r.ask(SEC + "/openid", {"openid": A + "/html/evil"}, **other_site)[0])
e = V("drew"); q = e.there(A + "/html/evil", SEC + "/openid"); r.back(q, O.answer(q, A + "/html/evil")); is_("nobody can have robin take theirs", was, ids()); r.there(A + "/html/mine", SEC + "/openid"); r.back(q, O.answer(q, A + "/html/evil")); is_("nor when robin asks for one", was, ids())
is_("hidden until shown", False, "/html/kim" in V().ask("/kim")[2]); k.ask(SEC + "/openid/toggle_visibility", {"id": num}); is_("then shown", True, "/html/kim" in V().ask("/kim")[2]); db(f"UPDATE user SET visibility = 2 WHERE id = {K}", True); is_("but not of a private person", 404, V().ask("/kim")[0])

# the lists, closed registration
begin(ON + HOSTS + "WHITELISTED_URIS = 127.0.0.1:18092/html/r.*\n"); give(2, R); give(2, A + "/xrds/robin"); v = V(); is_("not on the list", (None, True), (v.there(A + "/xrds/robin"), "whitelist" in v.body)); v = V(); v.trip(R, A + "/xrds/robin"); is_("nor by another way", None, v.me()); v = V(); v.trip(R); is_("on it", "robin", v.me())
begin(ON + HOSTS + "BLACKLISTED_URIS = html/bad /xrds/\n"); give(2, A + "/xrds/robin"); v = V(); is_("on the other list", (None, True), (v.there(A + "/html/bad"), "blacklist" in v.body)); v = V(); v.trip(R, A + "/xrds/robin"); is_("nor by another way", None, v.me())
begin(ON + HOSTS + "BLACKLISTED_URIS = html/(bad\n"); is_("a list that can't be read lets nobody in", None, V().there(R))
for more, what in (("ENABLE_OPENID_SIGNUP = false\n", "no accounts by OpenID"), ("[service]\nALLOW_ONLY_INTERNAL_REGISTRATION = true\n", "only from inside"), ("[service]\nDISABLE_REGISTRATION = true\n", "closed")):
    begin(ON + HOSTS + more); was = people(); v = V(); is_(what, "/user/openid/connect", v.trip(A + "/html/new")[1]); is_("nobody new: " + what, (403, was), (v.ask("/user/openid/register", {"user_name": "new", "email": "new@example.test"})[0], people()))
begin((ON + HOSTS).replace("ENABLE_CAPTCHA = false", "ENABLE_CAPTCHA = true")); was = people(); v = V(); v.trip(A + "/html/new"); v.ask("/user/openid/register", {"user_name": "new", "email": "new@example.test"}); is_("without the captcha", was, people())
begin(ON + HOSTS + "[service]\nREQUIRE_SIGNIN_VIEW = true\n"); is_("who has to sign in can do it so", 200, V().ask(L)[0])
done()
