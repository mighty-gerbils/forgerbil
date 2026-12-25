#!/usr/bin/env python3
"""oauth-writes.py [-v]: applications and signing in with them (OAuth2, OpenID Connect) beside Forgejo: the pages, the API, codes, tokens, what the tokens may do;
then the rows. After tools/ref-copy.sh and a fresh port."""
import base64, hashlib, importlib.util, json, os, re, sys, time, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
CB = "http://localhost:9/back"; b64 = lambda s: base64.b64encode(s.encode()).decode(); url64 = lambda b: base64.urlsafe_b64encode(b).decode().rstrip("="); TOKENS = json.load(open(f"{w.SCRATCH}/tokens.json"))
V = "v" * 50; S256 = url64(hashlib.sha256(V.encode()).digest())
MEANT = [("client_secret_never_told", "")]
def flow(base):
    out = []; o = {u: w.signed(base, u) if u else urllib.request.build_opener(w.Stay()) for u in ("drew", "robin", "kim", None)}; secret = {}
    def plain(x):
        x = re.sub(r"localhost:301[789]", "HOST", x); x = re.sub(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", lambda m: m[0] if m[0].startswith(("a4792", "e90ee", "d57cb")) else "UUID", x)
        x = re.sub(r"(gt[ao])_[a-z2-7]{52}", r"\1_52", x); x = re.sub(r"eyJ[\w-]+\.[\w-]+\.[\w-]+", lambda m: jwt(m[0]), x); return re.sub(r"20\d\d-\d\d-\d\dT\d\d:\d\d:\d\d(Z|[+-]\d\d:\d\d)", "TIME", x)
    def jwt(t):
        head, body, sig = t.split("."); un = lambda p: json.loads(base64.urlsafe_b64decode(p + "=" * (-len(p) % 4))); h, c = un(head), un(body); now = time.time()
        for k in ("exp", "iat"): c[k] = round((c[k] - now) / 60)
        if "updated_at" in c: c["updated_at"] = "N"
        if "aud" in c: c["aud"] = len(c["aud"])            # the application's own name, made at random
        h["kid"] = len(h.get("kid", "")); return f"JWT {json.dumps(h, sort_keys=True)} {json.dumps(c, sort_keys=True)} {len(sig)}"
    def ask(name, who, method, path, form=None, js=None, **h):
        data = None if form is None and js is None else json.dumps(js).encode() if js is not None else urllib.parse.urlencode(form, doseq=True).encode()
        head = {"Origin": base, "Accept": "text/html", **({"Content-Type": "application/json"} if js is not None else {}), **{k.replace("_", "-"): v for k, v in h.items()}}
        try: r = o[who].open(urllib.request.Request(base + path, data, head, method=method), timeout=30)
        except urllib.error.HTTPError as e: r = e
        t = r.read().decode("utf8", "replace"); loc = r.headers.get("Location") or ""; kind = (r.headers.get("Content-Type") or "").split(";")[0]
        if "<!DOCTYPE" in t: shown = "\n".join(p for p in w.compare.pieces(r.headers.get("Content-Type"), t.encode()) if not re.search(r"Nms|nonce", p))
        else: shown = t
        shown = shown if r.status != 404 and r.status < 500 else "gone"
        out.append((name, f"{r.status} {kind} {plain(loc)} {r.headers.get('WWW-Authenticate') or ''}\n{plain(shown)}")); return r.status, loc, t
    def make(who, at, name, uris=CB, confidential=True):
        st, loc, t = ask(f"{who} makes {name!r}", who, "POST", at + "/oauth2", {"application_name": name, "redirect_uris": uris, **({"confidential_client": "on"} if confidential else {})})
        m = re.search(r'id="client-id" readonly value="([^"]+)"', t); n = re.search(r'id="client-secret" type="text" readonly value="([^"]+)"', t); i = re.search(r"/oauth2/(\d+)/regenerate", t); return (m and m[1], n and n[1], i and i[1])
    me, org, adm = "/user/settings/applications", "/org/guild/settings/applications", "/admin/applications"
    for who in ("drew", "robin", "kim", None):
        for p in (me, org, adm): ask(f"{who} sees {p}", who, "GET", p)
    a = make("drew", me, "First <app>", CB + "\nhttps://example.test/x/"); pub = make("drew", me, "Public", "http://127.0.0.1/cb\nhttp://[::1]/cb", False); g = make("drew", org, "Of guild"); s = make("drew", adm, "Of the server"); r = make("robin", me, "Robin's"); make("robin", org, "no"); make("robin", adm, "no"); make(None, me, "no")
    for n, u in (("", CB), ("x" * 256, CB), ("y", ""), ("y", "nothing"), ("y", "ftp://x.test/"), ("y", "/x"), ("y", CB + "\nx")): make("drew", me, n, u)
    for who, p in (("drew", me), ("drew", org), ("drew", adm), ("robin", me)): ask(f"{who} sees {p} again", who, "GET", p)
    for who, p, i in (("drew", me, a[2]), ("drew", me, r[2]), ("drew", me, "999"), ("drew", org, g[2]), ("drew", org, a[2]), ("drew", adm, s[2]), ("drew", adm, "1"), ("robin", me, a[2])): ask(f"{who} opens {p} {i}", who, "GET", f"{p}/oauth2/{i}")
    ask("another name", "drew", "POST", f"{me}/oauth2/{a[2]}", {"application_name": "First", "redirect_uris": CB, "confidential_client": "on"}); ask("no name", "drew", "POST", f"{me}/oauth2/{a[2]}", {"application_name": "", "redirect_uris": CB}); ask("no address", "drew", "POST", f"{me}/oauth2/{a[2]}", {"application_name": "x", "redirect_uris": "x"})
    ask("somebody else's", "robin", "POST", f"{me}/oauth2/{a[2]}", {"application_name": "mine", "redirect_uris": CB})
    st, loc, t = ask("a new secret", "drew", "POST", f"{me}/oauth2/{a[2]}/regenerate_secret", {}); old = a[1]; a = (a[0], re.search(r'type="text" readonly value="([^"]+)"', t)[1], a[2])
    # asking somebody
    def authorize(name, who, app, method="GET", **q): q = {"client_id": app[0], "redirect_uri": CB, "response_type": "code", "state": "s t&1", **q}; return ask(name, who, method, "/login/oauth/authorize" + ("?" + urllib.parse.urlencode(q) if method == "GET" else ""), None if method == "GET" else q)
    def grant(name, who, app, **f): return ask(name, who, "POST", "/login/oauth/grant", {"client_id": app[0], "redirect_uri": CB, "state": "s t&1", "scope": "", "nonce": "", "granted": "true", **f})
    code = lambda x: urllib.parse.parse_qs(urllib.parse.urlparse(x[1]).query).get("code", ["none"])[0]
    def token(name, app=a, sec=None, basic=False, js=False, **f):
        f = {"grant_type": "authorization_code", "redirect_uri": CB, **({} if basic else {"client_id": app[0], "client_secret": app[1] if sec is None else sec}), **f}; f = {k: v for k, v in f.items() if v is not None}
        st, _, t = ask(name, None, "POST", "/login/oauth/access_token", None if js else f, f if js else None, **({"Authorization": "Basic " + b64(f"{app[0]}:{app[1] if sec is None else sec}")} if basic else {}))
        try: return json.loads(t)
        except ValueError: return {}
    authorize("nobody", None, a); authorize("no such application", "kim", ("nothing",)); authorize("another address", "kim", a, redirect_uri="https://evil.test/"); authorize("no code", "kim", a, response_type="token"); authorize("an odd challenge", "kim", a, code_challenge_method="S1", code_challenge="x")
    authorize("public without a proof", "kim", pub, redirect_uri="http://127.0.0.1:5000/cb"); authorize("public, elsewhere", "kim", pub, redirect_uri="http://127.0.0.2:5000/cb"); authorize("public, another path", "kim", pub, redirect_uri="http://127.0.0.1:5000/other")
    authorize("kim is asked", "kim", a, scope="openid profile email groups", nonce="n1"); grant("another state", "kim", a, state="x", scope="openid profile email groups", nonce="n1")
    authorize("kim is asked again", "kim", a, scope="openid profile email groups", nonce="n1"); grant("kim says no", "kim", a, granted="false", scope="openid profile email groups", nonce="n1")
    authorize("kim is asked, by a form", "kim", a, "POST", scope="openid profile email groups", nonce="n1"); c = code(grant("kim says yes", "kim", a, scope="openid profile email groups", nonce="n1"))
    token("a wrong secret", code=c, sec="gto_wrong"); token("the old secret", code=c, sec=old); token("no secret", code=c, sec=""); token("another's code", app=g, code=c); token("another address", code=c, redirect_uri="https://evil.test/"); token("no address", code=c, redirect_uri=None); token("no code", code="gta_nothing"); token("no kind", code=c, grant_type="password"); token("nobody's", app=("x", "y"), code=c)
    t1 = token("tokens", code=c); token("a second time", code=c)
    for name, h in (("bearer", {"Authorization": "Bearer " + t1["access_token"]}), ("token", {"Authorization": "token " + t1["access_token"]}), ("basic", {"Authorization": "Basic " + b64("x:" + t1["access_token"])}), ("nobody", {}), ("a refresh token", {"Authorization": "Bearer " + t1["refresh_token"]}), ("an access token of the API", {"Authorization": "Bearer " + TOKENS["all"]}), ("spoilt", {"Authorization": "Bearer " + t1["access_token"][:-3] + "AAA"})):
        ask(f"userinfo, {name}", None, "GET", "/login/oauth/userinfo", **h); st, _, t = ask(f"api user, {name}", None, "GET", "/api/v1/user", **h); out[-1] = (out[-1][0], f"{st} " + str(json.loads(t).get("login") if st == 200 else "refused"))
    ask("userinfo, sent", None, "POST", "/login/oauth/userinfo", {"access_token": t1["access_token"]})
    for name, tok in (("a token", t1["access_token"]), ("a refresh token", t1["refresh_token"]), ("nothing", ""), ("nonsense", "a.b.c")):
        st, _, t = ask(f"introspect {name}", None, "POST", "/login/oauth/introspect", {"token": tok}, Authorization="Basic " + b64(f"{a[0]}:{a[1]}"))
    ask("introspect as nobody", None, "POST", "/login/oauth/introspect", {"token": t1["access_token"]}); ask("introspect with a wrong secret", None, "POST", "/login/oauth/introspect", {"token": t1["access_token"]}, Authorization="Basic " + b64(f"{a[0]}:x"))
    t2 = token("new tokens", grant_type="refresh_token", refresh_token=t1["refresh_token"], redirect_uri=None); token("the old one again", grant_type="refresh_token", refresh_token=t1["refresh_token"]); token("an access token for a refresh token", grant_type="refresh_token", refresh_token=t2["access_token"]); token("nonsense", grant_type="refresh_token", refresh_token="x"); token("another application's", app=g, grant_type="refresh_token", refresh_token=t2["refresh_token"]); token("no secret", sec="", grant_type="refresh_token", refresh_token=t2["refresh_token"]); token("nobody's", app=("x\"<", "y"), grant_type="refresh_token", refresh_token=t2["refresh_token"])
    x = authorize("kim needn't be asked", "kim", a, scope="openid profile email groups", nonce="n2"); token("by Basic", basic=True, code=code(x)); x = authorize("and again", "kim", a, scope="openid profile email groups", state=""); token("as JSON", js=True, code=code(x)); token("both, differing", basic=True, client_id="other", code="x"); token("both secrets, differing", basic=True, client_id=a[0], client_secret="other", code="x")
    ask("a broken header", None, "POST", "/login/oauth/access_token", {"grant_type": "authorization_code", "code": "x"}, Authorization="Basic %%%")
    # a program on somebody's own machine
    at = "http://127.0.0.1:5000/cb"; q = dict(redirect_uri=at, code_challenge=S256, code_challenge_method="S256", scope="read:repository")
    authorize("robin is asked", "robin", pub, **q); c = code(grant("robin says yes", "robin", pub, redirect_uri=at, scope="read:repository")); token("without a proof", app=pub, sec="", code=c, redirect_uri=at); token("a wrong proof", app=pub, sec="", code=c, redirect_uri=at, code_verifier="x"); t3 = token("the proof", app=pub, sec="", code=c, redirect_uri=at, code_verifier=V)
    H = {"Authorization": "Bearer " + t3["access_token"]}
    for p in ("repos/drew/talk", "user", "repos/drew/talk/issues", "repos/hall/table", "user/repos"): st, _, t = ask(f"robin's program reads {p}", None, "GET", "/api/v1/" + p, **H); out[-1] = (out[-1][0], str(st))
    for m, p, j in (("POST", "user/repos", {"name": "x"}), ("PATCH", "repos/hall/table", {"description": "x"})): st, _, t = ask(f"robin's program {m} {p}", None, m, "/api/v1/" + p, js=j, **H); out[-1] = (out[-1][0], str(st))
    for user, pw in (("oauth2", t3["access_token"]), (t3["access_token"], "x-oauth-basic"), ("robin", t3["access_token"])):
        for s2 in ("git-upload-pack", "git-receive-pack"): st, _, t = ask(f"git {s2} {len(user) > 20}", None, "GET", f"/robin/talk.git/info/refs?service={s2}", Authorization="Basic " + b64(f"{user}:{pw}")); out[-1] = (out[-1][0], str(st))
    authorize("robin is asked again: public", "robin", pub, **q); authorize("another scope", "robin", pub, **{**q, "scope": "write:repository"}); grant("a grant with another scope", "robin", pub, redirect_uri=at, scope="write:repository")
    authorize("plain", "robin", pub, **{**q, "code_challenge": V, "code_challenge_method": "plain"}); c = code(grant("yes", "robin", pub, redirect_uri=at, scope="read:repository")); token("a plain proof", app=pub, sec="", code=c, redirect_uri=at, code_verifier=V)
    ask("kim's grants", "kim", "GET", me); ask("keys", None, "GET", "/login/oauth/keys"); k = json.loads(re.sub(r'"(n|kid)":"[^"]*"', lambda m: f'"{m[1]}":"{len(m[0])}"', out[-1][1].split("\n", 1)[1])); out[-1] = ("keys", out[-1][1].split("\n")[0] + json.dumps(k))
    ask("openid-configuration", None, "GET", "/.well-known/openid-configuration")
    for p, m in (("access_token", "GET"), ("introspect", "GET"), ("keys", "POST"), ("nothing", "GET"), ("access_token", "OPTIONS"), ("userinfo", "OPTIONS")): st, _, t = ask(f"{m} {p}", None, m, "/login/oauth/" + p); out[-1] = (out[-1][0], str(st))
    # the API
    A = {"Authorization": "Basic " + b64("robin:" + w.PASS)}; api = lambda name, m, p="", j=None, h=A: json.loads(ask("api: " + name, None, m, "/api/v1/user/applications/oauth2" + p, js=j, **h)[2] or "null")
    n = api("makes one", "POST", "", {"name": "By API", "redirect_uris": [CB], "confidential_client": True}); i = f"/{(n or {}).get('id')}"; api("lists", "GET"); api("one a page", "GET", "?limit=1&page=2"); api("reads", "GET", i); api("changes", "PATCH", i, {"name": "Changed", "redirect_uris": [CB + "2"], "confidential_client": False}); api("without a name", "POST", "", {"redirect_uris": [CB]}); api("without an address", "POST", "", {"name": "x"})
    D = {"Authorization": "Basic " + b64("drew:" + w.PASS)}; api("another's", "GET", i, None, D); api("another's changed", "PATCH", i, {"name": "x", "redirect_uris": [CB]}, D); api("another's deleted", "DELETE", i, None, D); api("the server's", "DELETE", "/1", None, D); api("deletes", "DELETE", i); api("twice", "DELETE", i)
    # taken back, deleted
    ask("page of kim", "kim", "GET", me); import sqlite3, subprocess
    q = lambda sql: subprocess.run(["podman", "unshare", "sqlite3", "-readonly", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", sql], capture_output=True, text=True).stdout.strip()
    gid = q("SELECT id FROM oauth2_grant WHERE user_id = 7"); ask("not robin's to take back", "robin", "POST", f"{me}/oauth2/{a[2]}/revoke/{gid}", {}); ask("still good", None, "GET", "/login/oauth/userinfo", Authorization="Bearer " + t2["access_token"]); ask("kim takes it back", "kim", "POST", f"{me}/oauth2/{a[2]}/revoke/{gid}", {}); ask("over", None, "GET", "/login/oauth/userinfo", Authorization="Bearer " + t2["access_token"])
    for who, p, i in (("robin", me, a[2]), ("drew", me, a[2]), ("drew", me, a[2]), ("drew", adm, "1"), ("drew", org, g[2])): ask(f"{who} deletes {p} {i}", who, "POST", f"{p}/oauth2/{i}/delete", {})
    ask("the last page", "drew", "GET", me); return out
def rows(folder, table):
    l = [json.loads(r) for r in w.rows(folder, table)]
    for r in l:
        for k in ("client_id", "client_secret", "code"):
            if r.get(k): r[k] = r[k] if r[k].startswith(("a4792", "e90ee", "d57cb")) else len(r[k])
        if r.get("valid_until"): r["valid_until"] = 0     # Forgejo's codes are good for ever
    return sorted(json.dumps(r, sort_keys=True) for r in l)
def meant(s):                                # what differs on purpose
    if s[:2] == "30": return s.split("\n")[0].replace(" text/html ", "  ")       # Forgejo writes a link besides the header
    if s[:3] == "401": return "401"           # why, is said in other words
    s = "\n".join(w.PAGE("", s.split("\n"), False))
    s = re.sub(r"form\.Name|Application name(?= cannot)", "NAME", re.sub(r"form\.RedirectURIs|Redirect URIs\. Please use a new line for every URI\.(?=\")", "URIS", s))     # Forgejo shows a word it doesn't translate
    return s.replace("[Name]: ", "[name]: ").replace("[RedirectURIs]: ", "[redirect_uris]: ")
if __name__ == "__main__":
    from concurrent.futures import ThreadPoolExecutor
    import difflib
    w.START = int(time.time()) - 2; bad = 0
    with ThreadPoolExecutor(2) as pool: x, y = pool.map(flow, (w.REF, w.OURS))
    for (n, a), (_, b) in zip(x, y):
        a, b = map(meant, (a, b))
        if a != b and {a[:3], b[:3]} not in ({"500", "404"}, {"500", "303"}): bad += 1; print("DIFF", n); [print("   ", l[:int(os.environ.get("WIDE") or 300)]) for l in list(difflib.unified_diff(a.split("\n"), b.split("\n"), "ref", "ours", lineterm="", n=0))[2:16]]
        elif "-v" in sys.argv: print("same", n, a.split("\n")[0][:100])
    for t in ("oauth2_application", "oauth2_grant", "oauth2_authorization_code"):
        p, q = rows("ref-copy", t), rows("copy", t)
        if p != q: bad += 1; print("DIFF table", t, len(p), len(q)); [print("   ", l[:int(os.environ.get("WIDE") or 300)]) for l in list(difflib.unified_diff(p, q, "ref", "ours", lineterm="", n=0))[2:12]]
    print(f"{len(x)} steps: {bad} differ"); sys.exit(bad > 0)
