#!/usr/bin/env python3
"""lfs-writes.py [-v]: writes.py for Git LFS: what git-lfs asks (batch, sending, loading, parts of a file, locks), files changed by the API and pages where
.gitattributes wants them there, media, forks, the settings; rows, pages, and what lies in the store. After tools/ref-copy.sh and a fresh port, both with
FORGERBIL_INI=test/pages/lfs.ini."""
import base64, hashlib, importlib.util, json, os, re, subprocess, sys, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
D, R, N = "drew", "robin", None; MT = "application/vnd.git-lfs+json"; TOKENS = json.load(open(w.SCRATCH + "/tokens.json")); b64 = lambda b: base64.b64encode(b.encode() if isinstance(b, str) else b).decode()
S, C, F = "drew/sample", "drew/secret", "robin/talk"; A, B_, X, BIG = b"first file\n" * 9, b"\0\1second" * 40, b"\x89PNG\r\n\x1a\n" + b"\0" * 90, b"0123456789" * 20000
sha = lambda b: hashlib.sha256(b).hexdigest(); obj = lambda b: {"oid": sha(b), "size": len(b)}; pointer = lambda b: f"version https://git-lfs.github.com/spec/v1\noid sha256:{sha(b)}\nsize {len(b)}\n".encode()
auth = lambda who: {} if who is None else {"Authorization": "token " + TOKENS[who[1:]] if who[0] == ":" else "Basic " + b64(f"{who}:{w.PASS}" if ":" not in who else who)}
def ask(who, method, path, body=None, meant=None, accept=MT, **h):
    def step(base):
        data = body if body is None or isinstance(body, bytes) else json.dumps(body).encode()
        q = urllib.request.Request(base + path, data, {"Accept": accept, "Content-Type": MT, **auth(who), **{k.replace("_", "-"): v for k, v in h.items()}}, method=method)
        try: r = urllib.request.build_opener(w.Stay()).open(q, timeout=30)
        except urllib.error.HTTPError as e: r = e
        t = r.read(); kind = (r.headers.get("Content-Type") or "").split(";")[0]
        if meant: return (0, None, None, "as meant" if r.status == meant[base == w.OURS] else f"not as meant {r.status} {t[:200]}")
        t = w.norm(t) if kind.endswith("json") else (f"{len(t)} bytes {sha(t)[:12]}" if r.status < 300 else "")
        t = re.sub(r'"locked_at":"[^"]*"', '"locked_at":"T"', t); t = "" if "application/json" in kind and r.status >= 400 else t
        if r.status in (401, 422): return (r.status, None, None, "")               # the words are the port's own
        kind = MT if "/info/lfs/locks" in path and kind == "application/json" else kind   # what git-lfs's documents ask for; Forgejo says JSON
        return (r.status, kind if r.status < 300 else None, None, " ".join([t, r.headers.get("WWW-Authenticate") or "", (r.headers.get("Content-Disposition") or "").split("; filename*")[0] if "/info/lfs" in path else ""]))
    step.__doc__ = f"{who} {method} {path} {str(body)[:100]} {h or ''}"; return step
at = lambda r: f"/{r}.git/info/lfs"
def batch(who, op, *files, r=S, meant=None, **k): return ask(who, "POST", at(r) + "/objects/batch", {"operation": op, "transfers": ["basic"], "objects": list(files), **k}, meant)
def put(who, b, r=S, data=None, size=None, meant=None): return ask(who, "PUT", f"{at(r)}/objects/{sha(b)}/{len(b) if size is None else size}", b if data is None else data, meant)
def load(who, b, r=S, meant=None, tail="", **h): return ask(who, "GET", f"{at(r)}/objects/{sha(b)}{tail}", meant=meant, **h)
def api(who, method, path, body=None, meant=None):
    inner = ask(who, method, "/api/v1/" + path, body, meant, accept="application/json", Content_Type="application/json")
    def step(base): a = inner(base); return a if meant or a[0] >= 400 or "/media/" in path or "/raw/" in path else (a[0], None, None, "")
    step.__doc__ = inner.__doc__; return step
def make(who, repo, path, data, meant=None): return api(who, "POST", f"repos/{repo}/contents/{path}", {"content": b64(data), "message": "m"}, meant)
def get(path, who=D): return w.post(who, path, None, method="GET")
def sent(path, form, who=D): return w.post(who, path, form, "form")
lock = lambda who, method, tail="", body=None, r=S, meant=None: ask(who, method, f"{at(r)}/locks{tail}", body, meant)
num = {}
def unlock(who, path, force=False, meant=None):   # by the number that path's lock has
    def step(base):
        q = urllib.request.Request(base + at(S) + "/locks?path=" + urllib.parse.quote(path), headers={"Accept": MT, **auth(D)}); l = json.loads(urllib.request.urlopen(q).read())["locks"]
        return lock(who, "POST", f"/{l[0]['id'] if l else 9999}/unlock", {"force": force}, meant=meant)(base)
    step.__doc__ = f"{who} unlocks {path} {force}"; return step
def store(base): return (0, None, None, subprocess.run(["podman", "unshare", "sh", "-c", f"cd {w.SCRATCH}/{w.FOLDER[base]}/data/lfs 2>/dev/null && find . -type f | sort | xargs sha256sum"], capture_output=True, text=True).stdout)
store.__doc__ = "what lies in the store"
def ssh(op, repo=S): return None
STEPS = [
  # by hand, as git-lfs does it
  batch(None, "download", obj(A)), batch(None, "upload", obj(A)), batch(R, "upload", obj(A)), batch(D, "upload", obj(A), obj(B_)), batch(D, "upload", {"oid": "x", "size": 1}, {"oid": sha(A), "size": -1}), batch(D, "nothing", obj(A)), batch(D, "upload"), batch(D, "upload", {"oid": "a" * 64, "size": 3000001}),
  batch(D, "upload", *[obj(b"%d" % i) for i in range(21)]), ask(D, "POST", at(S) + "/objects/batch", b"{", accept=MT), ask(D, "POST", at(S) + "/objects/batch", {"operation": "upload"}, accept="application/json"), batch("drew:wrong", "upload", obj(A)), batch(":all", "upload", obj(A), meant=(401, 200)), batch(":read-repo", "download", obj(A), meant=(401, 200)), batch(":read-repo", "upload", obj(A), meant=(401, 403)), batch(":misc", "download", obj(A), meant=(401, 403)),
  batch(D, "download", obj(A), r="drew/nowhere"), batch(None, "download", obj(A), r=C), batch(None, "download", obj(A), r="drew/nowhere", meant=(404, 401)), batch(R, "download", obj(A), r=C, meant=(401, 404)),
  put(None, A), put(R, A), put(D, A, data=b"other", meant=(422, 422)), put(D, A, size=5), put(D, A, size="x"), put(D, b"", size=0), put(D, A), put(D, A), put(D, B_), put(D, X), put(D, BIG), store,
  batch(D, "upload", obj(A)), batch(D, "upload", {"oid": sha(A), "size": 5}), batch(None, "download", obj(A), obj(B_), obj(b"none"), {"oid": sha(A), "size": 5}), batch(D, "download", obj(A), ref={"name": "refs/heads/main"}),
  load(None, A), load(None, A, tail="/" + base64.urlsafe_b64encode(b"na me.txt").decode().rstrip("=")), load(None, b"none"), load(None, A, r=C), load(R, A, r=C, meant=(401, 404)), load(D, A, r=C), ask(None, "GET", at(S) + "/objects/xyz"), load(None, BIG),
  load(None, A, Range="bytes=5-9"), load(None, A, Range="bytes=5-"), load(None, A, Range="bytes=5-99999"), load(None, A, Range="bytes=9999-", meant=(416, 416)), load(None, BIG, Range="bytes=100000-"), load(None, A, Range="nonsense"), load(None, A, meant=(415, 200) if False else None),
  ask(D, "POST", at(S) + "/verify", obj(A)), ask(D, "POST", at(S) + "/verify", obj(b"none")), ask(R, "POST", at(S) + "/verify", obj(A)), ask(D, "POST", at(S) + "/verify", {"oid": "x"}), ask(D, "POST", at(S) + "/verify", b"x"), ask(D, "GET", at(S) + "/nothing"),
  # another repository: what one may read needn't be sent again, what one may not has to be
  put(D, b"a secret", r=C), batch(D, "upload", obj(A), r=C), batch(R, "upload", obj(A), r=F), batch(R, "upload", obj(b"a secret"), r=F), put(R, b"a secret", r=F, data=b"not it..", meant=(422, 422)), load(R, b"a secret", r=F), put(R, b"a secret", r=F), load(R, b"a secret", r=F), store,
  # locks
  lock(None, "GET"), lock(D, "GET"), lock(D, "POST", "", {"path": "src/a.bin"}), lock(D, "POST", "", {"path": "./src//a.bin"}), lock(D, "POST", "", {"path": "SRC/A.bin"}), lock(D, "POST", "", {"path": "b/../c.bin"}), lock(R, "POST", "", {"path": "r.bin"}), lock(None, "POST", "", {"path": "r.bin"}), lock(D, "POST", "", b"x"), lock(D, "POST", "", {"path": "README.md"}),
  lock(D, "GET"), lock(R, "GET"), lock(D, "GET", "?path=src/a.bin"), lock(D, "GET", "?path=none"), lock(D, "GET", "?id=9999"), lock(D, "GET", "?id=x", meant=(400, 400)), lock(D, "GET", "?limit=2"), lock(D, "GET", "?limit=2&cursor=2"), lock(D, "GET", "?limit=1&cursor=2"), lock(D, "POST", "/verify", {}), lock(R, "POST", "/verify", {}), lock(D, "GET", r="drew/nowhere", meant=(401, 404)),
  # somebody else who may write there
  api(D, "PUT", f"repos/{S}/collaborators/robin", {"permission": "write"}), lock(R, "POST", "", {"path": "r.bin"}), lock(D, "POST", "/verify", {}), lock(R, "POST", "/verify", {}), unlock(R, "c.bin", meant=(500, 403)), unlock(R, "c.bin", True), unlock(R, "c.bin", meant=(500, 404)), get(f"/{S}/src/branch/main/README.md"), get(f"/{S}/src/branch/main/README.md", R),
  # where .gitattributes wants a file in LFS
  make(D, S, ".gitattributes", b"*.bin filter=lfs diff=lfs merge=lfs -text\n*.txt filter=lfs lockable\n"), make(D, S, "x.bin", B_), make(D, S, "new.bin", b"\0new by the API" * 5), make(D, S, "t.txt", b"text in LFS\nsecond line\n"), make(D, S, "plain.md", b"# plain\n"), make(D, S, "p.png", X), make(D, S, "ptr.dat", pointer(A)), make(D, S, "big.dat", pointer(BIG)), make(D, S, "lost.dat", pointer(b"none")), make(D, S, "docs/README.md", pointer(A)),
  store, *[ask(None, "GET", f"/{S}/{k}/branch/main/{p}", accept="*/*") for k in ("raw", "media") for p in ("x.bin", "t.txt", "ptr.dat", "big.dat", "lost.dat", "plain.md", "p.png", "nothing")], *[api(None, "GET", f"repos/{S}/{k}/{p}") for k in ("raw", "media") for p in ("x.bin", "t.txt", "big.dat", "lost.dat", "plain.md")],
  api(D, "GET", f"repos/{S}/contents/t.txt"),
  # by the settings
  sent(f"/{S}/settings/lfs/locks", {"path": "by/hand.bin"}), sent(f"/{S}/settings/lfs/locks", {"path": "by/hand.bin"}), sent(f"/{S}/settings/lfs/locks", {"path": ""}), sent(f"/{S}/settings/lfs/locks", {"path": "x/"}), sent(f"/{S}/settings/lfs/locks", {"path": "x"}, R), sent(f"/{S}/settings/lfs/delete/{sha(X)}", {}), sent(f"/{S}/settings/lfs/delete/xyz", {}), sent(f"/{S}/settings/lfs/delete/{sha(A)}", {}, R), store,
  # a fork takes the rows along
  api(R, "POST", f"repos/{S}/forks", {}), load(R, B_, r="robin/sample"), put(D, b"made later"), get(f"/{S}/settings/lfs/locks"), get(f"/{S}/settings/lfs", R),
]
P = f"/{S}"; PAGES = [P, P + "/settings/lfs", P + "/settings/lfs/locks", P + "/settings/lfs/pointers", P + "/settings", *[f"{P}/settings/lfs/show/{sha(b)}" for b in (A, B_, X, BIG, b"none", b"text in LFS\nsecond line\n")],
  *[f"{P}/settings/lfs/find?oid={sha(b)}&size={len(b)}" for b in (A, B_, b"none")], P + "/settings/lfs/find", *[f"{P}/src/branch/main/{f}" for f in ("x.bin", "t.txt", "ptr.dat", "big.dat", "lost.dat", "README.md", "docs", "docs/README.md", "p.png")], "/robin/sample/src/branch/main/t.txt", "/robin/sample", P + "/_upload/main", P + "/_edit/main/t.txt"]
less = w.PAGE; w.PAGE = lambda path, lines, ours: sorted(less(path, lines, ours)) if "/lfs/find" in path else less(path, lines, ours)   # commits of the same second come in any order
w.MEANT = lambda who, method, path, fields, ref, ours: "/locks" in f"{who}{path}" and ref[0] == ours[0] == 409   # Forgejo says which lock is there only when the path is written the same
if __name__ == "__main__":
    # ids of commits as what the commits hold, and not how well git packed them
    s = importlib.util.spec_from_file_location("pulls", os.path.join(os.path.dirname(os.path.abspath(__file__)), "pull-writes.py")); p = importlib.util.module_from_spec(s); s.loader.exec_module(p)
    def label(folder, text): return re.sub(r'data-previewable-extensions="[^"]*"', "", re.sub(r'("git_size": |"size": )(\d+)', lambda m: m[1] + str(int(m[2]) // 4000), p.label(folder, text)))
    w.LABEL = label; was = w.rows; w.rows = lambda f, t: [json.dumps({**json.loads(x), "encoded": 0}) for x in was(f, t)]; w.IGNORED = ("created",)
    sys.exit(w.main(STEPS, ["lfs_meta_object", "lfs_lock", "repository"], PAGES))
