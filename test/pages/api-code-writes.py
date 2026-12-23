#!/usr/bin/env python3
"""api-code-writes.py [-v]: api-writes.py for code: files, branches, tags, releases and what belongs to them. After tools/ref-copy.sh and a fresh
port, with drew/empty in the data (test/data/make-empty.py)."""
import base64, importlib.util, json, os, re, sys, urllib.error, urllib.request
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
p = load("pull-writes"); a = load("api-writes"); w = a.w = p.w; ask, D, R, N = a.ask, a.D, a.R, a.N; pushing, pause = p.pushing, p.pause
T = "repos/drew/talk/"; E = "repos/drew/empty/"; b64 = lambda s: base64.b64encode(s if isinstance(s, bytes) else s.encode()).decode(); uuids = {}
blob = lambda s: __import__("hashlib").sha1(f"blob {len(s.encode())}\0{s}".encode()).hexdigest()
label = w.LABEL                                     # names of files are made by chance; a tag with words has the time in it
def tidy(folder, text): return re.sub(r"[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}", "UUID", label(folder, text))
w.LABEL = tidy
def tagging(*args, **k):                            # the tag's own id differs: when it was made is in it
    step = ask(*args, **k)
    def go(base): s, x, y, t = step(base); return s, x, y, re.sub(r'(?m)^(\.id: "|\.commit\.url: ".*/)[0-9a-f]{40}"', r'\1ID"', t)
    go.__doc__ = step.__doc__; return go
def upload(who, path, data, ctype="application/octet-stream", keep=None, meant=None):
    def step(base):
        q = re.sub(r"\{(\w+)\}", lambda m: str(a.kept.get((base, m[1]), 0)), path)
        try: r = urllib.request.urlopen(urllib.request.Request(f"{base}/api/v1/{q}", data=data, method="POST", headers={"Content-Type": ctype, "Authorization": "token " + a.TOKENS[who]}), timeout=60)
        except urllib.error.HTTPError as e: r = e
        t = r.read().decode("utf8", "replace")
        if keep and r.status < 300: v = json.loads(t); a.kept[base, keep] = v["id"]; uuids[base, keep] = v["uuid"]
        if meant: return (0, None, None, "as meant" if r.status == meant[base == w.OURS] else f"not as meant {r.status} {t[:200]}")
        return (r.status, None, None, a.flat(a.tidy(json.loads(t))) if r.status < 300 else "")
    step.__doc__ = f"{who} upload {path} {ctype[:30]}"; return step
def form(*parts):                                   # (name, file name or None, bytes)
    return b"".join(b'--XyZ\r\nContent-Disposition: form-data; name="%s"%s\r\n\r\n%s\r\n' % (n.encode(), b'; filename="%s"' % f.encode() if f else b"", d) for n, f, d in parts) + b"--XyZ--\r\n"
MP = "multipart/form-data; boundary=XyZ"
def download(who, what, headers={}, path=None):     # a file, as whoever asks: what it says and the headers that matter
    def step(base):
        q = path or "/attachments/" + uuids.get((base, what), "nothing"); h = {**headers, **({"Authorization": "token " + a.TOKENS[who]} if who else {})}
        if "If-None-Match" in h: h["If-None-Match"] = f'"{uuids.get((base, what))}"'
        try: r = urllib.request.build_opener(w.Stay()).open(urllib.request.Request(base + q, headers=h), timeout=60)
        except urllib.error.HTTPError as e: r = e
        body = r.read(); return (r.status, None, r.headers.get("Location"), "" if r.status >= 300 else f"{len(body)} {__import__('hashlib').sha1(body).hexdigest()} " + " | ".join(str(r.headers.get(k)) for k in ("Content-Disposition", "Etag", "X-Content-Type-Options")))
    step.__doc__ = f"{who} downloads {what or path} {headers}"; return step
C = T + "contents"; big = bytes(range(256)) * 8192
STEPS = [
  # files
  ask(D, "POST", C + "/new/dir/a.txt", {"content": b64("one\n"), "message": "A file,  \n\n  with words \n"}), ask(D, "POST", C + "/new/dir/a.txt", {"content": b64("x")}), ask(D, "POST", C + "/b.txt", {"content": b64("Größe\n")}), ask(D, "POST", C + "/nothing.txt"), ask(D, "POST", C + "/bytes.bin", {"content": b64(big)}),
  ask(D, "PUT", C + "/b.txt", {"content": b64("two\n"), "sha": blob("Größe\n")}), ask(D, "PUT", C + "/b.txt", {"content": b64("x"), "sha": blob("Größe\n")}), ask(D, "PUT", C + "/b.txt", {"content": b64("x")}), ask(D, "PUT", C + "/none.txt", {"content": b64("x"), "sha": blob("x")}, meant=(500, 404)),
  ask(D, "PUT", C + "/moved/c.txt", {"content": b64("three\n"), "sha": blob("two\n"), "from_path": "b.txt", "message": "Moved", "signoff": True}), ask(D, "PUT", C + "/new/dir/a.txt", {"content": b64("x"), "sha": blob("three\n"), "from_path": "moved/c.txt"}),
  ask(D, "POST", C + "/new/dir", {"content": b64("x")}), ask(D, "POST", C + "/new/dir/a.txt/x", {"content": b64("x")}), ask(D, "POST", C + "/a/.git/x", {"content": b64("x")}), ask(D, "POST", C + "/a/%2e%2e/%2e%2e/up.txt", {"content": b64("up\n")}, meant=(500, 422)), ask(D, "POST", C + "/x.txt", {"content": "no base64!"}), ask(D, "POST", C + "/x.txt", {"content": "YQ"}), ask(D, "POST", C + "/line.txt", {"content": "YWJj\nZGVm\n"}),
  ask(D, "DELETE", C + "/new/dir/a.txt", {"sha": blob("one\n"), "message": "Gone"}), ask(D, "DELETE", C + "/new/dir/a.txt", {"sha": blob("one\n")}), ask(D, "DELETE", C + "/moved/c.txt", {"sha": blob("one\n")}), ask(D, "DELETE", C + "/moved/c.txt", {}),
  ask(D, "POST", C + "/who.txt", {"content": b64("who\n"), "author": {"name": "Ann <Other>", "email": "ann@example.test"}, "committer": {"name": "Bob", "email": "bob@example.test"}, "dates": {"author": "2026-01-02T03:04:05+05:30", "committer": "2026-02-03T04:05:06Z"}, "signoff": True}),
  ask(D, "POST", C + "/who-2.txt", {"content": b64("who\n"), "author": {"name": "Ann", "email": "ann@example.test"}}), ask(D, "POST", C + "/who-3.txt", {"content": b64("who\n"), "committer": {"email": "bob@example.test"}}), ask(D, "POST", C + "/who-4.txt", {"content": b64("who\n"), "author": {"name": "Only a name"}}),
  # on another branch
  ask(D, "POST", C + "/side.txt", {"content": b64("side\n"), "new_branch": "by-api", "message": "Closes #3, see #4"}), ask(D, "POST", C + "/side-2.txt", {"content": b64("side\n"), "branch": "by-api"}), ask(D, "POST", C + "/side-3.txt", {"content": b64("side\n"), "new_branch": "by-api"}), ask(D, "POST", C + "/side-3.txt", {"content": b64("side\n"), "branch": "nowhere"}),
  ask(D, "POST", C + "/side-3.txt", {"content": b64("side\n"), "new_branch": "a..b"}), ask(D, "POST", C + "/side-3.txt", {"content": b64("side\n"), "new_branch": "x" * 101}), pause(1), ask(D, "POST", C + "/side-4.txt", {"content": b64("side\n"), "new_branch": "by-api", "force_overwrite_new_branch": True}), ask(D, "GET", T + "branches/by-api"),
  # several at once
  ask(D, "POST", C, {"message": "", "files": [{"operation": "create", "path": "m/1.txt", "content": b64("1\n")}, {"operation": "create", "path": "m/2.txt", "content": b64("2\n")}, {"operation": "update", "path": "moved/d.txt", "from_path": "moved/c.txt", "sha": blob("three\n"), "content": b64("d\n")}, {"operation": "delete", "path": "who-2.txt", "sha": blob("who\n")}]}),
  ask(D, "POST", C, {"files": [{"operation": "create", "path": "m/1.txt", "content": b64("1\n")}]}), ask(D, "POST", C, {"files": [{"operation": "create", "path": "m/3.txt"}, {"operation": "create", "path": "m/3.txt"}]}), ask(D, "POST", C, {"files": []}), ask(D, "POST", C, {}), ask(D, "POST", C, {"files": [{"operation": "burn", "path": "m/1.txt"}]}, meant=(500, 422)), ask(D, "POST", C, {"files": [{"operation": "create"}]}),
  ask(D, "POST", C, {"files": [{"operation": "update", "path": "m/1.txt", "content": b64("x")}]}), ask(D, "POST", C, {"new_branch": "no-sha", "files": [{"operation": "update", "path": "m/1.txt", "content": b64("no sha\n")}]}), pause(1),
  ask(R, "POST", C + "/robin.txt", {"content": b64("x")}), ask(N, "POST", C + "/robin.txt", {"content": b64("x")}), ask(R, "DELETE", C + "/m/1.txt", {"sha": blob("1\n")}), ask(D, "GET", C + "/m"), ask(D, "GET", T + "commits?limit=30&stat=false&files=false"),
  # a repository's first file
  ask(D, "PUT", E + "contents/x", {"content": b64("x"), "sha": blob("x")}), ask(D, "POST", E + "branches", {"new_branch_name": "x"}), ask(D, "POST", E + "releases", {"tag_name": "x"}), ask(D, "POST", E + "tags", {"tag_name": "x"}), ask(D, "POST", E + "contents/README.md", {"content": b64("# Empty no more\n"), "branch": "trunk"}), pause(1), ask(D, "GET", E[:-1]), ask(D, "GET", E + "contents"),
  pushing("the first branches of an empty repository", ("on", "stable", "o/main"), ("push", "stable:dev", "stable:stable"), repo="drew/hollow"), ask(D, "GET", "repos/drew/hollow"), ask(D, "GET", "repos/drew/hollow/branches"),
  # branches
  ask(D, "POST", T + "branches", {"new_branch_name": "b1"}), ask(D, "POST", T + "branches", {"new_branch_name": "b1"}), ask(D, "POST", T + "branches", {"new_branch_name": "b1/x"}), ask(D, "POST", T + "branches", {"new_branch_name": "deep/er/b2", "old_branch_name": "by-api"}), ask(D, "POST", T + "branches", {"new_branch_name": "deep"}), ask(D, "POST", T + "branches", {"new_branch_name": "b3", "old_branch_name": "nowhere"}),
  ask(D, "POST", T + "branches", {"new_branch_name": "b3", "old_ref_name": "main"}), ask(D, "POST", T + "branches", {"new_branch_name": "b4", "old_ref_name": "nowhere"}, meant=(500, 404)), ask(D, "POST", T + "branches", {}), ask(D, "POST", T + "branches", {"new_branch_name": "a b"}), ask(R, "POST", T + "branches", {"new_branch_name": "b5"}), ask(N, "POST", T + "branches", {"new_branch_name": "b5"}), pause(1),
  ask(D, "PATCH", T + "branches/b1", {"name": "renamed/b1"}), ask(D, "PATCH", T + "branches/b1", {"name": "x"}), ask(D, "PATCH", T + "branches/b3", {"name": "main"}), ask(D, "PATCH", T + "branches/b3", {"name": "b3"}), ask(D, "PATCH", T + "branches/b3", {}), ask(R, "PATCH", T + "branches/b3", {"name": "x"}),
  ask(D, "PATCH", "repos/drew/empty/branches/trunk", {"name": "main-line"}), pause(1), ask(D, "GET", E[:-1]), ask(D, "POST", T + "pulls", {"head": "by-api", "base": "main", "title": "From the API"}), pause(1), ask(D, "PATCH", T + "branches/by-api", {"name": "by-api-2"}), ask(D, "GET", T + "pulls/35"),
  ask(D, "DELETE", T + "branches/b3", meant=(500, 404)), ask(D, "DELETE", T + "branches/b3", meant=(500, 404)), ask(D, "DELETE", T + "branches/main"), ask(R, "DELETE", T + "branches/no-sha"), pause(1), ask(D, "DELETE", T + "branches/deep/er/b2"), pause(1), ask(D, "GET", T + "branches?limit=3"),
  # tags
  ask(D, "POST", T + "tags", {"tag_name": "v0.1"}), ask(D, "POST", T + "tags", {"tag_name": "v0.1"}), tagging(D, "POST", T + "tags", {"tag_name": "v0.2", "message": "Words\n\nand more\n", "target": "no-sha"}), ask(D, "POST", T + "tags", {"tag_name": "v0.3", "target": "nowhere"}), ask(D, "POST", T + "tags", {}), ask(D, "POST", T + "tags", {"tag_name": "a b"}, meant=(500, 422)),
  ask(R, "POST", T + "tags", {"tag_name": "v9"}), ask(D, "POST", T + "tags", {"tag_name": "gone"}), ask(D, "DELETE", T + "tags/gone"), ask(D, "DELETE", T + "tags/gone"), ask(D, "POST", T + "branches", {"new_branch_name": "v0.1"}), tagging(D, "GET", T + "tags/v0.2"), pushing("a tag", ("fetch", "-q", "origin"), ("tag", "pushed", "origin/main"), ("push", "pushed")),
  # releases
  ask(D, "GET", T + "releases"), ask(D, "GET", T + "releases/latest"), ask(D, "POST", T + "releases", {"tag_name": "v1.0", "name": "One", "body": "The *first*"}, keep="r1"), ask(D, "POST", T + "releases", {"tag_name": "v1.0"}), ask(D, "POST", T + "releases", {"tag_name": "V0.1", "body": "of a tag", "prerelease": True}, keep="r2"),
  ask(D, "POST", T + "releases", {"tag_name": "v2.0", "draft": True, "target_commitish": "no-sha", "name": "x" * 300, "hide_archive_links": True}, keep="r3"), ask(D, "POST", T + "releases", {"tag_name": "v3.0", "target_commitish": "nowhere"}), ask(D, "POST", T + "releases", {}), ask(D, "POST", T + "releases", {"tag_name": "a b"}, meant=(500, 422)), ask(R, "POST", T + "releases", {"tag_name": "v9"}), ask(N, "POST", T + "releases", {"tag_name": "v9"}),
  ask(N, "GET", T + "releases"), ask(D, "GET", T + "releases"), ask(D, "GET", T + "releases?draft=true"), ask(D, "GET", T + "releases?draft=false&pre-release=false"), ask(D, "GET", T + "releases?q=FIRST"), ask(D, "GET", T + "releases?limit=1&page=2"), ask(N, "GET", T + "releases/latest"), ask(N, "GET", T + "releases/{r3}"), ask(R, "GET", T + "releases/{r3}"), ask(D, "GET", T + "releases/{r3}"), ask(N, "GET", T + "releases/{r1}"), ask(N, "GET", T + "releases/tags/v1.0"), ask(N, "GET", T + "releases/tags/V1.0"),
  ask(N, "GET", T + "releases/tags/v2.0"), ask(D, "GET", T + "releases/tags/v2.0"), ask(D, "GET", T + "releases/tags/pushed"), ask(D, "GET", T + "releases/999"), ask(D, "GET", T + "releases/x"),
  ask(D, "PATCH", T + "releases/{r1}", {"name": "One!", "prerelease": True}), ask(D, "PATCH", T + "releases/{r1}", {"body": "", "prerelease": False}), ask(D, "PATCH", T + "releases/{r3}", {"body": "still a draft"}), ask(D, "PATCH", T + "releases/{r3}", {"draft": False}, meant=(500, 404)), ask(R, "PATCH", T + "releases/{r1}", {"name": "x"}), ask(D, "PATCH", T + "releases/999", {"name": "x"}), ask(D, "PATCH", T + "releases/{r2}", {"tag_name": "v1.0"}, meant=(500, 409)), ask(D, "GET", T + "releases/latest"),
  # their files
  upload(D, T + "releases/{r1}/assets?name=a.bin", big, keep="f1"), upload(D, T + "releases/{r1}/assets", form(("attachment", "b file.txt", b"hello\r\n--Xy\r\n")), MP, keep="f2"), upload(D, T + "releases/{r1}/assets?name=named.txt", form(("attachment", "b.txt", b"")), MP, keep="f3"), upload(D, T + "releases/{r1}/assets", b"x"), upload(D, T + "releases/{r1}/assets", form(("other", None, b"x")), MP),
  upload(D, T + "releases/{r1}/assets?name=out&external_url=https://example.test/a/b.zip", form(("x", None, b"")), MP, keep="f4"), upload(D, T + "releases/{r1}/assets", form(("external_url", None, b"https://example.test/a/b%20c.zip?x=1")), MP, keep="f5"), upload(D, T + "releases/{r1}/assets?external_url=ftp://example.test/a", form(("x", None, b"")), MP), upload(D, T + "releases/{r1}/assets?external_url=https://example.test:x/a", form(("x", None, b"")), MP), upload(D, T + "releases/{r1}/assets?external_url=https://example.test/", form(("attachment", "a", b"x")), MP),
  upload(R, T + "releases/{r1}/assets?name=x", b"x"), upload(D, T + "releases/999/assets?name=x", b"x"), ask(D, "GET", T + "releases/{r1}/assets"), ask(N, "GET", T + "releases/{r1}/assets/{f1}"), ask(N, "GET", T + "releases/{r2}/assets/{f1}"), ask(N, "GET", T + "releases/{r1}/assets/999"), ask(D, "PATCH", T + "releases/{r1}/assets/{f1}", {"name": "a2.bin"}), ask(D, "PATCH", T + "releases/{r1}/assets/{f1}", {"browser_download_url": "https://example.test/"}), ask(D, "PATCH", T + "releases/{r1}/assets/{f4}", {"browser_download_url": "javascript:alert(1)"}), ask(R, "PATCH", T + "releases/{r1}/assets/{f1}", {"name": "x"}),
  download(N, "f1"), download(N, "f1", {"If-None-Match": ""}), download(D, "f2"), download("read-issue", "f2"), download("read-repo", "f2"), download(N, "f3"), download(N, "f4"), download(N, None, path="/attachments/11111111-1111-4111-8111-111111111111"), download(N, None, path="/attachments/x"), download(N, None, path="/drew/talk/releases/download/v1.0/a2.bin"), download(N, None, path="/drew/talk/releases/download/v1.0/none"), download(N, None, path="/drew/talk/releases/download/latest/a2.bin"),
  upload(D, T + "releases/{r3}/assets?name=draft.txt", b"d", keep="f6"), ask(D, "POST", T + "releases", {"tag_name": "v4", "draft": True}, keep="r4"), upload(D, T + "releases/{r4}/assets?name=draft.txt", b"d", keep="f7"), download(N, "f7"), download(R, "f7"), download(D, "f7"), ask(N, "GET", T + "releases/{r4}/assets"),
  ask(R, "DELETE", T + "releases/{r1}/assets/{f2}"), ask(D, "DELETE", T + "releases/{r1}/assets/{f2}"), ask(D, "DELETE", T + "releases/{r1}/assets/{f2}"), download(N, "f2"), ask(N, "GET", T + "releases/latest"),
  ask(D, "DELETE", T + "tags/v1.0"), ask(R, "DELETE", T + "releases/{r3}"), ask(D, "DELETE", T + "releases/{r3}"), ask(D, "DELETE", T + "releases/{r3}"), download(D, "f6"), ask(D, "DELETE", T + "releases/tags/v0.1"), ask(D, "DELETE", T + "releases/tags/v0.1"), ask(D, "DELETE", T + "tags/v2.0"), ask(N, "GET", T + "releases"), ask(D, "GET", "repos/drew/talk"),
  p.even,
]
PAGES = ["/drew/talk", "/drew/empty", "/drew/hollow", "/drew/talk/pulls/35", "/drew/talk/pulls/35/commits", "/drew/talk/issues/3", "/drew/talk/issues/4", "/drew/talk/src/branch/main/moved/d.txt", "/drew/talk/src/tag/v1.0", "/"]
if __name__ == "__main__": sys.exit(w.main(STEPS, p.TABLES + ["attachment", "renamed_branch", "repo_archive_download_count"], PAGES, p.before))
