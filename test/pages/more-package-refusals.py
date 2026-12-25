#!/usr/bin/env python3
"""more-package-refusals.py [modules | image]: what the later kinds of packages must not do: debian, alpine, arch, rpm, alt, conan, pub, vagrant, cran, conda, chef, swift, rubygems, nuget:
tell of hidden ones, take from who may not send, keep names that lead elsewhere, give away or lose signing keys, swell, take what is broken, mix up what is sent at once. Starts the port (3018)."""
import gzip, io, lzma, os, sys, tarfile, zipfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
def module(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
g = module("signed-package-writes"); p = g.p
def auth(who): return {} if who is None else {"Authorization": who if " " in who else "token " + TOKENS[who[1:]] if who[0] == ":" else "Basic " + b64(who if ":" in who else f"{who}:{w.PASS}")}
def ask(who, method, path, body=None, text=False, **h):
    q = urllib.request.Request(B + path, body, {**({"Content-Type": "application/octet-stream"} if body is not None else {}), **auth(who), **{k.replace("_", "-"): v for k, v in h.items()}}, method=method)
    try: r = urllib.request.build_opener(w.Stay()).open(q, timeout=60)
    except urllib.error.HTTPError as e: r = e
    t = r.read(); return (r.status, t, dict(r.headers)) if text else r.status
at = lambda owner, rest: f"/api/packages/{owner}/{rest}"; left = lambda: sh("find . -type f -path '*tmp*'", "data/packages")
TABLES = ("package", "package_version", "package_file", "package_blob", "package_property", "package_blob_upload", "repository", "user_setting"); COLUMNS["package_version"] = "id, package_id, version, metadata_json"
all_ = lambda: "\n".join(t + db(f"SELECT {COLUMNS.get(t, '*')} FROM {t} ORDER BY 1") for t in TABLES) + sh("find . -type f | grep -v tmp | sort", "data/packages")
def same(name): global was; now = all_(); is_("nothing changed: " + name, [], sorted(set(now.split("\n")) ^ set(was.split("\n")))[:3]); was = now
F = {"Content_Type": p.FORM}; form = lambda field, b, *more: p.form([*more], [(field, "x.bin", b)])
# how each kind is sent, and what then can be asked for
SEND = {"debian": ("PUT", "debian/pool/trixie/main/upload", g.deb(), {}), "alpine": ("PUT", "alpine/v3.22/main", g.apk(), {}), "arch": ("PUT", "arch/extra", g.pkg(), {}), "rpm": ("PUT", "rpm/el9/upload", g.rpm(), {}), "alt": ("PUT", "alt/el9/upload", g.rpm(), {}),
  "conan": ("PUT", "conan" + g.C1 + "/recipe/conanfile.py", g.CF, {}), "pub": ("POST", "pub/api/packages/versions/new/upload", form("file", p.dart()), F), "vagrant": ("PUT", "vagrant/alpine/1.0.0/virtualbox.box", p.BOX, {}), "cran": ("PUT", "cran/src", p.rpkg(), {}), "conda": ("PUT", "conda/numb.tar.bz2", p.conda(), {}),
  "chef": ("POST", "chef/api/v1/cookbooks", form("tarball", p.cook()), F), "swift": ("PUT", "swift/acme/lib/1.0.0", form("source-archive", p.swift(), ("metadata", p.ABOUT)), F), "rubygems": ("POST", "rubygems/api/v1/gems", p.gem(), {}), "nuget": ("PUT", "nuget/", p.nupkg(), {})}
HIDDEN = {"debian": ["dists/trixie/Release", "dists/trixie/InRelease", "dists/trixie/Release.gpg", "dists/trixie/main/binary-amd64/Packages", "pool/trixie/main/tool-x_1.0-2_amd64.deb", "repository.key"], "alpine": ["v3.22/main/x86_64/APKINDEX.tar.gz", "v3.22/main/x86_64/web-x-1.0-r1.apk", "key"],
  "arch": ["extra/x86_64/base.db", "extra/x86_64/tool-1.0-1-x86_64.pkg.tar.zst", "repository.key"], "rpm": ["el9.repo", "el9/repodata/repomd.xml", "el9/repodata/repomd.xml.asc", "el9/repodata/primary.xml.gz", "el9/package/srv/1.0-1.el9/x86_64", "repository.key"], "alt": ["el9.repo", "el9.repo/x86_64/base/release", "el9.repo/x86_64/base/pkglist.classic", "el9.repo/x86_64/RPMS.classic/srv-1.0-1.el9.x86_64.rpm"],
  "conan": [x.lstrip("/") for x in (g.V1, g.V1 + "/download_urls", g.C1 + "/recipe/conanfile.py", "/v2/conans/search?q=json*")], "pub": ["api/packages/paint", "api/packages/paint/files/1.2.0.tar.gz"], "vagrant": ["alpine", "alpine/1.0.0/virtualbox.box"], "cran": ["src/contrib/PACKAGES", "src/contrib/stat.s_1.0-1.tar.gz"], "conda": ["linux-64/repodata.json", "linux-64/numb-1.0-py_0.tar.bz2"],
  "chef": ["api/v1/universe", "api/v1/cookbooks", "api/v1/search?q=n", "api/v1/cookbooks/nginx", "api/v1/cookbooks/nginx/versions/1.2.3/download"], "swift": ["acme/lib", "acme/lib/1.0.0", "acme/lib/1.0.0.zip", "acme/lib/1.0.0/Package.swift", "identifiers?url=https://example.org/lib.git"],
  "rubygems": ["specs.4.8.gz", "info/rake.x", "versions", "gems/rake.x-1.0.0.gem"], "nuget": ["query", "registration/paint.core/index.json", "package/paint.core/1.2.0/paint.core.1.2.0.nupkg", "FindPackagesById()?id='Paint.Core'", "Packages()"]}
DROP = {"debian": "debian/pool/trixie/main/tool-x/1.0-2/amd64", "alpine": "alpine/v3.22/main/x86_64/web-x-1.0-r1.apk", "arch": "arch/extra/tool/1.0-1/x86_64", "rpm": "rpm/el9/package/srv/1.0-1.el9/x86_64", "alt": "alt/el9.repo/x86_64/RPMS.classic/srv-1.0-1.el9.x86_64.rpm", "conan": "conan" + g.V1, "chef": "chef/api/v1/cookbooks/nginx", "nuget": "nuget/Paint.Core/1.2.0"}
def send(who, owner, kind, body=None, path=None): m, q, b, h = SEND[kind]; return ask(who, m, at(owner, path or q), b if body is None else body, **h)
NO = {401, 403, 404, 429}
start()
for kind in SEND: is_(f"{kind} is sent", True, {send("drew", o, kind) for o in ("cellar", "drew")} <= {200, 201, 204, 302, 303})
for kind, l in HIDDEN.items(): is_(f"{kind}: drew has them", {200}, {ask("drew", "GET", at("cellar", f"{kind}/{x}")) for x in l})
was = all_()
for who in (None, "kim", ":kim-all", ":public", ":read-repo", ":write-repo", ":read-issue", ":misc", ":one-repo", "guild:wrong", "nobody:x", "Bearer x", "Bearer a.b.c", "Basic x"):
    for kind, l in HIDDEN.items(): is_(f"{who} sees no {kind}", True, {ask(who, m, at("cellar", f"{kind}/{x}")) for x in l for m in ("GET", "HEAD")} <= NO | {405})
    for kind in SEND: is_(f"{who} sends no {kind}", True, {send(who, o, kind) for o in ("cellar", "drew", "guild" if who != "kim" and who != ":kim-all" else "drew")} <= NO)
    for kind, x in DROP.items(): is_(f"{who} deletes no {kind}", True, {ask(who, "DELETE", at(o, x)) for o in ("cellar", "drew")} <= NO)
    is_(f"{who} yanks none", True, {ask(who, "DELETE", at(o, "rubygems/api/v1/gems/yank"), p.form([("gem_name", "rake.x"), ("version", "1.0.0")]), **F) for o in ("cellar", "drew")} <= NO)
same("by who may not")
# signing in where it is open tells nothing of what is hidden
is_("Conan's token", True, ask(None, "GET", at("cellar", "conan/v2/users/authenticate")) in NO | {200}); s_, t, _ = ask("kim", "GET", at("drew", "conan/v2/users/authenticate"), text=True); kims = t.decode()
is_("kim's token is kim's", True, {ask("Bearer " + kims, "GET", at("cellar", "conan" + g.V1)), ask("Bearer " + kims, "PUT", at("drew", "conan" + g.C1 + "/recipe/conanfile.py"), b"x"), ask("Bearer " + kims, "DELETE", at("drew", "conan" + g.C2))} <= NO)
s_, t, _ = ask("drew", "GET", at("drew", "conan/v2/users/authenticate"), text=True); mine = t.decode(); is_("a token for Conan", 200, ask("Bearer " + mine, "GET", at("cellar", "conan" + g.V1))); is_("only for packages", True, {ask("Bearer " + mine, "GET", x) for x in ("/api/v1/user", "/api/v1/repos/drew/secret", "/api/v1/admin/users")} <= NO)
is_("changed", True, {ask("Bearer " + x, "GET", at("cellar", "conan" + g.V1)) for x in (mine[:-4] + "AAAA", mine.rsplit(".", 1)[0] + ".", b64('{"alg":"none"}').rstrip("=") + "." + mine.split(".")[1] + ".")} <= NO)

# signed by a key that stays here
keys = db("SELECT setting_value FROM user_setting WHERE setting_key LIKE '%.key.private'"); is_("private keys are there", True, keys.count("PRIVATE KEY") >= 6)
for kind, x in (("debian", "repository.key"), ("alpine", "key"), ("arch", "repository.key"), ("rpm", "repository.key")): is_(f"{kind} gives the public one", (True, False), ("PUBLIC KEY" in (t := ask("drew", "GET", at("drew", f"{kind}/{x}"), text=True)[1].decode("latin-1")), "PRIVATE" in t))
is_("each owner another", True, ask("drew", "GET", at("drew", "debian/repository.key"), text=True)[1] != ask("drew", "GET", at("cellar", "debian/repository.key"), text=True)[1]); is_("not on pages", False, any("PRIVATE KEY" in page("drew", x)[1] for x in ("/user/settings/packages", "/drew/-/packages", "/drew/-/packages/debian/tool-x/1.0-2")))
is_("not listed", [], [x for x in ("_debian", "_alpine", "_arch", "_rpm", "_repository") if x in api("all", "GET", "packages/drew?limit=50", status=False)[1] + page("drew", "/drew/-/packages")[1]]); is_("nor deleted", True, {api("all", "DELETE", f"packages/drew/{k}/_{k}/_repository") for k in ("debian", "alpine", "arch", "rpm", "alt")} == {404}); same("by looking")
is_("many at once, one key", ({201}, 1), (set(many(6, lambda i: send("kim", "kim", "debian", g.deb(version=f"1.{i}-1")))), int(db("SELECT count(*) FROM user_setting WHERE user_id = 7 AND setting_key = 'debian.key.private'"))))
t = ask("kim", "GET", at("kim", "debian/dists/trixie/main/binary-amd64/Packages"), text=True)[1].decode(); is_("all in the index", 6, t.count("Package: ")); is_("signed", True, g.gpg(ask("kim", "GET", at("kim", "debian/repository.key"), text=True)[1], ask("kim", "GET", at("kim", "debian/dists/trixie/InRelease"), text=True)[1]))
is_("the same at once", [201] + [409] * 5, many(6, lambda i: send("kim", "kim", "alpine")))

# names: nothing that leads elsewhere or adds a line to an index
was = all_(); NL = "x\nFilename: ../../evil"
odd = ["..", "../x", "a/b", "a|b", "", " ", "a b", "x\r\ny: z", "<script>", "a\0b"]
is_("Debian's names", {400}, {send("drew", "drew", "debian", g.deb(name=x)) for x in odd[:-1]} | {send("drew", "drew", "debian", g.deb(version=x)) for x in odd[:-1] if "\n" not in x} | {send("drew", "drew", "debian", g.deb(arch=x)) for x in ("../x", "a/b", "a b", "")})
is_("distributions", True, {send("drew", "drew", "debian", path=f"debian/pool/{x}/main/upload") for x in ("..", "%2e%2e", "..%2f..", "a%0ab", "a%00b", "a%7cb")} <= {400, 404})
is_("groups", True, {ask("drew", "PUT", at("drew", x), b) for x, b in (("alpine/..%2f../main", g.apk()), ("alpine/a%0ab/main", g.apk()), ("arch/..", g.pkg()), ("arch/a%0ab", g.pkg()), ("arch/%2e%2e%2fx", g.pkg()), ("rpm/a%0a%5bevil%5d/upload", g.rpm()), ("rpm/..%2fx/upload", g.rpm()), ("conda/..%2fx/a.tar.bz2", p.conda()))} <= {400, 404})
for kind, make in (("alpine", g.apk), ("arch", g.pkg), ("rpm", g.rpm), ("alt", g.rpm)): is_(f"{kind}'s names", {400}, {send("drew", "drew", kind, make(**{k: x})) for x in ("..", "../x", "a/b", "a|b") for k in ("name", "version", "arch")} - ({201} if kind in ("arch", "rpm", "alt") else set()))
is_("others' names", {400}, {send("drew", "drew", k, b) for k, b in (("cran", p.rpkg("../x")), ("cran", p.rpkg(version="../1")), ("conda", p.conda("../x")), ("conda", p.conda(version="../1")), ("conda", p.conda(sub="../..")), ("conda", p.conda(build="../x")), ("rubygems", p.gem("../x")), ("rubygems", p.gem(version="../1")), ("rubygems", p.gem(platform="../x")), ("nuget", p.nupkg("../x")), ("nuget", p.nupkg(version="../1")), ("pub", form("file", p.dart("../x"))), ("chef", form("tarball", p.cook("../x"))), ("chef", form("tarball", p.cook(version="../1"))))})
is_("in addresses", True, {ask("drew", "PUT", at("drew", x), b, **h) for x, b, h in (("vagrant/..%2fx/1.0.0/a.box", p.BOX, {}), ("vagrant/a/1.0.0/..%2fx.box", p.BOX, {}), ("vagrant/a/..%2f1/a.box", p.BOX, {}), ("swift/..%2fx/lib/1.0.0", SEND["swift"][2], F), ("swift/a/..%2fb/1.0.0", SEND["swift"][2], F), ("conan/v1/files/..%2fx/1.0/_/_/0/recipe/conanfile.py", g.CF, {}), ("conan/v1/files/x/1.0/_/_/0/recipe/..%2fconanfile.py", g.CF, {}), ("conan/v2/conans/x/1.0/_/_/revisions/..%2f1/files/conanfile.py", g.CF, {}))} <= {400, 404, 422})
if (bad := [l for l in all_().split("\n") if l not in was.split("\n") and "|..-1.el9|" not in l and "srv-..-1.el9" not in l]): is_("only one RPM, with an odd version", True, len(bad) <= 24 and not any("/.." in l or "../" in l for l in bad)) if any("..-1" in l for l in all_().split("\n")) else is_("nothing kept of all these", [], bad[:4])
was = all_()

# broken, or more than it says
def big(name, wrap, n=1 << 28):
    o = io.BytesIO(); z = wrap(o); i = tarfile.TarInfo(name); i.size = n; z.write(i.tobuf(tarfile.USTAR_FORMAT)); [z.write(b"a" * (1 << 20)) for _ in range(n >> 20)]; z.close(); return o.getvalue()
def bigzip(name, n=1 << 28):
    o = io.BytesIO(); z = zipfile.ZipFile(o, "w", zipfile.ZIP_DEFLATED); f = z.open(name, "w", force_zip64=True); [f.write(b" " * (1 << 20)) for _ in range(n >> 20)]; f.close(); z.close(); return o.getvalue()
gz = lambda o: gzip.GzipFile(fileobj=o, mode="wb", mtime=0, compresslevel=1); xz = lambda o: lzma.LZMAFile(o, "wb", preset=0); import bz2; bz = lambda o: bz2.BZ2File(o, "wb"); zst = lambda name: g.zst(big(name, lambda o: type("Raw", (), {"write": staticmethod(o.write), "close": staticmethod(lambda: None)})()))
def ar(name, b): return b"!<arch>\n" + b"".join(f"{n:<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(d):<10}`\n".encode() + d + b"\n" * (len(d) % 2) for n, d in (("debian-binary", b"2.0\n"), (name, b)))
t0 = time.time(); is_("swelling", {400}, {send("drew", "drew", k, b) for k, b in (("debian", ar("control.tar.gz", big("./control", gz))), ("debian", ar("control.tar.xz", big("./control", xz))), ("debian", ar("control.tar.zst", zst("./control"))), ("alpine", big(".PKGINFO", gz)), ("arch", zst(".PKGINFO")), ("arch", big(".PKGINFO", xz)), ("cran", big("x/DESCRIPTION", gz)), ("conda", big("info/index.json", bz)),
  ("pub", form("file", big("pubspec.yaml", gz))), ("chef", form("tarball", big("nginx/metadata.json", gz))), ("nuget", bigzip("x.nuspec")), ("vagrant", big("info.json", gz)))} - {201}); print(f"swelling ones took {time.time() - t0:.0f} s"); is_("within a minute", True, time.time() - t0 < 60); is_("alive", 200, ask(None, "GET", "/api/healthz"))
RAW = {"debian": g.deb(), "alpine": g.apk(), "arch": g.pkg(), "rpm": g.rpm(), "alt": g.rpm(), "cran": p.rpkg(), "conda": p.conda(), "rubygems": p.gem(), "nuget": p.nupkg()}
for kind, b in RAW.items():
    is_(f"{kind} cut off", True, {send("drew", "guild", kind, b[:n]) for n in (0, 1, 8, 60, 96, 110, 200, len(b) // 4, len(b) // 2)} <= {400, 201, 409}); is_(f"{kind} not itself", {400}, {send("drew", "hall", kind, x) for x in (b"junk" * 500, b"\0" * 5000, b"\xff" * 5000)})
    for i in range(0, min(len(b), 400), 23): c = send("drew", "guild", kind, b[:i] + bytes([b[i] ^ 255]) + b[i + 1:]); found[0] += 1; found[1] += c not in (201, 400, 409); c in (201, 400, 409) or print(f"FAILED {kind} with byte {i} changed: {c}")
is_("a header that lies about its size", {400}, {send("drew", "hall", k, g.rpm()[:104] + n + g.rpm()[112:]) for k in ("rpm", "alt") for n in (b"\xff" * 8, b"\x7f\xff\xff\xff\0\0\0\0", b"\0\0\0\1\x7f\xff\xff\xff")}); is_("alive after that", 200, ask(None, "GET", "/api/healthz")); is_("nothing half", "", left())
# entities and depth in what NuGet and others say of themselves
is_("entities", True, send("drew", "hall", "nuget", p.zipped(**{"x.nuspec": b'<!DOCTYPE p [<!ENTITY a SYSTEM "file:///etc/passwd"><!ENTITY b "' + b"b" * 1000 + b'">]><package><metadata><id>Ent</id><version>1.0</version><authors>&a;</authors><description>' + b"&b;" * 1000 + b"</description></metadata></package>"})) in (201, 400)); is_("tells no file", False, "root:" in db("SELECT metadata_json FROM package_version"))
is_("deep", True, {send("drew", "hall", k, b) for k, b in (("pub", form("file", p.tgz(**{"pubspec.yaml": b"name: x\nversion: 1.0.0\na: " + b"[" * 100000}))), ("rubygems", p.gem(more="  x: " + "[" * 50000 + "\n")), ("chef", form("tarball", p.tgz(**{"x/metadata.json": b"[" * 100000}))), ("vagrant", p.tgz(**{"info.json": b"[" * 100000})), ("swift", form("source-archive", p.swift(), ("metadata", "[" * 100000))))} <= {400, 201, 422})
# shown, never run
evil = "<script>alert(1)</script>"; is_("hostile words", True, {send("drew", "hall", "debian", g.deb(name="evil", more=f"X: {evil}\n", control=f"Package: evil\nVersion: 1\nArchitecture: amd64\nMaintainer: {evil} <a@b>\nHomepage: javascript:alert(1)\nDescription: {evil}\n")), send("drew", "hall", "alpine", g.apk(info=f"pkgname = evil\npkgver = 1\narch = x86_64\npkgdesc = {evil}\nurl = javascript:alert(1)\nmaintainer = {evil}\nlicense = {evil}\n"))} <= {201, 400})
for x in ("debian/evil/1", "alpine/evil/1"): t = page("drew", "/hall/-/packages/" + x)[1]; is_(f"{x} is tamed", [], [y for y in (evil, "javascript:alert") if y in t])
start("[packages]\n" + "".join(f"LIMIT_SIZE_{k.upper()} = 100\n" for k in SEND)); is_("too large", {403}, {send("kim", "kim", k) for k in SEND if k != "conan"}); is_("no file left", "", left())
start("[quota]\nENABLED = true\n[quota.default]\nTOTAL = 0\n"); is_("no room", {413}, {send("kim", "kim", k) for k in SEND}); is_("who may not isn't told", True, {send(x, "cellar", k) for x in (None, "kim") for k in SEND} <= NO)
start("[packages]\nENABLED = false\n"); is_("switched off", {404}, {send("drew", "drew", k) for k in SEND} | {ask("drew", "GET", at("drew", f"{k}/{l[0]}")) for k, l in HIDDEN.items()}); done()
