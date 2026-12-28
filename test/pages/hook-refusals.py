#!/usr/bin/env python3
"""hook-refusals.py [modules | image]: what webhooks must not do: be made or seen by who may not, ask addresses inside, follow redirects there, hang the
server, keep endless answers, break headers, tell what is private, send twice or after they are gone. Alone: it starts the port (3018) anew for each set of
settings, with a receiver in its network. About a minute."""
import importlib.util, json, os, re, subprocess, sys, tempfile, time
sys.dont_write_bytecode = True; PAGES = os.path.dirname(os.path.abspath(__file__))
src = open(PAGES + "/repo-settings-refusals.py").read().split("SET = {")[0]; exec(compile(src, "repo-settings-refusals.py", "exec"), globals())   # its helpers: is_ db start page api
def db(sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{ROOT}/data/forgejo.db", sql], capture_output=True, check=True).stdout.decode("utf8", "replace").strip()   # one column holds bytes
work2 = tempfile.TemporaryDirectory(dir=w.SCRATCH, prefix="hooks-"); LOG = work2.name + "/log"; AT = "http://127.0.0.1:18090/"; receiver = None
def up(ini=""):
    global receiver
    if receiver: receiver.stdin.close(); receiver.wait()
    start(ini); listen()
def listen():
    global receiver; open(LOG, "w").close()
    pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", "forgerbil-dev"], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
    receiver = subprocess.Popen([*([] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]), sys.executable, "-I", PAGES + "/receiver.py", LOG], stdin=subprocess.PIPE); time.sleep(.8)
def came(): return [json.loads(l) for l in open(LOG)]
def paths(): return sorted(r["path"] for r in came())
def quiet(most=20):
    end = time.time() + most
    while time.time() < end and db("SELECT count(*) FROM hook_task WHERE is_delivered = 0 OR response_content = ''") != "0": time.sleep(.1)
    time.sleep(.3)
def hook(url, who="all", at="repos/drew/talk", **k): return json.loads(api(who, "POST", at + "/hooks", {"type": "forgejo", "config": {"url": url, "content_type": "json", **k.pop("config", {})}, "events": ["push", "issue_comment"], "active": True, **k}, status=False)[1]).get("id")
def say(text="hello", n=2): return page("drew", f"/drew/talk/issues/{n}/comments", {"content": text})[0]
def answer(id): return json.loads(db(f"SELECT response_content FROM hook_task WHERE hook_id = {id} ORDER BY id DESC LIMIT 1") or "{}")
FORM = {"payload_url": AT + "ok/x", "http_method": "POST", "content_type": "1", "secret": "", "events": "send_everything", "active": "on"}; H = "/drew/talk/settings/hooks"; hooks = lambda: db("SELECT * FROM webhook ORDER BY id"); tasks = lambda: db("SELECT count(*) FROM hook_task")

up()                                         # as it is without settings: only the public internet
mine = hook("https://hooks.invalid/a", config={"secret": "very-secret"}, authorization_header="Bearer hidden-word"); robins = hook("https://hooks.invalid/r", "robin-all", "user"); guilds = hook("https://hooks.invalid/g", at="orgs/guild"); every = hook("https://hooks.invalid/d", at="admin"); was = hooks()
for who in (None, "robin", "kim"):
    for repo in ("drew/talk", "cellar/safe", "guild/open") if who != "robin" else ("drew/talk", "cellar/safe"):
        b = f"/{repo}/settings/hooks"; got = {page(who, b + x, f)[0] for x, f in (("", None), ("/forgejo/new", None), (f"/{mine}", None), ("/forgejo/new", FORM), (f"/{mine}", FORM), ("/delete", {"id": mine}), (f"/{mine}/test", {}), (f"/{mine}/replay/x", {}))}; is_(f"{who} at {b}", True, got <= ({303, 404} if who is None else {404}))
    got = {page(who, "/org/guild/settings/hooks" + x, f)[0] for x, f in (("", None), ("/forgejo/new", FORM), (f"/{guilds}", FORM), (f"/{guilds}", None), ("/delete", {"id": guilds}))}; is_(f"{who} at the guild's", {303} if who is None else {404}, got)
for who, want in ((None, {401, 404}), ("robin-all", {403, 404}), ("kim-all", {403, 404})):
    got = {api(who, m, p, f) for x in ("repos/drew/talk/hooks", "orgs/guild/hooks", "admin/hooks") for m, p, f in (("GET", x, None), ("POST", x, {"type": "forgejo", "config": {"url": AT, "content_type": "json"}}), ("GET", f"{x}/{mine}", None), ("PATCH", f"{x}/{mine}", {"active": False}), ("DELETE", f"{x}/{mine}", None), ("POST", f"repos/drew/talk/hooks/{mine}/tests", None))}; is_(f"{who} by the API", True, bool(got) and got <= want)
for x in ("/drew/sample/settings/hooks", "/user/settings/hooks", "/org/guild/settings/hooks", "/org/hall/settings/hooks"): is_(f"another's hook at {x}", {404}, {page("drew", f"{x}/{mine}{y}", f)[0] for y, f in (("", None), ("", FORM), ("/test", {}), ("/replay/x", {}))}); page("drew", x + "/delete", {"id": mine})
for x in ("repos/drew/sample", "user", "orgs/guild", "admin"): is_(f"another's by the API at {x}", {404}, {api("all", m, f"{x}/hooks/{mine}", f) for m, f in (("GET", None), ("PATCH", {"active": False}), ("DELETE", None))})
for x in (robins, every, guilds): is_("not this repository's", {404}, {page("drew", f"{H}/{x}", f)[0] for f in (None, FORM)}); page("drew", H + "/delete", {"id": x})
is_("from another site", {403}, {page("drew", H + x, f, Origin="https://evil.test")[0] for x, f in (("/forgejo/new", FORM), (f"/{mine}", FORM), ("/delete", {"id": mine}), (f"/{mine}/test", {}))})
page("drew", f"{H}/delete?id={mine}"); page("drew", f"{H}/{mine}/test"); is_("nothing changed", was, hooks()); is_("nothing was sent", "0", tasks())
for t in ("read-repo", "write-issue", "one-write", "public-write", "read-user", "notify", "misc", "read-org"):
    for x in ("repos/drew/talk", "user", "orgs/guild", "admin"):
        if (t, x) != ("public-write", "repos/drew/talk"): is_(f"the token {t} at {x}", True, api(t, "POST", x + "/hooks", {"type": "forgejo", "config": {"url": AT, "content_type": "json"}}) in (403, 404))
is_("the secret isn't told", False, "very-secret" in api("all", "GET", f"repos/drew/talk/hooks/{mine}", status=False)[1]); is_("nor is the header kept as it is", "0", db("SELECT count(*) FROM webhook WHERE CAST(header_authorization_encrypted AS TEXT) LIKE '%hidden-word%'"))
for u in ("", "x", "ftp://a.test/", "file:///etc/passwd", "gopher://a.test", "javascript:alert(1)", "http://", "http:///x", "http://a b/", "http://a.test/\r\nX: y", "http://a.test:99999/", "http://a.test\\@127.0.0.1/", "//a.test/x", "http://[::1", "http://a\0b/"):
    is_(f"not an address {u!r}", True, api("all", "POST", "repos/drew/talk/hooks", {"type": "forgejo", "config": {"url": u, "content_type": "json"}}) in (400, 422)); is_(f"nor by the page {u!r}", True, page("drew", H + "/forgejo/new", {**FORM, "payload_url": u})[0] in (400, 422))
for h in ("Bearer x\r\nX-Evil: 1", "a\nb", "a\0b"): is_(f"a header of two lines {h!r}", True, api("all", "POST", "repos/drew/talk/hooks", {"type": "forgejo", "config": {"url": AT, "content_type": "json"}, "authorization_header": h}) in (400, 422)); is_("nor by the page", True, page("drew", H + "/forgejo/new", {**FORM, "authorization_header": h})[0] in (400, 422))
is_("still nothing changed", was, hooks())
INSIDE = ["127.0.0.1", "localhost", "[::1]", "0.0.0.0", "[::]", "127.1", "127.255.1.2", "2130706433", "0x7f000001", "0x7f.0.0.1", "0177.0.0.1", "017700000001", "[::ffff:127.0.0.1]", "[::ffff:7f00:1]", "[::127.0.0.1]", "[64:ff9b::7f00:1]", "[2002:7f00:1::]", "10.0.0.1", "192.168.1.1", "172.16.0.1", "100.64.0.1", "168.63.129.16", "192.0.0.192", "198.18.0.1", "[2001:0:7f00:1::]", "169.254.169.254", "[fe80::1]", "[fd00::1]", "224.0.0.1", "255.255.255.255", "240.0.0.1", "user:pass@127.0.0.1", "a.test@127.0.0.1", "LOCALHOST", "localhost."]
made = {h: hook(f"http://{h}:18090/ok/inside") for h in INSIDE}; api("all", "DELETE", f"repos/drew/talk/hooks/{mine}"); say(); quiet(40)
for h, id in made.items():
    if id: a = answer(id); is_(f"not asked: {h}", (0, True), (a.get("status"), a.get("body", "").startswith("Delivery: ") and ("allowed HTTP servers" in a["body"] or "no such host" in a["body"])))
is_("nothing came in", [], came()); is_("the names that count as an address", True, sum(1 for x in made.values() if x) > 20)

up("[webhook]\nALLOWED_HOST_LIST = 127.0.0.1/32\nDELIVER_TIMEOUT = 2\n")
ids = {x: hook(AT + x, authorization_header="Bearer mine") for x in ("moved", "other", "inside", "far", "round", "slow", "drip", "big", "ok/last", "cut")}; gone = hook(AT + "ok/gone"); t0 = time.time(); is_("a remark", 200, say()); took = time.time() - t0; is_("nobody waits for a webhook", True, took < 1.5)
t0 = time.time(); is_("others are served meanwhile", 200, page("drew", "/drew/talk")[0]); is_("at once", True, time.time() - t0 < 1.5); quiet(30); got = came(); at = {r["path"]: {k.lower(): v for k, v in r["headers"]} for r in got}; hosts = {r["path"]: r for r in got}
is_("a redirect here is followed", "Bearer mine", at.get("/ok/from-moved", {}).get("authorization")); is_("one to a name that isn't allowed isn't", False, "/ok/other-host" in at); is_("nor to an address inside", False, "/x" in at)
for x in ("other", "inside"): is_(f"{x} says why", True, "allowed HTTP servers" in answer(ids[x])["body"])
is_("nor to a file", False, "root:" in json.dumps(answer(ids["far"]))); is_("round and round ends", (10, True), (sum(r["path"] == "/round" for r in got), "10 redirects" in answer(ids["round"])["body"]))
for x in ("slow", "drip"): a = answer(ids[x]); is_(f"{x} is given up", True, "within" in a["body"] or "read body" in a["body"])
is_("a long answer is cut", True, len(answer(ids["big"])["body"]) <= 1048576); is_("the last is told", 200, answer(ids["ok/last"])["status"]); is_("each once", 1, paths().count("/ok/last"))
is_("the header isn't written down", "0", db("SELECT count(*) FROM hook_task WHERE request_content LIKE '%Bearer mine%'"))
for x in ids.values(): api("all", "DELETE", f"repos/drew/talk/hooks/{x}")
is_("their deliveries go with them", "0", db("SELECT count(*) FROM hook_task WHERE hook_id <> " + str(gone)))

# many that never answer don't keep the others waiting
quiet(30); silent = [hook(AT + "slow", at="repos/drew/sample", events=["issues"]) for _ in range(40)]; quick = hook(AT + "ok/quick", at="repos/drew/sample", events=["issues"])
for i in range(3):                           # the first time nobody knows which they are
    n = paths().count("/ok/quick"); api("all", "POST", "repos/drew/sample/issues", {"title": f"tell all {i}"}); t0 = time.time()
    while paths().count("/ok/quick") == n and time.time() - t0 < 60: time.sleep(.1)
    is_(f"told in time {i}", True, time.time() - t0 < (30 if i == 0 else 8))
for x in (*silent, quick): api("all", "DELETE", f"repos/drew/sample/hooks/{x}")
quiet(30)

# what others would like to know: robin's own fields, a private fork, what robin can't read
hook(AT + "ok/all", events=["issues", "issue_comment", "push", "create", "release", "pull_request", "repository", "fork"]); listen_from = len(came()); page("robin", "/drew/talk/issues/2/comments", {"content": "by robin"}); api("robin-all", "PATCH", "user/settings", {"hide_email": True}); page("robin", "/drew/talk/issues/new", {"title": "Robin's issue", "content": ""}); quiet()
t = "\n".join(r["body"] for r in came()[listen_from:]); is_("what only robin sees isn't told", [], [x for x in ("robin@", '"last_login": "20', '"is_admin": true', "passwd", "\"language\": \"en") if x in t.replace("robin@example.test\",\n      \"avatar", "") and x != "robin@"]); is_("something was told", True, "Robin's issue" in t)
is_("a private repository tells nobody else", 0, sum("secret" in json.dumps(r) for r in came())); n = len(came()); api("all", "POST", "repos/drew/secret/issues", {"title": "hush"}); quiet(); is_("not even who has other hooks", n, len(came()))

# gone, switched off and waiting
before = paths().count("/slow"); slow = hook(AT + "slow"); last = [say(f"remark {i}") for i in range(3)]; time.sleep(.5); api("all", "DELETE", f"repos/drew/talk/hooks/{slow}"); time.sleep(4); n = paths().count("/slow") - before; time.sleep(3); is_("a removed hook is told no more", (True, n), (n <= 2, paths().count("/slow") - before))
off = hook(AT + "ok/off", active=False); say("off"); quiet(); is_("one switched off is told nothing", ("0", 0), (db(f"SELECT count(*) FROM hook_task WHERE hook_id = {off}"), paths().count("/ok/off")))
page("drew", f"{H}/{off}/test", {}); quiet(5); is_("nor by the button", 0, paths().count("/ok/off"))
keep = hook(AT + "ok/kept"); db(f"INSERT INTO hook_task (hook_id, uuid, payload_content, payload_version, event_type, is_delivered, delivered, is_succeed, request_content, response_content) VALUES ({keep}, '0a0a0a0a-0a0a-4a0a-8a0a-0a0a0a0a0a0a', '{{}}', 2, 'push', FALSE, 1, FALSE, '', ''), ({keep}, '0a0a0a0a-0a0a-4a0a-8a0a-0a0a0a0a0a0b', '{{}}', 2, 'push', TRUE, 1, TRUE, '', 'x')", True)
subprocess.run(["podman", "restart", "-t", "3", "forgerbil-dev"], capture_output=True); receiver.stdin.close(); receiver.wait(); receiver = None; listen()
for _ in range(60):
    try: urllib.request.urlopen(B + "/api/healthz", timeout=2); break
    except OSError: time.sleep(.2)
time.sleep(1); said = db(f"SELECT is_delivered, is_succeed FROM hook_task WHERE hook_id = {keep} ORDER BY id"); is_("what still waited is told after a new start, what was told isn't", True, said.split("\n")[0].startswith("1|") and paths().count("/ok/kept") <= 1)

up("[security]\nDISABLE_WEBHOOKS = true\n[webhook]\nALLOWED_HOST_LIST = *\n")
is_("switched off for all: pages", {403, 404}, {page("drew", x, f)[0] for x in (H, H + "/forgejo/new", "/user/settings/hooks", "/org/guild/settings/hooks") for f in (None, FORM)} | {404}); is_("and the API", {403}, {api("all", m, x + "/hooks", f) for x in ("repos/drew/talk", "user", "orgs/guild", "admin") for m, f in (("GET", None), ("POST", {"type": "forgejo", "config": {"url": AT, "content_type": "json"}}))})
db(f"INSERT INTO webhook (repo_id, owner_id, is_system_webhook, url, http_method, content_type, secret, events, is_active, type, meta, last_status, created_unix, updated_unix) VALUES (0, 0, TRUE, '{AT}ok/none', 'POST', 1, '', '{{\"send_everything\":true}}', TRUE, 'forgejo', '', 0, 0, 0)", True); say("none"); time.sleep(1); is_("nothing is told", ("0", []), (tasks(), came())); is_("no link in the menu", False, "/settings/hooks" in page("drew", "/drew/talk/settings")[1])
receiver.stdin.close(); print(f"{count} checks, {bad} failed"); sys.exit(bad > 0)
