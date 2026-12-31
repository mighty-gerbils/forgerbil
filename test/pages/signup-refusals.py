#!/usr/bin/env python3
"""signup-refusals.py [modules | image]: what signing up, the codes in mails and a forgotten password must not do. Alone: it starts the port (3018)
anew for each set of settings. About half a minute."""
import base64, importlib.util, json, os, re, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("sw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "signup-writes.py")); q = importlib.util.module_from_spec(s); s.loader.exec_module(q)
m, w, P = q.m, q.w, q.P; B = w.OURS; ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); mode = (sys.argv[1:] or ["modules"])[0]; bad = count = 0
def is_(name, want, got):
    global bad, count; count += 1
    if want != got: bad += 1; print(f"FAILED {name}: {str(got)[:300]}, not {want}")
def db(sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[B]}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
def start(ini):                              # the port on a fresh copy with these settings
    with tempfile.NamedTemporaryFile("w", dir=w.SCRATCH) as f:
        f.write("\n" + ini); f.flush(); subprocess.run(["tools/serve.sh", mode], cwd=ROOT, env={**os.environ, "FORGERBIL_INI": f.name}, check=True, capture_output=True)
    for _ in range(100):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); return
        except OSError: time.sleep(.2)
    raise SystemExit("FAILED: the port doesn't start")
class Who:                                   # a browser
    def __init__(s): s.jar = urllib.request.HTTPCookieProcessor(); s.o = urllib.request.build_opener(s.jar, w.Stay())
    def ask(s, path, form=None, **h):
        data = form if form is None or isinstance(form, bytes) else urllib.parse.urlencode(form).encode()
        try: r = s.o.open(urllib.request.Request(B + path, data, {**({"Origin": B} if form is not None else {}), **{k.replace("_", "-"): v for k, v in h.items()}}), timeout=30)
        except urllib.error.HTTPError as e: r = e
        return r.status, r.headers.get("Location"), r.read().decode("utf8", "replace")
    def login(s, name, password=P): return s.ask("/user/login", {"user_name": name, "password": password})[0] == 303
    def inside(s): return s.ask("/user/settings/keys")[0] == 200 and "SSH" in s.ask("/user/settings/keys")[2]
    def join(s, name, email=None, password=P, **k): return s.ask("/user/sign_up", {"user_name": name, "email": email or name.lower() + "@example.test", "password": password, "retype": password, **k})
def basic(name, password, path="/api/v1/user"): return Who().ask(path, Authorization="Basic " + base64.b64encode(f"{name}:{password}".encode()).decode())[0]
def count_mails(to, kind=None): time.sleep(.6); return sum(1 for _, a, e, p in q.letters(B) if a.endswith("-- " + to) and (kind is None or kind in e["Subject"]))
def code(kind, to): return q.link(kind, to)(B)
people = lambda: db("SELECT count(*) FROM user"); bad_code = "confirmation code is invalid"
MAIL = open(ROOT + "/test/mail/confirm.ini").read(); URL = urllib.parse.quote
start(MAIL)
# an account whose mail isn't answered gets nowhere, whatever it holds
a = Who(); a.join("Ann"); one = code("activate", "ann@example.test"); is_("it can sign in to wait", True, a.login("Ann"))
for p in ("/", "/drew/sample", "/user/settings", "/user/settings/keys", "/user/settings/applications", "/user/settings/change_password", "/drew/sample/issues/new", "/api/v1/user", "/api/v1/user/repos", "/user/sign_up", "/user/login"):
    r = a.ask(p); is_("waiting: " + p, True, "unconfirmed email address" in r[2] or r[0] in (401, 403) or (r[0] == 303 and p in ("/user/sign_up", "/user/login")))
for p, f in (("/user/settings/keys", {"title": "t", "content": "ssh-ed25519 AAAA", "type": "ssh"}), ("/user/settings/applications/tokens/new", {"name": "t", "resource": "all", "scope": "all"}), ("/user/settings/account", {"old_password": P, "password": "other-Pass-1", "retype": "other-Pass-1"}), ("/user/settings/change_password", {"password": "other-Pass-1", "retype": "other-Pass-1"}), ("/drew/talk/issues/new", {"title": "by one who waits"})): a.ask(p, f)
is_("waiting changes nothing", ["0", "0", "0"], [db("SELECT count(*) FROM access_token WHERE name = 't'"), db("SELECT count(*) FROM issue WHERE name = 'by one who waits'"), db("SELECT count(*) FROM public_key WHERE name = 't'")]); is_("nor the password", True, Who().login("Ann"))
is_("nor by API or git", [401, 401, 401], [basic("Ann", P), basic("Ann", P, "/drew/sample.git/info/refs?service=git-receive-pack"), basic("Ann", P, "/drew/secret.git/info/refs?service=git-upload-pack")])
# codes: each for its own thing, once, for a time
k = Who(); k.login("kim", w.PASS); k.ask("/user/forgot_password", {"email": "kim@example.test"}); reset = code("recover_account", "kim@example.test"); d = Who(); d.login("drew", w.PASS); d.ask("/user/settings/account/email", {"email": "d2@example.test"}); add = code("activate_email", "d2@example.test")
is_("codes of their form", [129] * 3, [len(x) for x in (one, reset, add)]); v = Who()
for n, c in {"of a reset": reset, "of an address": add, "cut": one[:-1], "half": one.split(":")[0], "other half": one.split(":")[0] + ":" + reset.split(":")[1], "none": ":", "words": "a:b", "%": "%", "upper": one.upper(), "long": "0" * 90000}.items(): is_("activation with a code " + n, (True, "0"), (v.ask("/user/activate", {"code": c, "password": w.PASS if n == "of a reset" else P})[0] in (200, 400, 413), db("SELECT is_active FROM user WHERE lower_name = 'ann'")))
for n, c in {"of an activation": one, "of an address": add, "cut": reset[:-1], "other half": reset.split(":")[0] + ":" + one.split(":")[1], "words": "a:b"}.items(): r = v.ask("/user/recover_account", {"code": c, "password": "taken-Pass-1"}); is_("a reset with a code " + n, (200, True), (r[0], bad_code in r[2]))
for c, e in ((add, "drew@example.test"), (add, "robin@example.test"), (add, "D2@example.testx"), (one, "d2@example.test"), (reset, "d2@example.test"), (add, "")): v.ask(f"/user/activate_email?code={URL(c, safe='')}&email={URL(e)}")
is_("an address is confirmed by its own code", "0", db("SELECT is_activated FROM email_address WHERE lower_email = 'd2@example.test'")); v.ask(f"/user/activate_email?code={URL(add, safe='')}&email=d2@example.test"); is_("and then it is", "1", db("SELECT is_activated FROM email_address WHERE lower_email = 'd2@example.test'")); is_("which signs nobody in", False, v.inside())
is_("a wrong password activates nothing", True, "does not match" in v.ask("/user/activate", {"code": one, "password": "wrong-Pass-1"})[2]); is_("nor signs in", False, v.inside())
for _ in range(12): r = v.ask("/user/activate", {"code": one, "password": "wrong-Pass-1"})
is_("nor may it be guessed", 429, r[0])
# a reset: what it ends, and for whom
is_("somebody else's reset", False, "reset" in str(d.ask("/user/recover_account", {"code": reset, "password": "taken-Pass-1"})[1])); is_("still kim's password", True, Who().login("kim", w.PASS))
db("INSERT INTO two_factor (uid, created_unix, updated_unix) VALUES (7, 1, 1)", True); r = v.ask("/user/recover_account", {"code": reset, "password": "taken-Pass-1"}); is_("not past a second factor", (True, False), ("passcode is incorrect" in r[2], v.inside())); db("DELETE FROM two_factor WHERE uid = 7", True)
db("UPDATE user SET prohibit_login = 1 WHERE id = 7", True); x = Who(); x.ask("/user/recover_account", {"code": reset, "password": "fresh-Pass-1"}); is_("who is shut out stays out", (False, False), (x.inside(), k.inside())); db("UPDATE user SET prohibit_login = 0 WHERE id = 7", True)
is_("a reset ends the other sessions", False, k.inside()); is_("the old password too", (False, 401), (Who().login("kim", w.PASS), basic("kim", w.PASS))); is_("its code is used up", True, bad_code in Who().ask("/user/recover_account", {"code": reset, "password": "taken-Pass-1"})[2])
# nobody learns who has an account, nor sends a flood of mails
seen = []
for e in ("robin@example.test", "nobody@example.test"): r = v.ask("/user/forgot_password", {"email": e}); seen.append((r[0], r[2].replace(e, "WHO")))
is_("known or not, the same answer", True, re.sub(r"\d+ms|\d+\.\d+s", "", seen[0][1]) == re.sub(r"\d+ms|\d+\.\d+s", "", seen[1][1])); seen = []
for e in ("robin@example.test", "nobody@example.test"): seen.append(v.ask("/user/forgot_password", {"email": e})[2].count("3 minutes"))
for e in ("ROBIN@example.test", " robin@example.test "): v.ask("/user/forgot_password", {"email": e})
is_("nor by asking again", True, seen[0] == seen[1] > 0); is_("one mail in three minutes", 1, count_mails("robin@example.test")); is_("none to nobody", 0, count_mails("nobody@example.test"))
# forms: other sites, wrong values
n = people()
for p, f in (("/user/sign_up", {"user_name": "Eve", "email": "eve@example.test", "password": P, "retype": P}), ("/user/login", {"user_name": "drew", "password": w.PASS}), ("/user/forgot_password", {"email": "drew@example.test"}), ("/user/activate", {"code": one, "password": P}), ("/user/recover_account", {"code": reset, "password": P})):
    is_("another site's form: " + p, 403, Who().ask(p, f, Sec_Fetch_Site="cross-site")[0]); is_("another origin's: " + p, 403, Who().ask(p, f, Origin="http://evil.test")[0]); is_("a link: " + p, True, Who().ask(p + "?" + urllib.parse.urlencode(f))[0] in (200, 404))
for name in ("a\nb", "a\r\nX: y", "a\0b", "../x", "a/b", "a?b", "a#b", "a%b", "ａ", "a\u202eb", "a b", ".git", "explore", "user", "api", "assets", "attachments", "ADMIN", "x.gpg", "x.rss", "x.atom", "x.png"): Who().join(name, "eve@example.test")
for e in ("e@example.test\r\nBcc: x@example.test", "e@example.test\n", "e@example.test,f@example.test", "<e@example.test>", "Eve <e@example.test>", "-oQ/tmp@example.test", "e@example.test -x", "\"e f\"@example.test", "e@blocked.test", "e@BLOCKED.test", "e@a.spam.test", "e@exa\0mple.test", "e@", "e@-x.test", "drew@EXAMPLE.test", "d2@example.test"): Who().join("Eve", e)
for p in ("", "short", "x" * 5000, "a\0bcdefghijk"): Who().join("Eve", password=p)
Who().ask("/user/sign_up", {"user_name": "Eve", "email": "eve@example.test", "password": P, "retype": P + "x"}); is_("nobody new by any of these", n, people())
Who().join("Eve", is_admin="1", type="1", is_active="1", id="1"); is_("no more rights than asked", "0|0|0", db("SELECT is_admin, is_active, type FROM user WHERE lower_name = 'eve'"))
for t in ("//evil.test", "https://evil.test/", "/\\evil.test", "\\/evil.test", "javascript:alert(1)", "/\t/evil.test", "http:evil.test", "%2f%2fevil.test"):
    x = Who(); x.ask("/user/login?redirect_to=" + URL(t, safe="")); is_("no way to elsewhere: " + t, "/", "/" if (to := x.ask("/user/login", {"user_name": "drew", "password": w.PASS})[1]) == t == "/%2f%2fevil.test" else to)
Who().join("Late"); late, his = code("activate", "late@example.test"), code("recover_account", "robin@example.test"); db("UPDATE forgejo_auth_token SET expiry = 1000", True); r = Who().ask("/user/activate", {"code": late, "password": P}); is_("too late", (True, "0"), (bad_code in r[2], db("SELECT is_active FROM user WHERE lower_name = 'late'")))
r = Who().ask("/user/recover_account", {"code": his, "password": "taken-Pass-1"}); is_("too late to reset", (True, True), (bad_code in r[2], Who().login("robin", w.PASS)))
# who was active once and is shut out by an administrator: no link in an old mail, and no new one, lets them in again
g = Who(); g.join("Gus"); g.login("Gus"); old = code("activate", "gus@example.test"); is_("Gus waits", True, "unconfirmed email address" in g.ask("/")[2]); db("UPDATE email_address SET is_activated = 1 WHERE lower_email = 'gus@example.test'", True); n = count_mails("gus@example.test")
r = Who().ask("/user/activate", {"code": old, "password": P}); is_("shut out: the old link", (True, "0"), (bad_code in r[2], db("SELECT is_active FROM user WHERE lower_name = 'gus'"))); is_("no new one", (404, 404, n), (g.ask("/user/activate")[0], g.ask("/user/activate", {"email": "gus2@example.test"})[0], count_mails("gus@example.test"))); is_("nor is one offered", False, "unconfirmed email address" in g.ask("/")[2])
db("UPDATE email_address SET is_activated = 0 WHERE lower_email = 'gus@example.test'", True); Who().ask("/user/activate", {"code": old, "password": P}); is_("who does wait gets in by it", "1", db("SELECT is_active FROM user WHERE lower_name = 'gus'"))
# nor who never answered the mail, was let in by an administrator and then switched off again
def set_active(name, on): return urllib.request.urlopen(urllib.request.Request(B + "/api/v1/admin/users/" + name, json.dumps({"active": on}).encode(), {"Content-Type": "application/json", "Authorization": "token " + json.load(open(w.SCRATCH + "/tokens.json"))["all"]}, method="PATCH"), timeout=30).status
h = Who(); h.join("Dee"); h.login("Dee"); old = code("activate", "dee@example.test"); is_("Dee waits", 200, h.ask("/user/activate")[0]); is_("let in, then switched off", (200, 200, "0|0"), (set_active("Dee", True), set_active("Dee", False), db("SELECT u.is_active, e.is_activated FROM user u JOIN email_address e ON e.uid = u.id WHERE u.lower_name = 'dee'"))); n = count_mails("dee@example.test")
r = Who().ask("/user/activate", {"code": old, "password": P}); is_("switched off: the old link", (True, "0"), (bad_code in r[2], db("SELECT is_active FROM user WHERE lower_name = 'dee'"))); h.login("Dee"); is_("switched off: no new one", (404, 404, n), (h.ask("/user/activate")[0], h.ask("/user/activate", {"email": "dee2@example.test"})[0], count_mails("dee@example.test")))
# the address that stands for a hidden one is its owner's
n = people(); [Who().join("Hal", e) for e in ("drew@noreply.localhost", "DREW@NoReply.localhost", "nobody@noreply.localhost")]; is_("nobody signs up with another's hidden address", n, people()); Who().join("Hal", "hal@noreply.localhost"); is_("with one's own", str(int(n) + 1), people())
is_("the log has no code, no password", [], [x for x in (P, w.PASS, one.split(":")[1], reset.split(":")[1]) if x in (lambda r: r.stdout + r.stderr)(subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True))])
# another password first
d = Who(); db("UPDATE user SET must_change_password = 1 WHERE id = 1", True); d.login("drew", w.PASS) # signed in afterwards: asking for a new one ends the sessions of before
for p in ("/", "/user/settings", "/user/settings/keys", "/drew/secret"): is_("first the password: " + p, (303, "/user/settings/change_password"), d.ask(p)[:2])
d.ask("/drew/talk/issues/new", {"title": "before the password"}); is_("nothing before it", "0", db("SELECT count(*) FROM issue WHERE name = 'before the password'")); is_("nor by API or git", [True, True], [basic("drew", w.PASS, p) in (401, 403) for p in ("/api/v1/user", "/drew/secret.git/info/refs?service=git-upload-pack")])
token = json.load(open(w.SCRATCH + "/tokens.json"))["all"]; git = "/drew/secret.git/info/refs?service=git-receive-pack"; is_("nor with a token", [401, 403], [basic("drew", token, git), basic("drew", token)])
is_("the same again isn't another", 200, d.ask("/user/settings/change_password", {"password": w.PASS, "retype": w.PASS})[0]); is_("a visitor has none to change", True, Who().ask("/user/settings/change_password", {"password": P, "retype": P})[0] in (303, 404)); is_("another one is", 303, d.ask("/user/settings/change_password", {"password": "drew-New-1", "retype": "drew-New-1"})[0]); is_("then all is open", (True, 200, 200), (d.inside(), basic("drew", token, git), basic("drew", token)))
for c in ("is_active = 0", "prohibit_login = 1"): db(f"UPDATE user SET {c} WHERE id = 1", True); is_("nothing with a token when " + c, [401, 403], [basic("drew", token, git), basic("drew", token)]); is_("nor a session", False, d.inside()); db("UPDATE user SET is_active = 1, prohibit_login = 0 WHERE id = 1", True)
# other settings
start("[service]\nDISABLE_REGISTRATION = true\n"); n = people(); r = Who().join("Eve"); is_("closed", (403, n), (r[0], people())); is_("the page says so", True, "Registration is disabled" in Who().ask("/user/sign_up")[2]); is_("no mail, no reset", 404, Who().ask("/user/forgot_password", {"email": "drew@example.test"})[0])
start("[service]\nALLOW_ONLY_EXTERNAL_REGISTRATION = true\n"); is_("only from elsewhere", 403, Who().join("Eve")[0])
start("[service]\nREGISTER_MANUAL_CONFIRM = true\nEMAIL_DOMAIN_ALLOWLIST = good.test, *.fine.test\n"); n = people()
for e in ("e@example.test", "e@notgood.test", "e@good.test.evil", "e@x.good.test"): Who().join("Eve", e)
is_("only these domains", n, people()); x = Who(); x.join("Eve", "e@good.test"); Who().join("Bea", "b@a.fine.test"); is_("those they are", str(int(n) + 2), people()); is_("an administrator has to let in", ("0", False, 401), (db("SELECT is_active FROM user WHERE lower_name = 'eve'"), x.inside(), basic("Eve", P))); x.login("Eve"); is_("until then nothing", False, x.inside())
start("[service]\nENABLE_INTERNAL_SIGNIN = false\n"); is_("no passwords here", (403, False), ((x := Who()).ask("/user/login", {"user_name": "drew", "password": w.PASS})[0], x.inside()))
start(""); x = Who(); x.join("Eve"); is_("without a mail server one is in at once", ("1", True), (db("SELECT is_active FROM user WHERE lower_name = 'eve'"), x.inside()))
mine = lambda: db("SELECT lower_email FROM email_address WHERE uid = (SELECT id FROM user WHERE lower_name = 'eve') ORDER BY id").split("\n")[1:]
for e in ("drew@noreply.localhost", "Kim@NoReply.localhost"):
    x.ask("/user/settings/account/email", {"email": e}); r = Who().ask("/api/v1/user/emails", json.dumps({"emails": [e]}).encode(), Content_Type="application/json", Authorization="Basic " + base64.b64encode(f"Eve:{P}".encode()).decode()); is_("nobody adds another's hidden address, by page or API: " + e, (422, [""]), (r[0], mine() or [""]))
x.ask("/user/settings/account/email", {"email": "eve@noreply.localhost"}); is_("but one's own", ["eve@noreply.localhost"], mine())
print(f"{count} checks, {bad} failed"); sys.exit(bad > 0)
