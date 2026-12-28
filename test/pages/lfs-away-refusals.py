#!/usr/bin/env python3
"""lfs-away-refusals.py [modules | image]: files in LFS brought from servers that lie: another file under the name, longer or shorter, addresses inside,
redirects, files nobody asked for; and that nobody gets a file of a hidden repository by naming it. Alone: it starts the port (3018)."""
import hashlib, http.server, json, os, socketserver, sys, time
PORT = 18104; EVIL = b"another file of the same length"; GOOD = b"a file that is really like that"; HID = b"what the hidden repository keeps"; SLOW = b"one that nobody here has as yet"; sha = lambda b: hashlib.sha256(b).hexdigest(); FILES = {sha(b): b for b in (GOOD, HID, SLOW)}
class H(http.server.BaseHTTPRequestHandler):
    seen = []
    def log_message(self, *a): pass
    def answer(self, status, body=b"", **h):
        self.send_response(status)
        for k, v in {"Content-Length": str(len(body)), **{k.replace("_", "-"): v for k, v in h.items()}}.items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        b = self.rfile.read(int(self.headers["Content-Length"])); H.seen.append(f"POST {self.path} {dict(self.headers)}"); kind = self.path.split("/")[1]; at = f"http://localhost:{PORT}"
        if kind == "text": return self.answer(200, b"<html>")
        if kind == "deep": return self.answer(200, b"[" * 200000)
        if kind == "big": return self.answer(200, b" " * 60_000_000)
        if kind == "moved": return self.answer(307, Location="http://127.0.0.2:18104/good/objects/batch")
        objects = json.loads(b)["objects"]; out = []
        for o in objects:
            link = {"wrong": "/evil", "long": "/endless", "short": "/short", "gone": "/none", "good": "/file/" + o["oid"], "led": "/led", "stranger": "/file/" + o["oid"], "header": "/file/" + o["oid"], "drip": "/drip"}.get(kind)
            href = {"inside": "http://127.0.0.2:18104/file/" + o["oid"], "ten": "http://10.0.0.1/x", "file": "file:///etc/passwd", "script": "javascript:x"}.get(kind) or (at + link if link else None)
            out.append({"oid": o["oid"], "size": o["size"], **({"error": {"code": 404, "message": "not\nhere <b>"}} if kind == "error" else {"actions": {"download": {"href": href, "header": {"X-A": "1\r\nX-Evil: 1", "Host": "evil.test", "X Y": "1", "X-Good": "yes"}}}} if href else {})})
        if kind == "stranger": out = [{"oid": sha(EVIL), "size": len(EVIL), "actions": {"download": {"href": at + "/evil"}}}, {"oid": "../../../x", "size": 1, "actions": {"download": {"href": at + "/evil"}}}, "x", None, {"oid": 5}]
        self.answer(200, json.dumps({"transfer": "tus" if kind == "tus" else "basic", "objects": 7 if kind == "seven" else out}).encode())
    def do_GET(self):
        H.seen.append(f"GET {self.path} {dict(self.headers)}"); p = self.path
        if p == "/seen": return self.answer(200, json.dumps(H.seen[:-1]).encode())
        if p == "/evil": return self.answer(200, EVIL)
        if p == "/short": return self.answer(200, GOOD[:5])
        if p == "/led": return self.answer(302, Location="http://127.0.0.2:18104/file/" + sha(GOOD))
        if p == "/drip":                     # a byte a second
            self.send_response(200); self.send_header("Content-Length", str(len(SLOW))); self.end_headers()
            try:
                for i in range(len(SLOW) - 1): self.wfile.write(SLOW[i:i + 1]); self.wfile.flush(); time.sleep(1 if i else 0)
                time.sleep(600)
            except OSError: H.seen.append("drip cut"); return
        if p == "/endless":
            self.send_response(200); self.end_headers()
            try:
                while True: self.wfile.write(b"x" * 65536)
            except OSError: H.seen.append("cut"); return
        b = FILES.get(p.split("/")[-1]); self.answer(200, b) if b else self.answer(404)
class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True; allow_reuse_address = True
if sys.argv[1:] == ["serve"]: s = S(("0.0.0.0", PORT), H); print("ready", flush=True); s.serve_forever()
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
def fake():
    pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", "forgerbil-dev"], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
    inside = [] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]
    p = subprocess.Popen([*inside, sys.executable, "-I", os.path.abspath(__file__), "serve"], stdout=subprocess.PIPE, text=True); p.stdout.readline(); return p, lambda: json.loads(subprocess.run([*inside, "curl", "-s", f"http://localhost:{PORT}/seen"], capture_output=True, text=True).stdout)
INI = "[server]\nLFS_START_SERVER = true\nLFS_JWT_SECRET = AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8\n[migrations]\nALLOW_UNENCRYPTED = true\n"
pointer = lambda b: f"version https://git-lfs.github.com/spec/v1\noid sha256:{sha(b)}\nsize {len(b)}\n"
start(INI + "ALLOW_LOCALNETWORKS = false\n"); st = State("repository lfs_meta_object")
for x in ("http://localhost:3000/x", "http://127.0.0.1/x", "http://10.0.0.1/x", "http://169.254.169.254/x", "file:///etc", "/etc", "/var/lib/gitea/git/repositories/drew/secret.git", "ftp://example.test/x", "nonsense", "http://exa mple/x", "http://example.test\n/x"):
    is_(f"no endpoint {x!r}", True, api("robin-all", "POST", "repos/migrate", {"clone_addr": "https://example.test/a/b", "repo_name": "bad", "lfs": True, "lfs_endpoint": x}) in (400, 422)); is_(f"nor by the page {x!r}", 200, page("robin", "/repo/migrate", {"service": "1", "uid": "2", "clone_addr": "https://example.test/a/b", "repo_name": "bad", "lfs": "on", "lfs_endpoint": x})[0])
st.unchanged("endpoints that aren't allowed")
start(INI + "ALLOWED_DOMAINS = localhost\n"); IN = "http://localhost:" + ("3000" if mode == "image" else "3018"); AT = f"http://localhost:{PORT}/"; p, seen = fake()
def store(): return sh("find . -type f | sort", "data/lfs").split()
def have(name): return db(f"SELECT m.oid FROM lfs_meta_object m JOIN repository r ON r.id = m.repository_id WHERE r.lower_name = '{name}' ORDER BY 1").split()
def put(repo, b): return subprocess.run(["curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "-u", "drew:" + w.PASS, "-X", "PUT", "--data-binary", "@-", f"{B}/{repo}.git/info/lfs/objects/{sha(b)}/{len(b)}"], input=b, capture_output=True).stdout.decode()
is_("a hidden file", "200", put("drew/secret", HID)); is_("a pointer to it, and to another", (201, 201), tuple(api("all", "POST", f"repos/drew/sample/contents/{n}", {"content": b64(pointer(b)), "message": "m"}) for n, b in (("hid.bin", HID), ("good.bin", GOOD))))
is_("so far one file", 1, len(store())); here = [sha(HID)]
def bring(kind, who="robin-all"): a = time.time(); r = api(who, "POST", "repos/migrate", {"clone_addr": IN + "/drew/sample.git", "repo_name": "b-" + kind, "lfs": True, "lfs_endpoint": AT + kind}); is_(f"{kind}: the repository comes all the same", 201, r); is_(f"{kind}: in time", True, time.time() - a < 60)
for kind in ("wrong", "long", "short", "gone", "led", "inside", "ten", "file", "script", "stranger", "text", "deep", "big", "moved", "error", "tus", "seven"):
    bring(kind); is_(f"{kind}: no file comes with it", [], have("b-" + kind)); is_(f"{kind}: nothing new in the store", 1, len(store())); is_(f"{kind}: the server lives", 200, api(None, "GET", "version"))
is_("nothing was asked at the other address", False, any("127.0.0.2" in x for x in seen())); is_("a file without an end was cut", True, "cut" in seen())
is_("robin can't load it", False, HID.decode() in page("robin", "/robin/b-wrong/media/branch/main/hid.bin")[1])
bring("header"); is_("a good one comes", sorted([sha(HID), sha(GOOD)]), have("b-header")); heads = [x for x in seen() if x.startswith("GET /file")]; is_("no header by a trick", False, any("X-Evil" in x or "evil.test" in x or "X Y" in x for x in heads)); is_("a good header goes along", True, all("X-Good" in x for x in heads) and heads != [])
is_("the hidden one was sent whole, though it is here", True, any(sha(HID) in x for x in heads)); n = len(seen())
r = api("all", "POST", "repos/migrate", {"clone_addr": IN + "/drew/sample.git", "repo_name": "own", "lfs": True, "lfs_endpoint": AT + "text"}); is_("nor is it taken from here for who may read it: others will see what drew brings", (201, []), (r, have("own"))); is_("it was asked for", True, len(seen()) > n)
r = api("all", "POST", "repos/migrate", {"clone_addr": IN + "/drew/sample.git", "repo_name": "own2", "lfs": True, "mirror": True, "mirror_interval": "1h", "lfs_endpoint": AT.replace("://", "://me:hunter2-Hid@") + "good"}); is_("sent from there it comes", (201, sorted([sha(HID), sha(GOOD)])), (r, have("own2")))
s_, t, _ = page("drew", "/drew/own2/settings"); is_("the endpoint's password isn't shown", (200, True, False), (s_, AT + "good" in t, "hunter2-Hid" in t)); page("drew", "/drew/own2/settings", {"action": "mirror", "interval": "2h", "mirror_address": IN + "/drew/sample.git", "mirror_username": "", "mirror_password": "", "mirror_lfs": "on", "mirror_lfs_endpoint": AT + "good"}); is_("but kept", "7200000000000|1", db("SELECT \"interval\", instr(lfs_endpoint, 'hunter2-Hid') > 0 FROM mirror WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'own2')"))
# one that drips keeps its own waiting, not everybody's
is_("a pointer to a third", 201, api("all", "POST", "repos/drew/sample/contents/slow.bin", {"content": b64(pointer(SLOW)), "message": "m"}))
for i in range(4): page("robin", "/repo/migrate", {"service": "1", "uid": "2", "clone_addr": IN + "/drew/sample.git", "repo_name": f"drip{i}", "lfs": "on", "lfs_endpoint": AT + "drip"})
time.sleep(3); t0 = time.time(); page("kim", "/repo/migrate", {"service": "1", "uid": "7", "clone_addr": IN + "/drew/sample.git", "repo_name": "quick", "lfs": "on", "lfs_endpoint": AT + "good"})
while time.time() - t0 < 60 and db("SELECT status FROM task WHERE doer_id = 7 ORDER BY id DESC LIMIT 1") not in ("3", "4"): time.sleep(.5)
is_("kim's comes meanwhile", ("4", "1"), (db("SELECT status FROM task WHERE doer_id = 7 ORDER BY id DESC LIMIT 1"), db("SELECT count(*) FROM task WHERE doer_id = 2 AND status = 1"))); is_("with its file", True, sha(SLOW) in have("quick")); is_("the others of robin's wait", ["1", "0", "0", "0"], db("SELECT status FROM task WHERE doer_id = 2 ORDER BY id DESC LIMIT 4").split()[::-1]); [page("robin", f"/robin/drip{i}/settings/migrate/cancel", {}) for i in range(4)]; time.sleep(5)
is_("nothing left half done", [], [x for x in sh("find . -type f", "data/lfs").split() if len(os.path.basename(x)) < 58]); p.terminate()
start(INI + "ALLOW_LOCALNETWORKS = true\n[server]\nLFS_START_SERVER = false\n"); r = api("all", "POST", "repos/migrate", {"clone_addr": IN + "/drew/sample.git", "repo_name": "off", "lfs": True}); is_("switched off, none come", (True, []), (r in (201, 422), have("off")))
done()
