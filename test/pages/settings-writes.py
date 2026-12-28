#!/usr/bin/env python3
"""settings-writes.py [-v]: writes.py for the pages of one's own account (profile, password, addresses, looks, SSH keys, tokens, leaving an
organisation, blocked users) and for the API's user/keys. After tools/ref-copy.sh and a fresh port of the image: ssh-keygen is only there."""
import base64, importlib.util, json, os, re, struct, subprocess, sys, tempfile, urllib.error, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("rw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "release-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w = m.w; D, R, K, N = m.D, m.R, "kim", None; sent, get = m.sent, m.get; U = "/user/settings"
work = tempfile.TemporaryDirectory(dir=w.SCRATCH, prefix="keys-"); F = work.name
def run(*a, text=None): return subprocess.run(a, input=text, capture_output=True, text=True, check=True, cwd=F).stdout
def read(name): return open(f"{F}/{name}").read()
JOBS = [subprocess.Popen(["ssh-keygen", "-q", "-t", t, "-b", str(b), "-N", "", "-C", c, "-f", n], cwd=F) for n, t, b, c in
        [("ed", "ed25519", 256, "ed@example.test"), ("ed2", "ed25519", 256, "two words"), ("ed3", "ed25519", 256, ""), ("rsa", "rsa", 3072, "rsa"), ("short", "rsa", 2048, "short"), ("p256", "ecdsa", 256, "p"), ("p384", "ecdsa", 384, "p"), ("p521", "ecdsa", 521, "p")]]
assert not any(j.wait() for j in JOBS)
pub = lambda n: read(n + ".pub").strip(); data = lambda n: pub(n).split()[1]
field = lambda b: struct.pack(">I", len(b)) + b
def made(*parts): return parts[0].decode() + " " + base64.b64encode(b"".join(map(field, parts))).decode()
SK = made(b"sk-ssh-ed25519@openssh.com", bytes(range(32)), b"ssh:")
def words(body):                             # what a page says went wrong, and which fields it marks
    flash = re.findall(r'(?s)<div[^>]*flash-message[^>]*>.*?</div>', body); marks = re.findall(r'(?s)<div class="[^"]*\bfield error[^"]*"[^>]*>.*?name="([^"]*)"', body)
    return "(a page) " + " | ".join(re.sub(r"\s+", " ", re.sub(r"<[^>]*>", "", x)).strip() for x in flash) + " marked: " + " ".join(sorted(set(marks)))
m.words = words
label = w.LABEL
w.LABEL = lambda folder, text: re.sub(r"(Cannot verify your SSH key:).*", r"\1 …", re.sub(r"flash=(info=\w+)&(success=.*)", r"flash=\2&\1", re.sub(r"\b[0-9a-f]{64}\b", "TEXT", re.sub(r"\b[0-9a-f]{40}\b", "TOKEN", label(folder, text.replace("+", " "))))))   # the note's cookie is escaped once by one, twice by the other
def api(who, method, path, body=None, password=w.PASS, meant=None):   # who: "token NAME" is one of make-tokens.py
    asks = lambda: "token " + json.load(open(w.SCRATCH + "/tokens.json"))[who[6:]] if who.startswith("token ") else "Basic " + base64.b64encode(f"{who}:{password}".encode()).decode()
    def step(base):
        q = urllib.request.Request(base + "/api/v1" + path, None if body is None else json.dumps(body).encode(), {"Content-Type": "application/json", **({"Authorization": asks()} if who else {})}, method=method)
        try: r = urllib.request.urlopen(q, timeout=60)
        except urllib.error.HTTPError as e: r = e
        t = r.read()
        if meant: return (0, None, None, "as meant" if r.status == meant[base == w.OURS] else f"not as meant {r.status} {t[:200]}")
        if r.status >= 400: return r.status, None, None, ""
        x = json.loads(t) if t else None
        def plain(x): return [plain(i) for i in x] if isinstance(x, list) else {k: ("a time" if k.endswith("_at") or k in ("last_login", "created") else "eight" if k == "token_last_eight" and v else plain(v)) for k, v in x.items()} if isinstance(x, dict) else w.norm(x.encode()) if isinstance(x, str) else x
        return r.status, None, r.headers.get("X-Total-Count"), json.dumps(plain(x))
    step.__doc__ = f"{who} {method} {path} {str(body)[:60]}"; return step
def id_of(table, where): return lambda base: m.ask(base, f"SELECT max(id) FROM {table} WHERE {where}") or "0"
def key(title, content, who=D, **k): meant = k.pop("meant", None); return sent(who, U + "/keys", {"title": title, "content": content, "type": "ssh", **k}, meant)
def signs(who, name, by=None, spoil=lambda s: s, meant=None):   # shows that they have the other half of a key
    def step(base):
        mark = run("ssh-keygen", "-l", "-f", name + ".pub").split()[1]
        page = m.who_asks(base, who).open(base + U + "/keys?verify_ssh=" + urllib.parse.quote(mark, safe="")).read().decode(); text = re.search(r'\b[0-9a-f]{64}\b', page)
        if not text: return (0, None, None, "no text to sign")
        signature = run("ssh-keygen", "-Y", "sign", "-n", "localhost", "-f", by or name, text=text[0])
        return sent(who, U + "/keys", {"type": "verify_ssh", "title": "none", "content": pub(name), "fingerprint": mark, "signature": spoil(signature)}, meant)(base)
    step.__doc__ = f"{who} signs with {by or name} for {name}"; return step
def token(name, *scopes, who=D, resource="all", repos=(), meant=None): return sent(who, U + "/applications/tokens/new", [("name", name), ("resource", resource), *(("scope", s) for s in scopes), *(("selected_repo", r) for r in repos)], meant)
token_id = lambda name: id_of("access_token", f"name = '{name}'"); key_id = lambda name: id_of("public_key", f"name = '{name}'"); mail_id = lambda a: id_of("email_address", f"lower_email = '{a}'")
def profile(who=D, meant=None, **k): return sent(who, U, {"name": who, "full_name": "", "website": "", "location": "", "biography": "", "pronouns": "", "visibility": "0", **k}, meant)
def mail(who=D, meant=None, **k): return sent(who, U + "/account/email", k, meant)
def password(old, new, again=None, who=K, meant=None): return sent(who, U + "/account", {"old_password": old, "password": new, "retype": new if again is None else again}, meant)
drop = lambda who, path, i, meant=None, **k: sent(who, U + path, {"id": i, **k}, meant)
def in_order(base):                          # the list of tokens goes by the second they were made in
    subprocess.run(["podman", "unshare", "sqlite3", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "PRAGMA busy_timeout = 5000; UPDATE access_token SET created_unix = created_unix + 10 * id, updated_unix = created_unix + 10 * id"], check=True, capture_output=True); return (0, None, None, "")
STEPS = [
  # the profile
  profile(full_name="Drew <b>C</b> &amp;", website="https://example.test/a?b=1&c=2#d", location="Größe ☂", biography="Lines\nof *words*\n<script>x</script>", pronouns="they/them", keep_email_private="on", keep_pronouns_private="on", keep_activity_private="on"),
  profile(R, visibility="1", full_name="  Robin  "), profile(K, visibility="2", website="HTTP://EXAMPLE.test:8080"), profile(name=""), profile(full_name="x" * 101), profile(location="x" * 51), profile(pronouns="x" * 51), profile(biography="x" * 256), profile(website="https://e.test/" + "x" * 255),
  profile(full_name="ü" * 100), profile(website="javascript:alert(1)"), profile(website="ftp://example.test"), profile(website="nothing"), profile(website="https://", meant=(303, 200)), profile(name="x" * 41), profile(full_name="Drew", visibility="0", website="http://localhost:8080/x"),
  # addresses
  mail(email="second@example.test"), mail(email="Second@Example.test"), mail(email="robin@example.test"), mail(email="x"), mail(email=""), mail(email="a@b@c"), mail(email="x" * 250 + "@example.test"), mail(email="a+b.c@sub.example.test"), mail(email="a\r\nBcc: x@example.test"),
  mail(_method="PRIMARY", id=mail_id("second@example.test")), mail(R, _method="PRIMARY", id=mail_id("a+b.c@sub.example.test")), mail(_method="PRIMARY", id="999"),
  drop(D, "/account/email/delete", mail_id("drew@example.test")), drop(R, "/account/email/delete", mail_id("a+b.c@sub.example.test"), meant=(500, 404)), drop(D, "/account/email/delete", mail_id("second@example.test"), meant=(500, 404)),
  *[mail(_method="NOTIFICATION", preference=x) for x in ("disabled", "onmention", "andyourown", "enabled")], mail(R, _method="NOTIFICATION", preference="disabled"), mail(_method="NOTIFICATION", preference="loud", meant=(500, 400)),
  # the password
  password("wrong", "another-Pass1"), password(w.PASS, "another-Pass1", "another-Pass2"), password(w.PASS, "short"), password("", "another-Pass1"), password(w.PASS, "x" * 256), password(w.PASS, ""), password(w.PASS, "another-Pass1"),
  api(K, "GET", "/user"), api(K, "GET", "/user/keys", password="another-Pass1"), get(K, U + "/account"), password("another-Pass1", "größer-Pass1"), api(K, "GET", "/user/keys", password="größer-Pass1"), password("größer-Pass1", w.PASS), api(K, "GET", "/user/keys"),
  # looks
  *[sent(D, U + "/appearance/theme", {"theme": x}) for x in ("forgejo-dark", "gitea-light", "nothing", "", "x" * 65, "../x")], *[sent(D, U + "/appearance/language", {"language": x}) for x in ("en-US", "xx-XX", "<b>x</b>")],
  sent(D, U + "/appearance/hints", {}), sent(R, U + "/appearance/hints", {"enable_repo_unit_hints": "on"}),
  sent(D, U + "/appearance/hidden_comments", {}), sent(D, U + "/appearance/hidden_comments", {k: "on" for k in "reference label milestone assignee title branch time_tracking deadline dependency lock review_request pull_request_push project issue_ref nothing".split()}), sent(R, U + "/appearance/hidden_comments", {"label": "on", "title": "on", "lock": "on", "review_request": "on"}),
  # keys
  key("ed", pub("ed")), key("again", pub("ed")), key("ed", pub("ed2")), key("Two <b>", "\r\n  " + pub("ed2") + "  \r\n"), key("rsa", pub("rsa")), key("short", pub("short")), key("p256", pub("p256")), key("p384", pub("p384")), key("p521", pub("p521")), key("sk", SK), key("robin's", pub("ed"), who=R),
  key("", pub("ed3")), key("no key", ""), key("x" * 51, pub("ed3")), key("private", read("ed3"), meant=(303, 303)), key("half", "ssh-ed25519 " + data("ed3")[:40]), key("wrong type", "ssh-rsa " + data("ed3")), key("words", "hello there"), key("options", 'command="id" ' + pub("ed3")), key("only data", data("ed3")),
  key("dss", made(b"ssh-dss", b"\1" * 128, b"\1" * 20, b"\1" * 128, b"\1" * 128)), key("two", pub("ed3") + "\n" + pub("p256")), key("ssh2", run("ssh-keygen", "-e", "-f", "rsa.pub")), key("other", pub("ed3"), type="nothing", meant=(303, 303)), key("principal", "someone", type="principal", meant=(303, 303)),
  m.rest, signs(D, "ed"), signs(D, "rsa"), signs(D, "p256"), signs(D, "p384", by="p256"), signs(D, "ed2", spoil=lambda s: s.replace("A", "B")), signs(D, "ed2", spoil=lambda s: ""), signs(D, "ed2", spoil=lambda s: "x"), sent(R, U + "/keys", {"type": "verify_ssh", "title": "t", "content": "c", "fingerprint": "SHA256:nothing", "signature": "x"}, meant=(500, 404)),
  sent(D, U + "/keys/delete?type=ssh", {"id": key_id("sk")}), sent(R, U + "/keys/delete?type=ssh", {"id": key_id("rsa")}, meant=(200, 404)), sent(D, U + "/keys/delete?type=ssh", {"id": "999"}, meant=(500, 404)),
  # the same by the API
  *[api(x, "GET", p) for x in (D, R, N) for p in ("/user/keys", "/users/drew/keys", "/users/robin/keys", "/users/nobody/keys", *(["/user/keys/1"] if x != R else []), "/user/keys/999", "/user/keys?limit=2&page=2", "/users/drew/keys?fingerprint=" + "SHA256:IjzVuKqa/YRJGgdEDOqVNkskLgTh4glLA3Ikj1hO2p0")],
  api(R, "GET", "/user/keys/1", meant=(200, 404)), api(R, "POST", "/user/keys", {"title": "by the API", "key": pub("ed3")}), api(R, "POST", "/user/keys", {"title": "by the API", "key": SK}), api(R, "POST", "/user/keys", {"title": "again", "key": pub("ed3")}), api(R, "POST", "/user/keys", {"title": "x", "key": "y"}), api(R, "POST", "/user/keys", {"title": "", "key": SK}), api(R, "POST", "/user/keys", {"title": "read", "key": SK, "read_only": True}),
  api(N, "POST", "/user/keys", {"title": "z", "key": SK}), api(D, "GET", "/users/robin/keys"), api(R, "DELETE", "/user/keys/999"), sent(R, U + "/keys/delete?type=ssh", {"id": key_id("by the API")}),
  # tokens
  token("t1", "read:issue"), token("t1", "all"), token("t2", "write:issue", "read:issue", "write:user", "read:misc"), token("t3"), token("", "all"), token("x" * 256, "all"), token("t4", "all"), token("t5", "read:repository", resource="public-only"), token("t6", "read:repository", "write:issue", resource="repo-specific", repos=["drew/sample", "guild/closed"]),
  token("t7", "read:repository", resource="repo-specific"), token("t8", "read:user", resource="repo-specific", repos=["drew/sample"]), token("t9", "read:issue", resource="repo-specific", repos=["drew/nothing"]), token("t10", "read:issue", who=R, resource="repo-specific", repos=["drew/secret"]), token("t11", "read:issue", resource=""),
  token("t13", *[f"write:{c}" for c in "activitypub admin misc notification organization package issue repository user".split()]), token("<i>t14&amp;", "read:user", "read:notification"), token("t15", "nonsense", meant=(500, 400)), token("t16", "write:activitypub", "write:package", who=K),
  drop(D, "/applications/tokens/regenerate", token_id("t1")), drop(D, "/applications/tokens/delete", token_id("t4")), drop(D, "/applications/tokens/delete", token_id("t6")), drop(R, "/applications/tokens/delete", token_id("t2"), meant=(200, 200)), drop(D, "/applications/tokens/delete", "999", meant=(200, 200)),
  # organisations, blocked users
  sent(R, "/org/guild/members/action/leave", {"uid": "2"}), sent(R, "/org/guild/members/action/leave", {"uid": "2"}, meant=(404, 404)), sent(D, "/org/guild/members/action/leave", {"uid": "1"}, meant=(200, 200)),
  api(D, "PUT", "/user/block/kim"), api(D, "PUT", "/user/block/kim"), api(D, "PUT", "/user/block/drew"), api(D, "PUT", "/user/block/nobody"), api(D, "PUT", "/user/block/guild"), api(D, "GET", "/user/list_blocked"), api(N, "GET", "/user/list_blocked"), api(D, "PUT", "/user/unblock/kim"), api(D, "PUT", "/user/unblock/kim"), api(N, "PUT", "/user/block/kim"), api(D, "PUT", "/user/block/kim"), get(D, U + "/blocked_users"), sent(D, U + "/blocked_users/unblock", {"user_id": "7"}), sent(D, U + "/blocked_users/unblock", {"user_id": "999"}, meant=(303, 303)), api(D, "PUT", "/user/block/robin"), sent(R, U + "/appearance/language", {"language": "de-DE"}, meant=(303, 303)), in_order,
]
def kept(folder, table):                     # what is random by nature: only its form counts
    l = []
    for r in map(json.loads, was(folder, table)):
        if table == "access" and folder == "ref-copy" and (r["repo_id"], r["user_id"]) == (5, 2): continue   # Forgejo leaves a collaborator who is blocked their access
        for k in ("passwd", "salt", "token_hash", "token_salt", "token_last_eight", "rands"):
            if r.get(k): r[k] = f"{len(r[k])} characters"
        if table == "user" : r.pop("last_repo_visibility", None)
        l.append(json.dumps(r, sort_keys=True))
    return l
fetched = w.compare.fetch; w.compare.fetch = lambda o, base, path: (lambda r: (*r[:2], w.compare.without_left_out(r[2])) if path.startswith(U) else r)(fetched(o, base, path))
was, w.rows = w.rows, kept; w.BY_ID = w.BY_ID + ["user", "public_key", "access_token", "email_address"]
TABLES = "user public_key access_token access_token_resource_repo user_setting email_address forgejo_blocked_user org_user team_user team access watch follow star forgejo_auth_token repository".split()
PAGES = [U, *(U + "/" + x for x in ("account", "appearance", "applications", "keys", "organization", "blocked_users"))]
if __name__ == "__main__": sys.exit(w.main(STEPS, TABLES, PAGES))
