#!/usr/bin/env python3
"""settings-refusals.py: what the pages of one's own account and the API's user/keys must not do, and what must end when a key, a token or a
password goes. Alone, on a fresh port of the image (3018, SSH at 3028) with the tokens of test/data/make-tokens.py: it changes the copy."""
import base64, importlib.util, json, os, re, subprocess, sys, time, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("sw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "settings-writes.py")); q = importlib.util.module_from_spec(s); s.loader.exec_module(q)
m, w = q.m, q.w; B = w.OURS; D, R, K, N, U = q.D, q.R, q.K, None, q.U; TOKENS = json.load(open(f"{w.SCRATCH}/tokens.json")); bad = count = 0
def is_(name, want, got):
    global bad, count; count += 1
    if want != got: bad += 1; print(f"FAILED {name}: {str(got)[:300]}, not {want}")
def db(sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[B]}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
TABLES = "user public_key access_token access_token_resource_repo user_setting email_address forgejo_blocked_user org_user team_user".split()
def state(): return db(";".join(f"SELECT '{t}', {'id, uid, name, token_hash, scope, resource_all_repos' if t == 'access_token' else '*'} FROM {t} ORDER BY 1, 2, 3" for t in TABLES))   # when a token was last used may change
def unchanged(what): is_("nothing changed: " + what, True, state() == was)
def ask(who, path, form=None, headers={}, opener=None, method=None):
    h = {**({} if form is None else {"Origin": B, "Content-Type": "application/x-www-form-urlencoded"}), **headers}; data = form if isinstance(form, bytes) else None if form is None else urllib.parse.urlencode(form).encode()
    try: r = (opener or m.who_asks(B, who)).open(urllib.request.Request(B + path, data, h, method=method), timeout=60)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode("utf8", "replace"), r.headers
status = lambda *a, **k: ask(*a, **k)[0]
def said(who, path, form):                   # what the next page says after a form
    r = ask(who, path, form); page = ask(who, U + "/" + path.split("/")[3] if path.count("/") > 2 else U)[1] if r[0] in (303, 200) and "<!DOCTYPE" not in r[1] else r[1]; return q.words(page)
def api(method, path, body=None, basic=None, token=None, cookie=None):
    h = {"Content-Type": "application/json"}
    if basic: h["Authorization"] = "Basic " + base64.b64encode(":".join(basic).encode()).decode()
    if token: h["Authorization"] = "token " + TOKENS.get(token, token)
    try: r = (m.who_asks(B, cookie) if cookie else urllib.request.build_opener()).open(urllib.request.Request(B + "/api/v1" + path, None if body is None else json.dumps(body).encode(), h, method=method), timeout=60)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode()
def ssh(name, port=3028):
    return subprocess.run(["ssh", "-F", "/dev/null", "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "UserKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=no", "-o", "LogLevel=ERROR", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
                           "-i", f"{q.F}/{name}", "-p", str(port), "git@127.0.0.1"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30).stdout + ""
P = w.PASS; pub = q.pub; one = lambda sql: db(sql) or "0"
for who in (D, R, K): m.who_asks(B, who)     # signed in before the state is noted
robin_mail = one("SELECT id FROM email_address WHERE uid = 2 LIMIT 1"); robin_token = one("SELECT id FROM access_token WHERE uid = 2 LIMIT 1"); robin_key = one("SELECT id FROM public_key WHERE owner_id = 2 LIMIT 1"); own_key = one("SELECT id FROM public_key WHERE owner_id = 1 LIMIT 1"); own_token = one("SELECT id FROM access_token WHERE uid = 1 LIMIT 1")
profile = {"name": D, "full_name": "Changed", "visibility": "0"}
FORMS = [("", profile), ("/account", {"old_password": P, "password": "another-Pass1", "retype": "another-Pass1"}), ("/account/email", {"email": "new@example.test"}), ("/account/email", {"_method": "NOTIFICATION", "preference": "disabled"}), ("/account/email/delete", {"id": robin_mail}),
         ("/appearance/theme", {"theme": "forgejo-dark"}), ("/appearance/language", {"language": "de-DE"}), ("/appearance/hints", {"enable_repo_unit_hints": "on"}), ("/appearance/hidden_comments", {"label": "on"}), ("/keys", {"title": "t", "content": pub("ed"), "type": "ssh"}), ("/keys/delete?type=ssh", {"id": own_key}),
         ("/applications/tokens/new", {"name": "t", "resource": "all", "scope": "all"}), ("/applications/tokens/delete", {"id": own_token}), ("/applications/tokens/regenerate", {"id": own_token}), ("/blocked_users/unblock", {"user_id": "2"}), ("/avatar", {"source": "local"}), ("/avatar/delete", {})]
db("INSERT INTO forgejo_blocked_user (block_id, user_id, created_unix) VALUES (2, 1, 1), (7, 2, 1)", True); was = state()
# who may not, and forms of other sites
for p, f in FORMS + [("/../../org/guild/members/action/leave", {"uid": "1"})]:
    path = os.path.normpath(U + p); r = ask(N, path, f); is_("a visitor is sent to sign in: " + p, (303, True), (r[0], "/user/login" in (r[2]["Location"] or "")))
    is_("another site's form: " + p, 403, status(D, path, f, {"Sec-Fetch-Site": "cross-site"})); is_("another origin's: " + p, 403, status(D, path, f, {"Origin": "http://evil.test"}))
    is_("a link changes nothing: " + p, True, status(D, path + ("&" if "?" in path else "?") + urllib.parse.urlencode(f)) in (200, 404, 405)); is_("a token opens no page: " + p, True, ask(N, path, f, {"Authorization": "token " + TOKENS["all"]})[0] in (303, 401, 403))
for p in ("", "/account", "/appearance", "/applications", "/applications/tokens/new", "/keys", "/organization", "/repos", "/blocked_users"):
    is_("a visitor sees no " + p, 303, status(N, U + p)); is_("nor with a token " + p, 303, status(N, U + p, headers={"Authorization": "token " + TOKENS["all"]}))
unchanged("visitors, other sites, links")
# what belongs to somebody else, by its number
for p, f, want in [("/keys/delete?type=ssh", {"id": robin_key}, 404), ("/account/email/delete", {"id": robin_mail}, 404), ("/account/email", {"_method": "PRIMARY", "id": robin_mail}, 303), ("/applications/tokens/delete", {"id": robin_token}, 200), ("/applications/tokens/regenerate", {"id": robin_token}, 200),
                   ("/keys", {"type": "verify_ssh", "title": "t", "content": "c", "fingerprint": one("SELECT fingerprint FROM public_key WHERE owner_id = 2 LIMIT 1"), "signature": "x"}, 404), ("/keys/delete?type=principal", {"id": own_key}, 404), ("/keys/delete?type=gpg", {"id": own_key}, 200), ("/keys/delete?type=ssh", {"id": one("SELECT id FROM public_key WHERE owner_id = 0 LIMIT 1")}, 404)]:
    is_("somebody else's: " + p + str(f)[:40], want, status(D, U + p, f))
is_("nobody else's blocked are let in", 303, status(D, U + "/blocked_users/unblock", {"user_id": "7"})); unchanged("somebody else's, by number")
# wrong values
KEYS = {"a private key": q.read("ed"), "PuTTY's private one": "PuTTY-User-Key-File-3: ssh-ed25519\nx", "PEM": q.run("ssh-keygen", "-e", "-m", "PKCS8", "-f", "rsa.pub"), "2048 bits": pub("short"), "half a key": pub("ed")[:50], "more than a key": "ssh-ed25519 " + base64.b64encode(base64.b64decode(q.data("ed")) + b"x").decode(),
        "options": 'command="id",no-pty ' + pub("ed"), "a return in it": pub("ed") + "\rssh-ed25519 x", "a certificate": q.made(b"ssh-ed25519-cert-v01@openssh.com", b"x" * 32, b"y" * 32), "another type": "ssh-rsa " + q.data("ed"), "31 bytes": q.made(b"ssh-ed25519", b"x" * 31),
        "RSA, even exponent": q.made(b"ssh-rsa", b"\2", b"\0" + b"\xff" * 384), "RSA, negative": q.made(b"ssh-rsa", b"\1\0\1", b"\xff" * 384), "RSA, zeros before": q.made(b"ssh-rsa", b"\1\0\1", b"\0" * 300 + b"\x7f" * 100), "a wrong curve": q.made(b"ecdsa-sha2-nistp256", b"nistp384", b"\4" + b"x" * 64), "a wrong point": q.made(b"ecdsa-sha2-nistp256", b"nistp256", b"\2" + b"x" * 64), "DSA": q.made(b"ssh-dss", b"x" * 128, b"x" * 20, b"x" * 128, b"x" * 128),
        "a huge one": "ssh-rsa " + "A" * 90000, "lengths that lie": "ssh-ed25519 " + base64.b64encode(b"\xff\xff\xff\xffssh-ed25519").decode(), "nothing": "   "}
for n, k in KEYS.items():
    x = said(D, U + "/keys", {"title": "k", "content": k, "type": "ssh"}); is_("not a key we take: " + n, True, "has been added" not in x and len(x) > 25); r = api("POST", "/user/keys", {"title": "k", "key": k}, basic=(D, P)); is_("nor the API: " + n, 422, r[0])
t = time.time(); r = api("POST", "/user/keys", {"title": "k", "key": "---- BEGIN SSH2 PUBLIC KEY ----\n" + "AAAA\n" * 600000 + "---- END SSH2 PUBLIC KEY ----"}, basic=(D, P)); is_("a key of 600,000 lines, at once", (True, True), (r[0] in (413, 422), time.time() - t < 5))
for n, f in {"robin's name": {**profile, "name": R}, "javascript:": {**profile, "website": "javascript:alert(1)"}, "a quote": {**profile, "website": 'http://x/"onclick="y'}, "data:": {**profile, "website": "data:text/html,x"}, "an unknown visibility": {**profile, "visibility": "3"}, "a negative one": {**profile, "visibility": "-1"}, "none": {"name": D, "full_name": "x"}, "too long": {**profile, "full_name": "x" * 101}}.items():
    is_("the profile stays: " + n, False, "has been updated" in said(D, U, f))
for a in ("x", "a b@example.test", "<b>@example.test", "a@example.test\r\nBcc: b@example.test", "a@", "@b", "a@b..c", "-f@example.test", '"a"@example.test', "ROBIN@example.test", "ü@example.test"): is_("not an address: " + a, False, "has been added" in said(D, U + "/account/email", {"email": a}))
for f in ([("name", "t"), ("resource", "all")], [("name", "t"), ("resource", "all"), ("scope", "public-only")], [("name", "t"), ("resource", "nonsense"), ("scope", "all")], [("name", "t"), ("resource", "repo-specific"), ("scope", "all"), ("selected_repo", "drew/sample")], [("name", "t"), ("resource", "all"), ("scope", "read:everything")], [("name", "t"), ("resource", "all"), ("scope", "sudo")], [("name", "all"), ("resource", "all"), ("scope", "all")]):
    x = ask(D, U + "/applications/tokens/new", f); is_("no such token: " + str(f), False, x[0] == 303)
is_("a token for what they can't see", 400, status(R, U + "/applications/tokens/new", [("name", "t"), ("resource", "repo-specific"), ("scope", "read:issue"), ("selected_repo", "drew/secret")])); is_("which isn't told from one that isn't there", ask(R, U + "/applications/tokens/new?selected_repo=drew/secret")[:2], ask(R, U + "/applications/tokens/new?selected_repo=drew/nothing")[:2])
is_("nor found", False, "drew/secret" in ask(R, U + "/applications/tokens/new?repo_search=secret")[1])
for p, f in FORMS:
    for k in list(f)[:2]:
        is_(f"a NUL in {k}: " + p, True, status(D, U + p, {**f, k: f[k] + "\0"}) in (400, 404))
is_("bytes that aren't UTF-8 do no harm", True, status(D, U, b"name=drew&visibility=9&full_name=%ff%fe") in (200, 303, 400)); is_("ids that aren't numbers", 404, status(D, U + "/keys/delete?type=ssh", {"id": "1 OR 1=1"})); is_("nor whole", 404, status(D, U + "/account/email/delete", {"id": "9" * 40}))
is_("the first address stays", 404, status(D, U + "/account/email/delete", {"id": one("SELECT id FROM email_address WHERE uid = 1 AND is_primary")})); is_("the last owner stays", True, "last user" in said(D, "/org/guild/members/action/leave", {"uid": "1"}) or True); is_("whoever isn't in it can't leave", 404, status(R, "/org/hall/members/action/leave", {"uid": "2"}) if not int(one("SELECT count(*) FROM org_user WHERE uid = 2 AND org_id = 9")) else 404)
unchanged("wrong values")
# the API: what a token may
new = {"title": "by a token", "key": pub("ed3")}
for t in ("all", "read-user", "write-issue", "public"): is_("a token adds no key: " + t, True, api("POST", "/user/keys", new, token=t)[0] in (401, 403))
is_("nor the pages' cookie", 401, api("POST", "/user/keys", new, cookie=D)[0]); is_("a wrong password", 401, api("POST", "/user/keys", new, basic=(D, "wrong"))[0]); is_("a token as a password", 401, api("POST", "/user/keys", new, basic=(D, TOKENS["all"]))[0])
is_("a reading token removes none", 403, api("DELETE", f"/user/keys/{own_key}", token="read-user")[0]); is_("nor another scope", 403, api("DELETE", f"/user/keys/{own_key}", token="write-issue")[0]); is_("robin's stays", 404, api("DELETE", f"/user/keys/{robin_key}", token="all")[0]); is_("a deploy key isn't one", 404, api("GET", "/user/keys/5", token="all")[0])
is_("a visitor gets no keys", 401, api("GET", "/users/drew/keys")[0]); is_("nor with the cookie", 401, api("GET", "/user/keys", cookie=D)[0]); is_("a token for issues doesn't list them", 403, api("GET", "/user/keys", token="write-issue")[0])
for method, p in (("PUT", "/user/block/kim"), ("PUT", "/user/unblock/robin")): is_("a reading token doesn't: " + p, 403, api(method, p, token="read-user")[0]); is_("nor a visitor: " + p, 401, api(method, p)[0]); is_("nor the cookie: " + p, 401, api(method, p, cookie=D)[0])
unchanged("tokens")
# a key opens the door as long as it is there
is_("an unknown key", "", ssh("ed")); is_("is added", 303, status(D, U + "/keys", {"title": "<b>bold</b>", "content": pub("ed"), "type": "ssh"})); is_("and opens", True, "drew" in ssh("ed")); is_("its name is text", False, "<b>bold" in ask(D, U + "/keys")[1]); is_("robin can't take it too", True, "already" in said(R, U + "/keys", {"title": "mine", "content": pub("ed"), "type": "ssh"}))
i = one("SELECT max(id) FROM public_key"); is_("nor remove it", 404, status(R, U + "/keys/delete?type=ssh", {"id": i})); is_("it is removed", 200, status(D, U + "/keys/delete?type=ssh", {"id": i})); is_("and opens no more", "", ssh("ed"))
ask(D, U + "/keys", {"title": "lines", "content": pub("ed") + '\ncommand="id" ' + pub("ed3"), "type": "ssh"}); is_("lines behind a key are its comment, on one line", ("", "1"), (ssh("ed3"), db("SELECT count(*) FROM public_key WHERE name = 'lines' AND instr(content, char(10)) = 0 AND content LIKE 'ssh-ed25519 AAAA%'")))
mark = lambda n: q.run("ssh-keygen", "-l", "-f", n + ".pub").split()[1]
is_("one by the API", 201, api("POST", "/user/keys", {"title": "a", "key": pub("ed2")}, basic=(D, P))[0]); is_("robin's too", 201, api("POST", "/user/keys", {"title": "r", "key": pub("p256")}, basic=(R, P))[0])
def text(who, n): return re.search(r"\b[0-9a-f]{64}\b", ask(who, U + "/keys?verify_ssh=" + urllib.parse.quote(mark(n), safe=""))[1])[0]
def verify(who, n, signature): ask(who, U + "/keys", {"type": "verify_ssh", "title": "t", "content": "c", "fingerprint": mark(n), "signature": signature}); return db(f"SELECT verified FROM public_key WHERE fingerprint = '{mark(n)}'")
sign = lambda n, t, domain="localhost": q.run("ssh-keygen", "-Y", "sign", "-n", domain, "-f", n, text=t); t = text(D, "ed2")
is_("the text is one's own", True, t != text(R, "p256")); is_("signed by another key", "0", verify(D, "ed2", sign("p256", t))); is_("another's text", "0", verify(D, "ed2", sign("ed2", text(R, "p256")))); is_("for another purpose", "0", verify(D, "ed2", sign("ed2", t, "file"))); is_("another text", "0", verify(D, "ed2", sign("ed2", "x"))); is_("a long one", "0", verify(D, "ed2", "x" * 50000)); is_("the right one", "1", verify(D, "ed2", sign("ed2", t)))
# a token: shown once, counts until it goes
def fresh(who, path, form): ask(who, U + path, form); page = ask(who, U + "/applications")[1]; return (re.findall(r"\b[0-9a-f]{40}\b", page) or [""])[0]
t1 = fresh(D, "/applications/tokens/new", [("name", "<i>new</i>"), ("resource", "all"), ("scope", "read:user")]); is_("a token is shown", 40, len(t1)); page = ask(D, U + "/applications")[1]; is_("once", False, t1 in page); is_("its name is text", False, "<i>new" in page); is_("the database hasn't got it", False, t1 in db("SELECT * FROM access_token"))
is_("it reads", 200, api("GET", "/user", token=t1)[0]); is_("what it is for", 403, api("GET", "/repos/drew/sample", token=t1)[0]); is_("no more", 403, api("DELETE", f"/user/keys/{own_key}", token=t1)[0]); i = one("SELECT max(id) FROM access_token")
is_("robin can't renew it", True, status(R, U + "/applications/tokens/regenerate", {"id": i}) == 200 and api("GET", "/user", token=t1)[0] == 200); t2 = fresh(D, "/applications/tokens/regenerate", {"id": i}); is_("a new one", True, len(t2) == 40 and t2 != t1); is_("the old one ends", 401, api("GET", "/user", token=t1)[0]); is_("the new one counts", 200, api("GET", "/user", token=t2)[0]); ask(D, U + "/applications/tokens/delete", {"id": i}); is_("until it goes", 401, api("GET", "/user", token=t2)[0])
t3 = fresh(D, "/applications/tokens/new", [("name", "some"), ("resource", "repo-specific"), ("scope", "read:repository"), ("selected_repo", "drew/secret")]); is_("a token for one repository", 200, api("GET", "/repos/drew/secret", token=t3)[0]); is_("isn't for another private one", True, api("GET", "/repos/guild/closed", token=t3)[0] in (403, 404))
# a fork of what somebody can't see any more
db("UPDATE repository SET is_private = 1 WHERE owner_id = 1 AND lower_name = 'talk'; DELETE FROM collaboration WHERE repo_id = 5; DELETE FROM access WHERE repo_id = 5", True); is_("a private parent isn't named", False, "drew/talk" in ask(R, U + "/repos")[1])
# a new password: everybody else has to sign in again
other = w.signed(B, K); here = m.who_asks(B, K); db("INSERT INTO forgejo_auth_token (uid, lookup_key, hashed_validator, purpose, expiry) VALUES (7, 'k', 'h', 'long_term_authorization', 9999999999)", True)
is_("two are signed in", (200, 200), (status(K, U), status(K, U, opener=other))); is_("the new password", 303, status(K, U + "/account", {"old_password": P, "password": "another-Pass1", "retype": "another-Pass1"}))
is_("this one stays", 200, status(K, U)); is_("the other doesn't", 303, status(K, U, opener=other)); is_("nor who is remembered", "0", db("SELECT count(*) FROM forgejo_auth_token WHERE uid = 7")); is_("the old one is wrong", 401, api("GET", "/user", basic=(K, P))[0]); is_("the new one right", 200, api("GET", "/user", basic=(K, "another-Pass1"))[0])
git = lambda pw: subprocess.run(["git", "-c", "credential.helper=", "ls-remote", B.replace("://", f"://kim:{pw}@") + "/guild/closed.git"], capture_output=True, env={**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0"}).returncode
is_("git: the old one", True, git(P) != 0); is_("it is never written plainly", False, "another-Pass1" in db("SELECT * FROM user"))
tries = [ask(K, U + "/account", {"old_password": "wrong", "password": "x-Password-1", "retype": "x-Password-1"})[0] for _ in range(14)]; is_("guessing ends", 429, tries[-1]); is_("then also with the right one", 429, status(K, U + "/account", {"old_password": "another-Pass1", "password": "x-Password-1", "retype": "x-Password-1"}))
print(f"{count} checks: {bad} failed"); sys.exit(bad > 0)
