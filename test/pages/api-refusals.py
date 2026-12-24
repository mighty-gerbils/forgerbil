#!/usr/bin/env python3
"""api-refusals.py: what the port's API (3018) must not do. Needs a fresh server with the tokens in its data (test/data/make-tokens.py,
then tools/serve.sh); it locks an account and changes the copy's database, so nothing else may use that server meanwhile."""
import base64, http.cookiejar, json, os, subprocess, sys, urllib.error, urllib.parse, urllib.request
B = "http://localhost:3018"; S = os.path.expanduser("~/.cache/forgerbil-scratch"); T = json.load(open(S + "/tokens.json")); bad = 0; count = 0
basic = lambda n, p="reference-Pass1": "Basic " + base64.b64encode(f"{n}:{p}".encode()).decode()
def ask(path, who=None, method="GET", **headers):
    h = {k.replace("_", "-"): v for k, v in headers.items()}
    if who: h["Authorization"] = ("token " + T[who]) if who in T else who
    r = urllib.request.Request(B + "/api/v1/" + path, method=method, headers=h, data=b"{}" if method in ("POST", "PATCH", "PUT") else None)
    try: a = urllib.request.urlopen(r, timeout=30)
    except urllib.error.HTTPError as e: a = e
    return a.status, a.read().decode("utf8", "replace"), a.headers
def ok(what, right, seen=""):
    global bad, count; count += 1
    if not right: bad += 1; print("FAILED ", what, str(seen)[:300])
    elif "-v" in sys.argv: print("ok     ", what)
def code(what, wanted, *a, **k):
    s = ask(*a, **k); ok(f"{what}: {wanted}", s[0] == wanted, (s[0], s[1])); return s
def sql(q): subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", S + "/copy/data/forgejo.db", q], check=True)
secret = "repos/drew/secret"; below = ["", "/branches", "/branches/main", "/tags", "/commits", "/git/commits/main", "/contents", "/contents/one.txt", "/raw/one.txt", "/languages", "/labels", "/labels/1", "/milestones", "/issues", "/issues/1", "/issues/comments", "/issues/1/comments", "/issues/1/labels", "/pulls", "/pulls/1", "/pulls/1.diff", "/pulls/1/commits", "/pulls/1/files"]

# who may see a private repository
for who in (None, basic("robin"), "robin-all", "public", "robin-public"):
    for p in below: code(f"private {p or '/'} for {who and who[:12]}", 404, secret + p, who)
for who in ("one-repo", "read-repo", "all", basic("drew")): code(f"drew's private repository with {who[:12]}", 200, secret, who)
for path in ("repos/search", "repos/search?q=secret", "repos/search?uid=1", "users/drew/repos", "repos/search?is_private=true", "repos/search?private=true", "repos/search?priority_owner_id=1"):
    for who in (None, basic("robin"), "public", "robin-public"): s = ask(path, who); ok(f"{path} doesn't name it to {who and who[:12]}", "drew/secret" not in s[1], s[1][:200])
ok("nor its number", all(ask("repositories/2", w)[0] == 404 for w in (basic("robin"), "public", "robin-all")))
ok("a token for public things: the user's own list has no private one", '"private":true' not in ask("user/repos", "public")[1])

# who is asking
for h in ("token " + "0" * 40, "token x", "token " + T["all"][:-1] + "g", "Bearer " + "f" * 40, basic("drew", "wrong"), basic("nobody"), basic("drew", T["all"][:39]), "Basic !!!", "Basic " + base64.b64encode(b"nocolon").decode()): code("not signed in by " + h[:14], 401, "user", h)
code("a wrong token doesn't fall back to a visitor", 401, "repos/drew/sample", "token " + "0" * 40)
s = ask("user", "token " + "0" * 38 + "zz"); ok("a refusal doesn't repeat the token", "000000" not in s[1], s[1])
code("the token as a password", 200, "user", basic("drew", T["all"])); code("the token as a name", 200, "user", basic(T["all"], "x-oauth-basic")); code("the token in the address", 200, "user?token=" + T["all"]); code("Bearer", 200, "user", "Bearer " + T["all"])
jar = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar())); jar.open(B + "/user/login", urllib.parse.urlencode({"user_name": "drew", "password": "reference-Pass1"}).encode()).read()
try: seen = jar.open(B + "/api/v1/user").status
except urllib.error.HTTPError as e: seen = e.code
ok("a session of the pages counts for nothing", seen == 401, seen)

# what a token is for
for who, path in (("read-repo", "user"), ("read-repo", "repos/drew/sample/issues"), ("read-repo", "users/drew"), ("read-issue", "repos/drew/sample"), ("read-issue", "repos/drew/sample/branches"), ("read-issue", "repos/drew/talk/pulls"), ("read-user", "repos/drew/sample"), ("read-user", "users/drew/repos"), ("misc", "user"), ("misc", "repos/search")): code(f"{who} at {path}", 403, path, who)
for who, path in (("write-repo", "repos/drew/sample"), ("read-issue", "repos/drew/sample/issues"), ("user-and-repo", "users/drew/repos"), ("all", "users/drew")): code(f"{who} at {path}", 200, path, who)

# in another's name
code("sudo by an administrator", 200, "user?sudo=robin", basic("drew")); ok("is that user", json.loads(ask("user", basic("drew"), Sudo="robin")[1])["login"] == "robin"); code("with that user's rights", 404, secret, basic("drew"), Sudo="robin")
for who in (basic("robin"), "robin-all", "public", None): code(f"no sudo for {who and who[:12]}", 403, "user", who, Sudo="drew")
code("sudo as nobody", 404, "user", basic("drew"), Sudo="nobody")

# what isn't a name
r = "repos/drew/sample/"
for p in ("commits?sha=--output%3D/tmp/x", "commits?sha=--all", "commits?sha=main..feature", "commits?sha=main%0afeature", "commits?sha=:/First", "commits?sha=main:README.md", "commits?sha=main%5E%7Btree%7D", "commits?not=--all", "commits?sha=main~99999999", "contents/README.md?ref=--all", "contents/README.md?ref=main:README.md", "contents/..%2f..%2fconfig", "contents/.git/HEAD", "contents/.GIT/HEAD", "raw/..%2f..%2fHEAD",
          "raw/.git/config", "raw/README.md?ref=main:src", "branches/--all", "branches/..%2F..%2FHEAD", "tags/--all", "tags/*", "tags/v1.0*", "branches/*", "labels/-1", "milestones/0x1", "issues/0", "issues/-1", "issues/99999999999999999999", "pulls/0", "pulls/1.zip", "issues/comments/0", "issues/comments/5"): code("no such thing: " + p, 404, r + p)
s = ask("repos/drew/diffs/commits?path=:(glob)**"); ok("path= is a name, not a pattern", s[0] == 404, s[0])
for p in ("x%20y", "a%5Bb", "a:b"): code("not a revision: " + p, 422, r + "git/commits/" + p)
s = ask("repos/drew/diffs/commits?limit=99999999&page=99999999999999999999&stat=false&files=false"); ok("huge numbers are no trouble", s[0] == 200, s[0]); ok("and give no more than fifty", len(json.loads(ask("repos/drew/diffs/commits?limit=99999&stat=false&files=false")[1])) <= 50)
for q in ("repos/search?q=%27%20OR%201=1--", "users/search?q=%25", "users/search?q=%27", "repos/drew/talk/issues?labels=%27)%20OR%201=1--", "repos/drew/talk/issues?q=%27%22%25_", "repos/drew/talk/milestones?name=%27%25", "repos/search?sort=id;drop", "user/repos?order_by=id;drop"): s = ask(q, basic("robin")); ok("no trouble with " + q, s[0] in (200, 422) and "drew/secret" not in s[1], s[:2])
s = ask("users/search?q=%25"); ok("% is a letter in a search", json.loads(s[1])["data"] == [], s[1][:200])
s = ask("raw/README.md".join([r, ""]) + "?render=1"); ok("a raw file never runs", "sandbox" in s[2]["Content-Security-Policy"] and s[2]["X-Content-Type-Options"] == "nosniff", dict(s[2]))
s = ask("repos/drew/talk/issues/1"); ok("the JSON is no page", s[2]["Content-Type"].startswith("application/json") and s[2]["X-Content-Type-Options"] == "nosniff" and "<" not in s[1], s[1][:200])
for m in ("POST", "PUT", "PATCH", "DELETE"): code(f"nothing is changed by {m}", 404, "repos/drew/sample/languages", basic("drew"), m)
code("HEAD is a GET", 200, "repos/drew/sample", None, "HEAD")

# an e-mail address someone hides; accounts that are hidden, blocked, or have a second factor
sql("UPDATE user SET keep_email_private = 1, keep_pronouns_private = 1, pronouns = 'they/them' WHERE lower_name = 'drew'")
for who in (None, basic("robin")):
    for p in ("users/drew", "users/search?q=drew@example", "repos/drew/sample", "users/search"): s = ask(p, who); ok(f"a hidden address in {p}", "drew@example.test" not in s[1], s[1][:200])
ok("hidden pronouns, to a visitor", "they/them" not in ask("users/drew")[1]); ok("its owner sees the address", "drew@example.test" in ask("user", basic("drew"))[1])
sql("UPDATE user SET visibility = 2 WHERE lower_name = 'drew'")
for p in ("users/drew", "users/drew/repos", "repos/drew/sample", "repos/drew/sample/contents"): code("a hidden account: " + p, 404, p, basic("robin")); code("a hidden account to a visitor: " + p, 404, p)
s = ask("users/search", basic("robin")); ok("nor in a search", '"login":"drew"' not in s[1], s[1][:200])
s = ask("repos/robin/talk"); ok("a fork's parent they can't read isn't shown", json.loads(s[1])["parent"] is None, s[1][:200])
sql("UPDATE user SET visibility = 0 WHERE lower_name = 'drew'; UPDATE user SET prohibit_login = 1 WHERE lower_name = 'robin'")
ok("a blocked account: its password", ask("user", basic("robin"))[0] in (401, 403)); code("a blocked account: its token", 403, "user", "robin-all"); code("even for public things", 403, "repos/drew/sample", "robin-all")
sql("UPDATE user SET prohibit_login = 0, is_active = 0 WHERE lower_name = 'robin'"); code("an account that isn't active", 403, "user", "robin-all")
sql("UPDATE user SET is_active = 1, must_change_password = 1 WHERE lower_name = 'robin'"); code("a password that must be changed", 403, "user", "robin-all")
sql("UPDATE user SET must_change_password = 0 WHERE lower_name = 'robin'; INSERT INTO two_factor (uid, secret, scratch_salt, scratch_hash, last_used_passcode, created_unix, updated_unix) VALUES (2, '', '', '', '', 1, 1)")
code("a second factor: the password isn't enough", 401, "user", basic("robin")); code("but a token is", 200, "user", "robin-all")
sql("DELETE FROM two_factor WHERE uid = 2; UPDATE access_token SET scope = 'read:everything' WHERE name = 'misc'; DELETE FROM access_token WHERE name = 'write-repo'")
code("a scope nobody knows", 403, "version", "misc"); code("a token that was taken back", 401, "version", "write-repo")
# a changed password ends what was remembered of the old one
code("a good password", 200, "user", basic("robin")); sql("UPDATE user SET passwd = (SELECT passwd FROM user WHERE lower_name = 'drew') WHERE lower_name = 'robin'"); code("the old password after a change", 401, "user", basic("robin"))
for i in range(12): s = ask("user", basic("robin", f"guess{i}"))
ok("guessing is stopped", s[0] == 429, s[0]); code("also for the right one, for ten minutes", 429, "user", basic("robin"))
print(f"{count - bad} of {count} ok"); sys.exit(1 if bad else 0)
