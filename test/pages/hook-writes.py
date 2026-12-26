#!/usr/bin/env python3
"""hook-writes.py [-v]: writes.py for webhooks: made, changed, tried and removed by the pages and by the API, of repositories, organisations, people and
everybody; then what has happened is told to a receiver in each server's own network, and what it got, what is written down of it and the pages are compared.
After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/hooks.ini. What each kind of event says: HOOKS=1 with the other tests."""
import collections, hashlib, hmac, importlib.util, json, os, re, subprocess, sys, tempfile, time, urllib.parse
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
m = load("repo-writes"); hooked = load("hooked"); w, f, p, ask, sent, get, rest = m.w, m.f, m.p, m.ask, m.sent, m.get, m.f.rest; D, R, N, K, A, B = "drew", "robin", None, "kim", m.A, m.B
HERE = os.path.dirname(os.path.abspath(__file__)); CONTAINER = {w.REF: "forgerbil-ref-copy", w.OURS: "forgerbil-dev"}; work = tempfile.TemporaryDirectory(dir=w.SCRATCH, prefix="hooks-"); LOG = {b: f"{work.name}/{w.FOLDER[b]}" for b in CONTAINER}; running = []
AT = "http://127.0.0.1:18090/"
def listen():
    for b, c in CONTAINER.items():
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
        open(LOG[b], "w").close(); running.append(subprocess.Popen([*([] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]), sys.executable, "-I", HERE + "/receiver.py", LOG[b]], stdin=subprocess.PIPE))
    time.sleep(1)
def got(base): return [json.loads(l) for l in open(LOG[base])]
def words(body):                             # of a page: what it says went wrong, and which fields it marks
    l = re.findall(r'(?s)<div[^>]*(?:flash-message|negative message)[^>]*>.*?</div>', body); marks = re.findall(r'(?s)<div class="[^"]*\bfield error[^"]*"[^>]*>.*?name="([^"]*)"', body)
    return "(a page) " + " | ".join(re.sub(r"\s+", " ", re.sub(r"<[^>]*>", "", x)).strip() for x in l) + " marked: " + " ".join(sorted(set(marks)))
f.words = words
def sent_all(base):
    end = time.time() + 30
    # what sourcehut isn't told of waits for ever in Forgejo: three seconds are enough for the rest of its deliveries
    t0 = time.time(); waits = lambda which: hooked.sql(w, base, f"SELECT count(*) FROM hook_task WHERE (is_delivered = FALSE OR (response_content = '' AND request_content <> '')) AND hook_id {which} (SELECT id FROM webhook WHERE type = 'sourcehut_builds')").strip() not in ("", "0")
    while time.time() < end and (waits("NOT IN") or (time.time() < t0 + 3 and waits("IN"))): time.sleep(.2)
    time.sleep(.5); return (0, None, None, "")
sent_all.__doc__ = "until all is sent"
TALK, MINE, GUILD = "/drew/talk/settings/hooks", "/user/settings/hooks", "/org/guild/settings/hooks"
def new(kind, at=TALK, who=D, meant=None, **k):
    base = {"active": "on", "events": "send_everything"}
    if kind in ("forgejo", "gitea"): base = {**base, "payload_url": AT + "ok/" + kind, "http_method": "POST", "content_type": "1", "secret": ""}
    elif kind == "gogs": base = {**base, "payload_url": AT + "ok/gogs", "content_type": "1", "secret": ""}
    elif kind == "telegram": base = {**base, "bot_token": "12:ab", "chat_id": "-5", "thread_id": ""}
    elif kind == "matrix": base = {**base, "homeserver_url": AT + "ok", "room_id": "!room:x", "access_token": "tok", "message_type": "1"}
    elif kind == "sourcehut_builds": base = {**base, "payload_url": AT + "ok/sourcehut", "manifest_path": ".build.yml", "visibility": "PRIVATE", "access_token": "tok"}
    elif kind == "packagist": base = {**base, "username": "u", "api_token": "t", "package_url": "https://p.test/x"}
    else: base = {**base, "payload_url": AT + "ok/" + kind, **({"channel": "#talk", "username": "bot", "icon_url": "", "color": ""} if kind == "slack" else {"username": "bot", "icon_url": ""} if kind == "discord" else {})}
    return sent(who, f"{at}/{kind}/new", {**base, **k}, meant)
def of(url, column="id"): return lambda base: f.ask(base, f"SELECT {column} FROM webhook WHERE url LIKE '%{url}' ORDER BY id LIMIT 1") or "0"
def at(who, method, path, number, body=None, meant=None):     # an address with a number (or two) that the database knows
    def step(base): r = path.replace("#", number(base)); return (ask(who, method, r, body, meant=meant) if method != "FORM" and method != "PAGE" else sent(who, r, body or {}, meant) if method == "FORM" else get(who, r))(base)
    step.__doc__ = f"{who} {method} {path} {str(body)[:100]}"; return step
def edit(url, kind, base=TALK, who=D, meant=None, **k): return at(who, "FORM", f"{base}/{kind}/#" if False else f"{base}/#", of(url), {"active": "on", "events": "send_everything", "payload_url": AT + "ok/" + kind, "http_method": "POST", "content_type": "1", **k}, meant)
def replay(url, who=D, base=TALK, meant=None):
    def step(base_): h = of(url)(base_); u = f.ask(base_, f"SELECT uuid FROM hook_task WHERE hook_id = {h} ORDER BY id LIMIT 1"); return sent(who, f"{base}/{h}/replay/{u}", {}, meant)(base_)
    step.__doc__ = f"{who} replays the first of {url}"; return step
C = lambda url, **k: {"type": "forgejo", "config": {"url": AT + url, "content_type": "json"}, "events": ["push"], "active": True, **k}
def conf(**k): c = {"url": AT + "ok/api", "content_type": "json", **k}; return {"type": "forgejo", "config": {a: b for a, b in c.items() if b is not None}}
API = "repos/drew/talk/hooks"
issue = lambda title, repo="/drew/talk", who=D, **k: sent(who, repo + "/issues/new", {"title": title, "content": "See #1", **k})
MANIFEST = """image: alpine/edge
packages:
  - go
sources:
  - https://git.sr.ht/~emersion/soju
  - https://other.test/x#v1
environment:
  ZED: "yes"
  GIT_REF: mine
  NUMBER: 012
tasks:
  - build: |
      cd soju
      go build ./...   # a remark
  - test: 'go test "x"'
triggers: [{action: email, condition: failure, to: "a <a@x.test>"}]
"""
STEPS = [
  # by the pages: each kind, then what is wrong with a form
  get(D, TALK), new("forgejo", secret="a secret", authorization_header="Bearer abc", branch_filter="{main,rel*}"), new("gitea", payload_url=AT + "ok/gitea?a=1&payload=x#y", http_method="GET", secret="s"), new("gogs", content_type="2", secret="gö"),
  *[new(k) for k in ("slack", "discord", "dingtalk", "telegram", "msteams", "feishu", "matrix", "wechatwork", "packagist")], new("nothing"), new("sourcehut_builds", secrets="on"), new("sourcehut_builds", payload_url=AT + "ok/sourcehut-other", manifest_path="builds/odd.yml", visibility="UNLISTED"), new("sourcehut_builds", payload_url=AT + "ok/sourcehut-none", manifest_path="not/there.yml", visibility="PUBLIC"),
  *[new("sourcehut_builds", **{k: v}) for k, v in (("manifest_path", ""), ("manifest_path", "/a"), ("manifest_path", "a/../b"), ("manifest_path", "a//b"), ("visibility", "SECRET"), ("visibility", ""), ("access_token", ""), ("payload_url", "x"))], new("forgejo", who=R), new("forgejo", who=N),
  new("forgejo", payload_url=""), new("forgejo", payload_url="ftp://x"), new("forgejo", payload_url="x"), new("forgejo", http_method=""), new("forgejo", http_method="PUT"), new("forgejo", content_type=""), new("gogs", content_type="0"), new("forgejo", branch_filter="[a"), new("slack", channel=""), new("slack", channel="a b"),
  new("slack", channel="##"), new("discord", username=""), new("discord", username="x" * 81), new("discord", icon_url="x"), new("discord", icon_url="https://x.test/" + "y" * 2048), new("telegram", bot_token=""), new("telegram", chat_id=""), new("matrix", homeserver_url=""), new("matrix", room_id=""), new("matrix", access_token=""),
  new("packagist", username=""), new("packagist", api_token=""), new("packagist", package_url=""), new("packagist", package_url="x"), new("dingtalk", payload_url="x"),
  new("forgejo", payload_url=AT + "ok/push", events="push_only", branch_filter="main"), new("forgejo", payload_url=AT + "ok/chosen", events="choose_events", issues="on", create="on", delete="on", release="on", repository="on", issue_comment="on"), new("forgejo", payload_url=AT + "ok/off", active=""),
  new("forgejo", payload_url=AT + "ok/none", events="choose_events"), new("forgejo", payload_url="http://name:pass%20word@127.0.0.1:18090/ok/person"), *[new("forgejo", payload_url=AT + x) for x in ("fail/x", "empty", "moved", "kept", "round", "slow", "cut")], new("forgejo", payload_url="http://127.0.0.1:1/closed"), new("forgejo", payload_url="http://10.9.9.9/private"),
  new("forgejo", MINE, payload_url=AT + "ok/mine"), new("forgejo", GUILD, payload_url=AT + "ok/guild"), new("forgejo", GUILD, R, payload_url=AT + "ok/no"), new("matrix", MINE, message_type="0", room_id="#a/b"), get(D, MINE), get(D, GUILD), get(R, GUILD), get(R, TALK), new("forgejo", MINE, R, payload_url=AT + "ok/robins"),
  # changing
  edit("ok/none", "forgejo", payload_url=AT + "ok/changed", events="choose_events", push="on", secret="new", authorization_header="Basic xyz", http_method="GET", content_type="2"), edit("ok/changed", "forgejo", payload_url=""), edit("ok/slack", "slack", channel="other", username="u2", icon_url="https://i.test/i", color="#ffffff"),
  edit("ok/slack", "slack", channel="no good"), edit("ok/changed", "forgejo", MINE), edit("ok/changed", "forgejo", who=R), edit("ok/mine", "forgejo", TALK), at(D, "PAGE", TALK + "/#", of("ok/changed")), at(D, "PAGE", MINE + "/#", of("ok/changed")), get(D, TALK + "/999"), get(D, TALK + "/x"),
  # what happens is told: the page's button first
  at(D, "FORM", TALK + "/#/test", of("ok/person")), at(D, "FORM", TALK + "/#/test", of("ok/off")), at(D, "FORM", MINE + "/#/test", of("ok/mine"), meant=(404, 404)), at(R, "FORM", TALK + "/#/test", of("ok/person")), at(D, "FORM", TALK + "/#/test", of("ok/mine"), meant=(500, 404)), sent_all,
  replay("ok/person"), replay("ok/person", R), replay("ok/person", base=MINE), sent_all, sent(D, TALK + "/1/replay/nothing", {}), 
  issue("Told *to all*", label_ids="1"), sent(D, "/drew/talk/issues/2/comments", {"content": "A <b>remark</b> & more"}), sent(D, "/drew/talk/issues/2/title", {"title": "New title"}), sent_all,
  p.pushing("main", ("on", "main", "o/main"), ("write", "a.txt", "1\n", "One <i>commit</i>\n\nIts body"), ("push", "main")), sent_all, p.pushing("other", ("on", "other", "o/main"), ("write", "b.txt", "1\n", "Another"), ("push", "other")), sent_all, p.pushing("a manifest", ("write", ".build.yml", MANIFEST, "A manifest"), ("push", "other")), sent_all,
  p.pushing("others", ("folder", "builds"), ("write", "builds/odd.yml", "image: alpine/edge\ntasks: [{a: 'echo 1'}]\n", "Without sources"), ("push", "other")), sent_all, p.pushing("a wrong one", ("write", ".build.yml", "sources: what\nenvironment: [1]\n", "A wrong one"), ("push", "other")), sent_all, p.pushing("a right one", ("write", ".build.yml", MANIFEST, "A right one"), ("push", "other")), sent_all, p.pushing("rel", ("push", "HEAD:refs/heads/rel-1")), p.pushing("a tag", ("tag", "t1"), ("push", "t1")), sent_all, p.pushing("gone", ("push", ":rel-1", ":refs/tags/t1")), sent_all,
  issue("Of the guild", "/guild/open"), issue("Of robin's", "/robin/notes" if False else "/drew/sample"), sent_all,
  # by the API
  ask(A, "GET", API), ask(A, "GET", API + "?limit=2&page=2"), ask(A, "GET", "user/hooks"), ask(A, "GET", "orgs/guild/hooks"), ask(B, "GET", "orgs/guild/hooks"), ask(B, "GET", API), ask(N, "GET", API), ask(A, "GET", "admin/hooks"), ask(B, "GET", "admin/hooks"), ask(B, "GET", "user/hooks"),
  ask(A, "POST", API, C("ok/api1")), ask(A, "POST", API, C("ok/api2", events=["issues", "pull_request", "Release", "nothing"], branch_filter="m*", authorization_header="Bearer q")), ask(A, "POST", API, C("ok/api3", events=["issues_only", "pull_request_only", "pull_request_review", "wiki", "package"], active=False)), ask(A, "POST", API, C("ok/api4", events=[])),
  ask(A, "POST", API, {**conf(secret="s", content_type="form"), "events": ["push", "create", "issue_label"]}), ask(A, "POST", API, {**conf(channel="#x", username="u", icon_url="i", color="c", url=AT + "ok/api-slack"), "type": "slack"}), *[ask(A, "POST", API, {**conf(url=AT + "ok/api-" + t), "type": t}) for t in ("gitea", "gogs", "discord", "dingtalk", "telegram", "msteams", "feishu", "wechatwork", "matrix", "packagist")],
  ask(A, "POST", API, {**conf(), "type": "slack"}), ask(A, "POST", API, {**conf(channel="a b"), "type": "slack"}), ask(A, "POST", API, {**conf(), "type": "what"}), ask(A, "POST", API, {**conf(), "type": ""}), ask(A, "POST", API, {"type": "forgejo"}), ask(A, "POST", API, conf(url=None)), ask(A, "POST", API, conf(content_type=None)), ask(A, "POST", API, conf(content_type="xml")), ask(A, "POST", API, conf(url="x")),
  ask(A, "POST", API, {}), ask(B, "POST", API, C("x")), ask(N, "POST", API, C("x")), ask(A, "POST", "user/hooks", C("ok/api-user")), ask(A, "POST", "orgs/guild/hooks", C("ok/api-guild", events=["repository", "issues"])), ask(B, "POST", "orgs/guild/hooks", C("x")), ask(B, "POST", "user/hooks", C("ok/api-robin")), ask(A, "POST", "admin/hooks", C("ok/api-default")),
  ask(A, "POST", "admin/hooks", conf(is_system_webhook="true", url=AT + "ok/api-system") | {"events": ["fork", "repository", "create"], "active": True}), ask(A, "POST", "admin/hooks", conf(is_system_webhook="what")), ask(B, "POST", "admin/hooks", C("x")), ask(A, "GET", "admin/hooks"),
  *[at(A, "GET", f"{x}/#", of(u)) for x, u in ((API, "ok/api2"), ("user/hooks", "ok/api-user"), ("orgs/guild/hooks", "ok/api-guild"), ("admin/hooks", "ok/api-default"), ("admin/hooks", "ok/api-system"), (API, "ok/api-user"), ("user/hooks", "ok/api2"), ("user/hooks", "ok/api-robin"))],
  at(A, "PATCH", API + "/#", of("ok/api2"), {}), at(A, "PATCH", API + "/#", of("ok/api2"), {"config": {"url": AT + "ok/api2b", "content_type": "form"}, "events": ["push", "package"], "branch_filter": "x", "active": False, "authorization_header": "Token z"}), at(A, "PATCH", API + "/#", of("ok/api2b"), {"config": {"content_type": "xml"}}), at(A, "PATCH", API + "/#", of("ok/api-slack"), {"config": {"channel": "#y", "username": "v"}}),
  at(A, "PATCH", API + "/#", of("ok/api2b"), {"events": ["issues_only"]}), at(B, "PATCH", API + "/#", of("ok/api2b"), {}), at(A, "PATCH", "user/hooks/#", of("ok/api-user"), {"active": False}), at(A, "PATCH", "orgs/guild/hooks/#", of("ok/api-guild"), {"events": ["repository", "fork"], "active": True}), at(A, "PATCH", "admin/hooks/#", of("ok/api-default"), {"events": ["push"], "active": True}), at(A, "PATCH", API + "/#", of("ok/api-user"), {}),
  at(A, "POST", API + "/#/tests", of("ok/api1")), at(A, "POST", API + "/#/tests?ref=other", of("ok/api1")), at(A, "POST", API + "/#/tests?ref=nowhere", of("ok/api1")), at(B, "POST", API + "/#/tests", of("ok/api1")), at(A, "POST", API + "/#/tests", of("ok/api-user")), ask(A, "POST", API + "/999/tests"), sent_all,
  # new repositories: default hooks are copied into them, system hooks are told
  m.make(A, "with-default", auto_init=True, default_branch="main"), rest, ask(A, "GET", "repos/drew/with-default/hooks"), m.make(A, "of-guild", "orgs/guild/repos"), rest, m.into(B, "drew/sample", name="hook-fork"), rest, ask(A, "DELETE", "repos/guild/of-guild"), rest, sent_all,
  # removing
  at(D, "FORM", TALK + "/delete", of("ok/gogs"), {}), 
]
def remove(url, base=TALK, who=D, meant=None):
    def step(b): return sent(who, base + "/delete", {"id": of(url)(b)}, meant)(b)
    step.__doc__ = f"{who} removes {url} at {base}"; return step
STEPS[-1:] = [remove("ok/gogs"), remove("ok/gogs", meant=(200, 200)), remove("ok/person", who=R), remove("ok/mine", TALK, meant=(200, 200)), remove("ok/guild", GUILD, R), remove("ok/robins", MINE, R), at(A, "DELETE", API + "/#", of("ok/api1")), at(B, "DELETE", API + "/#", of("ok/api-discord")), at(A, "DELETE", API + "/#", of("ok/api-user")), ask(A, "DELETE", API + "/999"),
  at(A, "DELETE", "user/hooks/#", of("ok/api-user")), at(A, "DELETE", "orgs/guild/hooks/#", of("ok/api-guild")), at(A, "DELETE", "admin/hooks/#", of("ok/api-default")), at(A, "DELETE", "admin/hooks/#", of("ok/api-system")), get(D, TALK), m.p.even, sent_all]
label = w.LABEL                              # a page shows what was sent: without what differs by its nature, or on purpose
def shown(folder, text):
    q = r"(?:\"|&#34;|&quot;)"; text = re.sub(r"payload=%7B[^\s\"]*|(?<=m\.room\.message/)[\w-]+", "…", f.plain(label(folder, text))); text = re.sub(rf"{q}(?:{'|'.join(hooked.PRIVATE)}){q}: .*?(?:,|$)", "", text); text = re.sub(rf"({q}(?:{'|'.join(hooked.COUNTS + ('size', 'git_size', 'updated_at'))}){q}: ).*?(,|$)", r"\1N\2", text); text = re.sub(r"\b\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:Z|[+-]\d\d:\d\d)", "TIME", text)
    return re.sub(r"(?i)((?:signature(?:-256)?:?(?:</strong>)? *(?:sha\d+=)?))[0-9a-f]{40,64}", r"\1SIGNED", text)
w.LABEL = shown
def told(folder, r):                         # one request that came in, as a line for each field; the secret says whether it is signed rightly
    h = {k.lower(): v for k, v in r["headers"]}; body = r["body"]; url = r["path"]; name = url.split("?")[0]
    if h.get("content-type") == "application/x-www-form-urlencoded": body = urllib.parse.parse_qs(body)["payload"][0]
    if r["method"] == "GET" and "payload=" in url: q = urllib.parse.parse_qs(urllib.parse.urlsplit(url).query); body = q["payload"][0]; url = name + "?" + "&".join(k for k in q)
    if "matrix" in url: url = re.sub(r"[^/]*$", "…", url)
    head = {k: ("signed" if any(hmac.compare_digest(v.split("=")[-1], hmac.new(s.encode(), body.encode(), how).hexdigest()) for s in ("a secret", "s", "gö", "new") for how in ("sha1", "sha256")) else v) if "signature" in k and v.split("=")[-1] else "id" if k.endswith("delivery") else v for k, v in sorted(h.items()) if k not in ("user-agent", "content-length", "accept-encoding", "connection", "accept", "host", "referer")}
    return tuple([f"{r['method']} {url}", *hooked.lines(head, "header"), *hooked.lines(hooked.even(w, folder, hooked.parsed(body)))])
def compared():
    bad = 0; a, b = (collections.Counter(told(w.FOLDER[x], r) for r in got(x)) for x in (w.REF, w.OURS)); only, ours = list((a - b).elements()), list((b - a).elements()); seen = set(); print(f"{sum(a.values())} came in from Forgejo, {sum(b.values())} from the port")
    for l in only:
        near = [o for o in ours if o[0] == l[0]]; o = max(near, key=lambda o: len(set(o) & set(l)), default=None); bad += 1
        if o: ours.remove(o)
        d = [z for z in hooked.difflib.unified_diff(l, o, "", "", lineterm="", n=0) if z[:2] not in ("@@", "--", "++")] if o else ["only in the reference"]
        if str(d) not in seen and len(seen) < 40: seen.add(str(d)); print("DIFF came in", l[0], *[f"\n       {z[:250]}" for z in d[:10]])
    for o in ours: bad += 1; print("DIFF came in, only from the port:", o[0], [z for z in o if z.startswith((".action", "header.x-forgejo-event"))])
    kinds = lambda b: {r["id"]: r["url"].split("18090/")[-1][:30] for r in json.loads(hooked.sql(w, b, "SELECT id, url FROM webhook", "-json"))}
    x = {b: {k: collections.defaultdict(list) for k in ()} for b in LOG}; l = {}
    for b in LOG:
        n = kinds(b); l[b] = collections.Counter()
        for r in json.loads(hooked.sql(w, b, "SELECT * FROM hook_task ORDER BY id", "-json")):
            q = json.loads(r["response_content"] or "{}"); fine = q.get("status"); h = {k: v for k, v in (q.get("headers") or {}).items() if k not in ("Date", "Server")}
            l[b][(n.get(r["hook_id"], "gone"), *hooked.one(w, w.FOLDER[b], {**r, "hook_id": 0}), *(hooked.lines(h, "answer") + [q.get("body", "")] if fine and not re.search(r'packagist\.org|api\.telegram', r["request_content"] or "") else []))] += 1
    only, ours = list((l[w.REF] - l[w.OURS]).elements()), list((l[w.OURS] - l[w.REF]).elements())
    for a in only:
        near = [o for o in ours if o[:2] == a[:2]] or [o for o in ours if o[0] == a[0]]; o = max(near, key=lambda o: len(set(o) & set(a)), default=None); bad += 1
        if o: ours.remove(o)
        d = [z for z in hooked.difflib.unified_diff(a, o, "", "", lineterm="", n=0) if z[:2] not in ("@@", "--", "++")] if o else ["only in the reference"]
        if str(d) not in seen and len(seen) < 60: seen.add(str(d)); print("DIFF written down", a[:2], *[f"\n       {z[:250]}" for z in d[:10]])
    for o in ours: bad += 1; print("DIFF written down, only by the port:", o[:2])
    print(f"{sum(l[w.REF].values())} deliveries written down"); return bad
numbered = lambda path, url: (path, url)
if __name__ == "__main__":
    w.IGNORED = w.IGNORED + ("header_authorization_encrypted",); w.BY_ID.append("webhook"); listen()
    PAGES = [TALK, MINE, GUILD] + [f"{x}/{k}/new" for x in (TALK, MINE, GUILD) for k in ("forgejo", "gitea", "gogs", "slack", "discord", "dingtalk", "telegram", "msteams", "feishu", "matrix", "wechatwork", "packagist", "sourcehut_builds", "nothing")] + [f"{TALK}/{n}" for n in range(1, 34)] + [f"{MINE}/{n}" for n in range(24, 37)] + [f"{GUILD}/{n}" for n in range(24, 37)]
    fetched = w.compare.fetch
    w.compare.fetch = lambda o, base, path: (lambda r: (*r[:2], (w.compare.org_left_out("drew", path, r[2]) if path.startswith("/org/") else w.compare.repo_left_out(r[2]) if "/user/" not in path else r[2])))(fetched(o, base, path))
    # what sourcehut isn't told of waits for ever in Forgejo, here it is said why; how a connection failed is said in other words
    SAID = (("context deadline exceeded (Client.Timeout exceeded while awaiting headers)", "no answer within 3 seconds"), ("connect: connection refused", "Connection refused connect"))
    def same_words(path, l):
        for x, y in SAID: l = l.replace(x, y)
        l = re.sub(r"(deny 'packagist\.org\()[0-9.]+", r"\1…", l)
        return "" if re.search(r"/talk/settings/hooks/1[345]$", path) and re.search(r'class="text (orange|red)"|octicon-(stopwatch|alert)|^<path d="M(5\.75|6\.457)', l) else l
    w.PAGE = lambda path, lines, ours: [same_words(path, l) for l in shown(path, lines, ours)]
    shown = lambda path, lines, ours: [re.sub(r"\bsha(1|256)=[0-9a-f]{40,64}$|^[0-9a-f]{64}$", "signed", re.sub(r'^Delivery: Post "[^"]*": (dial tcp [^ ]*: )?', "Delivery: ", l)) for l in lines]   # over times too; looked at in what came in. Go says where a delivery went once more
    r = w.main(STEPS, ["webhook", "issue", "repository"], PAGES, p.before); bad = compared(); print(f"{bad} differ"); [x.stdin.close() for x in running]; sys.exit(bool(r or bad))
