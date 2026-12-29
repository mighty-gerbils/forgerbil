#!/usr/bin/env python3
"""pushed-refusals.py [modules | image]: repositories made by pushing to them, and who the proxy in front names: who may, where, with which token, and that
nothing is made when it isn't allowed, nor by asking only; that the header counts from the proxy's address only, and for what it is switched on.
Alone: it starts the port (3018)."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
started = start
def start(ini=""): started(ini); time.sleep(1.5)     # until git's hook has been tried nobody makes one
ON = "[repository]\nENABLE_PUSH_CREATE_USER = true\nENABLE_PUSH_CREATE_ORG = true\n"; there = lambda n: db(f"SELECT is_private FROM repository WHERE owner_name || '/' || lower_name = '{n}'")
subprocess.run(["sh", "-c", "git init -q -b main p && cd p && echo x > README.md && git add . && git -c user.name=x -c user.email=x@example.test commit -qm first && git tag v1"], cwd=work.name, check=True)
def push(name, user="robin", secret=None, *refs): return git("-C", "p", "push", "-q", url(name, user, secret), *(refs or ("main",)))
start(); is_("switched off", (False, ""), (push("robin/new"), there("robin/new")))
start(ON); st = State("repository repo_unit branch action")
for name, user, secret in (("robin/new", None, None), ("robin/new", "robin", "wrong"), ("drew/new", "robin", None), ("guild/new", "kim", None), ("nobody/new", "drew", None), ("robin/new", "x", TOKENS["read-repo"]), ("drew/new", "x", TOKENS["one-write"]), ("drew/new", "x", TOKENS["misc"]), ("robin/new.wiki", "robin", None), ("robin/new.git", "robin", None),
                           ("robin/..", "robin", None), ("robin/a b", "robin", None)): is_(f"{user} {name}", False, push(name, user, secret))
is_("a look makes nothing", [False, False], [git("clone", "-q", url("robin/look", "robin"), "l"), git("ls-remote", url("robin/look", "robin"))])
r = urllib.request.Request(f"{B}/robin/look/info/refs?service=git-receive-pack", headers={"Authorization": "Basic " + b64("robin:" + w.PASS)}); is_("nor what comes before the push", 200, urllib.request.urlopen(r).status); st.unchanged("nobody may")
is_("one's own", (True, "1"), (push("robin/new"), there("robin/new"))); is_("what was sent is there", True, "README.md" in page("robin", "/robin/new")[1]); is_("private", 404, page("kim", "/robin/new")[0]); is_("a second push", True, push("robin/new", "robin", None, "main:other", "v1")); is_("its branches", "main other", db("SELECT group_concat(name, ' ') FROM (SELECT name FROM branch WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'new') ORDER BY name) AS x"))
is_("an organisation's", (True, "1"), (push("guild/fresh", "drew"), there("guild/fresh"))); is_("an administrator for another", True, push("robin/given", "drew")); is_("by a token", True, push("drew/byt", "x", TOKENS["all"])); is_("one that is there stays closed", False, push("drew/byt"))
n = many(6, lambda i: push("robin/race", "robin", None, f"main:b{i}")); is_("six at once make one", "1", db("SELECT count(*) FROM repository WHERE lower_name = 'race'")); is_("and at least one gets through", True, any(n))
db("UPDATE user SET max_repo_creation = 0 WHERE id = 2", True); is_("not over the limit", (False, ""), (push("robin/over"), there("robin/over"))); is_("nothing left aside", "", sh("ls -a | grep forgerbil-new"))
start(ON + "DEFAULT_PUSH_CREATE_PRIVATE = false\n"); is_("public when it is said", (True, "0"), (push("robin/open"), there("robin/open")))

# who the proxy names
H = {"X_WEBAUTH_USER": "robin"}; on = "[service]\nENABLE_REVERSE_PROXY_AUTHENTICATION = true\n"
def me(path="/user/settings", **h):          # without a cookie: status, the cookies set
    try: r = openers[None].open(urllib.request.Request(B + path, None, {k.replace("_", "-"): v for k, v in h.items()}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read().decode("utf8", "replace"); m = re.search(r'name="name"[^>]*value="([^"]*)"', t); return r.status, m and m[1]
def ask(path="user", method="GET", body=None, **h):
    try: r = urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/{path}", body, {"Content-Type": "application/json", **{k.replace("_", "-"): v for k, v in h.items()}}, method=method), timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read().decode(); return r.status, json.loads(t).get("login") if r.status == 200 and path == "user" else None
peer = "[security]\nREVERSE_PROXY_TRUSTED_PROXIES = 0.0.0.0/0, ::/0\n"
start(peer); is_("switched off", 303, me(**H)[0]); is_("the API too", 401, ask(**H)[0])
start("[security]\nREVERSE_PROXY_TRUSTED_PROXIES = 203.0.113.0/24\n" + on + "ENABLE_REVERSE_PROXY_AUTHENTICATION_API = true\n"); is_("from another address", [303, 401], [me(**H)[0], ask(**H)[0]]); is_("whatever it says of itself", 303, me(**H, X_Forwarded_For="203.0.113.5", X_Real_IP="203.0.113.5")[0])
start(peer + on); is_("robin", (200, "robin"), me(**H)); is_("in whatever case", 200, me(X_WEBAUTH_USER="ROBIN")[0]); is_("the API needs a setting of its own", 401, ask(**H)[0])
n = db("SELECT count(*) FROM user"); is_("not who isn't here", [303] * 6, [me(X_WEBAUTH_USER=u)[0] for u in ("nobody", "", "guild", " ", "robin'--", "../drew")]); is_("nor by address when that isn't on", 303, me(X_WEBAUTH_EMAIL=db("SELECT email FROM user WHERE id = 2"))[0]); is_("nobody was made", n, db("SELECT count(*) FROM user"))
is_("a session of somebody else ends", (200, "robin"), (lambda r: (r[0], (re.search(r'name="name"[^>]*value="([^"]*)"', r[1]) or [0, 0])[1]))(page("kim", "/user/settings", **H))); is_("git", True, subprocess.run(["git", "-c", "http.extraHeader=X-WEBAUTH-USER: drew", "ls-remote", B + "/drew/byt.git"], env=dict(os.environ, GIT_TERMINAL_PROMPT="0"), capture_output=True).returncode != 0)
db("UPDATE user SET prohibit_login = 1 WHERE id = 2", True); is_("who is shut out stays so", None, me(**H)[1])
start(peer + on + "ENABLE_REVERSE_PROXY_AUTHENTICATION_API = true\nENABLE_REVERSE_PROXY_EMAIL = true\nENABLE_REVERSE_PROXY_FULL_NAME = true\nENABLE_REVERSE_PROXY_AUTO_REGISTRATION = true\n"); is_("the API", (200, "robin"), ask(**H)); is_("a password counts first", (401, None), ask(**H, Authorization="Basic " + b64("drew:wrong")))
is_("another site can't use it", True, ask("repos/robin/talk", "PATCH", b'{"description": "x"}', **H, Origin="https://evil.test")[0] in (401, 403)); is_("by address", (200, "robin"), me(X_WEBAUTH_EMAIL=db("SELECT email FROM user WHERE id = 2")))
is_("somebody new", (200, "fresh"), me(X_WEBAUTH_USER="fresh", X_WEBAUTH_EMAIL="fresh@example.test", X_WEBAUTH_FULLNAME="Fresh One")); is_("as a row", "fresh@example.test|Fresh One|0|1", db("SELECT email, full_name, is_admin, is_active FROM user WHERE lower_name = 'fresh'")); n = db("SELECT count(*) FROM user")
is_("names that can't be", [303] * 5, [me(X_WEBAUTH_USER=u)[0] for u in ("api", "a b", "-x", "x" * 60, "a/b")]); is_("an address that is taken", 303, me(X_WEBAUTH_USER="thief", X_WEBAUTH_EMAIL="FRESH@example.test")[0]); is_("no more people", n, db("SELECT count(*) FROM user"))
many(8, lambda i: me(X_WEBAUTH_USER="crowd")[0]); is_("eight at once are one", "1", db("SELECT count(*) FROM user WHERE lower_name = 'crowd'"))
done()
