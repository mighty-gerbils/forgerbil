"""hooked.py: with HOOKS=1 every writing test (writes.py's main) also puts a webhook of each kind for everybody (a system webhook) into both servers
before it starts, and compares what each was told afterwards: the rows of hook_task, which hold the whole request. Nothing is sent: their address is this
machine's own, which neither server may ask as long as app.ini doesn't allow it."""
import collections, difflib, json, re, subprocess, time, urllib.parse, yaml
URL = "http://127.0.0.1:9/"; ALL = json.dumps({"push_only": False, "send_everything": True, "choose_events": False, "branch_filter": "*", "events": {}})
META = {"slack": {"channel": "#c", "username": "u", "icon_url": "", "color": "#112233"}, "discord": {"username": "u", "icon_url": "http://i.test/x"}, "telegram": {"bot_token": "t", "chat_id": "1", "thread_id": ""}, "matrix": {"homeserver_url": URL, "room_id": "!r:x", "message_type": 1}, "packagist": {"username": "u", "api_token": "t", "package_url": "http://p.test"}}
KINDS = [("forgejo", "POST", 1), ("gitea", "POST", 1), ("gogs", "POST", 2), ("forgejo", "GET", 1)] + [(k, "PUT" if k == "matrix" else "POST", 1) for k in ("slack", "discord", "dingtalk", "telegram", "msteams", "feishu", "matrix", "wechatwork", "packagist")]
def sql(w, base, q, *how):
    r = subprocess.run(["podman", "unshare", "sqlite3", *how, "-cmd", ".timeout 9000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", q], capture_output=True, text=True)
    if r.returncode: raise RuntimeError(r.stderr)
    return r.stdout
def start(w):
    for b in (w.REF, w.OURS):
        for i, (kind, method, content) in enumerate(KINDS):
            sql(w, b, f"INSERT INTO webhook (id, repo_id, owner_id, is_system_webhook, url, http_method, content_type, secret, events, is_active, type, meta, last_status, created_unix, updated_unix) VALUES ({900 + i}, 0, 0, TRUE, '{URL}{kind}', '{method}', {content}, 'a secret', '{ALL}', TRUE, '{kind}', '{json.dumps(META[kind]) if kind in META else ''}', 0, 0, 0)")
def told(w, base):
    end = time.time() + 120
    while time.time() < end and sql(w, base, "SELECT count(*) FROM hook_task WHERE is_delivered = FALSE AND hook_id NOT IN (SELECT id FROM webhook WHERE type = 'sourcehut_builds')").strip() not in ("", "0"): time.sleep(.3)
    end = time.time() + 10                   # Forgejo calls one delivered when it begins to send it, and writes down what it asked afterwards
    while time.time() < end and sql(w, base, "SELECT count(*) FROM hook_task WHERE hook_id BETWEEN 900 AND 912 AND coalesce(request_content, '') = ''").strip() not in ("", "0"): time.sleep(.3)
    return json.loads(sql(w, base, "SELECT * FROM hook_task WHERE hook_id BETWEEN 900 AND 912 ORDER BY id", "-json") or "[]")
PRIVATE = ("language", "is_admin", "last_login", "active", "prohibit_login")   # Forgejo tells everybody what only somebody themselves and administrators see
COUNTS = ("comments", "open_issues_count", "open_pr_counter", "open_issues", "closed_issues", "watchers_count")   # Forgejo often has them from before the change
def even(w, folder, v):
    if isinstance(v, dict):
        if isinstance(v.get("manifest"), str): v = {**v, "manifest": yaml.safe_load(v["manifest"])}   # what it says, however it is written
        if isinstance(v.get("event_payload"), str): v = {**v, "event_payload": {k: x for k, x in (parsed(v["event_payload"]) or {}).items() if k != "total_commits"}} if isinstance(parsed(v["event_payload"]), dict) else v   # what started a workflow; Forgejo says 0 commits there for what was written by the API
        if "full_name" in v and "language" in v and "login" not in v: v = {**v, "language": "N"}   # counted some time after a push, in both
        if "login" in v: v = {k: x for k, x in v.items() if k not in PRIVATE}
        return {k: "N" if k in COUNTS and isinstance(v[k], int) else "N" if k in ("size", "git_size", "updated_at", "mergeable") else even(w, folder, {**x, "permissions": 0}) if k == "parent" and x else even(w, folder, x) for k, x in v.items()}
    if isinstance(v, list): return [even(w, folder, x) for x in v]
    if isinstance(v, str) and v.startswith("dingtalk:"): v = urllib.parse.unquote(v)
    if v == "View in Forgerbil": v = "View in Forgejo"
    if isinstance(v, str): return re.sub(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)", lambda m: "now" if abs(time.mktime(time.strptime(m[0][:19], "%Y-%m-%dT%H:%M:%S")) - time.mktime(time.gmtime())) < 1800 else m[0], re.sub(r"localhost:3\d\d\d", "HOST", re.sub(r"\[[0-9a-f]{8}\]", "[a commit]", w.LABEL(folder, v))))
    return v
def lines(v, at=""):
    if isinstance(v, (dict, list)) and v: return [y for k, x in (v.items() if isinstance(v, dict) else enumerate(v)) for y in lines(x, f"{at}.{k}")]
    return [f"{at}: {json.dumps(v, ensure_ascii=False)}"]
def parsed(s):
    try: return json.loads(s)
    except ValueError: return s
def one(w, folder, r):                       # what it says, a line for each field; the names of headers and that they are signed
    q = json.loads(r["request_content"] or "{}"); a = json.loads(r["response_content"] or "{}"); body = q.get("body", "")
    head = {k: "signed" if "ignature" in k and v else "id" if k.endswith("Delivery") else v for k, v in sorted((q.get("headers") or {}).items())}
    return [f"{r['event_type']} succeeded {r['is_succeed']} status {a.get('status') or 0} {re.sub('[?/](payload=|txn)?[^?/]{40,}', '/…', q.get('url', 'nothing asked'))} {q.get('http_method')}", *lines(even(w, folder, head), "header"), *lines(even(w, folder, parsed(body)))] + (["payload" + x for x in lines(even(w, folder, parsed(r["payload_content"])))] if r["hook_id"] == 900 else [])
def stale(l):                                # another milestone is chosen, labels are cleared: Forgejo still names what was there before
    l = [x for x in l if not re.match(r"(payload)?\.(issue|comment)\.assets\b", x)]   # files: Forgejo names those of an issue as they were, or only the one just added, and none of a comment's; we those there are
    if "_milestone " in l[0]: return [x.replace("First release", "Long done") for x in l if not re.match(r"(payload)?\.(issue|pull_request)\.milestone\b", x)]
    if "_label " in l[0] and any("label_cleared" in x or "abels cleared" in x for x in l): return [x for x in l if not re.match(r"(payload)?\.(issue|pull_request)\.labels\b|\.body\.3\b", x)]
    if '.action: "synchronized"' in l: return [x for x in l if not re.match(r"(payload)?\.pull_request\.(additions|deletions|changed_files|merge_base)\b", x)]   # it is told before it looks again
    if '.action: "edited"' in l and l[0].startswith("issues "): return [x for x in l if not re.match(r"(payload)?\.repository\.permissions\.", x)]   # files changed by the API: likewise
    if '.action: "reviewed"' in l: return [x for x in l if not re.match(r"(payload)?\.repository\.permissions\.", x)]          # by the API with a visitor's rights
    if l[0].startswith("package "): return [x for x in l if not re.match(r"header\.X-\w+-Event: ", x)]          # Forgejo leaves the event's name empty there; its type is compared
    if l[0].startswith("repository ") and any(re.match(r'\.repository\.original_url: "http', x) for x in l): return [x for x in l if not re.match(r"(payload)?\.repository\.(topics|avatar_url)\b", x)]   # brought from elsewhere: Forgejo tells of it before it has its topics and picture
    if l[0].startswith("issue_comment "): l = [x for x in l if not re.match(r"(payload)?\.issue\.original_author", x)]   # who wrote it elsewhere: Forgejo never says
    return [x for x in l if ".changes.ref.from" not in x]    # another branch to merge into: Forgejo says the new one for the old one
def kind_of(r): return KINDS[r["hook_id"] - 900][0] if r["hook_id"] - 900 < len(KINDS) else "copied"
def compare(w, meant=lambda kind, lines: lines, show=12):
    """=> how many differ. Order isn't looked at; what has no equal is shown beside the most alike"""
    a, b = (collections.defaultdict(list) for _ in "ab"); bad = 0; n = 0; seen = collections.Counter()
    for base, t in ((w.REF, a), (w.OURS, b)):
        for r in told(w, base): t[r["hook_id"]].append(tuple(meant(kind_of(r), stale(one(w, w.FOLDER[base], r)))))
    for i, (kind, method, _) in enumerate(KINDS):
        x, y = collections.Counter(a[900 + i]), collections.Counter(b[900 + i]); n += len(a[900 + i]); only, ours = list((x - y).elements()), list((y - x).elements()); bad += max(len(only), len(ours))
        if only or ours: print(f"DIFF hook {kind} {method}: {len(a[900 + i])} {len(b[900 + i])}, only ref {len(only)}, only ours {len(ours)}")
        for l in only:
            near = [o for o in ours if o[0] == l[0]]; o = max(near, key=lambda o: len(set(o) & set(l)), default=None)
            if o: ours.remove(o)
            d = [z for z in difflib.unified_diff(l, o, "", "", lineterm="", n=0) if not re.match(r"@@|---|\+\+\+", z)] if o else ["only in the reference"] + [z for z in l if re.match(r"\.(action|ref|text|content|title)\b", z)]; key = kind + re.sub(r"\d+", "N", re.sub(r'".*?"', "", "".join(d)))
            if (seen.update([key]) or seen[key]) <= 1 and len(seen) <= 60: print("  ", l[0], next((z for z in l if z.startswith(".action")), "")); [print("      ", z[:300]) for z in d[:show]]
        for o in ours[:3]: print("   only ours", o[0], [z[:120] for z in o if re.match(r"\.(action|ref|text|content|title)\b", z)][:3])
    print(f"webhooks: {n} told, {bad} differ"); return bad
