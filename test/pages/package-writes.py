#!/usr/bin/env python3
"""package-writes.py [-v]: writes.py for packages: the same things sent to and loaded from every registry the port has (generic, npm, PyPI, Go, Helm, Composer,
Maven, Cargo, images), the API's and the pages' changes of them, rules for cleaning up; then rows, the store and the pages. After tools/ref-copy.sh and a
fresh port. The packages are made here, so that both servers get the same bytes."""
import base64, gzip, hashlib, html, importlib.util, io, json, os, re, subprocess, sys, tarfile, urllib.error, urllib.parse, urllib.request, zipfile
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
D, R, K, N = "drew", "robin", "kim", None; TOKENS = json.load(open(w.SCRATCH + "/tokens.json")); b64 = lambda b: base64.b64encode(b.encode() if isinstance(b, str) else b).decode()
sha = lambda b, k="sha256": hashlib.new(k, b).hexdigest(); q = lambda s: urllib.parse.quote(s, safe="")
def auth(who): return {} if who is None else {"Authorization": "token " + TOKENS[who[1:]] if who[0] == ":" else "Basic " + b64(f"{who}:{w.PASS}" if ":" not in who else who)}
SHOWN = ("WWW-Authenticate", "Content-Disposition", "Location", "Docker-Content-Digest", "Docker-Upload-Uuid", "Range", "Link", "Docker-Distribution-Api-Version", "X-Checksum-Sha256")
def plain(t):                               # what differs by its nature
    t = w.norm(t); t = re.sub(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[^\"<]*", "TIME", t); return re.sub(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f-]{22}|(?<=uploads/)[a-z0-9_-]{20,44}|(?<=Uuid: )[a-z0-9_-]{20,44}|[a-z0-9]{25,26}(?=$|\?)", "UPLOAD", re.sub(r"\d{14}", "STAMP", t))
def ask(who, method, path, body=None, meant=None, words=True, **h):
    def step(base):
        p = path(base) if callable(path) else path; data = body if body is None or isinstance(body, bytes) else json.dumps(body).encode()
        r = urllib.request.Request(base + p, data, {**({"Content-Type": "application/octet-stream"} if data is not None else {}), **auth(who), **{k.replace("_", "-"): v for k, v in h.items()}}, method=method)
        try: r = urllib.request.build_opener(w.Stay()).open(r, timeout=30)
        except urllib.error.HTTPError as e: r = e
        t = r.read(); kind = (r.headers.get("Content-Type") or "").split(";")[0]
        if meant: return (0, None, None, "as meant" if r.status == meant[base == w.OURS] else f"not as meant {r.status} {t[:200]}")
        try: t = plain(json.dumps(json.loads(t), sort_keys=True).encode())
        except Exception: t = plain(t) if len(t) < 6000 and b"\0" not in t and not t.startswith(b"\x1f") and not t.startswith(b"PK") else f"{len(t)} bytes {sha(t)[:12]}"
        if r.status >= 400 and not words: t = kind = ""
        return (r.status, kind, None, " ".join([t] + [f"{k}: {plain((r.headers.get(k) or '').encode())}" for k in SHOWN if r.headers.get(k)]))
    step.__doc__ = f"{who} {method} {'an upload' if callable(path) else path} {str(body)[:80] if body else ''} {h or ''}"; return step
at = lambda kind, path, owner=D: f"/api/packages/{owner}/{kind}{path}"
api = lambda who, method, path, body=None, meant=None: ask(who, method, "/api/v1/packages/" + path, body, meant, words=False, Content_Type="application/json")
get = lambda path, who=D: w.post(who, path, None, method="GET")
sent = lambda path, form, who=D: w.post(who, path, form, "form")
def tgz(**files):
    out = io.BytesIO(); t = tarfile.open(fileobj=out, mode="w", format=tarfile.USTAR_FORMAT)
    for n, b in files.items(): i = tarfile.TarInfo(n); i.size = len(b); t.addfile(i, io.BytesIO(b))
    t.close(); return gzip.compress(out.getvalue(), mtime=0)
def zipped(**files):
    out = io.BytesIO(); z = zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED)
    for n, b in files.items(): z.writestr(zipfile.ZipInfo(n, (2026, 1, 2, 3, 4, 6)), b, zipfile.ZIP_DEFLATED)
    z.close(); return out.getvalue()
def form(fields, files=()):
    b = "----formboundary7MA4YWxk"; out = b"".join(f'--{b}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode() for k, v in fields)
    return out + b"".join(f'--{b}\r\nContent-Disposition: form-data; name="{k}"; filename="{n}"\r\nContent-Type: application/octet-stream\r\n\r\n'.encode() + d + b"\r\n" for k, n, d in files) + f"--{b}--\r\n".encode()
FORM = "multipart/form-data; boundary=----formboundary7MA4YWxk"

# generic
G = lambda who, m, p, b=None, owner=D, **k: ask(who, m, at("generic", p, owner), b, **k)
GENERIC = [G(None, "PUT", "/tool/1.0/a.txt", b"first"), G(R, "PUT", "/tool/1.0/a.txt", b"first"), G(D, "PUT", "/tool/1.0/a.txt", b"first"), G(D, "PUT", "/tool/1.0/a.txt", b"other"), G(D, "PUT", "/tool/1.0/b.bin", b"\0\1" * 5000), G(D, "PUT", "/tool/1.1/a.txt", b"first"),
  G(D, "PUT", "/Tool/2.0-rc%201/a%20name.txt", b"second"), G(D, "PUT", "/.bad/1.0/a", b"x"), G(D, "PUT", "/tool/1.0/a%2Fb", b"x"), G(D, "PUT", "/tool/%20/a", b"x"), G(D, "PUT", "/tool/1.0/.hidden", b"x"), G(D, "PUT", "/tool/1.0/empty", b""), G(":all", "PUT", "/bytoken/1/f", b"t"), G(":read-repo", "PUT", "/bytoken/2/f", b"t"),
  G(None, "GET", "/tool/1.0/a.txt"), G(None, "GET", "/TOOL/1.0/A.TXT"), G(None, "GET", "/tool/1.0/b.bin"), G(None, "GET", "/tool/9/a.txt"), G(None, "HEAD", "/tool/1.0/a.txt"), G(None, "GET", "/tool/1.0/a.txt", Range="bytes=1-3"), G(R, "DELETE", "/tool/1.1"), G(D, "DELETE", "/tool/1.1/nothing"), G(D, "DELETE", "/tool/1.1/a.txt"), G(None, "GET", "/tool/1.1/a.txt"),
  G(D, "PUT", "/gone/1/f", b"g"), G(D, "DELETE", "/gone/1"), G(D, "DELETE", "/gone/1"), G(None, "GET", "/gone/1/f"), G(D, "PUT", "/inside/1/f", b"private", "cellar"), G(None, "GET", "/inside/1/f", owner="cellar"), G(R, "GET", "/inside/1/f", owner="cellar"), G(D, "GET", "/inside/1/f", owner="cellar"), G(D, "PUT", "/x/1/f", b"x", "nobody-there"),
  G(D, "PUT", "/shared/1/f", b"of the guild", "guild"), G(K, "GET", "/shared/1/f", owner="guild"), G(K, "PUT", "/shared/2/f", b"x", "guild"), G("drew:wrong", "GET", "/tool/1.0/a.txt")]
# npm
def npm(name, version, tag="latest", data=b"npm data", meta={}, **over):
    file = f"{name}-{version}.tgz"
    return {"_id": name, "name": name, "description": "d", "dist-tags": {tag: version}, "versions": {version: {"name": name, "version": version, "description": "A <b>package</b>", "author": {"name": "Drew"}, "license": "MIT", "keywords": ["a", "b"], "homepage": "https://example.org/x", "repository": {"type": "git", "url": "https://example.org/r.git"},
      "dependencies": {"left-pad": "^1.0"}, "devDependencies": {"tape": "1"}, "peerDependencies": {"react": "*"}, "optionalDependencies": {"o": "2"}, "bin": {"x": "./x.js"}, "readme": "# Read *me*\n\n<script>x</script>", "dist": {"integrity": "sha512-" + b64(hashlib.sha512(data).digest()), "shasum": sha(data, "sha1")}, **meta}},
      "_attachments": {file: {"content_type": "application/octet-stream", "data": b64(data), "length": len(data)}}, **over}
NP = lambda who, m, p, b=None, **k: ask(who, m, at("npm", p), b, **k)
NPM = [NP(None, "PUT", "/one", npm("one", "1.0.0")), NP(D, "PUT", "/one", npm("one", "1.0.0")), NP(D, "PUT", "/one", npm("one", "1.0.0")), NP(D, "PUT", "/one", npm("one", "1.10.0", data=b"ten")), NP(D, "PUT", "/one", npm("one", "1.9.0-beta.1", "next", b"nine")), NP(D, "PUT", "/@drew%2Fscoped", npm("@drew/scoped", "0.1.0", data=b"scoped")),
  NP(D, "PUT", "/@drew/scoped", npm("@drew/scoped", "0.2.0", data=b"scoped2", meta={"repository": {"type": "git", "url": "http://localhost:3017/drew/sample.git"}})), NP(D, "PUT", "/bad", npm("bad", "one")), NP(D, "PUT", "/bad", npm("BAD NAME", "1.0.0")), NP(D, "PUT", "/bad", npm("bad", "1.0.0", _attachments={})), NP(D, "PUT", "/bad", b"{"), NP(D, "PUT", "/bad", {}),
  NP(D, "PUT", "/bad", npm("bad", "1.0.0", meta={"dist": {"integrity": "sha512-AAAA"}})), *[NP(None, "GET", p) for p in ("/one", "/@drew%2Fscoped", "/@drew/scoped", "/none", "/one/-/1.0.0/one-1.0.0.tgz", "/one/-/one-1.10.0.tgz", "/@drew%2Fscoped/-/0.1.0/@drew%2Fscoped-0.1.0.tgz", "/@drew/scoped/-/@drew/scoped-0.1.0.tgz", "/one/-/one-9.tgz", "/-/package/one/dist-tags", "/-/v1/search?text=o", "/-/v1/search?text=scop&size=1", "/-/v1/search?size=1&from=1")],
  NP(D, "PUT", "/-/package/one/dist-tags/stable", b'"1.0.0"'), NP(D, "PUT", "/-/package/one/dist-tags/1.0", b'"1.0.0"'), NP(D, "PUT", "/-/package/one/dist-tags/x", b'"7.0.0"'), NP(R, "PUT", "/-/package/one/dist-tags/x", b'"1.0.0"'), NP(D, "PUT", "/-/package/one/dist-tags/latest", b'"1.0.0"'), NP(None, "GET", "/-/package/one/dist-tags"), NP(D, "DELETE", "/-/package/one/dist-tags/stable"), NP(D, "DELETE", "/-/package/one/dist-tags/none"), NP(None, "GET", "/one"),
  NP(D, "PUT", "/one", npm("one", "1.0.0", _attachments=None, versions={"1.0.0": {"name": "one", "version": "1.0.0", "deprecated": "use 2"}})), NP(None, "GET", "/one"), NP(D, "DELETE", "/one/-/1.10.0/one-1.10.0.tgz/-rev/x"), NP(D, "DELETE", "/one/-/one-1.9.0-beta.1.tgz/-rev/x"), NP(D, "PUT", "/doomed", npm("doomed", "1.0.0", data=b"d")), NP(R, "DELETE", "/doomed/-rev/x"), NP(D, "DELETE", "/doomed/-rev/x"), NP(D, "DELETE", "/doomed/-rev/x"), NP(None, "GET", "/doomed")]
# PyPI
def py(name, version, file, data, digest=None, more=()): return form([(":action", "file_upload"), ("name", name), ("version", version), ("sha256_digest", digest or sha(data)), ("summary", "In short"), ("description", "# Long\n\ntext <i>x</i>"), ("author", "Drew"), ("license", "MIT"), ("requires_python", ">=3.6"), ("home_page", "https://example.org"), *more], [("content", file, data)])
PY = lambda who, m, p, b=None, **k: ask(who, m, at("pypi", p), b, **({"Content_Type": FORM} if b else {}), **k)
PYPI = [PY(None, "POST", "", py("A.pkg", "1.0", "a_pkg-1.0.tar.gz", b"sdist")), PY(D, "POST", "", py("A.pkg", "1.0", "a_pkg-1.0.tar.gz", b"sdist")), PY(D, "POST", "", py("A.pkg", "1.0", "a_pkg-1.0-py3-none-any.whl", b"wheel")), PY(D, "POST", "", py("a-pkg", "1.0", "a_pkg-1.0.tar.gz", b"sdist")), PY(D, "POST", "", py("A.pkg", "1!2.0rc1.post3.dev4+local.1", "a_pkg-2.tar.gz", b"sdist2")),
  PY(D, "POST", "", py("A.pkg", "1.1", "f.tar.gz", b"x", "0" * 64)), PY(D, "POST", "", py("A.pkg", "one", "f.tar.gz", b"x")), PY(D, "POST", "", py("A pkg", "1.0", "f.tar.gz", b"x")), PY(D, "POST", "", form([("name", "nofile"), ("version", "1")])), PY(D, "POST", "", py("more", "1", "more-1.tar.gz", b"m", more=[("project_urls", "Home, https://example.org/h"), ("project_urls", "Docs,https://example.org/d")])),
  *[PY(None, "GET", p) for p in ("/simple/a-pkg", "/simple/A.pkg", "/simple/a_pkg", "/simple/none", "/files/a-pkg/1.0/a_pkg-1.0.tar.gz", "/files/A.pkg/1.0/a_pkg-1.0-py3-none-any.whl", "/files/a-pkg/1.0/none")], PY(None, "GET", "/simple/a-pkg", Accept="application/vnd.pypi.simple.v1+json"), PY(None, "GET", "/simple/a-pkg", Accept="application/vnd.pypi.simple.v1+html"), PY(None, "GET", "/simple/a-pkg", Accept="text/html;q=0.1, application/vnd.pypi.simple.v1+json;q=0.9"), PY(None, "GET", "/simple/a-pkg", Accept="image/png")]
# Go
gomod = lambda name, v, mod=None: zipped(**{f"{name}@{v}/go.mod": (mod or f"module {name}\n\ngo 1.22\n").encode(), f"{name}@{v}/x.go": b"package x\n"})
GO = lambda who, m, p, b=None, **k: ask(who, m, at("go", p), b, **k)
GOLANG = [GO(None, "PUT", "/upload", gomod("example.org/m", "v1.0.0")), GO(D, "PUT", "/upload", gomod("example.org/m", "v1.0.0")), GO(D, "PUT", "/upload", gomod("example.org/m", "v1.0.0")), GO(D, "PUT", "/upload", gomod("example.org/m", "v1.10.0")), GO(D, "PUT", "/upload", gomod("example.org/m", "v1.9.0")), GO(D, "PUT", "/upload", gomod("example.org/m", "v2.0.0-pre")), GO(D, "PUT", "/upload", b"no zip"), GO(D, "PUT", "/upload", zipped(**{"x": b"y"})), GO(D, "PUT", "/upload", zipped(**{"example.org/n@v1.0.0/x.go": b"y"})),
  *[GO(None, "GET", "/example.org/m/@" + p) for p in ("v/list", "latest", "v/v1.0.0.info", "v/v1.0.0.mod", "v/v1.0.0.zip", "v/v1.9.0.mod", "v/v3.0.0.info", "v/latest.info", "v/v1.0.0.txt", "x")], GO(None, "GET", "/example.org/none/@v/list"), GO(None, "GET", "/example.org/n/@latest")]
# Helm
def chart(name="web", version="1.2.3", more=""): return tgz(**{f"{name}/Chart.yaml": f"apiVersion: v2\nname: {name}\nversion: {version}\ndescription: A chart\nappVersion: \"4.5\"\nhome: https://example.org\nkeywords:\n  - one\n  - two\nmaintainers:\n  - name: Drew\n    email: d@example.org\ndependencies:\n  - name: db\n    version: 1.x\n    repository: https://example.org/charts\n{more}".encode(), f"{name}/values.yaml": b"a: 1\n"})
H = lambda who, m, p, b=None, **k: ask(who, m, at("helm", p), b, **k)
HELM = [H(None, "POST", "/api/charts", chart()), H(D, "POST", "/api/charts", chart()), H(D, "POST", "/api/charts", chart()), H(D, "POST", "/api/charts", chart(version="1.10.0")), H(D, "POST", "/api/charts", chart(version="nope")), H(D, "POST", "/api/charts", b"x"), H(D, "POST", "/api/charts", tgz(**{"a/b": b"c"})), H(D, "PUT", "/api/charts", form([], [("chart", "x.tgz", chart("viaform"))]), Content_Type=FORM), H(None, "GET", "/web-1.2.3.tgz"), H(None, "GET", "/web-9.tgz")]
# Composer
def php(name="acme/lib", version="1.0.0", **more): return zipped(**{"composer.json": json.dumps({**({"name": name} if name else {}), **({"version": version} if version else {}), "description": "A library", "type": "library", "license": "MIT", "authors": [{"name": "Drew", "email": "d@example.org"}], "keywords": ["k"], "homepage": "https://example.org", "autoload": {"psr-4": {"Acme\\": "src/"}}, "require": {"php": ">=8"}, "bin": ["bin/x"], **more}).encode(), "README.md": b"# read\n"})
C = lambda who, m, p, b=None, **k: ask(who, m, at("composer", p), b, **k)
COMPOSER = [C(None, "PUT", "", php()), C(D, "PUT", "", php()), C(D, "PUT", "", php()), C(D, "PUT", "?version=1.1.0", php(version=None)), C(D, "PUT", "", php(version=None)), C(D, "PUT", "", php(name="nameless")), C(D, "PUT", "", b"x"), C(D, "PUT", "", zipped(a=b"b")), C(D, "PUT", "", php("acme/other", "v2.0", license=["MIT", "GPL-3.0"], suggest={"ext-x": "fast"})), *[C(None, "GET", p) for p in ("/packages.json", "/search.json", "/search.json?q=lib", "/search.json?q=other&type=library", "/search.json?type=plugin", "/search.json?per_page=1&page=2", "/list.json", "/p2/acme/lib.json", "/p2/acme/lib~dev.json", "/p2/acme/none.json", "/files/acme%2Flib/1.0.0/acme-lib.1.0.0.zip", "/files/acme%2Flib/1.0.0/none")]]
# Maven
POM = b"""<?xml version="1.0"?><project xmlns="http://maven.apache.org/POM/4.0.0"><groupId>org.acme</groupId><artifactId>tool</artifactId><version>1.0</version><name>The Tool</name><description>Does &amp; does</description><url>https://example.org</url>
<licenses><license><name>MIT</name></license></licenses><dependencies><dependency><groupId>junit</groupId><artifactId>junit</artifactId><version>4</version></dependency></dependencies></project>"""
M = lambda who, m, p, b=None, **k: ask(who, m, at("maven", "/org/acme/tool" + p), b, **k)
MAVEN = [M(None, "PUT", "/1.0/tool-1.0.jar", b"jar"), M(D, "PUT", "/1.0/tool-1.0.jar", b"jar"), M(D, "PUT", "/1.0/tool-1.0.jar", b"jar"), M(D, "PUT", "/1.0/tool-1.0.jar", b"another"), M(D, "PUT", "/1.0/tool-1.0.jar.sha1", sha(b"jar", "sha1").encode()), M(D, "PUT", "/1.0/tool-1.0.jar.md5", b"0" * 32), M(D, "PUT", "/1.0/tool-1.0.pom", POM), M(D, "PUT", "/1.0/tool-1.0.jar.asc", b"signature"), M(D, "PUT", "/maven-metadata.xml", b"<metadata/>"), M(D, "PUT", "/1.1/tool-1.1.jar", b"jar11"),
  M(D, "PUT", "/2-SNAPSHOT/tool-2-20260101.1-1.jar", b"snap"), M(D, "PUT", "/2-SNAPSHOT/maven-metadata.xml", b"<metadata/>"), M(D, "PUT", "/2-SNAPSHOT/maven-metadata.xml", b"<metadata>2</metadata>"), *[M(None, "GET", p) for p in ("/maven-metadata.xml", "/maven-metadata.xml.sha1", "/maven-metadata.xml.md5", "/maven-metadata.xml.sha512", "/1.0/tool-1.0.jar", "/1.0/tool-1.0.jar.sha256", "/1.0/tool-1.0.jar.sha1", "/1.0/tool-1.0.pom", "/9/tool-9.jar", "/2-SNAPSHOT/maven-metadata.xml", "/2-SNAPSHOT/tool-2-20260101.1-1.jar")], M(None, "HEAD", "/1.0/tool-1.0.jar"), ask(None, "GET", at("maven", "/x"))]
# Cargo
def crate(name="box", version="1.0.0", data=b"crate", **more):
    m = json.dumps({"name": name, "vers": version, "deps": [{"name": "serde", "version_req": "^1.0", "features": ["derive"], "optional": False, "default_features": True, "target": None, "kind": "normal", "registry": "https://example.org/index", "explicit_name_in_toml": "sd"}, {"name": "cc", "version_req": "1", "features": [], "optional": True, "default_features": False, "target": "cfg(unix)", "kind": "build", "registry": None}],
      "features": {"b": ["sd"], "a": []}, "authors": ["Drew"], "description": "A box", "documentation": "https://example.org/doc", "homepage": "https://example.org", "readme": "# box", "readme_file": "README.md", "keywords": ["k"], "categories": ["c"], "license": "MIT", "license_file": None, "repository": "https://example.org/r", "links": None, **more}).encode()
    return len(m).to_bytes(4, "little") + m + len(data).to_bytes(4, "little") + data
X = lambda who, m, p, b=None, **k: ask(who, m, at("cargo", p), b, **k); XC = "/api/v1/crates"
CARGO = [X(None, "PUT", XC + "/new", crate()), X(D, "PUT", XC + "/new", crate()), X(D, "PUT", XC + "/new", crate()), X(D, "PUT", XC + "/new", crate(version="1.10.0", data=b"ten")), X(D, "PUT", XC + "/new", crate("Two_words", data=b"two")), X(D, "PUT", XC + "/new", crate("1bad")), X(D, "PUT", XC + "/new", crate(version="x")), X(D, "PUT", XC + "/new", b"\x05\0\0\0{"), X(D, "PUT", XC + "/new", crate("abc", links="z")), X(D, "PUT", XC + "/new", crate("ab")), X(D, "PUT", XC + "/new", crate("a")),
  *[X(None, "GET", p) for p in ("/config.json", "/3/b/box", "/tw/o_/two_words", "/3/a/abc", "/2/ab", "/1/a", "/no/ne/none", XC, XC + "?q=box", XC + "?q=o&per_page=1&page=2", XC + "/box/owners", XC + "/none/owners", XC + "/box/1.0.0/download", XC + "/box/9.0.0/download")], X(R, "DELETE", XC + "/box/1.0.0/yank"), X(D, "DELETE", XC + "/box/1.0.0/yank"), X(D, "DELETE", XC + "/box/9.0.0/yank"), X(None, "GET", "/3/b/box"), X(D, "PUT", XC + "/box/1.0.0/unyank"), X(None, "GET", "/3/b/box"),
  sent("/user/settings/packages/cargo/initialize", {}), sent("/user/settings/packages/cargo/rebuild", {}), X(D, "PUT", XC + "/new", crate(version="1.11.0", data=b"eleven")), X(None, "GET", "/config.json"), sent("/org/guild/settings/packages/cargo/rebuild", {})]
# images, by hand as podman does it; an image token instead of a password
LAYER, CONF = gzip.compress(b"layer " * 50, mtime=0), json.dumps({"architecture": "amd64", "os": "linux", "config": {"Env": ["A=1"], "Labels": {"org.opencontainers.image.description": "An image", "org.opencontainers.image.url": "https://example.org", "x": "y"}, "Cmd": ["sh"]}, "rootfs": {"type": "layers", "diff_ids": ["sha256:" + sha(b"layer " * 50)]}, "history": [{"created": "2026-01-01T00:00:00Z", "created_by": "/bin/sh -c #(nop) ADD file:x in / "}, {"created": "2026-01-01T00:00:00Z", "created_by": "CMD [\"sh\"]", "empty_layer": True}]}).encode()
OCI, INDEX, DOCK = "application/vnd.oci.image.manifest.v1+json", "application/vnd.oci.image.index.v1+json", "application/vnd.docker.distribution.manifest.v2+json"; dig = lambda b: "sha256:" + sha(b)
part = lambda b, kind: {"mediaType": kind, "digest": dig(b), "size": len(b)}
MAN = json.dumps({"schemaVersion": 2, "mediaType": OCI, "config": part(CONF, "application/vnd.oci.image.config.v1+json"), "layers": [part(LAYER, "application/vnd.oci.image.layer.v1.tar+gzip")]}).encode()
MAN2 = json.dumps({"schemaVersion": 2, "mediaType": DOCK, "config": part(CONF, "application/vnd.docker.container.image.v1+json"), "layers": [part(LAYER, "application/vnd.docker.image.rootfs.diff.tar.gzip")]}).encode()
LOST = MAN.replace(sha(LAYER).encode(), b"1" * 64); IDX = json.dumps({"schemaVersion": 2, "mediaType": INDEX, "manifests": [{**part(MAN, OCI), "platform": {"os": "linux", "architecture": "amd64"}}]}).encode()
V = lambda who, m, p, b=None, **k: ask(who, m, "/v2" + p, b, **k); held = {}
def begin(who, name, query=""):
    def step(base):
        r = urllib.request.urlopen(urllib.request.Request(f"{base}/v2/{name}/blobs/uploads{query}", b"", auth(who), method="POST")); held[base] = r.headers["Location"]; return (r.status, None, None, plain((r.headers["Location"] + " " + (r.headers["Range"] or "")).encode()))
    step.__doc__ = f"{who} begins an upload to {name} {query}"; return step
up = lambda base: re.sub(r"^https?://[^/]+", "", held.get(base, "/none"))
def whole(who, name, b): return [begin(who, name), ask(who, "PUT", lambda base: up(base) + "?digest=" + dig(b), b)]
IMAGES = [V(None, "GET", "/"), V(None, "GET", ""), V("drew:wrong", "GET", "/"), V(D, "GET", "/"), V(None, "HEAD", f"/drew/img/blobs/{dig(LAYER)}"), V(D, "HEAD", f"/drew/img/blobs/{dig(LAYER)}"), V(R, "POST", "/drew/img/blobs/uploads", b""), V(D, "POST", "/drew/IMG/blobs/uploads", b""),
  begin(D, "drew/img"), ask(D, "PATCH", up, LAYER[:20], Content_Range="0-19"), ask(D, "GET", up), ask(D, "PATCH", up, LAYER[30:], Content_Range="30-60"), ask(D, "PATCH", up, LAYER[20:], Content_Range=f"20-{len(LAYER) - 1}"), ask(D, "PUT", lambda b: up(b) + "?digest=" + dig(b"wrong"), b""),
  begin(D, "drew/img"), ask(D, "PATCH", up, LAYER), ask(D, "PUT", lambda b: up(b) + "?digest=" + dig(LAYER), b""), begin(D, "drew/img"), ask(D, "DELETE", up), ask(D, "DELETE", up), V(D, "POST", f"/drew/img/blobs/uploads?digest={dig(CONF)}", CONF), V(D, "POST", f"/drew/img/blobs/uploads?digest={dig(b'x')}", CONF),
  V(D, "PUT", "/drew/img/manifests/lost", LOST, Content_Type=OCI), V(D, "PUT", "/drew/img/manifests/bad", b"{", Content_Type=OCI), V(D, "PUT", "/drew/img/manifests/latest", MAN, Content_Type=OCI), V(D, "PUT", "/drew/img/manifests/latest", MAN, Content_Type=OCI), V(D, "PUT", "/drew/img/manifests/1.0", MAN, Content_Type=OCI), V(D, "PUT", "/drew/img/manifests/docker", MAN2, Content_Type=DOCK), V(D, "PUT", f"/drew/img/manifests/{dig(MAN)}", MAN, Content_Type=OCI), V(D, "PUT", "/drew/img/manifests/multi", IDX, Content_Type=INDEX), V(D, "PUT", "/drew/img/manifests/.no", MAN, Content_Type=OCI),
  *[V(who, m, f"/drew/img/manifests/{r}") for who in (D, R) for m in ("GET", "HEAD") for r in ("latest", dig(MAN), "none", dig(b"none"))], V(R, "GET", f"/drew/img/blobs/{dig(LAYER)}"), V(R, "GET", f"/drew/img/blobs/{dig(b'none')}"), V(D, "GET", "/drew/img/tags/list"), V(D, "GET", "/drew/img/tags/list?n=2"), V(D, "GET", "/drew/img/tags/list?n=2&last=docker"), V(D, "GET", "/drew/none/tags/list"), V(D, "GET", "/_catalog"), V(D, "GET", "/_catalog?n=1"), V(R, "GET", "/_catalog"),
  V(D, "POST", f"/drew/other/part/blobs/uploads?mount={dig(LAYER)}&from=drew/img", b""), begin(D, "drew/other/part", f"?mount={dig(b'none')}&from=drew/img"), V(D, "POST", f"/drew/other/part/blobs/uploads?mount={dig(CONF)}&from=drew/img", b""), V(D, "PUT", "/drew/other/part/manifests/v1", MAN, Content_Type=OCI), V(R, "DELETE", "/drew/img/manifests/docker"), V(D, "DELETE", "/drew/img/manifests/docker"), V(D, "DELETE", "/drew/img/manifests/docker"), V(D, "DELETE", f"/drew/other/part/blobs/{dig(CONF)}"), *whole(D, "cellar/hidden", LAYER), V(R, "GET", f"/cellar/hidden/blobs/{dig(LAYER)}"), V(D, "GET", f"/cellar/hidden/blobs/{dig(LAYER)}")]
# the API and the pages
API = [*[api(who, "GET", p) for p in ("drew", "drew?type=npm", "drew?type=nonsense", "drew?q=on", "drew?limit=2&page=2", "guild", "cellar", "nobody-there", "drew/generic/tool/1.0", "drew/generic/tool/1.0/files", "drew/container/img/latest", "drew/npm/%40drew%2Fscoped/0.1.0", "drew/npm/one/9", "drew/npm/one/9/files") for who in (None, R, D)],
  api(None, "POST", "drew/generic/tool/-/link/sample"), api(R, "POST", "drew/generic/tool/-/link/sample"), api(D, "POST", "drew/generic/tool/-/link/sample"), api(D, "POST", "drew/generic/tool/-/link/none"), api(D, "POST", "drew/generic/none/-/link/sample"), api(D, "GET", "drew/generic/tool/1.0"), api(D, "POST", "drew/npm/one/-/link/talk"), api(D, "POST", "drew/npm/one/-/unlink"), api(D, "POST", "drew/npm/one/-/unlink"), api(R, "DELETE", "drew/generic/bytoken/1"), api(None, "DELETE", "drew/generic/bytoken/1"), api(D, "DELETE", "drew/generic/bytoken/1"), api(D, "DELETE", "drew/generic/bytoken/1"), api(":read-repo", "GET", "drew")]
P = "/drew/-/packages"; U = "/user/settings/packages"
RULE = {"enabled": "on", "type": "generic", "keep_count": "1", "keep_pattern": "keep.*", "remove_days": "7", "remove_pattern": "", "action": "save"}
FORMS = [sent(P + "/generic/tool/2.0-rc 1/settings".replace(" ", "%20"), {"action": "link", "repo_id": "1"}), sent(P + "/npm/one/1.0.0/settings", {"action": "link", "repo_id": "2"}), sent(P + "/npm/one/1.0.0/settings", {"action": "link", "repo_id": "2"}, R), sent(P + "/npm/one/1.0.0/settings", {"action": "link", "repo_id": "99999"}), sent(P + "/pypi/more/1/settings", {"action": "delete"}, R), sent(P + "/pypi/more/1/settings", {"action": "delete"}), sent(P + "/pypi/more/1/settings", {"action": "delete"}),
  sent(U + "/rules/add", RULE), sent(U + "/rules/add", RULE), sent(U + "/rules/add", {**RULE, "type": "npm", "keep_pattern": "("}), sent(U + "/rules/add", {**RULE, "type": "nothing"}), sent(U + "/rules/1", {**RULE, "id": "1", "keep_count": "5", "match_full_name": "on"}), sent(U + "/rules/9", {**RULE, "id": "9"}), sent(U + "/rules/add", {**RULE, "type": "container", "enabled": ""}), get(U + "/rules/1/preview"), get(U + "/rules/9"), get(U + "/rules/1", R), sent(U + "/rules/2", {**RULE, "id": "2", "action": "remove"}), sent("/org/guild/settings/packages/rules/add", RULE), sent("/org/guild/settings/packages/rules/add", RULE, K)]
KINDS = {"generic": GENERIC, "npm": NPM, "pypi": PYPI, "go": GOLANG, "helm": HELM, "composer": COMPOSER, "maven": MAVEN, "cargo": CARGO, "images": IMAGES, "api": API, "forms": FORMS}
only = [a for a in sys.argv[1:] if a in KINDS]; STEPS = [s for k, l in KINDS.items() if not only or k in only for s in l]
PAGES = [P, P + "?q=o", P + "?type=npm", P + "?type=container&sort=name_desc", P + "?q=nothing", "/guild/-/packages", "/drew/sample/packages", "/drew/sample/packages?type=generic", U, U + "/rules/1", U + "/rules/add", U + "/rules/1/preview", "/org/guild/settings/packages", "/admin/packages", "/admin/packages?type=npm&q=one", "/admin/packages?sort=size_desc", "/drew", "/drew/sample",
  *[f"{P}/{x}" for x in ("generic/tool", "generic/tool/versions", "generic/tool/1.0", "generic/tool/2.0-rc%201", "generic/tool/1.0/settings", "generic/tool/9", "npm/one/1.0.0", "npm/%40drew%2Fscoped/0.2.0", "npm/one/versions?q=1", "pypi/a-pkg/1.0", "go/example.org%2Fm/v1.10.0", "helm/web/1.2.3", "composer/acme%2Flib/1.0.0", "composer/acme%2Fother/2.0.0", "maven/org.acme-tool/1.0", "maven/org.acme:tool/1.0", "cargo/box/1.0.0", "cargo/two_words/1.0.0", "container/img/latest", "container/img/multi", "container/img/versions", "container/img/versions?tagged=untagged", "container/other%2Fpart/v1", "nothing/x/1")]]
TABLES = ["package", "package_version", "package_file", "package_blob", "package_property", "package_cleanup_rule", "package_blob_upload", "repository"]
def rows(f, t):                             # by names instead of numbers, metadata as what it says
    l = [json.loads(x) for x in was(f, t)]
    for r in l:
        if r.get("metadata_json"):
            try: r["metadata_json"] = json.loads(r["metadata_json"])
            except ValueError: pass
        for k in ("hash_blake2b", "hash_state_bytes"): r.pop(k, None)
    return [plain(json.dumps(r, sort_keys=True).encode()) for r in l]
def store(base): return (0, None, None, subprocess.run(["podman", "unshare", "sh", "-c", f"cd {w.SCRATCH}/{w.FOLDER[base]}/data/packages 2>/dev/null && find . -type f -not -path '*tmp*' | sort | xargs sha256sum"], capture_output=True, text=True).stdout)
store.__doc__ = "what lies in the store"
# why something is refused is said in other words
def meant(who, method, path, fields, ref, ours):
    if callable(getattr(who, "split", None)) and not path: method, path = (who.split() + ["", ""])[1:3]
    if "an upload" in who: return ref[0] == ours[0] and len({re.sub(r"Uuid: [\w-]+", "Uuid", x[3]) for x in (ref, ours)}) == 1
    if "/-/link/" in path: return ref[0] == ours[0] and ref[3] == ours[3] == ""
    if ref[0] >= 400 and ref[0] == ours[0] or ref[0] == 500 and 400 <= ours[0] < 500 or (ref[0], ours[0]) in ((403, 404), (405, 404)): return True
    if "maven-metadata.xml" in path and ref[0] == 500: return ours[0] == 200                    # Forgejo fails as soon as a version is no number
    if "/@v/list" in path: return sorted(ref[3].split()) == sorted(ours[3].split())             # `go` puts them in order itself
    if "/pypi/simple/" in path or "/pypi/simple/" in str(who): return ref[:2] == ours[:2] and len({re.sub(r"\\[nt]|\s", "", urllib.parse.unquote(re.sub(r'"versions": \[[^]]*\]', lambda m: str(sorted(re.findall(r'"([^"]+)"', m[0]))), html.unescape(x[3])))) for x in (ref, ours)}) == 1
    if method == "HEAD": return ref[0] == ours[0] and ours[3].split(" Content-Disposition")[0] == ref[3]
    return False
w.MEANT = meant
page_ = w.PAGE; w.PAGE = lambda path, lines, ours: sorted(page_(path, lines, ours)) if "/container/img/" in path else page_(path, lines, ours)   # tags made in the same second come in any order
if __name__ == "__main__":
    was = w.rows; w.rows = rows; w.IGNORED = ("last_download_unix", "git_size", "size") if "size" not in w.IGNORED else (*w.IGNORED, "last_download_unix"); w.BY_ID = ["package", "package_version", "package_file", "package_blob", "package_cleanup_rule", "repository"]; page_of = w.compare.fetch
    sys.exit(w.main(STEPS + [store], TABLES, PAGES))
