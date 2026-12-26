#!/usr/bin/env python3
"""extras-refusals.py [modules | image]: what the small addresses must not tell or do: hidden repositories, remarks not sent yet, pages out of
somebody's files, numbers without the token; what the server says at its start of settings it can't serve; news by /user/events. Alone: it starts the port (3018)."""
import os, socket, sys, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
T = "/drew/talk"; SHA = "1ba7985665be6a2c2ee26d0d11094d854034a77e"; json_of = lambda who, path: json.loads(page(who, path)[1])
start("[metrics]\nENABLED = true\nTOKEN = a-token\n")
# a hidden repository
is_("made", 201, api("all", "POST", "user/repos", {"name": "hid", "private": True, "auto_init": True, "default_branch": "main"})); is_("an issue", 201, api("all", "POST", "repos/drew/hid/issues", {"title": "Secret title", "body": "secret words"}))
H = "/drew/hid"; HID = ["/issues/posters", "/issues/suggestions", "/issues/1/info", "/issues/1.rss", "/issues/1.atom", "/issues/1/content-history/overview", "/issues/1/content-history/list", "/src/main", "/raw/main/README.md", "/src/branch/HEAD", "/render/branch/main/README.md", "/pulls/posters"]
for who in (None, "robin", "kim"): is_(f"{who} hears nothing of it", [404] * len(HID), [page(who, H + a)[0] for a in HID])
is_("drew does", [], [a for a in HID if page("drew", H + a)[0] not in (200, 303)])
for a in ("?go-get=1", "/issues/1?go-get=1"): t = page(None, H + a)[1]; is_("go-get says the same as of nothing", page(None, "/drew/nix" + a)[1].replace("nix", "hid"), t)
st = State("branch renamed_branch issue comment issue_content_history repository protected_branch")
for who in (None, "robin", "kim"):
    for a, f in (("/settings/rename_branch", {"from": "main", "to": "x"}), (f"/commit/{SHA}/notes", {"notes": "x"}), (f"/commit/{SHA}/notes/remove", {}), ("/issues/delete", {"issue_ids": "1,2"}), ("/issues/1/content-history/soft-delete?history_id=1", {})):
        for at in ((H,) if who == "robin" else (T, H)): is_(f"{who} {at}{a}", True, page(who, at + a, f)[0] in (303, 401, 403, 404))
is_("not from another site", {403}, {page("drew", T + a, f, **other_site)[0] for a, f in (("/settings/rename_branch", {"from": "main", "to": "x"}), (f"/commit/{SHA}/notes", {"notes": "x"}), ("/issues/delete", {"issue_ids": "1"}))})
for b in ("a..b", "-x", "x.lock", "a b", "/x", "x/", "a\nb", "x\0", "refs/heads/..", "@{u}"): is_(f"no branch {b!r}", True, page("drew", T + "/settings/rename_branch", {"from": "clean", "to": b})[0] in (303, 400))
is_("issues of another repository aren't deleted", 404, page("drew", T + "/issues/delete", {"issue_ids": "1," + db("SELECT id FROM issue WHERE repo_id = (SELECT id FROM repository WHERE name = 'hid')").strip()})[0]); st.unchanged("who may not, and what can't be")
# a remark not sent yet, and its versions, are its writer's
is_("a pending review", 200, api("robin-all", "POST", "repos/drew/talk/pulls/30/reviews", {"body": "still pending", "comments": [{"path": "poem.txt", "body": "pending first", "new_position": 1}]})); c = db("SELECT max(id) FROM comment WHERE type = 21").strip()
is_("changed", 200, page("robin", f"{T}/comments/{c}", {"content": "pending second", "content_version": "0"})[0]); hid = db(f"SELECT max(id) FROM issue_content_history WHERE comment_id = {c}").strip()
for who in (None, "kim", "drew"):
    is_(f"{who} isn't told of it", False, any(x in page(who, T + a)[1] for x in ("pending", f'"{c}"') for a in ("/pulls/30/content-history/overview", f"/pulls/30/content-history/list?comment_id={c}", f"/pulls/30/content-history/detail?comment_id={c}&history_id={hid}", "/pulls/30.rss", "/pulls/30.atom")))
is_("nor is there more than one version of it yet, as in Forgejo", False, "pending" in page("robin", f"{T}/pulls/30/content-history/detail?comment_id={c}&history_id={hid}")[1])
is_("a version of another issue's text", 404, page("drew", f"{T}/issues/2/content-history/detail?comment_id={c}&history_id={hid}")[0])
# files by themselves
EVIL = "<script>alert(1)</script><img src=x onerror=alert(1)>\n"
for n in ("evil.html", "evil.svg", "evil.txt", "evil.md", "evil.csv"): is_(n, 201, api("all", "POST", f"repos/drew/talk/contents/{n}", {"content": b64("<svg xmlns='http://www.w3.org/2000/svg'>" + EVIL if "svg" in n else EVIL), "message": n}))
def head(path): r = urllib.request.urlopen(B + path, timeout=30); return r.headers, r.read().decode()
for n in ("evil.html", "evil.svg", "evil.txt"):
    for k in ("render", "raw"): h, _ = head(f"{T}/{k}/branch/main/{n}"); is_(f"{k} {n} isn't a page", True, h["Content-Type"].startswith("text/plain") or "sandbox" in h["Content-Security-Policy"] and h["X-Content-Type-Options"] == "nosniff")
for n in ("evil.md", "evil.csv"): h, t = head(f"{T}/render/branch/main/{n}"); is_(f"{n} is made harmless", [False, False, True], ["<script" in t, " onerror" in t and "<img" in t, "sandbox" in h["Content-Security-Policy"]])
b = db("SELECT 1") and sh("git -C drew/hid.git rev-parse HEAD:README.md").strip(); is_("another repository's file by its id", 404, page(None, f"{T}/raw/blob/{b}")[0])
for a in ("/raw/blob/" + SHA, "/raw/blob/HEAD", "/raw/blob/main:poem.txt", "/raw/blob/--batch", "/src/%2e%2e/x", "/src/--all"): is_(f"no {a}", True, page(None, T + a)[0] in (303, 404))
is_("an old address stays here", True, all((page(None, T + "/src/" + x)[2] or T).startswith(T) for x in ("//evil.test", "%2F%2Fevil.test/x", "https:%2F%2Fevil.test")))
# numbers for who has the token
def metrics(t):
    try: return urllib.request.urlopen(urllib.request.Request(B + "/metrics", headers={"Authorization": t} if t else {}), timeout=10).status
    except urllib.error.HTTPError as e: return e.code
is_("metrics", [401, 401, 401, 200], [metrics(None), metrics("Bearer other"), metrics("Bearer "), metrics("Bearer a-token")])
# news
def events(who, seconds, does=lambda: None):
    cookie = "; ".join(f"{c.name}={c.value}" for h in w.signed(B, who).handlers if hasattr(h, "cookiejar") for c in h.cookiejar) if who else ""
    s = socket.create_connection(("localhost", int(B.rsplit(":", 1)[1]))); s.sendall(f"GET /user/events HTTP/1.1\r\nHost: localhost\r\nCookie: {cookie}\r\nAccept: text/event-stream\r\n\r\n".encode()); s.settimeout(seconds); out = b""; does_at = time.time() + 1; end = time.time() + seconds
    while time.time() < end:
        if does and time.time() > does_at: does(); does = None
        try: s.settimeout(1); x = s.recv(65536)
        except TimeoutError: continue
        if not x: break
        out += x
    s.close(); return out.decode()
is_("a visitor hears nothing", True, "event: close" in events(None, 2)); t = events("robin", 16, lambda: api("all", "POST", "repos/drew/talk/issues", {"title": "For @robin", "body": "@robin look"}))
is_("robin is told that there is news", True, "notification-count" in t); is_("and nothing of what it is", False, "For @robin" in t)
threads = [threading.Thread(target=events, args=("robin", 4)) for _ in range(30)]; [x.start() for x in threads]; time.sleep(1); is_("thirty who listen don't stop the rest", 200, page(None, "/")[0]); [x.join() for x in threads]
# settings that can't be served
image = os.environ.get("IMAGE") or "localhost/forgerbil"
if mode == "image":
    def check(ini):
        with tempfile.NamedTemporaryFile("w", dir=w.SCRATCH, suffix=".ini") as f: f.write(ini); f.flush(); os.chmod(f.name, 0o644); r = subprocess.run(["podman", "run", "--rm", "--network", "none", "-v", f.name + ":/var/lib/gitea/custom/conf/app.ini:ro", image, "check"], capture_output=True, text=True); return r.returncode, r.stdout + r.stderr
    is_("nothing to say", [0, True], (lambda r: [r[0], "all that" in r[1]])(check("[server]\nROOT_URL = http://x.test/\n")))
    for i, why in (("[storage]\nSTORAGE_TYPE = minio\n", "no MINIO_ACCESS_KEY_ID"), ("[lfs]\nSTORAGE_TYPE = minio\n", "files of lfs: "), ("[storage.packages]\nSTORAGE_TYPE=nowhere\n", "no kind of storage")): r = check(i); is_("a storage that can't work stops it", [1, True], [r[0], why in r[1]])
    r = check("[storage]\nSTORAGE_TYPE = minio\nMINIO_ACCESS_KEY_ID = a\nMINIO_SECRET_ACCESS_KEY = b\n"); is_("files in S3 don't", [0, False], [r[0], "files of " in r[1]])
    r = check("[service]\nENABLE_REVERSE_PROXY_AUTHENTICATION = true\n[markup.adoc]\nENABLED = true\n[email.incoming]\nENABLED=true\n[server]\nPROTOCOL=https\n"); is_("others are said", [0, 1], [r[0], r[1].count("isn't there: ")])
done()
