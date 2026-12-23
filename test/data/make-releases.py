#!/usr/bin/env python3
"""make-releases.py: drew/shelf on the reference (localhost:3017): tags and releases of every kind, with files. Run once, on a reference without it."""
import base64, json, sys, time, urllib.error, urllib.parse, urllib.request
B = "http://localhost:3017/api/v1"; A = "Basic " + base64.b64encode(b"drew:reference-Pass1").decode()
def call(method, path, body=None, raw=None, ctype="application/json"):
    data = raw if raw is not None else None if body is None else json.dumps(body).encode()
    try:
        with urllib.request.urlopen(urllib.request.Request(B + path, data, {"Authorization": A, "Content-Type": ctype}, method=method), timeout=30) as r: t = r.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e: sys.exit(f"{method} {path}: {e.code} {e.read()[:200]}")
R = "/repos/drew/shelf"; b64 = lambda s: base64.b64encode(s.encode()).decode()
call("POST", "/user/repos", {"name": "shelf", "description": "Tags & <releases>", "auto_init": True, "default_branch": "main", "readme": "Default"})
file = lambda n, s, **k: call("POST", f"{R}/contents/{n}", {"content": b64(s), **k})
def release(tag, name="", note="", files=(), **k):
    time.sleep(1.1); r = call("POST", f"{R}/releases", {"tag_name": tag, "name": name, "body": note, **k})   # a second apart: they are listed by time
    for n, s in files:
        if s.startswith("http"): call("POST", f"{R}/releases/{r['id']}/assets?name={urllib.parse.quote(n)}&external_url={urllib.parse.quote(s, '')}", raw=b"--X--\r\n", ctype="multipart/form-data; boundary=X")
        else: call("POST", f"{R}/releases/{r['id']}/assets?name={urllib.parse.quote(n)}", raw=s.encode(), ctype="application/octet-stream")
    return r
release("v0.1", "The first"); file("a.txt", "one\n"); file("dir/run.sh", "echo\n"); file(".gitattributes", "secret.txt export-ignore\n"); file("secret.txt", "not in an archive\n"); file("side.txt", "x\n", new_branch="side")
for n in range(1, 9): release(f"v0.1.{n}", f"Small {n}")
call("POST", f"{R}/tags", {"tag_name": "only-a-tag"}); call("POST", f"{R}/tags", {"tag_name": "with-words", "message": "Words of a tag\n\nand *more*"}); call("POST", f"{R}/tags", {"tag_name": "deep/er/tag", "target": "side"})
release("v1.0", "One & <b>only</b>", "## What is new\n\n- fixes #1, thanks @robin\n- see [a file](a.txt)\n\n<script>alert(1)</script>", [("setup.exe", "x" * 3000), ("a b & c.txt", "words"), ("elsewhere", "https://example.test/x?a=1&b=2")])
file("later.txt", "later\n"); release("v1.1-rc", "Candidate", prerelease=True); release("side/v1", "From the side", target_commitish="side"); release("plain", "No archives", hide_archive_links=True, files=[("one.txt", "1"), ("one.txt", "2")])
release("quiet", "Nothing to load", hide_archive_links=True); release("v2.0", "Still a draft", "Soon.", [("draft.txt", "d")], draft=True)
print("made")
