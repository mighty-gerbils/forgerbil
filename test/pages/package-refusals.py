#!/usr/bin/env python3
"""package-refusals.py [modules | image]: packages: who may not see, load, send, delete, link; names that lead out of the store; archives that swell; images
taken by a digest somebody guessed; tokens for images; two at once; limits and quota; switched off. Alone: it starts the port (3018)."""
import gzip, hashlib, io, os, sys, tarfile, threading, zipfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
s = importlib.util.spec_from_file_location("package-writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "package-writes.py")); p = importlib.util.module_from_spec(s); s.loader.exec_module(p)
sha = lambda b: hashlib.sha256(b).hexdigest(); dig = lambda b: "sha256:" + sha(b)
def auth(who): return {} if who is None else {"Authorization": who if " " in who else "token " + TOKENS[who[1:]] if who[0] == ":" else "Basic " + b64(who if ":" in who else f"{who}:{w.PASS}")}
def ask(who, method, path, body=None, text=False, **h):
    q = urllib.request.Request(B + path, body if body is None or isinstance(body, bytes) else json.dumps(body).encode(), {**({"Content-Type": "application/octet-stream"} if body is not None else {}), **auth(who), **{k.replace("_", "-"): v for k, v in h.items()}}, method=method)
    try: r = urllib.request.build_opener(w.Stay()).open(q, timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read(); return (r.status, t, dict(r.headers)) if text else r.status
at = lambda owner, rest: f"/api/packages/{owner}/{rest}"; store = lambda: sh("find . -type f | grep -v tmp | sort", "data/packages"); left = lambda: sh("find . -type f -path '*tmp*'", "data/packages")
TABLES = ("package", "package_version", "package_file", "package_blob", "package_property", "package_blob_upload", "package_cleanup_rule", "repository"); COLUMNS["package_version"] = "id, package_id, version, metadata_json"
all_ = lambda: "\n".join(t + db(f"SELECT {COLUMNS.get(t, '*')} FROM {t} ORDER BY id") for t in TABLES) + store()
def same(name): is_("nothing changed: " + name, [], sorted(set(all_().split("\n")) ^ set(was.split("\n")))[:3])
start()
A, H = b"for all\n", b"hidden\n"; is_("drew sends", {201}, {ask("drew", "PUT", at(o, "generic/tool/1/f"), b) for o, b in (("drew", A), ("cellar", H), ("guild", A), ("hall", A))})
is_("others' kinds", {200, 201}, {ask("drew", "PUT", at("cellar", "npm/hid"), p.npm("hid", "1.0.0", data=H)), ask("drew", "PUT", at("cellar", "maven/a/b/1/b-1.jar"), H), ask("drew", "PUT", at("cellar", "cargo/api/v1/crates/new"), p.crate("hid", data=H)), ask("drew", "POST", at("cellar", "helm/api/charts"), p.chart("hid")), ask("drew", "PUT", at("cellar", "composer"), p.php("a/hid")), ask("drew", "PUT", at("cellar", "go/upload"), p.gomod("a.b/hid", "v1.0.0")), ask("drew", "POST", at("cellar", "pypi"), p.py("hid", "1", "hid-1.tar.gz", H), Content_Type=p.FORM)})
def image(who, name, tag="v1", layer=p.LAYER):
    man = p.MAN.replace(sha(p.LAYER).encode(), sha(layer).encode()).replace(b'"size": %d}]' % len(p.LAYER), b'"size": %d}]' % len(layer))
    return [ask(who, "POST", f"/v2/{name}/blobs/uploads?digest={dig(b)}", b) for b in (layer, p.CONF)] + [ask(who, "PUT", f"/v2/{name}/manifests/{tag}", man, Content_Type=p.OCI)]
is_("images", {(201, 201, 201)}, {tuple(image("drew", n)) for n in ("drew/img", "guild/img")} | {tuple(image("drew", "cellar/hid", layer=H))}); was = all_()

# who may not see what is hidden
hidden = ["generic/tool/1/f", "npm/hid", "npm/hid/-/1.0.0/hid-1.0.0.tgz", "npm/-/v1/search?text=h", "npm/-/package/hid/dist-tags", "maven/a/b/1/b-1.jar", "maven/a/b/maven-metadata.xml", "cargo/config.json", "cargo/3/h/hid", "cargo/api/v1/crates", "cargo/api/v1/crates/hid/1.0.0/download", "helm/index.yaml", "helm/hid-1.2.3.tgz", "composer/packages.json", "composer/list.json", "composer/p2/a/hid.json", "go/a.b/hid/@v/list", "go/a.b/hid/@v/v1.0.0.zip", "pypi/simple/hid", "pypi/files/hid/1/hid-1.tar.gz"]
is_("drew has them", {200}, {ask("drew", "GET", at("cellar", h)) for h in hidden})
for who in (None, "robin", "kim", ":robin-all", ":kim-all", ":public", ":read-repo", ":write-repo", ":read-issue", ":misc", ":one-repo", "guild:wrong", "nobody:x", "Bearer x", "Bearer a.b.c", "Basic x"):
    inside = (who or "").lstrip(":").split("-")[0] == "robin"   # a member of cellar, whose teams read it; robin and kim write in guild
    if not inside: is_(f"{who} sees none", True, {ask(who, m, at("cellar", h)) for h in hidden for m in ("GET", "HEAD")} <= {401, 403, 404, 429}); is_(f"{who} by the API", True, {api(who[1:] if who and who[0] == ":" else who if who and ":" in who else who and f"{who}:{w.PASS}", "GET", "packages/cellar" + x) for x in ("", "/generic/tool/1", "/generic/tool/1/files")} <= {401, 403, 404, 429} if not who or " " not in who else True)
    is_(f"{who} sends nothing", True, {ask(who, "PUT", at("drew", "generic/tool/2/f"), b"x"), ask(who, "DELETE", at("drew", "generic/tool/1")), ask(who, "PUT", at("drew", "npm/x"), p.npm("x", "1.0.0")), ask(who, "PUT", at("cellar", "generic/x/1/f"), b"x"), ask(who, "POST", at("drew", "pypi"), p.py("x", "1", "x-1.tar.gz", H), Content_Type=p.FORM), ask(who, "PUT", at("drew", "maven/a/b/1/b-1.jar"), b"x"), 401 if inside or "kim" in (who or "") else ask(who, "PUT", at("guild", "cargo/api/v1/crates/new"), p.crate())} <= {401, 403, 404, 429})
for who in (None, "kim"):
    is_(f"{who} by pages", {404}, {page(who, "/cellar/-/packages" + x)[0] for x in ("", "/generic/tool", "/generic/tool/1", "/generic/tool/1/settings", "/npm/hid/versions", "/generic/tool/1/files/1")} - {303, 302}); is_("not named", False, any("hid" in page(who, x)[1].replace("hidden", "") for x in ("/drew/-/packages", "/guild/-/packages")))
    is_(f"{who} changes none by pages", True, {page(who, "/drew/-/packages/generic/tool/1/settings", {"action": a, "repo_id": "1"})[0] for a in ("delete", "link")} <= {302, 303, 403, 404}); is_(f"{who} no rules", True, {page(who, "/org/guild/settings/packages/rules/add", {"action": "save", "type": "generic", "enabled": "on"})[0], page(who, "/admin/packages/cleanup", {})[0], page(who, "/admin/packages/delete?id=1", {})[0]} <= {302, 303, 403, 404})
is_("a file by its number elsewhere", {404}, {page("kim", f"/drew/-/packages/generic/tool/1/files/{n}")[0] for n in db("SELECT package_file.id FROM package_file JOIN package_version ON version_id = package_version.id JOIN package ON package_id = package.id WHERE owner_id = 10").split()}); is_("another site", 403, page("drew", "/drew/-/packages/generic/tool/1/settings", {"action": "delete"}, Origin="https://evil.test")[0])
is_("what isn't there is said the same", [ask(x, "GET", at("cellar", "generic/tool/1/f")) for x in (None, "kim")], [ask(x, "GET", at("cellar", "generic/nothing/1/f")) for x in (None, "kim")]); same("by who may not")

# names
bad = ["..", ".", "...", "%2e%2e", "..%2f..%2fx", "a%2f..%2fb", "a%00b", "a%0ab", "%20", "-", "a" * 300]
for b in bad: is_(f"a name {b[:12]}", True, {ask("drew", "PUT", at("drew", x), b"x") for x in (f"generic/{b}/1/f", f"generic/x/{b}/f", f"generic/x/1/{b}")} <= {400, 404, 422, 201}); ask("drew", "DELETE", at("drew", f"generic/x/{b}")); ask("drew", "DELETE", at("drew", f"generic/{b}/1")); ask("drew", "DELETE", at("drew", "generic/x/1"))
is_("nothing beside the store", "", sh("find . -newer ../data/forgejo.db -name 'x' -o -name f -type f | head", ".")); is_("names are digests", True, all(re.fullmatch(r"\./[0-9a-f]{2}/[0-9a-f]{2}/[0-9a-f]{64}", l) for l in store().split()))
for name in ("<script>alert(1)</script>", 'a"b', "a;b", "x\r\nSet-Cookie: a=b"):
    r = ask("drew", "PUT", at("drew", "generic/odd/1/" + urllib.parse.quote(name, safe="")), b"<script>x</script>")
    if r == 201: s_, t, h = ask(None, "GET", at("drew", "generic/odd/1/" + urllib.parse.quote(name, safe="")), text=True); is_(f"{name} is loaded, never shown", (200, True, False), (s_, (h.get("Content-Disposition") or "").startswith("attachment"), "Set-Cookie" in h)); is_("shown as text", False, name in page("robin", "/drew/-/packages/generic/odd/1")[1] and "<script" in name)
ask("drew", "DELETE", at("drew", "generic/odd/1"))
evil = {"description": "<img src=x onerror=alert(1)>", "homepage": "javascript:alert(1)", "readme": "<script>alert(1)</script><a href='javascript:x'>y</a>", "repository": {"type": "git", "url": "javascript:alert(2)"}, "license": "<b>x</b>", "keywords": ["<i>k</i>"], "dependencies": {"<u>d</u>": "<u>1</u>"}}
is_("a hostile package", 201, ask("drew", "PUT", at("drew", "npm/evil"), p.npm("evil", "1.0.0", meta=evil))); t = page("robin", "/drew/-/packages/npm/evil/1.0.0")[1]; is_("tamed", [], [x for x in ("<img src=x", "javascript:", "<script>alert", "<b>x", "<i>k", "<u>") if x in t]); ask("drew", "DELETE", at("drew", "npm/evil/-rev/x"))

# archives: more than they say, or not what they are
def bomb(name="web/Chart.yaml", n=1 << 28):
    o = io.BytesIO(); z = gzip.GzipFile(fileobj=o, mode="wb", mtime=0); i = tarfile.TarInfo(name); i.size = n; z.write(i.tobuf(tarfile.USTAR_FORMAT))
    for _ in range(n >> 20): z.write(b"a" * (1 << 20))
    z.close(); return o.getvalue()
def zbomb(name, n=1 << 28):
    o = io.BytesIO(); z = zipfile.ZipFile(o, "w", zipfile.ZIP_DEFLATED); f = z.open(name, "w", force_zip64=True)
    for _ in range(n >> 20): f.write(b" " * (1 << 20))
    f.close(); z.close(); return o.getvalue()
t0 = time.time(); is_("swelling charts", 400, ask("drew", "POST", at("drew", "helm/api/charts"), bomb())); is_("swelling zips", {400}, {ask("drew", "PUT", at("drew", "composer"), zbomb("composer.json")), ask("drew", "PUT", at("drew", "go/upload"), zbomb("a.b/c@v1.0.0/go.mod"))}); is_("quickly refused", True, time.time() - t0 < 10)
G, Z = p.chart(), p.php()
is_("a chart's name", 400, ask("drew", "POST", at("drew", "helm/api/charts"), p.chart(name="Bad Name"))); is_("cut off", {400}, {ask("drew", "POST", at("drew", "helm/api/charts"), G[:n]) for n in (0, 1, 10, 50, len(G) // 2)} | {ask("drew", "PUT", at("drew", "composer"), Z[:n]) for n in (0, 4, 30, len(Z) // 2, len(Z) - 5)} | {ask("drew", "PUT", at("drew", "go/upload"), Z[5:])})
is_("odd crates", {400}, {ask("drew", "PUT", at("drew", "cargo/api/v1/crates/new"), b) for b in (b"", b"\xff\xff\xff\xff{}", b"\2\0\0\0{}\xff\xff\xff\xffx", b"\2\0\0\0{}", b"\2\0\0\0[]\1\0\0\0x")})
is_("odd JSON", {400}, {ask("drew", "PUT", at("drew", "npm/x"), b) for b in (b"", b"[]", b"5", b"[" * 100000, b"\xff", b'{"name":5}', b'{"name":"x","versions":{"1.0.0":5}}', b'{"name":"x","versions":[]}')})
is_("a pom with entities", True, ask("drew", "PUT", at("drew", "maven/a/b/1/b-1.pom"), b'<!DOCTYPE p [<!ENTITY a "' + b"b" * 1000 + b'"><!ENTITY c SYSTEM "file:///etc/passwd">]><project><name>&c;</name><description>' + b"&a;" * 1000 + b"</description></project>") in (201, 400)); is_("tells no file", False, "root:" in db("SELECT metadata_json FROM package_version")); ask("drew", "DELETE", at("drew", "maven/a/b/1/b-1.pom"))
db("DELETE FROM package_file WHERE version_id IN (SELECT package_version.id FROM package_version JOIN package ON package.id = package_id WHERE package.type = 'maven' AND owner_id = 1); DELETE FROM package_property WHERE ref_type = 0 AND ref_id IN (SELECT package_version.id FROM package_version JOIN package ON package.id = package_id WHERE package.type = 'maven' AND owner_id = 1); DELETE FROM package_version WHERE package_id IN (SELECT id FROM package WHERE type = 'maven' AND owner_id = 1); DELETE FROM package WHERE type = 'maven' AND owner_id = 1", True)

# images: a digest isn't the layer
is_("a hidden layer", {401, 403, 404}, {401} | {403} | {ask("kim", "GET", f"/v2/{n}/blobs/{dig(H)}") for n in ("cellar/hid", "drew/img", "guild/img")}); is_("not mounted", True, ask("kim", "POST", f"/v2/kim/x/blobs/uploads?mount={dig(H)}&from=cellar/hid", b"") in (202, 401, 403, 404)); is_("not in robin's", 404, ask("kim", "HEAD", f"/v2/kim/x/blobs/{dig(H)}"))
is_("a manifest that names it", True, ask("kim", "PUT", "/v2/kim/x/manifests/v1", p.MAN.replace(sha(p.LAYER).encode(), sha(H).encode()), Content_Type=p.OCI) in (400, 404)); is_("others' images", True, {tuple(image(who, "drew/img", "bad")) for who in (None, "kim", ":read-repo", ":misc", ":write-repo")} <= {(401,) * 3, (403,) * 3})
s_, t, h = ask("drew", "GET", "/v2/token", text=True); mine = json.loads(t)["token"]; s_, t, _ = ask(None, "GET", "/v2/token", text=True); nobodys = json.loads(t)["token"] if s_ == 200 else "x"
is_("a token for images", 200, ask("Bearer " + mine, "GET", "/v2/cellar/hid/manifests/v1")); is_("nobody's", {401}, {ask("Bearer " + t, "GET", "/v2/cellar/hid/manifests/v1") for t in (nobodys, mine[:-4] + "AAAA", mine[:-1], "", mine.split(".")[0] + "." + mine.split(".")[1] + ".")} - {403, 404}); is_("only for images", True, {api(mine, "GET", "user"), ask("Bearer " + mine, "GET", "/api/v1/user"), ask("Bearer " + mine, "GET", at("cellar", "generic/tool/1/f"))} <= {401, 403, 404})
alg = lambda a: b64(json.dumps({"alg": a, "typ": "JWT"})).rstrip("=") + "." + mine.split(".")[1] + "."; is_("no signature", {401}, {ask("Bearer " + alg(a), "GET", "/v2/cellar/hid/manifests/v1") for a in ("none", "None", "HS256")} - {403})
r = urllib.request.urlopen(urllib.request.Request(B + "/v2/drew/img/blobs/uploads", b"", auth("drew"), method="POST")); up = re.sub(r"^https?://[^/]+", "", r.headers["Location"]); is_("another's upload", True, {ask(who, m, up, b"x") for who in (None, "robin") for m in ("PATCH", "PUT", "DELETE")} | {ask("robin", "PATCH", up.replace("/drew/img/", "/robin/x/"), b"x")} <= {401, 403, 404})
got = many(8, lambda i: ask("drew", "PATCH", up, bytes([65 + i]) * 50000)); size = int(db(f"SELECT bytes_received FROM package_blob_upload WHERE id = '{up.rsplit('/', 1)[1]}'") or 0); is_("one at a time", got.count(202) * 50000, size); is_("given up", 204, ask("drew", "DELETE", up)); is_("odd uploads", True, {ask("drew", "PATCH", f"/v2/drew/img/blobs/uploads/{x}", b"x") for x in ("x", "..", "..%2f..%2fx", "a" * 25)} <= {400, 404})
is_("robin's leftovers", True, ask("robin", "DELETE", "/v2/drew/img/manifests/v1") in (401, 403)); db("DELETE FROM package_blob_upload", True)

# all at once
many(1, lambda _: 0); is_("the same version eight times", ([201] + [409] * 7), many(8, lambda i: ask("drew", "PUT", at("drew", "generic/race/1/f"), b"%d" % i))); is_("one row", "1|1", db("SELECT count(*), count(DISTINCT version_id) FROM package_file WHERE lower_name = 'f' AND version_id IN (SELECT id FROM package_version WHERE package_id = (SELECT id FROM package WHERE lower_name = 'race'))")); ask("drew", "DELETE", at("drew", "generic/race/1"))
is_("many versions of one", [201] * 8, many(8, lambda i: ask("drew", "PUT", at("drew", f"generic/race/{i}/f"), b"same"))); is_("one package", "1", db("SELECT count(*) FROM package WHERE lower_name = 'race'")); [ask("drew", "DELETE", at("drew", f"generic/race/{i}")) for i in range(8)]
is_("nothing half", "", left())

# limits and quota
start("[packages]\nLIMIT_SIZE_GENERIC = 1000\nLIMIT_TOTAL_OWNER_COUNT = 1\n"); is_("kim's first", 201, ask("kim", "PUT", at("kim", "generic/a/1/f"), b"x")); is_("too large", 403, ask("kim", "PUT", at("kim", "generic/a/1/g"), b"x" * 1001)); is_("too many", True, 403 in {ask("kim", "PUT", at("kim", f"generic/a/{n}/f"), b"x") for n in (2, 3)}); is_("no file left", "", left())
is_("who still owns packages stays", 422, api("all", "DELETE", "admin/users/kim")); is_("a purge takes them along", [204, "0|0|0"], [api("all", "DELETE", "admin/users/kim?purge=true"), db("SELECT (SELECT count(*) FROM package WHERE owner_id = 7), (SELECT count(*) FROM user WHERE id = 7), (SELECT count(*) FROM package_version WHERE package_id NOT IN (SELECT id FROM package))")])
start("[quota]\nENABLED = true\n[quota.default]\nTOTAL = 0\n"); no = {ask("kim", "PUT", at("kim", "generic/a/1/f"), b"x"), ask("kim", "PUT", at("kim", "npm/x"), p.npm("x", "1.0.0")), ask("kim", "POST", "/v2/kim/x/blobs/uploads", b""), ask("kim", "POST", at("kim", "pypi"), p.py("x", "1", "x-1.tar.gz", H), Content_Type=p.FORM), api("kim-all", "POST", "user/repos", {"name": "x"}), page("kim", "/repo/create", {"uid": "7", "repo_name": "x"})[0]}
is_("no room for anything", {413}, no); is_("who may not isn't told", True, {ask("robin", "PUT", at("cellar", "generic/a/1/f"), b"x"), ask(None, "PUT", at("cellar", "generic/a/1/f"), b"x"), api("robin-all", "POST", "repos/drew/secret/contents/x", {"content": "eA==", "message": "m"}), api("robin-all", "POST", "repos/drew/sample/contents/x", {"content": "eA==", "message": "m"})} <= {401, 403, 404})
is_("quota is for administrators", {401, 403}, {api(x, m, "admin/quota/" + y, {}) for x in (None, "robin-all", "read-repo", "kim-all") for m, y in (("GET", "rules"), ("POST", "rules"), ("GET", "groups"), ("PUT", "groups/x/users/kim"), ("DELETE", "groups/x"))} | {401}); is_("an organisation's, to its owners", True, {api(x, "GET", "orgs/guild/quota") for x in (None, "kim-all", "robin-all")} <= {401, 403, 404, 200}); is_("cellar's", True, {api(x, "GET", "orgs/cellar/quota") for x in (None, "kim-all", "robin-all")} <= {401, 403, 404})
start("[packages]\nENABLED = false\n"); is_("switched off", {404}, {ask("drew", "GET", at("drew", "generic/tool/1/f")), ask("drew", "GET", "/v2/"), page("drew", "/drew/-/packages")[0], page("drew", "/user/settings/packages")[0], api("all", "GET", "packages/drew"), ask("drew", "PUT", at("drew", "generic/a/9/f"), b"x")}); done()
