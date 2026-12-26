#!/usr/bin/env python3
"""storage-refusals.py [modules | image]: files in S3 (bucket.py) when S3 fails, is slow, hangs up or lies far away: what couldn't be kept leaves no row, what a
row needs isn't deleted, nothing stays half done, others don't wait; addresses that lead there (SERVE_DIRECT) only for who may read; settings that can't work stop the
server; pictures where older settings put them. Alone: it starts the port (3018). Two minutes."""
import hashlib, http.client, os, shutil, sys, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *; from bucket import Bucket, KEY, SECRET, PORT, loose, seed
import runner as rn
INI = open(HERE + "/test/pages/storage.ini").read(); FOLDER = f"{w.SCRATCH}/{w.FOLDER[B]}-bucket"; sha = lambda b: hashlib.sha256(b).hexdigest(); b = None; T, S = "drew/talk", "drew/sample"
def run(ini, s3=True, region="", old=False):  # the port anew with a bucket: its own data in it when old
    global b
    if b: b.stop(); b = None
    openers.clear(); openers[None] = urllib.request.build_opener(w.Stay())
    if old: seed(f"{w.SCRATCH}/ref/data/data", FOLDER)
    with tempfile.NamedTemporaryFile("w", dir=w.SCRATCH) as f: f.write("\n" + ini); f.flush(); subprocess.run(["tools/serve.sh", mode], cwd=HERE, env={**os.environ, "FORGERBIL_INI": f.name}, check=True, capture_output=True)
    if s3: b = Bucket("forgerbil-dev", FOLDER, region, fresh=not old)
def up(seconds=60):                          # does it answer; False: it has ended
    for _ in range(seconds * 4):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); return True
        except OSError: pass
        if subprocess.run(["podman", "inspect", "-f", "{{.State.Running}}", "forgerbil-dev"], capture_output=True, text=True).stdout.strip() != "true": return False
        time.sleep(.25)
def logged(): r = subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True); return r.stdout + r.stderr
def raw(who, method, path, data=None, stay=True, **h):   # => status, bytes, headers
    q = urllib.request.Request(B + path, data, {**({"Authorization": "Basic " + b64(f"{who}:{w.PASS}")} if who else {}), "Content-Type": "application/octet-stream", **{k.replace("_", "-"): v for k, v in h.items()}}, method=method)
    try: r = urllib.request.build_opener(w.Stay()).open(q, timeout=120)
    except urllib.error.HTTPError as e: r = e
    try: return r.status, r.read(), r.headers
    except (OSError, http.client.HTTPException): return r.status, None, r.headers   # it broke off
def attach(data, name="a.txt", where=f"{T}/issues/1"): return raw("drew", "POST", f"/api/v1/repos/{where}/assets", b'--X\r\nContent-Disposition: form-data; name="attachment"; filename="%s"\r\n\r\n%s\r\n--X--\r\n' % (name.encode(), data), Content_Type="multipart/form-data; boundary=X")[:2]
lfs = lambda data, repo=S: raw("drew", "PUT", f"/{repo}.git/info/lfs/objects/{sha(data)}/{len(data)}", data)[0]; load = lambda data, repo=S, who="drew", **h: raw(who, "GET", f"/{repo}.git/info/lfs/objects/{sha(data)}", **h)
package = lambda data, name, who="drew": raw(who, "PUT", f"/api/packages/drew/generic/tool/1/{name}", data)[0]
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="); picture = lambda b=PNG: api("all", "POST", f"repos/{S}/avatar", {"image": b64(b)})   # the same once more isn't sent again
TABLES = "attachment lfs_meta_object package_blob package_file package_version"; count = lambda: [db(f"SELECT count(*) FROM {t}") for t in TABLES.split()] + [db(f"SELECT avatar FROM repository WHERE lower_name = 'sample' AND owner_name = 'drew'")]
spare = lambda: sh("find tmp/forgerbil-s3 -type f 2>/dev/null; true", "data").split(); asked = lambda s: (lambda t: t.split())(db(s))
def whole(what): is_(f"rows and objects belong together: {what}", [], sorted(loose(db, b.objects()) - LOOSE)[:4]); is_(f"nothing half done: {what}", ([], []), (spare(), b.ask("uploads")))
def key(kind, h): return f"{kind}/{h[:2]}/{h[2:4]}/{h[4:] if kind == 'lfs' else h}"

# settings that can't work
for name, ini in (("nobody there", INI.replace(str(PORT), "19001")), ("another secret", INI.replace(SECRET, "wrong")), ("another key", INI.replace(KEY, "wrong")), ("no key", INI.replace(KEY, "")), ("an unknown kind", INI.replace("= minio", "= ftp")), ("no host", INI.replace("localhost:", "local host:")), ("no bucket's name", INI.replace("= kept", "= ../x"))):
    run(ini, s3=name.startswith("another")); is_(f"{name}: it doesn't start", False, up(120)); is_(f"{name}: it says so", True, any("error" in l.lower() for l in logged().split("\n"))); is_(f"{name}: the secret isn't said", False, SECRET in logged())
# found by itself: the region; the bucket is made
run(INI.replace("MINIO_LOCATION = us-east-1\n", ""), region="eu-central-1"); is_("the region is found", True, up()); is_("the bucket is made", True, os.path.isdir(FOLDER + "/kept"))

run(INI, old=True); is_("it starts", True, up()); LOOSE = loose(db, b.objects()); was = count()
# kept there and nowhere else
s, t = attach(b"kept away"); v = json.loads(t); u = v["uuid"]; is_("a file", 201, s); is_("its object", (9, sha(b"kept away")), b.objects().get(f"attachments/{u[0]}/{u[1]}/{u}")); is_("it comes back", b"kept away", raw("drew", "GET", "/attachments/" + u)[1])
A = b"large " * 3000; is_("LFS, a package, a picture", (200, 201, 204), (lfs(A), package(A, "a"), picture())); is_("one name for each", (True, True), (key("lfs", sha(A)) in b.objects(), key("packages", sha(A)) in b.objects()))
is_("nothing on the disk", "", sh(f"find attachments lfs packages repo-avatars -name '*{u}*' -o -name '{sha(A)}' -o -name '{sha(A)[4:]}'", "data")); is_("a part", (206, A[100:200]), load(A, Range="bytes=100-199")[:2]); is_("beyond the end", 416, load(A, Range="bytes=999999-")[0]); whole("the first ones")
is_("a name that isn't one", {404}, {raw("drew", "GET", "/attachments/" + x)[0] for x in ("..%2F..%2Flfs", "x" * 36, u[:-1] + "x")})

# S3 says no, whenever it is asked to keep something
was = count(); new = [b"new %d " % i * 500 for i in range(9)]
for how in (500, 403, "cut"):
    b.rules(("^(PUT|POST) ", how, 99))
    is_(f"{how}: nothing is taken", True, all(x >= 400 for x in (attach(new[0])[0], lfs(new[1]), package(new[2], "n"), picture(PNG + str(how).encode()) if how != "cut" else 500))); b.rules(); is_(f"{how}: no rows", was[:-1], count()[:-1]); whole(f"after {how}")
    is_(f"{how}: a picture that is there stays", 200, raw(None, "GET", "/repo-avatars/" + count()[-1])[0])
b.rules(("^PUT ", 503, 2)); is_("a moment's failure isn't noticed", (201, 200, 201), (attach(new[0])[0], lfs(new[1]), package(new[2], "n"))); b.rules(); whole("after two failures")
is_("the same package's file again", 409, package(new[2], "n")); whole("a package refused")
# or to throw something away: the rows go, the object stays and the log says so
n = json.loads(attach(b"to go")[1]); b.rules(("^DELETE ", 500, 99)); is_("deleted", 204, raw("drew", "DELETE", f"/api/v1/repos/{T}/issues/1/assets/{n['id']}")[0]); time.sleep(3); b.rules(); is_("its row went", "0", db(f"SELECT count(*) FROM attachment WHERE uuid = '{n['uuid']}'"))
is_("the log says what stayed", True, "could not be removed: attachments/" in logged()); LOOSE |= {f"no row: attachments/{n['uuid'][0]}/{n['uuid'][1]}/{n['uuid']}"}
n = json.loads(attach(b"to go too")[1]); is_("deleted as it should", 204, raw("drew", "DELETE", f"/api/v1/repos/{T}/issues/1/assets/{n['id']}")[0]); time.sleep(1); whole("after deleting")
# the connection breaks off while something is loaded: it goes on where it was
BIG = os.urandom(1 << 20) * 40; is_("a large one", 200, lfs(BIG)); is_("in parts", True, sum("partNumber=" in l for l in b.ask("seen")) >= 3); is_("whole there", len(BIG), b.objects()[key("lfs", sha(BIG))][0])
b.rules(("^GET .*" + sha(BIG)[4:], "half", 3)); r = load(BIG); is_("whole though it broke off", (200, sha(BIG)), (r[0], sha(r[1] or b""))); is_("asked again from there", True, len([l for l in b.ask("seen") if sha(BIG)[4:] in l]) >= 4)
b.rules(("^GET .*" + sha(BIG)[4:], "half", 1), ("^GET .*" + sha(BIG)[4:], 403, 99)); r = load(BIG); is_("one that can't be finished isn't taken for whole", False, r[0] == 200 and r[1] is not None and len(r[1]) >= len(BIG)); b.rules()
OTHER = b"y" + BIG; b.rules(("partNumber=2", 500, 99)); is_("a part that fails", True, lfs(OTHER) >= 500); b.rules(); whole("a part failed"); b.rules(("^POST .*uploadId=", 500, 99)); is_("parts that can't be joined", True, lfs(OTHER) >= 500); b.rules(); whole("parts not joined")
# nobody waits for S3 but who wants something of it
b.rules(("^PUT ", "slow6", 99)); th = [threading.Thread(target=f) for f in (lambda: attach(b"slow"), lambda: lfs(b"slow"), lambda: package(b"slow", "s"), picture)]; [x.start() for x in th]; time.sleep(1.5); a = time.time()
is_("pages, writing and files meanwhile", (200, 201, 200), (page(None, "/drew/sample")[0], api("all", "POST", f"repos/{T}/issues", {"title": "Meanwhile"}), load(A)[0])); is_("without waiting", True, time.time() - a < 4); [x.join() for x in th]; b.rules(); whole("slow ones")

# one object, several rows: it goes with the last. And many at once
is_("in two repositories", (200, 200), (lfs(new[3]), lfs(new[3], "drew/secret"))); gone = lambda r, d: page("drew", f"/{r}/settings/lfs/delete/{sha(d)}", {})[0]
is_("one lets go", True, gone(S, new[3]) < 400); time.sleep(.5); is_("it is still there", (404, 200), (load(new[3])[0], load(new[3], "drew/secret")[0])); gone("drew/secret", new[3]); time.sleep(1); is_("now it is gone", False, key("lfs", sha(new[3])) in b.objects())
def storm(i):
    for _ in range(4): lfs(new[4], (S, "drew/secret")[i % 2]); gone((S, "drew/secret")[i % 2], new[4])
    return 0
many(6, storm); time.sleep(1); whole("sending and deleting the same at once"); is_("who comes last has it", (200, 200), (lfs(new[4]), load(new[4])[0]))
is_("one name, eight at once: one gets it", [201] + [409] * 7, many(8, lambda i: package(b"all the same" * 99, "race"))); is_("eight names, one file", [201] * 8, many(8, lambda i: package(b"all the same" * 99, f"r{i}"))); is_("eight files", [201] * 8, many(8, lambda i: package(b"%d" % i * 999, f"d{i}"))); whole("packages at once")
is_("one name goes, the file stays", (204, 200), (raw("drew", "DELETE", "/api/packages/drew/generic/tool/1/r0")[0], raw("drew", "GET", "/api/packages/drew/generic/tool/1/r1")[0]))
# a repository goes: what others have of it stays
api("all", "POST", "user/repos", {"name": "brief", "auto_init": True}); lfs(new[5], "drew/brief"); lfs(A, "drew/brief"); is_("with all of its own", 204, api("all", "DELETE", "repos/drew/brief")); time.sleep(2); is_("only its own goes", (False, True), (key("lfs", sha(new[5])) in b.objects(), key("lfs", sha(A)) in b.objects())); whole("a repository deleted")
# S3 fails while a job's artifact is finished: the job asks again and it is all there, not an artifact of nothing. No hash is sent: only the bytes tell
M = "drew/made"; api("all", "POST", "user/repos", {"name": "made", "auto_init": True, "default_branch": "main"}); api("all", "PATCH", "repos/" + M, {"has_actions": True}); v = rn.Runner(B).call("Register", {"name": "near", "token": json.loads(api("all", "GET", f"repos/{M}/actions/runners/registration-token", None, False)[1])["token"], "labels": ["docker"], "ephemeral": False})["runner"]
near = rn.Runner(B, v["uuid"], v["token"]); is_("a workflow", 201, api("all", "POST", f"repos/{M}/contents/.forgejo/workflows/ci.yml", {"content": b64("on: push\njobs: {a: {runs-on: docker, steps: [{run: ls}]}}\n"), "message": "x", "branch": "main"})); job = []
for _ in range(60): job = job or near.fetch() or time.sleep(.25) or []
jwt = rn.plain(job[0]["context"])["gitea_runtime_token"]; ids = dict(zip(("workflow_run_backend_id", "workflow_job_run_backend_id"), next(x for x in json.loads(base64.urlsafe_b64decode(jwt.split(".")[1] + "=="))["scp"].split() if x.startswith("Actions.Results")).split(":")[1:]))
made = lambda: {k: v for k, v in b.objects().items() if k.startswith("actions_artifacts/")}; before = made(); DATA = b"made " * 999; what = {**ids, "name": "good"}; end = lambda: rn.twirp(B, jwt, "FinalizeArtifact", {**what, "size": str(len(DATA))})[0]
U = rn.twirp(B, jwt, "CreateArtifact", {**what, "version": 4})[1]["signedUploadUrl"]; is_("sent, and listed", (201, 201), (rn.web(B, "PUT", U + "&comp=block&blockid=YQ==", DATA)[0], rn.web(B, "PUT", U + "&comp=blocklist", b"<BlockList><Latest>YQ==</Latest></BlockList>")[0]))
b.rules(("^PUT .*actions_artifacts", 503, 99)); is_("S3 fails at its end", 500, end()); b.rules(); is_("nothing is kept", before, made()); is_("asked again", 200, end()); is_("one object, all of it", [(len(DATA), sha(DATA))], [v for k, v in made().items() if k not in before])
is_("and it comes back", DATA, rn.web(B, "GET", rn.twirp(B, jwt, "GetSignedArtifactURL", what)[1]["signedUrl"])[2]); whole("an artifact")
# a list that says there is more, and not how to get it, isn't a whole one: no dump by it (the command is in the image only)
if mode == "image":
    dump = lambda: subprocess.run(["podman", "exec", "forgerbil-dev", "forgejo", "dump", "--file", "-", "--type", "tar", "-R"], capture_output=True)
    r = dump(); is_("a dump out of S3", (0, False), (r.returncode, b"LACKS" in r.stderr)); b.rules(("list-type=2", "short", 99)); r = dump(); b.rules(); is_("a list cut short: it fails and says why", (1, True), (r.returncode, b"how its list goes on" in r.stderr))
is_("every signature was right", [], [l for l in b.ask("seen") if l.startswith("refused")]); is_("S3 is never asked within a transaction", False, "within a transaction" in logged()); is_("nor the secret in the log", False, SECRET in logged())
r = page("drew", "/admin/config"); is_("nor on the administrator's page", (200, False, False), (r[0], SECRET in r[1], KEY in r[1]))

# addresses that lead to S3 itself: for who may read, for a while, for this one object
run(INI.replace("[server]", "SERVE_DIRECT = true\n[server]"), old=True); is_("it starts so", True, up()); api("all", "PATCH", "repos/drew/secret", {"has_issues": True}); is_("a hidden one", (200, 201), (lfs(A, "drew/secret"), attach(b"hidden", where="drew/secret/issues/" + str(json.loads(api("all", "POST", "repos/drew/secret/issues", {"title": "x"}, False)[1])["number"]))[0])); u = db("SELECT uuid FROM attachment ORDER BY id DESC LIMIT 1")
s, _, h = raw("drew", "GET", "/attachments/" + u); to = h.get("Location") or ""; is_("it leads there", (303, True, True), (s, to.startswith(f"http://localhost:{PORT}/kept/attachments/"), "X-Amz-Expires=300" in to)); is_("not to be kept by others", True, "private" in (h.get("Cache-Control") or ""))
is_("it can be loaded", b"hidden", b.curl(to)); is_("not another by it", False, b.curl(to.replace("/attachments/", "/lfs/")) == b"hidden"); is_("not for longer", b"SignatureDoesNotMatch" in b.curl(to.replace("Expires=300", "Expires=99999")), True); is_("nor without it", True, b"AccessDenied" in b.curl(to.split("?")[0]))
is_("as a file to be saved", True, b"attachment; filename=" in b.curl("-i", to)); r = raw("drew", "HEAD", "/attachments/" + u); is_("HEAD is answered here", (200, None), (r[0], r[2].get("Location")))
is_("nobody else is told", [(404, None)] * 3, [(lambda r: (r[0], r[2].get("Location")))(raw(x, "GET", "/attachments/" + u)) for x in (None, "robin", "kim")])
def batch(who, repo="drew/secret"):
    r = raw(who, "POST", f"/{repo}.git/info/lfs/objects/batch", json.dumps({"operation": "download", "objects": [{"oid": sha(A), "size": len(A)}]}).encode(), Accept="application/vnd.git-lfs+json", Content_Type="application/vnd.git-lfs+json"); return r[0], r[1].decode()
s, t = batch("drew"); o = json.loads(t)["objects"][0]["actions"]["download"]; is_("LFS by S3", (200, A), (s, b.curl(o["href"]))); is_("without the token", False, "Authorization" in (o.get("header") or {})); is_("not for robin", False, "X-Amz" in batch("robin")[1] + batch(None)[1] + batch("robin", S)[1])

# in folders: pictures where [picture] says, and where they were before that was looked at
b.stop(); b = None; start("[picture]\nREPOSITORY_AVATAR_UPLOAD_PATH = /var/lib/gitea/elsewhere\n[lfs]\nPATH = other/lfs\n[server]\nLFS_START_SERVER = true\nLFS_JWT_SECRET = AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8\n"); is_("a picture and a file", (204, 200), (picture(), lfs(A))); a = count()[-1]
is_("the picture is where it should be", f"elsewhere/{a}\n", sh("find elsewhere -type f", ".")); is_("and the file", sha(A)[4:], os.path.basename(sh("find other -type f", "data").strip())); sh(f"mkdir -p data/repo-avatars && mv elsewhere/{a} data/repo-avatars/", "."); is_("an old one is found", 200, raw(None, "GET", "/repo-avatars/" + a)[0])
# a file that lay there long and is used again is young again: `doctor --fix` in a process of its own leaves it, though its row may not be there yet
lfs(new[0]); package(new[0], "y1"); sh(f"find other packages -type f \\( -name {sha(new[0])} -o -name {sha(new[0])[4:]} \\) -exec touch -d 2020-01-01 {{}} +", "data"); old = lambda: len(sh("find other packages -type f ! -newermt 2021-01-01", "data").split())
is_("two old files", 2, old()); is_("used again", (200, 201), (lfs(new[0], "drew/secret"), package(new[0], "y2"))); is_("they are young", 0, old())
shutil.rmtree(FOLDER, ignore_errors=True); done()
