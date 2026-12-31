#!/usr/bin/env python3
"""admin-refusals.py [modules | image]: administration is only for administrators: every page, form and API address, tokens, other sites; the last administrator
stays; what a deleted or shut out account could do ends; staying signed in ("remember me"). Alone: it starts the port (3018) itself. About a minute."""
import hashlib, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); st = State("user email_address access_token webhook notice repository org_user team_user follow login_source public_key"); A = "/admin"
PAGES = ["", "/", "/self_check", "/system_status", "/users", "/users/new", "/users/1", "/users/2/edit", "/orgs", "/repos", "/repos/unadopted", "/emails", "/notices", "/hooks", "/hooks/1", "/system-hooks/forgejo/new", "/default-hooks/slack/new", "/config", "/config/settings", "/monitor/cron", "/monitor/stats", "/auths", "/nothing", "/%2e%2e/admin", "//users"]
NEW = {"login_type": "0-0", "user_name": "eve", "email": "eve@example.test", "password": "new-Pass-123", "visibility": "0"}; EDIT = {"login_type": "0-0", "user_name": "robin", "email": "robin@example.test", "admin": "on", "active": "on", "visibility": "0", "max_repo_creation": "-1"}
FORMS = [("", {"op": "delete_inactive_accounts"}), ("/users/new", NEW), ("/users/2/edit", EDIT), ("/users/7/delete", {"purge": "true"}), ("/users/1/avatar/delete", {}), ("/emails/activate", {"uid": "7", "email": "kim@example.test", "activate": "0", "primary": "1"}), ("/emails/delete", {"id": "3"}), ("/repos/delete", {"id": "1"}), ("/notices/delete", {"ids[]": "1"}), ("/notices/empty", {}),
         ("/config/test_mail", {"email": "x@example.test"}), ("/system-hooks/forgejo/new", {"payload_url": "http://example.test/", "http_method": "POST", "content_type": "1", "events": "send_everything", "active": "on"}), ("/hooks/delete", {"id": "1"})]
CALLS = [("GET", "users", None), ("POST", "users", {"username": "eve", "email": "eve@example.test", "password": "new-Pass-123"}), ("PATCH", "users/robin", {"admin": True}), ("DELETE", "users/kim", None), ("POST", "users/kim/rename", {"new_username": "kate"}), ("POST", "users/kim/keys", {"title": "k", "key": "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPWEXWWjgQ9Ozr/nv851QnmtBWdK6/mk6g0sD1LdVxtl"}), ("DELETE", "users/drew/keys/1", None),
         ("GET", "users/kim/orgs", None), ("POST", "users/kim/orgs", {"username": "eves"}), ("POST", "users/kim/repos", {"name": "new"}), ("GET", "orgs", None), ("GET", "emails", None), ("GET", "emails/search?q=drew", None), ("GET", "users/drew/emails", None), ("DELETE", "users/drew/emails", {"emails": ["x@example.test"]}), ("GET", "cron", None), ("POST", "cron/delete_inactive_accounts", None), ("GET", "hooks", None),
         ("GET", "users/drew/tokens", None), ("POST", "users/robin/tokens", {"name": "t", "scopes": ["all"]}), ("DELETE", "users/drew/tokens/1", None)]
for who, x in ((None, {303}), ("robin", {403}), ("kim", {403})):
    is_(f"{who} sees no page", x, {page(who, A + p)[0] for p in PAGES}); is_(f"{who} sends no form", x, {page(who, A + p, f)[0] for p, f in FORMS})
tokens = [t for t in TOKENS if t != "all"]
is_("no token but one for all of an administrator", [], [(t, m, p) for t in tokens for m, p, b in CALLS if api(t, m, "admin/" + p, b) not in (401, 403)]); is_("nor a password that isn't an administrator's", {403}, {api(f"robin:{w.PASS}", m, "admin/" + p, b) for m, p, b in CALLS}); is_("nor nobody", {401}, {api(None, m, "admin/" + p, b) for m, p, b in CALLS})
for h in (other_site, {"Sec_Fetch_Site": "cross-site"}): is_("not from another site", {403}, {page("drew", A + p, f, **h)[0] for p, f in FORMS})
for p, f in FORMS: page("drew", A + p + ("?" + urllib.parse.urlencode(f) if f else ""))
st.unchanged("who may not, other sites, forms asked for as pages")
# the last administrator, oneself
last = "There must be at least one admin"
is_("the last one stays one", True, last in page("drew", A + "/users/1/edit", {**EDIT, "user_name": "drew", "email": "drew@example.test", "admin": ""})[1]); is_("by the API", True, api("all", "PATCH", "admin/users/drew", {"admin": False}) in (400, 422)); is_("who can't delete themselves", True, api("all", "DELETE", "admin/users/drew") in (400, 403, 422) and "yourself" in page("drew", page("drew", A + "/users/1/delete", {})[2])[1])
is_("nor shut themselves out", ("1", "0", "1"), (api("all", "PATCH", "admin/users/drew", {"prohibit_login": True, "active": False}), tuple(db("SELECT is_active, prohibit_login, is_admin FROM user WHERE id = 1").split("|")))[1])
is_("organisations aren't accounts here", [303] * 2, [page("drew", A + "/users/8/delete", {})[0], page("drew", A + "/users/8/edit", EDIT)[0]]); is_("nor by the API", True, api("all", "DELETE", "admin/users/guild") in (400, 404, 422)); is_("the guild is there", "guild", db("SELECT name FROM user WHERE id = 8"))
# what isn't a name, a number, an address
for n in ("a/b", "..", "x y", "admin", "-a", "", "é", "a" * 41, "a\nb", "a\0b", "<b>", "a.keys"):
    is_(f"no account {n[:9]!r}", True, api("all", "POST", "admin/users", {"username": n, "email": "eve@example.test", "password": "new-Pass-123"}) in (400, 422)); is_(f"no new name {n[:9]!r}", True, api("all", "POST", "admin/users/kim/rename", {"new_username": n}) in (400, 422))
    page("drew", A + "/users/new", {**NEW, "user_name": n})
for e in ("x", "x@", "-x@example.test", "a@b\nBcc: c@d", "robin@example.test", "ROBIN@example.test", "a\0@example.test"): is_(f"no address {e!r}", True, api("all", "POST", "admin/users", {"username": "eve", "email": e, "password": "new-Pass-123"}) in (400, 422)); page("drew", A + "/users/new", {**NEW, "email": e})
is_("no account came of that", "0", db("SELECT count(*) FROM user WHERE id > 10")); is_("a name that is taken", 422, api("all", "POST", "admin/users/kim/rename", {"new_username": "Robin"})); is_("kim is kim", "kim", db("SELECT name FROM user WHERE id = 7"))
for p in ("/users/0", "/users/x", "/users/-1", "/users/99999999999999999999", "/users/1%27", "/users/1/edit/x"): is_(f"nobody at {p}", True, page("drew", A + p)[0] in (303, 404))
for q in ("'", "%", "_", "\\", "a' OR 1=1 --", "\u202e"): is_(f"a search for {q!r}", {200}, {page("drew", A + p + "?" + urllib.parse.urlencode({"q": q, "sort": q, "page": q, "status_filter[is_admin]": q}))[0] for p in ("/users", "/orgs", "/repos", "/emails")})
is_("nothing of a page's words is a tag", False, "<i>bad" in page("drew", A + "/users?q=%3Ci%3Ebad")[1]); is_("no password is shown", False, any(x in page("drew", A + p)[1] for p in ("/config", "/config/settings", "/users/2", "/users/2/edit") for x in (db("SELECT passwd FROM user WHERE id = 2"), sh("sed -n 's/^SECRET_KEY *= *//p; s/^INTERNAL_TOKEN *= *//p' app.ini 2>/dev/null || true", ".").strip() or "\0")))
# an account that is shut out, deleted: sessions, tokens and git end
is_("kim is in", (200, 200, True), (page("kim", "/user/settings")[0], api("kim-all", "GET", "user"), git("ls-remote", url("drew/sample", "kim"))))
is_("shut out", 200, api("all", "PATCH", "admin/users/kim", {"prohibit_login": True})); is_("a session ends", True, "kim@example.test" not in page("kim", "/user/settings")[1]); is_("tokens and passwords too", (True, True, False), (api("kim-all", "GET", "user") in (401, 403), api(f"kim:{w.PASS}", "GET", "user") in (401, 403), git("ls-remote", url("drew/secret", "kim"))))
is_("let in again", (200, 200), (api("all", "PATCH", "admin/users/kim", {"prohibit_login": False}), api("kim-all", "GET", "user")))
is_("a new password by an administrator", 200, api("all", "PATCH", "admin/users/kim", {"password": "again-Pass-1", "must_change_password": False})); is_("ends the sessions", True, page("kim", "/user/settings")[0] == 303); is_("and the old password", 401, api(f"kim:{w.PASS}", "GET", "user"))
is_("too weak a password", {400, 422}, {api("all", "PATCH", "admin/users/kim", {"password": p}) for p in ("short", "x" * 256)})
is_("no administrator any more", (200, 200, 200, 403), (api("all", "PATCH", "admin/users/robin", {"admin": True}), page("robin", A)[0], api("all", "PATCH", "admin/users/robin", {"admin": False}), page("robin", A)[0]))
is_("who still owns something", 422, api("all", "DELETE", "admin/users/robin")); is_("is still there", "robin", db("SELECT name FROM user WHERE id = 2")); is_("with all of it", 204, api("all", "DELETE", "admin/users/robin?purge=true"))
is_("nothing is left to enter by", ("0",) * 4, tuple(db("SELECT (SELECT count(*) FROM user WHERE id = 2), (SELECT count(*) FROM access_token WHERE uid = 2), (SELECT count(*) FROM access WHERE user_id = 2), (SELECT count(*) FROM repository WHERE owner_id = 2)").split("|")))
is_("robin is nobody", (303, 401, False), (page("robin", "/user/settings")[0], api("robin-all", "GET", "user"), git("ls-remote", url("drew/secret", "robin")))); is_("no folder of theirs", "", sh("ls robin 2>/dev/null").strip())
is_("two at once: one account", 1, many(6, lambda _: api("all", "POST", "admin/users", {"username": "twin", "email": "twin@example.test", "password": "new-Pass-123"})).count(201)); is_("one row", "1", db("SELECT count(*) FROM user WHERE lower_name = 'twin'"))
# staying signed in
start(); import http.cookiejar
def signs(remember=True, who="kim", secret=w.PASS):
    jar = http.cookiejar.CookieJar(); r = None; o = urllib.request.build_opener(w.Stay(), urllib.request.HTTPCookieProcessor(jar)); q = (urllib.request.Request(B + "/user/login", urllib.parse.urlencode({"user_name": who, "password": secret, **({"remember": "on"} if remember else {})}).encode(), {"Origin": B}))
    try: r = o.open(q)
    except urllib.error.HTTPError as e: r = e
    return {c.name: c.value for c in jar}, r.status
def comes(cookies, path="/user/settings", sent=None):
    try: r = urllib.request.build_opener(w.Stay()).open(urllib.request.Request(B + path, sent, {"Origin": B, "Cookie": "; ".join(f"{k}={v}" for k, v in cookies.items())}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, "\n".join(r.headers.get_all("Set-Cookie") or [])
plain_, _ = signs(False); kept, _ = signs(); long = [k for k in kept if k not in plain_]; is_("a cookie more", 1, len(long)); L = long[0]
r = comes({L: kept[L]}); is_("without a session one comes in", 200, r[0]); is_("with a new session, which scripts can't read", True, "HttpOnly" in r[1] and "SameSite" in r[1])
kept, _ = signs(); v = kept[L]; name, _, secret = v.partition("%3A") if "%3A" in v else v.partition(":")
for bad in (name, name + ":", name + ":" + secret[:-1] + ("0" if secret[-1] != "0" else "1"), ":" + secret, "x:y", "", "%", name + "%00:" + secret, "a" * 5000, name + ":" + hashlib.sha256(secret.encode()).hexdigest()): is_(f"no way in with {bad[:12]!r}…", True, comes({L: urllib.parse.quote(bad)})[0] in (303, 400, 431))
kept, _ = signs(); is_("a new password ends it", (200, 303), (api("all", "PATCH", "admin/users/kim", {"password": "other-Pass-1"}), comes({L: kept[L]})[0]))
kept, _ = signs(secret="other-Pass-1"); is_("so does being shut out", (200, True), (api("all", "PATCH", "admin/users/kim", {"prohibit_login": True}), "kim@example.test" not in str(comes({L: kept[L]})))); api("all", "PATCH", "admin/users/kim", {"prohibit_login": False})
kept, _ = signs(secret="other-Pass-1"); db(f"UPDATE forgejo_auth_token SET expiry = 1", True); is_("it ends by itself", 303, comes({L: kept[L]})[0]); is_("a wrong password gives none", False, L in signs(secret="wrong")[0])
kept, _ = signs(secret="other-Pass-1"); comes(kept, "/user/logout", b""); is_("signing out ends it", 303, comes({L: kept[L]})[0])
# another password is asked for: whoever was in is out, only who knows the password may choose the new one
start()
def leads(cookies, path="/user/settings", form=None):
    try: r = urllib.request.build_opener(w.Stay()).open(urllib.request.Request(B + path, None if form is None else urllib.parse.urlencode(form).encode(), {"Origin": B, "Cookie": "; ".join(f"{k}={v}" for k, v in cookies.items())}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.headers.get("Location")
kept, _ = signs(); session = {k: v for k, v in kept.items() if k != L}; out = (303, "/user/login"); change = "/user/settings/change_password"; new = {"password": "taken-Pass-1", "retype": "taken-Pass-1"}; hashed = lambda: db("SELECT passwd FROM user WHERE id = 7"); was = hashed()
is_("kim is in", 200, leads(session)[0]); is_("asked for another password", 200, api("all", "PATCH", "admin/users/kim", {"must_change_password": True}))
is_("the session is over", out, leads(session)); is_("so is remember me", out, leads({L: kept[L]})); is_("neither gets the form", [(303, "/"), (303, "/")], [leads(session, change), leads({L: kept[L]}, change)])
leads(session, change, new); leads({L: kept[L]}, change, new); is_("nor chooses the password", was, hashed())
fresh, status = signs(); is_("the password signs in", 303, status); is_("to the change", (303, change), leads(fresh)); is_("with its form", 200, leads(fresh, change)[0])
is_("who chooses one", 303, leads(fresh, change, {"password": "kim-New-Pass1", "retype": "kim-New-Pass1"})[0]); is_("the old cookies stay dead", [out, out], [leads(session), leads({L: kept[L]})])
# who goes private is no longer offered to git's own server
start(); is_("kim makes a repository with a wiki", (201, 201), (api("kim-all", "POST", "user/repos", {"name": "shown", "auto_init": True}), api("kim-all", "POST", "repos/kim/shown/wiki/new", {"title": "Home", "content_base64": b64("home")})))
marks = ["kim/shown.git/git-daemon-export-ok", "kim/shown.wiki.git/git-daemon-export-ok"]; marked = lambda: sh("ls " + " ".join(marks) + " 2>/dev/null").split()
is_("it is offered", True, marks[0] in marked())
ways = {"the profile": lambda seen: page("kim", "/user/settings", {"name": "kim", "visibility": str(seen)})[0], "the admin's form": lambda seen: page("drew", A + "/users/7/edit", {**EDIT, "user_name": "kim", "email": "kim@example.test", "admin": "", "visibility": str(seen)})[0],
        "the API": lambda seen: api("all", "PATCH", "admin/users/kim", {"visibility": ["public", "limited", "private"][seen]})}
for way, seen_as in ways.items():
    done_ = 200 if way == "the API" else 303
    for seen in (2, 1):
        is_(f"by {way}: hidden {seen}", (done_, []), (seen_as(seen), marked())); is_(f"by {way}: public again", (done_, marks), (seen_as(0), marked()))
# every task that is done by itself, once: none may fail
start("[cron]\nENABLED = true\nRUN_AT_START = false\n"); tasks = [t["name"] for n in (1, 2, 3) for t in json.loads(api("all", "GET", f"admin/cron?limit=50&page={n}", None, False)[1])]; tasks = sorted(set(tasks))
is_("there are tasks", True, len(tasks) > 15 and "check_repo_stats" in tasks)
for t in tasks: is_(f"{t} starts", 204, api("all", "POST", "admin/cron/" + t, {}))
time.sleep(12); is_("no task fails", "", db("SELECT description FROM notice WHERE description LIKE 'Task %'"))
done()
