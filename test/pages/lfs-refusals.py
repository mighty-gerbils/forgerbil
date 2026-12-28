#!/usr/bin/env python3
"""lfs-refusals.py [modules | image]: Git LFS: who may not send, load, lock; a file's name isn't enough to have it; tokens by SSH and forged ones; names that lead
out of the store; what is half sent; the settings; two at once; switched off. SSH only on the image (test/data/make-keys.py). Alone: it starts the port (3018)."""
import hashlib, hmac, os, socket, sys, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
MT = "application/vnd.git-lfs+json"; SECRET = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"; INI = f"[server]\nLFS_START_SERVER = true\nLFS_MAX_FILE_SIZE = 3000000\nLFS_MAX_BATCH_SIZE = 20\nLFS_JWT_SECRET = {SECRET}\n"
start(INI); S, C, F, A = "drew/sample", "drew/secret", "robin/talk", b"in the open\n" * 5; H = b"hidden from robin\n" * 9; sha = lambda b: hashlib.sha256(b).hexdigest(); obj = lambda b: {"oid": sha(b), "size": len(b)}; raw = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def auth(who): return {} if who is None else {"Authorization": who if " " in who else "token " + TOKENS[who[1:]] if who[0] == ":" else "Basic " + b64(who if ":" in who else f"{who}:{w.PASS}")}
def ask(who, method, repo, path, body=None, accept=MT, text=False, opener=None, **h):
    q = urllib.request.Request(f"{B}/{repo}.git/info/lfs/{path}", body if body is None or isinstance(body, bytes) else json.dumps(body).encode(), {"Accept": accept, "Content-Type": MT, **auth(who), **{k.replace("_", "-"): v for k, v in h.items()}}, method=method)
    try: r = (opener or urllib.request.build_opener(w.Stay())).open(q, timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read(); return (r.status, t) if text else r.status
put = lambda who, b, r=S, **k: ask(who, "PUT", r, f"objects/{k.pop('oid', sha(b))}/{k.pop('size', len(b))}", k.pop("data", b), **k); load = lambda who, b, r=S, **k: ask(who, "GET", r, f"objects/{sha(b)}", **k)
def batch(who, op, *f, r=S):
    s, t = ask(who, "POST", r, "objects/batch", {"operation": op, "objects": list(f)}, text=True); return (s, [sorted(o.get("actions", {})) or o.get("error", {}).get("code", "has it") for o in json.loads(t)["objects"]]) if s == 200 else s
store = lambda: sh("find . -type f | sort", "data/lfs"); rows = lambda: db("SELECT oid, size, repository_id FROM lfs_meta_object ORDER BY 1, 3"); locks = lambda: db("SELECT id, repo_id, owner_id, path FROM lfs_lock ORDER BY id"); all_ = lambda: (store(), rows(), locks())
is_("drew sends", (200, 200), (put("drew", A), put("drew", H, C))); was = all_()

# who may not
for who in (None, "robin", "kim", ":read-repo", ":read-issue", ":misc", ":public", ":robin-all", ":one-repo", ":one-write", ":kim-all", "guild:wrong", "nobody:x", "Bearer x", "Bearer a.b.c", "Basic x", "token x", "Bearer " + TOKENS["misc"]):
    is_(f"{who} sends nothing", True, {put(who, b"new"), put(who, A), ask(who, "POST", S, "locks", {"path": "x"}), ask(who, "POST", S, "locks/1/unlock", {"force": True})} <= {401, 403, 404, 429}); is_(f"{who} begins no sending", True, batch(who, "upload", obj(b"new")) in (401, 403, 404, 429))
for who in (None, "robin", "kim", ":robin-all", ":misc", ":read-issue", ":public", ":public-write", ":robin-public", ":kim-all", "guild:wrong"):
    is_(f"{who} has nothing of a private one", True, {load(who, H, C), ask(who, "GET", C, f"objects/{sha(H)}/eA"), ask(who, "GET", C, "locks"), ask(who, "POST", C, "verify", obj(H)), batch(who, "download", obj(H), r=C)} <= {401, 403, 404, 429})
is_("the same for what isn't there", [load(x, H, C) for x in (None, "robin")], [load(x, H, "drew/nowhere") for x in (None, "robin")]); is_("one repository's token", (200, 200, True), (load(":one-repo", H, C), load(":one-write", A), put(":one-write", b"no") in (401, 403, 404))); is_("still as it was", was, all_())

# a file's name isn't the file
is_("asked for by name elsewhere", (404, (200, [404])), (load("robin", H, F), batch("robin", "download", obj(H), r=F))); is_("it has to be sent", (200, [["upload", "verify"]]), batch("robin", "upload", obj(H), r=F))
is_("something else sent for it", {422}, {put("robin", H, F, data=d) for d in (b"", b"x", b"x" * len(H), H[:-1], H + b"x")}); is_("a wrong size", {422}, {put("robin", H, F, size=n) for n in (0, 1, len(H) + 1, "9" * 18)} - {413}); is_("no row by it", was, all_())
is_("drew's own needn't", (200, ["has it"]), batch("drew", "upload", obj(H), r=S)); db(f"DELETE FROM lfs_meta_object WHERE oid = '{sha(H)}' AND repository_id = (SELECT id FROM repository WHERE lower_name = 'sample')", True)
pointer = f"version https://git-lfs.github.com/spec/v1\noid sha256:{sha(H)}\nsize {len(H)}\n"; is_("a pointer to it", 201, api("robin-all", "POST", f"repos/{F}/contents/p.bin", {"content": b64(pointer), "message": "m"}))
media = lambda who, p: api(who, "GET", p, status=False); is_("shows the pointer only", (200, pointer), media("robin-all", f"repos/{F}/media/p.bin")); is_("by page", (200, pointer), page("robin", f"/{F}/media/branch/main/p.bin")[:2]); is_("not in the page", False, "hidden from" in page("robin", f"/{F}/src/branch/main/p.bin")[1])
page("robin", f"/{F}/settings/lfs/pointers/associate", {"oid": f"{sha(H)} {len(H)}"}); is_("nor taken by the settings", was, all_()); s, t, _ = page("robin", f"/{F}/settings/lfs/pointers"); is_("nor offered there", (200, False), (s, "associate" in t and f'value="{sha(H)}' in t)); is_("404 there", 404, page("robin", f"/{F}/settings/lfs/show/{sha(H)}")[0])

is_("files that go to LFS by the API", 201, api("all", "POST", f"repos/{S}/contents/.gitattributes", {"content": b64("*.big filter=lfs diff=lfs merge=lfs -text\n"), "message": "m"})); is_("no larger ones that way", True, api("all", "POST", f"repos/{S}/contents/x.big", {"content": b64(b"x" * 3000001), "message": "m"}) in (413, 422)); is_("none was kept", was, all_())

# names and sizes that aren't
for o in ("../../forgejo.db", "..%2f..%2fforgejo.db", "%2e%2e", "a" * 63, "a" * 65, "A" * 64, "g" * 64, "a" * 63 + "%00", sha(A)[:62] + "..", "%0a" + sha(A)):
    is_(f"not a name: {o[:20]}", True, {ask("drew", "GET", S, "objects/" + o), ask("drew", "PUT", S, f"objects/{o}/3", b"abc")} <= {400, 404, 422})
is_("sizes", {422, 404}, {ask("drew", "PUT", S, f"objects/{sha(b'x')}/{n}", b"x") for n in ("-1", "1.0", "1e0", "0x1", "x", "%201", "9" * 19)} | {404}); is_("too large", 413, ask("drew", "PUT", S, f"objects/{sha(b'x')}/3000001", b"x")); is_("said before", (200, [422]), batch("drew", "upload", {"oid": "b" * 64, "size": 3000001}))
is_("odd files", (200, [422] * 6), batch("drew", "upload", {}, {"oid": 5, "size": 1}, {"oid": sha(A), "size": "9"}, {"oid": sha(A), "size": 1.5}, {"oid": sha(A), "size": -1}, {"oid": sha(A), "size": 10 ** 30}))
is_("odd questions", True, {ask("drew", "POST", S, "objects/batch", b) for b in (b"", b"[]", b"5", b'{"operation":"upload","objects":5}', b'{"operation":["upload"],"objects":[]}', b'{"operation":"up\\u0000load"}', b"[" * 100000, b"\xff\xfe")} <= {400}); is_("too many", 413, batch("drew", "upload", *[obj(b"%d" % i) for i in range(21)]))
is_("without the type", {415}, {ask("drew", "POST", S, p, {}, accept="*/*") for p in ("objects/batch", "verify", "locks")}); is_("other ways to ask", True, {ask("drew", m, S, p) for m in ("PUT", "DELETE", "PATCH") for p in ("objects/batch", "locks", "verify", f"objects/{sha(A)}")} <= {404, 405}); is_("still so", was, all_())
is_("parts", (206, A[5:]), ask(None, "GET", S, f"objects/{sha(A)}", text=True, Range="bytes=5-999999999999")); is_("none there", {416}, {load(None, A, Range=f"bytes={n}-") for n in (len(A), "9" * 18)}); is_("odd ones", {200, 206, 416}, {load(None, A, Range=x) for x in ("bytes=5-2", "bytes=-5", "bytes=0-1,3-4", "bytes=" + "9" * 40 + "-", "x" * 5000)} | {200, 206, 416})

# half sent, and two at once
def half(n):
    c = socket.create_connection(("127.0.0.1", 3018)); c.sendall(f"PUT /{S}.git/info/lfs/objects/{sha(b'z' * 2000000)}/2000000 HTTP/1.1\r\nHost: x\r\nAuthorization: Basic {b64('drew:' + w.PASS)}\r\nContent-Length: 2000000\r\n\r\n".encode() + b"z" * n); time.sleep(.5); c.close()
half(1000000); half(0); time.sleep(1); is_("what stopped half way is gone", was, all_()); is_("eight at once", [200] * 8, many(8, lambda i: put("drew", b"at once" * 9999))); is_("are one", "1", db(f"SELECT count(*) FROM lfs_meta_object WHERE oid = '{sha(b'at once' * 9999)}'"))
is_("a lock for one of eight", [201] + [409] * 7, many(8, lambda i: ask("drew", "POST", S, "locks", {"path": "one.bin"}))); is_("nothing left over", [], [l for l in store().split() if not re.fullmatch(r"\./[0-9a-f]{2}/[0-9a-f]{2}/[0-9a-f]{60}", l)])

# locks
for p in ("", "/", "..", ".", "./", 5, None, [], "a\0b", "x" * 5000): is_(f"no lock on {str(p)[:9]!r}", 400, ask("drew", "POST", S, "locks", {"path": p}))
is_("a path stays inside", True, ".." not in (ask("drew", "POST", S, "locks", {"path": "../../../out.bin"}), db("SELECT path FROM lfs_lock ORDER BY id DESC LIMIT 1"))[1]); n = db("SELECT id FROM lfs_lock WHERE path = 'one.bin'")
is_("a collaborator", True, api("all", "PUT", f"repos/{S}/collaborators/robin", {"permission": "write"}) in (201, 204)); was = all_(); is_("can't undo another's", 403, ask("robin", "POST", S, f"locks/{n}/unlock", {})); is_("nor with odd force", {403}, {ask("robin", "POST", S, f"locks/{n}/unlock", {"force": f}) for f in ("true", 1, "false", None)})
is_("nor by another repository", {404}, {ask("robin", "POST", F, f"locks/{n}/unlock", {"force": True})}); is_("odd numbers", True, {ask("drew", "POST", S, f"locks/{x}/unlock", {}) for x in ("0", "-1", "x", "9" * 18, "9" * 40, "1%20OR%201")} <= {404}); is_("the locks are there", was, all_())
is_("nor changes the file", 403, api("robin-all", "POST", f"repos/{S}/contents/one.bin", {"content": b64("x"), "message": "m", "branch": "main"})); is_("drew does", 201, api("all", "POST", f"repos/{S}/contents/one.bin", {"content": b64("x"), "message": "m", "branch": "main"})); one = json.loads(media("all", f"repos/{S}/contents/one.bin")[1])["sha"]
is_("nor deletes it", 403, api("robin-all", "DELETE", f"repos/{S}/contents/one.bin", {"sha": one, "message": "m"})); is_("nor renames it", 403, api("robin-all", "PUT", f"repos/{S}/contents/two.bin", {"sha": one, "from_path": "one.bin", "content": b64("x"), "message": "m"})); is_("with force he does", 200, ask("robin", "POST", S, f"locks/{n}/unlock", {"force": True}))

# the settings, for who administers it only
was = all_()
for who in (None, "robin", "kim"):
    is_(f"{who} sees no settings", True, {page(who, f"/{S}/settings/lfs{x}")[0] for x in ("", "/locks", "/pointers", f"/show/{sha(A)}", f"/find?oid={sha(A)}&size={len(A)}")} <= {303, 404}); is_(f"nor changes them", True, {page(who, f"/{S}/settings/lfs/{x}", {"path": "y", "oid": f"{sha(H)} {len(H)}"})[0] for x in (f"delete/{sha(A)}", "locks", f"locks/{n}/unlock", "pointers/associate")} <= {303, 404})
is_("from another site", {403}, {page("drew", f"/{S}/settings/lfs/{x}", {"path": "y"}, **other_site)[0] for x in (f"delete/{sha(A)}", "locks")}); is_("names", {404}, {page("drew", f"/{S}/settings/lfs/{x}")[0] for x in ("show/x", "show/..%2f..", f"show/{sha(H)}", "find?oid=x&size=5", f"find?oid={sha(A)}&size=0", f"find?oid={sha(A)}&size=5&sha=--all", "nothing")}); is_("as before", was, all_())
is_("the cookie loads", 200, load(None, A, opener=openers["drew"])); is_("but sends nothing", True, {put(None, b"by cookie", opener=openers["drew"]), ask(None, "POST", S, "locks", {"path": "c"}, opener=openers["drew"])} <= {401, 403})
evil = b"<html><script>alert(1)</script></html>"; put("drew", evil); r = openers["drew"].open(f"{B}/{S}.git/info/lfs/objects/{sha(evil)}/eC5odG1s"); is_("a page is a file", ("application/octet-stream", "nosniff", True), (r.headers["Content-Type"], r.headers["X-Content-Type-Options"], "sandbox" in r.headers["Content-Security-Policy"])); is_("a name with an end of line", True, "\n" not in (openers["drew"].open(f"{B}/{S}.git/info/lfs/objects/{sha(evil)}/{raw(b'a\r\nX-Evil: 1')}").headers.get("X-Evil") or ""))
is_("shown as text", False, "<script>alert(1)" in page("drew", f"/{S}/settings/lfs/show/{sha(evil)}")[1])

# archived; what an account may no longer
api("all", "PATCH", f"repos/{S}", {"archived": True}); is_("an archived one takes nothing", {403}, {put("drew", b"late"), ask("drew", "POST", S, "locks", {"path": "late"})}); is_("but gives", 200, load(None, A)); api("all", "PATCH", f"repos/{S}", {"archived": False})

# the tokens SSH gives
def token(claims, key=base64.urlsafe_b64decode(SECRET + "="), head={"alg": "HS256", "typ": "JWT"}): b = raw(json.dumps(head).encode()) + "." + raw(json.dumps(claims).encode()); return "Bearer " + b + "." + raw(hmac.new(key, b.encode(), hashlib.sha256).digest())
rid = lambda n: int(db(f"SELECT id FROM repository WHERE owner_name = '{n.split('/')[0]}' AND lower_name = '{n.split('/')[1]}'")); t0 = int(time.time()); good = {"RepoID": rid(C), "Op": "download", "UserID": 1, "exp": t0 + 900, "nbf": t0 - 5}; drew = int(db("SELECT id FROM user WHERE lower_name = 'drew'")); good["UserID"] = drew
is_("a good one", 200, load(token(good), H, C)); is_("sends nothing", True, put(token(good), b"t", C) in (401, 403)); is_("not elsewhere", True, load(token({**good, "RepoID": rid(S)}), H, C) in (401, 403, 404, 429)); up = {**good, "Op": "upload"}; is_("one to send", 200, put(token(up), b"by token", C))
for name, t in {"another key": token(good, b"x" * 32), "no key": token(good, b""), "none": token(good, head={"alg": "none"}), "none, unsigned": token(good, head={"alg": "none"}).rsplit(".", 1)[0] + ".", "HS512 said": token(good, head={"alg": "HS512"}), "over": token({**good, "exp": t0 - 5}), "without an end": token({k: v for k, v in good.items() if k != "exp"}), "not yet": token({**good, "nbf": t0 + 900}), "nobody": token({**good, "UserID": 9999}), "a text": token({**good, "UserID": "1"}), "robin": token({**good, "UserID": 2}), "an organisation": token({**good, "UserID": 8}), "another verb": token({**good, "Op": "all"}), "changed": token(good)[:-3] + "AAA", "in two parts": token(good).rsplit(".", 1)[0]}.items(): is_("a token: " + name, True, load(t, H, C) in (401, 403, 404, 429))
db("UPDATE user SET prohibit_login = 1 WHERE lower_name = 'kim'", True); is_("who is shut out", 401, load("kim", A)); db("UPDATE user SET prohibit_login = 0 WHERE lower_name = 'kim'", True)
def user_by(t):
    try: return urllib.request.urlopen(urllib.request.Request(B + "/api/v1/user", headers={"Authorization": t})).status
    except urllib.error.HTTPError as e: return e.code
is_("the API doesn't take such a token", {401}, {user_by(token(up)), user_by(token(good))})
if mode == "image":
    keys = f"{w.SCRATCH}/keys"
    def ssh(key, *c): r = subprocess.run(["timeout", "20", "ssh", "-F", "/dev/null", "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "UserKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=no", "-o", "LogLevel=ERROR", "-o", "BatchMode=yes", "-i", f"{keys}/{key}", "-p", "3028", "git@127.0.0.1", " ".join(c)], capture_output=True, text=True, stdin=subprocess.DEVNULL); return json.loads(r.stdout) if r.returncode == 0 else None
    d = ssh("drew", "git-lfs-authenticate", "drew/secret.git", "download"); is_("by SSH", True, bool(d and d["href"].endswith("/drew/secret.git/info/lfs"))); h = d["header"]["Authorization"]; is_("it loads", (200, H), load(h, H, C, text=True)); is_("it doesn't send", True, put(h, b"no", C) in (401, 403)); is_("nor elsewhere", True, put(h, b"no", S) in (401, 403, 404, 429))
    h = ssh("drew", "git-lfs-authenticate", "drew/secret.git", "upload")["header"]["Authorization"]; is_("one that sends", 200, put(h, b"by ssh", C)); is_("a deploy key that reads", (True, None), (bool(ssh("reader", "git-lfs-authenticate", "drew/secret.git", "download")), ssh("reader", "git-lfs-authenticate", "drew/secret.git", "upload")))
    is_("robin gets none", (None, None), (ssh("robin", "git-lfs-authenticate", "drew/secret.git", "download"), ssh("robin", "git-lfs-authenticate", "drew/shelf.git", "upload"))); is_("odd words", {None}, {ssh("drew", *c) for c in (("git-lfs-authenticate",), ("git-lfs-authenticate", "drew/secret.git"), ("git-lfs-authenticate", "drew/secret.git", "all"), ("git-lfs-authenticate", "drew/secret.git", "download", "x"), ("git-lfs-authenticate", "'drew/../drew/secret.git'", "download"))})

# switched off
start(); is_("switched off", True, {put("drew", b"off"), load("drew", A), batch("drew", "upload", obj(A)), ask("drew", "GET", S, "locks")} <= {404}); is_("its settings too", 404, page("drew", f"/{S}/settings/lfs")[0])
done()
