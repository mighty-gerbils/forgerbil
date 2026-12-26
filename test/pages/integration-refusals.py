#!/usr/bin/env python3
"""integration-refusals.py [modules | image]: "authorized integrations": tokens that other servers sign and this one takes for somebody. Which count, by API
and git, and which must not: another issuer, audience, key, algorithm or claim, over or not begun, unsigned; what an issuer may not say; that nobody is asked
for a token that wouldn't do anyway; what the token may do; workflows of this server as issuers; whose integrations the pages show. Alone: it starts the port
(3018), with a certificate of its own to trust."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import runner as rn
D = work.name; WEB = D + "/web"; HERE_IS = "https://127.0.0.1:18443"; raw64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode(); ssl = lambda *a, **k: subprocess.run(["openssl", *a], cwd=D, capture_output=True, check=True, **k).stdout
ssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1", "-keyout", "tls.key", "-out", "ca.pem"); open(D + "/issuer.pem", "w").write(open(D + "/tls.key").read() + open(D + "/ca.pem").read())
os.environ["FORGERBIL_CA"] = D + "/ca.pem"
for n, k in (("rs", ["RSA", "-pkeyopt", "rsa_keygen_bits:2048"]), ("rs2", ["RSA", "-pkeyopt", "rsa_keygen_bits:2048"]), ("es", ["EC", "-pkeyopt", "ec_paramgen_curve:P-256"]), ("ed", ["ED25519"])): ssl("genpkey", "-algorithm", *k, "-out", n + ".key")
def jwk(n, kid=None, **more):
    der = ssl("pkey", "-in", n + ".key", "-pubout", "-outform", "DER")
    k = {"kty": "RSA", "alg": "RS256", "e": "AQAB", "n": raw64(bytes.fromhex(ssl("rsa", "-in", n + ".key", "-noout", "-modulus").decode().strip().split("=")[1]))} if n[0] == "r" else \
        {"kty": "EC", "alg": "ES256", "crv": "P-256", "x": raw64(der[-64:-32]), "y": raw64(der[-32:])} if n == "es" else {"kty": "OKP", "alg": "EdDSA", "crv": "Ed25519", "x": raw64(der[-32:])}
    return {**k, "use": "sig", "kid": kid or n, **more}
ALG = {"r": "RS256", "e": "ES256"}
def signed(n, claims, **head):
    a = "EdDSA" if n == "ed" else ALG[n[0]]; h = {"alg": a, "typ": "JWT", "kid": n, **head}; t = (raw64(json.dumps({k: v for k, v in h.items() if v is not None}).encode()) + "." + raw64(json.dumps(claims).encode())).encode()
    if n == "ed": open(D + "/t", "wb").write(t); s = ssl("pkeyutl", "-sign", "-rawin", "-inkey", "ed.key", "-in", "t")
    else: s = ssl("dgst", "-sha256", "-sign", n + ".key", input=t)
    if n == "es":
        i = 4; r = s[i:i + s[3]]; i += s[3] + 2; s = b"".join(x.lstrip(b"\0").rjust(32, b"\0") for x in (r, s[i:]))
    return t.decode() + "." + raw64(s)
def issuer(name, keys=None, config=None, text=None):
    os.makedirs(f"{WEB}/{name}/.well-known", exist_ok=True); at = f"{HERE_IS}/{name}"; c = {"issuer": at, "jwks_uri": at + "/keys", "id_token_signing_alg_values_supported": ["RS256", "ES256", "EdDSA"], **(config or {})}
    open(f"{WEB}/{name}/.well-known/openid-configuration", "w").write(text or json.dumps({k: v for k, v in c.items() if v is not None})); open(f"{WEB}/{name}/keys", "w").write(json.dumps({"keys": [jwk("rs"), jwk("es"), jwk("ed")] if keys is None else keys})); return at
asked = lambda: open(D + "/asked").read().count("\n") if os.path.exists(D + "/asked") else 0
running = []
def begin(ini):
    for p in running: p.stdin.close()
    running.clear(); start(ini); c = os.environ.get("PORT_CONTAINER", "forgerbil-dev"); pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip()
    p = subprocess.Popen(["podman", "unshare", "nsenter", "-t", pid, "-n", sys.executable, "-I", HERE + "/test/pages/issuer.py", D], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); is_("the issuer is there", "ready", p.stdout.readline().strip()); running.append(p)
atexit.register(lambda: [p.stdin.close() for p in running])
AT = "/user/settings/authorized-integrations"; RULES = [{"claim": "sub", "compare": "eq", "value": "me"}]
def make(who, ui="generic", **f):           # => status, id, audience
    form = {"name": "an integration", "description": "", "resource": "all", "scope": ["write:repository", "write:issue", "read:user"], **({"issuer": GOOD, "claim_rules": json.dumps({"rules": RULES})} if ui == "generic" else {}), **f}
    s, t, to = page(who, f"{AT}/{ui}/new", urllib.parse.urlencode(form, True).encode()); i = to and re.search(r"/(\d+)$", to); return (s, i[1], db(f"SELECT audience FROM authorized_integration WHERE id = {i[1]}")) if i else (s, None, t)
now = lambda: int(time.time())
def call(token, method="GET", path="user", fields=None, basic=False, status=True):
    try: r = urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/{path}", None if fields is None else json.dumps(fields).encode(), {"Content-Type": "application/json", "Authorization": "Basic " + b64(f"x{len(token) * 7 + sum(token.encode())}:" + token) if basic else "Bearer " + token}, method=method), timeout=40)
    except urllib.error.HTTPError as e: r = e
    t = r.read().decode("utf8", "replace"); return r.status if status else (r.status, t)

GOOD = issuer("good"); LOCAL = "[authorized_integration]\nALLOW_LOCALNETWORKS = true\nALLOWED_DOMAINS = 127.0.0.1\nCACHE_TTL = 1s\nREQUEST_TIMEOUT = 3s\n"
begin(LOCAL); is_("hidden things", 201, api("all", "POST", "user/repos", {"name": "hid", "private": True, "auto_init": True, "default_branch": "main"}))
s, I, AUD = make("drew"); is_("made", 303, s); claims = lambda **m: {k: v for k, v in {"iss": GOOD, "aud": AUD, "sub": "me", "iat": now() - 5, "nbf": now() - 5, "exp": now() + 600, **m}.items() if v is not None}
# those that count
for n in ("rs", "es", "ed"): s, t = call(signed(n, claims()), status=False); is_(f"{n} is drew", (200, "drew"), (s, json.loads(t).get("login")))
is_("an audience in a list", 200, call(signed("rs", claims(aud=[AUD])))); is_("as a password", 200, call(signed("rs", claims()), basic=True)); G = signed("rs", claims())
is_("git reads", True, git("clone", "-q", url("drew/hid", "x", G), "a")); sh_ = lambda c: subprocess.run(["sh", "-c", c], cwd=D, check=True, capture_output=True); sh_("cd a && echo x > new && git add new && git -c user.name=x -c user.email=x@example.test commit -qm new"); is_("git writes", True, git("-C", "a", "push", "-q", "origin", "HEAD:refs/heads/by-token"))
# those that don't
st = State("authorized_integration issue comment repository access_token user branch"); BAD = {
  "nobody signed it": signed("rs", claims()).rsplit(".", 1)[0] + ".", "alg none": raw64(b'{"alg":"none","kid":"rs"}') + "." + raw64(json.dumps(claims()).encode()) + ".", "another's key": signed("rs2", claims(), kid="rs"), "a key that isn't named": signed("rs2", claims()), "no kid": signed("rs", claims(), kid=None),
  "one key as another's": signed("rs", claims(), kid="es"), "an algorithm it isn't": signed("rs", claims(), alg="RS512"), "over": signed("rs", claims(exp=now() - 1)), "not begun": signed("rs", claims(nbf=now() + 300)), "made tomorrow": signed("rs", claims(iat=now() + 86400)),
  "another audience": signed("rs", claims(aud=AUD + "x")), "two audiences": signed("rs", claims(aud=[AUD, "other"])), "no audience": signed("rs", claims(aud=None)), "another issuer": signed("rs", claims(iss=GOOD + "/")), "no issuer": signed("rs", claims(iss=None)), "somebody else": signed("rs", claims(sub="you")),
  "nobody": signed("rs", claims(sub=None)), "a subject that is a list": signed("rs", claims(sub=["me"])), "exp in words": signed("rs", claims(exp="never")), "four parts": signed("rs", claims()) + ".x"}
a, b, c = signed("rs", claims(sub="you")).split("."); BAD["claims exchanged"] = ".".join((a, raw64(json.dumps(claims()).encode()), c)); hs = raw64(b'{"alg":"HS256","kid":"rs"}') + "." + raw64(json.dumps(claims()).encode())
import hashlib, hmac; BAD["signed with the public key"] = hs + "." + raw64(hmac.new(ssl("pkey", "-in", "rs.key", "-pubout"), hs.encode(), hashlib.sha256).digest())
for n, t in BAD.items(): is_(n, [401, 401], [call(t), call(t, basic=True)])
is_("git neither", False, git("clone", "-q", url("drew/hid", "x", BAD["over"]), "b")); time.sleep(1.2); n = asked()
for k in ("over", "another audience", "another issuer", "somebody else", "alg none", "signed with the public key"): call(BAD[k])
is_("nobody is asked for tokens that wouldn't do", n, asked()); st.unchanged("bad tokens")
is_("not a session", True, page(None, "/user/settings", Authorization="Bearer " + G)[0] in (303, 401)); is_("nor from there a token", True, call(G, "POST", "users/drew/tokens", {"name": "more", "scopes": ["all"]}) in (401, 403))
# what it may do
s, i, a = make("drew", scope=["read:repository"], resource="repo-specific", selected_repo="drew/hid"); t = signed("rs", claims(aud=a)); is_("only one repository, to read", [200, 403, True, True], [call(t, path="repos/drew/hid"), call(t, "PATCH", "repos/drew/hid", {"description": "x"}), call(t, path="repos/drew/sample/issues") in (403, 404), call(t, path="user") == 403])
is_("no writing by git", False, git("push", "-q", url("drew/hid", "x", t), "HEAD:refs/heads/bad") or git("-C", "a", "push", "-q", url("drew/hid", "x", t), "HEAD:refs/heads/bad"))
s, i, a = make("drew", scope=["read:repository"], resource="public-only"); t = signed("rs", claims(aud=a)); is_("public things only", [200, True, False], [call(t, path="repos/drew/sample"), call(t, path="repos/drew/hid") in (403, 404), git("clone", "-q", url("drew/hid", "x", t), "c")])
s, i, a = make("robin"); t = signed("rs", claims(aud=a)); is_("robin's is robin, not drew", [200, 404], [call(t), call(t, path="repos/drew/hid")]); is_("somebody else's id in it", True, a.startswith("u:2:"))
db("UPDATE user SET prohibit_login = 1 WHERE id = 2", True); is_("not for who is shut out", True, call(t) in (401, 403)); db("UPDATE user SET prohibit_login = 0 WHERE id = 2", True)
# rules
def rule(rules, **c): s, i, a = make("drew", claim_rules=json.dumps({"rules": rules})); return call(signed("rs", claims(aud=a, **c))) if s == 303 else a
R = lambda c, o, v=None, l=None, n=None: {k: x for k, x in {"claim": c, "compare": o, "value": v, "values": l, "nested": n}.items() if x is not None}
for name, want, got in (("a glob", 200, rule([R("ref", "glob", "refs/heads/*")], ref="refs/heads/main")), ("not that glob", 401, rule([R("ref", "glob", "refs/heads/*")], ref="refs/tags/main")), ("one of", 200, rule([R("event", "in", l=["push", "tag"])], event="tag")), ("none of", 401, rule([R("event", "in", l=["push", "tag"])], event="pull")),
  ("within", 200, rule([R("repo", "nest", n={"rules": [R("name", "eq", "x")]})], repo={"name": "x"})), ("not within", 401, rule([R("repo", "nest", n={"rules": [R("name", "eq", "x")]})], repo={"name": "y"})), ("not a table", 401, rule([R("repo", "nest", n={"rules": []})], repo="x")), ("all, not one", 401, rule([R("a", "eq", "1"), R("b", "eq", "1")], a="1", b="2")),
  ("a number isn't its text", 401, rule([R("a", "eq", "1")], a=1)), ("what isn't there", 401, rule([R("a", "glob", "*")]))): is_(name, want, got)
deep = {"rules": []}
for _ in range(12): deep = {"rules": [R("a", "nest", n=deep)]}
st.now()
for text in ("", "[]", "{", '{"rules": 1}', '{"rules": [], "more": 1}', '{"rules": [{"claim": "a"}]}', '{"rules": [{"claim": "", "compare": "eq", "value": "x"}]}', '{"rules": [{"claim": "a", "compare": "like", "value": "x"}]}', '{"rules": [{"claim": "a", "compare": "glob", "value": "[" }]}', '{"rules": [{"claim": "a", "compare": "in", "values": []}]}',
             '{"rules": [{"claim": "a", "compare": "glob-in", "values": [""]}]}', '{"rules": [{"claim": "a", "compare": "eq", "value": 1}]}', json.dumps(deep), "[" * 60000): is_("no rules: " + text[:60], None, make("drew", claim_rules=text)[1])
# what an issuer may not be
issuer("other", config={"issuer": GOOD}); issuer("away", config={"jwks_uri": "https://localhost:18443/good/keys"}); issuer("plain", config={"jwks_uri": "http://127.0.0.1:18443/good/keys"}); issuer("empty", keys=[]); issuer("mute", config={"id_token_signing_alg_values_supported": []}); issuer("big", text=json.dumps({"x": "y" * 20000}))
issuer("broken", text="<html>"); issuer("slow"); open(WEB + "/slow/.well-known/openid-configuration.slow", "w").close(); os.makedirs(WEB + "/leads/.well-known", exist_ok=True); open(WEB + "/leads/.well-known/openid-configuration.leads", "w").write(GOOD + "/.well-known/openid-configuration")
for i in [f"{HERE_IS}/{x}" for x in ("other", "away", "plain", "empty", "mute", "big", "broken", "slow", "leads", "none", "good?x", "good#x")] + ["", "x", "http://127.0.0.1:18443/good", "file:///etc/passwd", "https://127.0.0.1:18444/x", "https://user:pass@127.0.0.1:18443/good", "https://10.0.0.1:1/x"]:
    s, n, t = make("drew", issuer=i); is_(f"no issuer {i}", (True, None), (s in (200, 400), n))
st.unchanged("bad issuers and rules")
issuer("good", keys=[jwk("rs", use="enc"), jwk("es", alg="ES384"), jwk("ed", kid="x")]); time.sleep(1.2); is_("keys for something else", [401] * 3, [call(signed(n, claims())) for n in ("rs", "es", "ed")]); issuer("good", keys=[jwk("es")]); time.sleep(1.2); is_("a key that was taken back", [401, 200], [call(signed("rs", claims())), call(signed("es", claims()))]); issuer("good"); time.sleep(1.2)
# whose they are
st.now()
for who in (None, "robin"):
    for p, f in ((f"{AT}/generic/{I}", None), (f"{AT}/generic/{I}", {"name": "mine", "issuer": GOOD, "claim_rules": '{"rules":[]}', "resource": "all", "scope": "all"}), (f"{AT}/delete", {"id": I})): s, t, to = page(who, p, f); is_(f"{who} {p}", False, AUD in t or s == 200 and not p.endswith("/delete"))
is_("another site", {403}, {page("drew", p, {"id": I}, **other_site)[0] for p in (AT + "/delete", f"{AT}/generic/{I}", f"{AT}/generic/new")}); is_("a repository robin can't see", None, make("robin", resource="repo-specific", selected_repo="drew/hid", scope=["read:repository"])[1])
is_("nor a workflow's there", None, make("robin", "forgejo-actions-local", source_repo="drew/hid")[1]); is_("by its number at the other way", 404, page("drew", f"{AT}/forgejo-actions-local/{I}")[0]); is_("a scope that isn't one", None, make("drew", scope=["everything"])[1]); is_("no administrator's scope for others", False, "read:admin" in page("robin", AT + "/generic/new")[1])
x = page("drew", AT + "/generic/new?" + urllib.parse.urlencode({"name": '"><script>alert(1)</script>', "issuer": '"><img src=x>', "claim_rules": "</textarea><script>"}))[1]; is_("what an address fills in stays text", [False] * 3, [y in x for y in ("<script>alert(1)", "<img src=x>", "</textarea><script>")]); st.unchanged("others'")
# workflows of this server
api("all", "POST", "user/repos", {"name": "acts", "auto_init": True, "default_branch": "main"}); api("all", "PATCH", "repos/drew/acts", {"has_actions": True})
v = rn.Runner(B).call("Register", {"name": "near", "token": json.loads(api("all", "GET", "repos/drew/acts/actions/runners/registration-token", None, False)[1])["token"], "labels": ["docker"]})["runner"]; near = rn.Runner(B, v["uuid"], v["token"])
is_("a workflow", 201, api("all", "POST", "repos/drew/acts/contents/.forgejo/workflows/ci.yml", {"content": b64("on: push\nenable-openid-connect: true\njobs: {a: {runs-on: docker, steps: [{run: ls}]}}\n"), "message": "x", "branch": "main"}))
s, li, la = make("drew", "forgejo-actions-local", source_repo="drew/acts", workflow_file="ci.yml", git_ref="refs/heads/*", event="push"); is_("one for it", 303, s); s, _, lb = make("drew", "forgejo-actions-local", source_repo="drew/acts", workflow_file="other.yml"); s, _, lc = make("drew", "forgejo-actions-local", source_repo="drew/hid")
task = None
for _ in range(100):
    if task := next(iter(near.fetch()), None): break
    time.sleep(.2)
c = rn.plain(task["context"])
def own(audience): s, _, b = rn.web(B, "GET", c["forgejo_actions_id_token_request_url"] + "&audience=" + urllib.parse.quote(audience), Authorization="Bearer " + c["gitea_runtime_token"]); return json.loads(b)["value"] if s == 200 else str(s)
is_("its token is drew's", [200, 401, 401, 401], [call(own(x)) for x in (la, lb, lc, AUD)]); h, p, z = own(la).split("."); q = json.loads(base64.urlsafe_b64decode(p + "==")); is_("not signed by somebody else", 401, call(signed("rs", q, kid=json.loads(base64.urlsafe_b64decode(h + "=="))["kid"]))); is_("the page shows it", True, "drew/acts" in page("drew", f"{AT}/forgejo-actions-local/{li}")[1])
is_("gone", 200, page("drew", AT + "/delete", {"id": I})[0]); is_("its tokens too", 401, call(signed("rs", claims())))
# who may be asked
begin(LOCAL.replace("ALLOW_LOCALNETWORKS = true\nALLOWED_DOMAINS = 127.0.0.1\n", "")); n = asked(); is_("nothing inside is asked", (None, n), (make("drew")[1], asked()))
begin(LOCAL + "BLOCKED_DOMAINS = 127.0.*\n"); n = asked(); is_("nor who is blocked", (None, n), (make("drew")[1], asked()))
del os.environ["FORGERBIL_CA"]; begin(LOCAL + "[webhook]\nSKIP_TLS_VERIFY = true\n"); n = asked(); is_("nor by a certificate nobody knows, whatever webhooks skip", (None, n), (make("drew")[1], asked()))
done()
