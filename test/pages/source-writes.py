#!/usr/bin/env python3
"""source-writes.py [-v]: writes.py for accounts that come from elsewhere: sources made, changed and deleted by administrators, signing in with a directory's
passwords and through services, linking accounts, groups that become teams, the task that brings everybody over. After tools/ref-copy.sh and a fresh port,
both with FORGERBIL_INI=test/pages/sources.ini, and test/data/make-orgs.py in the reference; the other servers are elsewhere.py, in each server's own network."""
import http.cookiejar, importlib.util, json, os, re, subprocess, sys, time, urllib.parse, urllib.request
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
h = load("hook-writes"); w, words, get = h.w, h.words, h.get; D, R, K, N = "drew", "robin", "kim", None; HERE = os.path.dirname(os.path.abspath(__file__)); running = []; o = {}
api = load("api-writes"); api.w = w; ask = api.ask
def listen():
    for b, c in h.CONTAINER.items():
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
        p = subprocess.Popen([*([] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]), sys.executable, "-I", HERE + "/elsewhere.py"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); p.stdout.readline(); running.append(p)
def visitor(base, who): return o.get((base, who)) or o.setdefault((base, who), urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()), w.Stay()))
def signed(base, who): return o.get((base, "as " + who)) or o.setdefault((base, "as " + who), w.signed(base, who))
def opener(base, who): return signed(base, who[3:]) if who.startswith("as ") else visitor(base, who)
def host(s): return re.sub(r"(mapping is invalid:|Oauth2QuotaGroupMap:|OpenID Connect Provider:).*?(?= marked:)", r"\1", re.sub(r"localhost(:|%3A)\d+", "HOST", s or ""))
def go(base, who, method, path, form=None):
    st, ct, loc, body = w.send(opener(base, who), base, method, path, form, "form"); return st, host(loc), body.decode("utf8", "replace")
def myself(base, who):
    st, loc, body = go(base, who, "GET", "/user/settings"); m = re.search(r'name="name"[^>]*value="([^"]*)"|value="([^"]*)"[^>]*name="name"', body); return (m[1] or m[2]) if m else f"nobody ({st} {loc})"
def shown(base, who, said):                  # where they end, what the page says, and who they are then
    st, loc, body = said; out = [f"{st} {loc}"]
    if st in (302, 303, 307) and loc.startswith("/"): st, loc, body = go(base, who, "GET", loc); out.append(f"{st} {loc}")
    out.append(words(body) if st == 200 else ""); t = re.search(r"<title>(.*?)</title>", body, re.S); out.append(re.sub(r"\s+", " ", t[1]).strip() if t and st == 200 else ""); return host(re.sub(r"(state|code_challenge)=[^& ]+", r"\1=X", " / ".join(out)))
def step(says):
    def make(f): f.__doc__ = says; return f
    return make
def name(who, password="directory-Pass1", visitor_="", **more):
    @step(f"{visitor_ or who} signs in as {who} {more}")
    def f(base): v = visitor_ or "in " + who; r = shown(base, v, go(base, v, "POST", "/user/login", {"user_name": who, "password": password, **more})); return (0, None, None, r + " = " + myself(base, v))
    return f
def trip(source, who, v=None, wrong="", state=None, prompt="", error=""):   # there and back
    v = v or "by " + who
    @step(f"{v} by {source} as {who}{wrong} {state or ''} {prompt} {error}")
    def f(base):
        st, loc, body = go(base, v, "GET", f"/user/oauth2/{source}" + (f"?prompt={prompt}" if prompt else "")); q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(loc).query)); there = f"{st} " + re.sub(r"(state|code_challenge)=[^&]+", r"\1=X", loc)
        if "state" not in q: return (0, None, None, there + " " + (words(body) if st == 200 else ""))
        back = {"code": who + wrong + ":" + q.get("code_challenge", ""), "state": state or q["state"]} if not error else {"error": error, "state": q["state"]}
        r = shown(base, v, go(base, v, "GET", f"/user/oauth2/{source}/callback?" + urllib.parse.urlencode(back)))
        return (0, None, None, there + "\n" + r + " = " + myself(base, v))
    return f
def page(who, path, part=None):
    @step(f"{who} sees {path}")
    def f(base):
        st, loc, body = go(base, who, "GET", path); i = body.find('role="main"') if part is None else body.find(part); body = body[max(i, 0):body.find("page-footer")]
        body = re.sub(r'datetime="[^"]*"[^>]*>[^<]*', "TIME", host(body)); return (st, None, loc, "\n".join(x for x in (re.sub(r"\s+", " ", l).strip() for l in re.sub(r">\s*<", ">\n<", body).split("\n")) if x and "data-value=\"twitter\"" not in x))
    return f
def do(who, path, form=None, method="POST"):
    @step(f"{who} {method} {path} {str(form)[:80]}")
    def f(base): return (0, None, None, shown(base, who, go(base, who, method, path, form if form is not None else {})))
    return f
@step("Forgejo gives the number of a service that couldn't be asked to nobody else")
def bump(base):
    if base == w.OURS: subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "INSERT INTO login_source (type, name, cfg) VALUES (6, 'x', '{}'); DELETE FROM login_source WHERE name = 'x'"], check=True)
    return (0, None, None, "")
def refused(f):                              # Forgejo often answers 500: that nobody comes in is what counts
    def g(base): r = f(base); return (0, None, None, "nobody" if "= nobody" in r[3] or r[3][:3] in ("404", "500") else r[3])
    g.__doc__ = f.__doc__; return g
def new(**k): return do("as drew", "/admin/auths/new", {"is_active": "on", **{a: str(b) for a, b in k.items()}})
def change(id, **k): return do("as drew", f"/admin/auths/{id}", {"id": str(id), "is_active": "on", **{a: str(b) for a, b in k.items()}})
BASE = "dc=example,dc=test"; PEOPLE = "ou=people," + BASE; AT = "http://127.0.0.1:18091"; TEAMS = json.dumps({"smiths": {"guild": ["coders", "readers"]}, "bosses": {"guild": ["chiefs"], "nowhere": ["x"]}, "idle": {"guild": ["readers"]}})
BIND = dict(type=2, name="directory", host="127.0.0.1", port=18389, security_protocol=0, bind_dn="cn=asker," + BASE, bind_password="directory-Pass1", user_base=PEOPLE, filter="(&(objectClass=person)(uid=%s))", admin_filter="(role=admin)", restricted_filter="(role=few)",
  attribute_username="uid", attribute_name="givenName", attribute_surname="sn", attribute_mail="mail", attribute_ssh_public_key="sshPublicKey", use_paged_search="on", search_page_size=50, is_sync_enabled="on")
GROUPS = dict(groups_enabled="on", group_dn="ou=groups," + BASE, group_filter="(objectClass=group)", group_member_uid="member", user_uid="dn", group_team_map=json.dumps({f"cn=smiths,ou=groups,{BASE}": {"guild": ["coders"]}, f"cn=idle,ou=groups,{BASE}": {"guild": ["readers"]}}), group_team_map_removal="on")
SIMPLE = dict(type=5, name="simple", host="127.0.0.1", port=18389, security_protocol=0, user_dn=f"uid=%s,{PEOPLE}", filter="(uid=%s)", attribute_name="givenName", attribute_surname="sn", attribute_mail="mail", user_base="")
OPEN = dict(type=6, name="house", oauth2_provider="openidConnect", oauth2_key="forge", oauth2_secret=" service secret/1+ ", open_id_connect_auto_discovery_url=AT + "/.well-known/openid-configuration", oauth2_scopes="email, profile,", oauth2_group_claim_name="groups",
  oauth2_admin_group="bosses", oauth2_restricted_group="few", oauth2_group_team_map=TEAMS, oauth2_group_team_map_removal="on", oauth2_dyn_group_maps='["{org}:{team}"]')
TEA = dict(type=6, name="Tea & biscuits", oauth2_provider="gitea", oauth2_key="forge", oauth2_secret="service secret/1+", oauth2_use_custom_url="on", oauth2_auth_url=AT + "/login?x=1", oauth2_token_url=AT + "/token", oauth2_profile_url=AT + "/api/v1/user", oauth2_icon_url="https://example.test/<i>.png")
HUB = dict(type=6, name="github", oauth2_provider="github", oauth2_key="forge", oauth2_secret="service secret/1+", oauth2_use_custom_url="on", oauth2_auth_url=AT + "/authorize", oauth2_token_url=AT + "/token", oauth2_profile_url=AT + "/user", oauth2_email_url=AT + "/user/emails", oauth2_scopes="user:email")
@step("the task that brings everybody over")
def sync(base): r = go(base, "as drew", "POST", "/admin", {"op": "sync_external_users"}); time.sleep(3); return (0, None, None, f"{r[0]} {r[1]}")
def basic(who, password, path="/api/v1/user"):
    @step(f"{who} by the API: {path}")
    def f(base):
        import base64; q = urllib.request.Request(base + path, headers={"Authorization": "Basic " + base64.b64encode(f"{who}:{password}".encode()).decode()})
        try: r = urllib.request.urlopen(q, timeout=20); return (r.status, None, None, str(json.loads(r.read()).get("login")))
        except urllib.error.HTTPError as e: return (e.code, None, None, "")
    return f
SIGNUP = lambda v, n, e, **k: do(v, "/user/link_account_signup", {"user_name": n, "email": e, **k}); SIGNIN = lambda v, n, p: do(v, "/user/link_account_signin", {"user_name": n, "password": p})
STEPS = [
  page("as drew", "/admin/auths"), page("as drew", "/admin/auths/new"), do("as robin", "/admin/auths/new", {"type": "2"}), page("out", "/user/login"),
  # what can't be a source
  new(type=2, name=""), new(type=2, name="x" * 31), new(**{**BIND, "group_team_map": "{"}), new(**{**OPEN, "open_id_connect_auto_discovery_url": "ftp://x"}), new(**{**OPEN, "open_id_connect_auto_discovery_url": AT + "/broken"}), new(**{**OPEN, "oauth2_group_team_map": "[1]"}), new(**{**OPEN, "oauth2_quota_group_map": "[1]"}),
  bump, new(**BIND), new(**BIND), page("as drew", "/admin/auths/2"), page("as drew", "/admin/auths"),
  # the directory
  name("alice"), name("alice", "wrong", visitor_="not alice"), name("Alice", visitor_="alice again"), name("boss"), name("little"), name("nomail"), name("twice"), name("nobody"), name("al*"), name("robin"), name("robin", w.PASS, visitor_="robin of here"), name("alice", "", visitor_="nor alice"),
  basic("alice", "directory-Pass1"), basic("alice", "wrong"), change(2, **BIND, **GROUPS), name("alice", visitor_="alice, thirdly"), name("little", visitor_="little again"), name("nomail", visitor_="nomail again"), change(2, **{**BIND, "restricted_filter": "", "admin_filter": "(role=none)"}), name("boss", visitor_="boss again"),
  sync, new(**SIMPLE), change(2, **{**BIND, "name": "directory", "is_active": ""}), refused(name("alice", visitor_="alice, shut out")),
  do("as drew", "/admin/auths/2/delete"), do("as drew", "/admin/users/new", {"login_type": "5-3", "login_name": "twice", "user_name": "double", "email": "double@example.test", "password": "", "visibility": "0"}), name("double"), do("as drew", "/admin/users/new", {"login_type": "5-3", "login_name": "x", "user_name": "alice", "email": "y@example.test", "visibility": "0"}),
  # services
  new(**OPEN), new(**TEA), new(**HUB), page("as drew", "/admin/auths/4"), page("as drew", "/admin/auths/5"), page("as drew", "/admin/auths/6"), page("out", "/user/login"), page("out", "/user/sign_up"), page("as robin", "/user/settings/security"),
  trip("house", "zoe"), page("by zoe", "/user/link_account"), SIGNUP("by zoe", "Zoe", "nonsense"), SIGNUP("by zoe", "robin", "zoe@service.test"), SIGNUP("by zoe", "zoe", "robin@example.test"), SIGNUP("by zoe", "zoe", "zoe@service.test"), trip("house", "zoe", "zoe again"), page("zoe again", "/user/settings/security"),
  trip("house", "max"), SIGNUP("by max", "max", "max@service.test"), trip("house", "max", "max again"), trip("house", "ann"), SIGNIN("by ann", "kim", "wrong"), SIGNIN("by ann", "kim", w.PASS), trip("house", "ann", "ann again"), trip("house", "kimmy"), page("by kimmy", "/user/link_account"),
  trip("house", "rob", "as robin"), page("as robin", "/user/settings/security"), trip("house", "rob", "rob again"), trip("Tea%20%26%20biscuits", "rob", "as robin"), trip("github", "max", "by hub"), refused(trip("github", "rob", "hub's rob")),
  # what must not work, or ends well
  refused(trip("nothing", "zoe")), refused(trip("house", "zoe", "bad 1", wrong="!issuer")), refused(trip("house", "zoe", "bad 2", wrong="!audience")), refused(trip("house", "zoe", "bad 3", wrong="!old")), refused(trip("house", "zoe", "bad 4", wrong="!subject")), refused(trip("house", "nobody", "bad 5")),
  trip("house", "zoe", "no 1", error="access_denied"), trip("house", "zoe", "no 2", error="temporarily_unavailable"), trip("house", "zoe", "no 3", error="login_required"), trip("house", "zoe", "no 4", error="login_required", prompt="none"),
  change(4, **{**OPEN, "oauth2_required_claim_name": "allowed", "oauth2_required_claim_value": "yes"}), trip("house", "zoe", "claim 1"), trip("house", "ann", "claim 2"), change(4, **{**OPEN, "oauth2_attribute_ssh_public_key": "keys"}), trip("house", "ann", "keys 1"),
  do("as robin", "/user/settings/security/account_link", {"id": "4"}), do("as robin", "/user/settings/security/account_link", {"id": "4"}), do("as robin", "/user/settings/security/account_link", {"id": "x"}), trip("house", "rob", "rob, later"),
  do("as drew", "/admin/auths/4/delete"), do("as drew", "/admin/auths/6/delete"), change(5, **{**TEA, "is_active": ""}), refused(trip("Tea%20%26%20biscuits", "rob", "too late")),
  ask("all", "POST", "admin/users", {"username": "byapi", "email": "byapi@example.test", "must_change_password": False, "source_id": 3, "login_name": "boss"}), ask("all", "PATCH", "admin/users/byapi", {"source_id": 4, "login_name": "1001"}), ask("all", "POST", "admin/users", {"username": "byapi2", "email": "byapi2@example.test", "source_id": 99, "login_name": "boss"}),
  ask("all", "GET", "admin/users?source_id=3"), page("as drew", "/admin/users/7"),
]
w.TABLES = "user email_address login_source external_login_user team_user org_user public_key user_redirect".split(); w.PAGES = []; w.BY_ID = "user login_source".split()
w.IGNORED = ("passwd", "passwd_hash_algo", "salt", "rands", "avatar", "theme", "is_uploaded", "uploaded_unix", "created_unix", "updated_unix", "last_login_unix", "access_token", "refresh_token", "expires_at", "access_token_secret", "language")
def label(folder, text): text = re.sub(r'(\\*"(?:exp|iat)\\*"[:,] ?)\d+', r"\1N", text); return re.sub(r'(BindPasswordEncrypt\\*": ?\\*")[0-9a-f]+', r"\1SEALED", text)
w.LABEL = label
if __name__ == "__main__":
    try: sys.exit(w.main(STEPS, w.TABLES, w.PAGES, listen))
    finally: [p.stdin.close() for p in running]
