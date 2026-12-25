#!/usr/bin/env python3
"""signed-package-writes.py [debian alpine arch rpm alt conan] [-v]: package-writes.py for distributions' packages and Conan's: the same packages, made here, sent to both servers; then
every index is unpacked, its signature checked with gpg or openssl and that server's own key, and what it says is compared. After tools/ref-copy.sh and a fresh port."""
import base64, gzip, hashlib, importlib.util, io, json, lzma, os, re, shutil, struct, subprocess, sys, tarfile, tempfile, urllib.error, urllib.request, zlib
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("package_writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "package-writes.py")); p = importlib.util.module_from_spec(s); s.loader.exec_module(p)
w, ask, at, sha, D, R, K, N = p.w, p.ask, p.at, p.sha, p.D, p.R, p.K, p.N
def tar(files, end=True):                   # files: (name, bytes), (name, None) for a folder, (name, "text") for a link
    out = io.BytesIO(); t = tarfile.open(fileobj=out, mode="w", format=tarfile.GNU_FORMAT)
    for name, data in files:
        i = tarfile.TarInfo(name); i.mode = 0o644
        if data is None: i.type = tarfile.DIRTYPE
        elif isinstance(data, str): i.type = tarfile.SYMTYPE; i.linkname = data
        else: i.size = len(data)
        t.addfile(i, io.BytesIO(data) if isinstance(data, bytes) else None)
    size = t.offset; t.close(); return out.getvalue() if end else out.getvalue()[:size]
gz = lambda b: gzip.compress(b, mtime=0); xz = lzma.compress; zst = lambda b: subprocess.run(["zstd", "-qc"], input=b, capture_output=True, check=True).stdout

# what each server says, with its signature looked at
def load(base, path, who=D):
    r = urllib.request.Request(base + path, headers=p.auth(who))
    try: r = urllib.request.urlopen(r, timeout=30); return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, e.read()
def gpg(key, signature, data=None):         # => does it say "good"
    with tempfile.TemporaryDirectory(dir=w.SCRATCH) as home:
        os.chmod(home, 0o700); f = lambda name, b: open(f"{home}/{name}", "wb").write(b) and f"{home}/{name}"
        run = lambda *a: subprocess.run(["gpg", "--homedir", home, "--batch", "--no-autostart", "--trust-model", "always", "--status-fd", "1", *a], capture_output=True, encoding="latin-1")
        run("--import", f("key", key)); r = run("--verify", f("sig", signature), *([f("data", data)] if data is not None else [])); return "GOODSIG" in r.stdout and "VALIDSIG" in r.stdout or r.stdout + r.stderr
def look(kind, path, what, owner=D):        # what: (base, bytes, load another) => text
    def step(base):
        other = lambda x: load(base, at(kind, x, owner)); code, b = other(path)
        return (code, None, None, p.plain(what(base, b, lambda x: other(x)[1]).encode("utf-8", "replace")) if code == 200 else "")
    step.__doc__ = f"what {kind}{path} of {owner} says"; return step
def packed(base, b, other): return (gzip.decompress(b) if b[:2] == b"\x1f\x8b" else lzma.decompress(b)).decode("latin-1")
def sums(t): return re.sub(r"(?m)^ [0-9a-f]+ \d+ (\S+\.(?:gz|xz))$", r" SUM \1", re.sub(r"(?m)^(Date|Version|Codename): .*(\d\d:\d\d:\d\d UTC|\d{10})$", r"\1: NOW", t))
def release(base, b, other): return sums(b.decode()) + f"\ngood: {gpg(other('/repository.key'), other(release.at + '/Release.gpg'), b)}"
def inrelease(base, b, other): return sums(re.sub(r"(?s)-----BEGIN PGP SIGNATURE-----.*", "", b.decode())) + f"\ngood: {gpg(other('/repository.key'), b)}"
def in_dist(d):
    def f(base, b, other): release.at = f"/dists/{d}"; return release(base, b, other)
    return f
def by_hash(d, name):                       # each server's own sums lead to its files
    def step(base):
        code, t = load(base, at("debian", f"/dists/{d}/Release")); out = []
        for title, algorithm in (("MD5Sum", "MD5Sum"), ("SHA1", "SHA1"), ("SHA256", "SHA256"), ("SHA512", "sha512")):
            m = re.search(rf"(?s)\n{title}:\n.*?\n? (\S+) \d+ {name}\n", t.decode()); sub = name.rsplit("/", 1)[0]
            out.append((load(base, at("debian", f"/dists/{d}/{sub}/by-hash/{algorithm}/{m[1]}"))[1] == load(base, at("debian", f"/dists/{d}/{name}"))[1]) if m else "?")
        return (code, None, None, str(out))
    step.__doc__ = f"by-hash of {name} in {d}"; return step

# Debian
def deb(name="tool-x", version="1.0-2", arch="amd64", pack=("", lambda b: b), more="", control=None, first=()):
    c = control if control is not None else f"Package: {name}\nVersion: {version}\nArchitecture: {arch}\nMaintainer: Drew Tester <d@example.org>\nInstalled-Size: 12\nDepends: libc6 (>= 2.36), other |\n  third,\n lib-y\nHomepage: https://example.org/x\nDescription: A tool\n that does things\n .\n and more\n{more}"
    out = b"!<arch>\n"
    for n, b in (("debian-binary", b"2.0\n"), *first, ("control.tar" + pack[0], pack[1](tar([("./", None), ("./control", c.encode()), ("./md5sums", b"")]))), ("data.tar.xz", xz(tar([("./usr/x", b"x")])))): out += f"{n:<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(b):<10}`\n".encode() + b + b"\n" * (len(b) % 2)
    return out
GZ, XZ, ZST = (".gz", gz), (".xz", xz), (".zst", zst); DU = lambda who, b, d="trixie", c="main", owner=D: ask(who, "PUT", at("debian", f"/pool/{d}/{c}/upload", owner), b); G = lambda kind, path, who=D: ask(who, "GET", at(kind, path)); X = lambda kind, path, who=D: ask(who, "DELETE", at(kind, path)); H = lambda kind, path, who=D: ask(who, "HEAD", at(kind, path))
DEBS = [deb(), deb(version="1.1-1", pack=GZ), deb(version="1:2.0~rc1", arch="arm64", pack=XZ), deb("lib-y", "3.0", "all", ZST, more="Priority: optional\n")]
DEBIAN = [G("debian", "/dists/trixie/Release"), DU(N, DEBS[1]), DU(R, DEBS[1]), DU(D, DEBS[0]), DU(D, DEBS[0]), DU(D, DEBS[1]), DU(D, DEBS[2]), DU(D, DEBS[3], c="extra"), DU(D, DEBS[3], "bookworm"), DU(D, DEBS[1], "%20", "main"), DU(D, b"junk"), DU(D, b""), DU(D, deb(pack=(".bz2", gz))), DU(D, deb(control="Package: X\n")), DU(D, deb(name="Upper")), DU(D, deb(version="-")), DU(D, deb(arch="")), DU(D, deb(control="Package: bare\nVersion: 1\nArchitecture: amd64\nMaintainer: only-a-name\nHomepage: nothing\n")), DU(D, DEBS[0], owner="guild"), DU(K, DEBS[0], owner="guild"),
  *[look("debian", f"/dists/trixie/{c}/binary-{a}/Packages{e}", (lambda b, t, o: t.decode()) if not e else packed) for c, a in (("main", "amd64"), ("main", "arm64"), ("extra", "all"), ("extra", "amd64")) for e in ("", ".gz", ".xz")], look("debian", "/dists/trixie/Release", in_dist("trixie")), look("debian", "/dists/trixie/InRelease", inrelease), look("debian", "/dists/bookworm/InRelease", inrelease),
  by_hash("trixie", "main/binary-amd64/Packages"), by_hash("trixie", "main/binary-amd64/Packages.xz"), G("debian", "/dists/trixie/by-hash/sha256/" + "0" * 64), G("debian", "/dists/trixie/by-hash/sha256/x"), G("debian", "/dists/none/Release"), G("debian", "/dists/trixie/Nothing"), H("debian", "/dists/trixie/Release"), H("debian", "/dists/trixie/main/binary-amd64/Packages"), H("debian", "/dists/none/InRelease"),
  G("debian", "/pool/trixie/main/tool-x_1.0-2_amd64.deb", N), G("debian", "/pool/trixie/main/tool-x_1%3A2.0~rc1_arm64.deb"), G("debian", "/pool/trixie/main/tool-x_9_amd64.deb"), G("debian", "/pool/trixie/other/tool-x_1.0-2_amd64.deb"),
  X("debian", "/pool/trixie/main/tool-x/1.0-2/amd64", R), X("debian", "/pool/trixie/main/tool-x/1.0-2/amd64"), X("debian", "/pool/trixie/main/tool-x/1.0-2/amd64"), DU(D, deb(arch="arm64")), look("debian", "/dists/trixie/main/binary-amd64/Packages", lambda b, t, o: t.decode()), X("debian", "/pool/trixie/main/bare/1/amd64"), X("debian", "/pool/bookworm/main/lib-y/3.0/all")]

# Alpine
def apk(name="web-x", version="1.0-r1", arch="x86_64", more="", signed=True, info=None):
    i = info if info is not None else f"# made by hand\npkgname = {name}\npkgver = {version}\npkgdesc = It serves\nurl = https://example.org\nbuilddate = 1700000000\npackager = Drew <d@example.org>\nsize = 4096\narch = {arch}\norigin = web\ncommit = {'a' * 40}\nmaintainer = Robin <r@example.org>\nlicense = MIT\ndepend = so:libc.musl-x86_64.so.1\ndepend = busybox\nprovides = cmd:web=1.0\ndatahash = {'0' * 64}\n{more}"
    return (gz(tar([(".SIGN.RSA.d.rsa.pub", b"no")], False)) if signed else b"") + gz(tar([(".PKGINFO", i.encode()), (".post-install", b"x")], False)) + gz(tar([("usr/bin/web", b"x")]))
def members(b):
    out = []
    while b: d = zlib.decompressobj(31); t = d.decompress(b); out.append((t, b[:len(b) - len(d.unused_data)])); b = d.unused_data
    return out
def apkindex(base, b, other):
    (first, _), (index, raw) = members(b); t = tarfile.open(fileobj=io.BytesIO(first + b"\0" * 1024)); m = t.next(); key = urllib.request.urlopen(base + at("alpine", "/key")); name = re.search(r'filename="([^"]+)', key.headers["Content-Disposition"])[1]; key = key.read()
    with tempfile.TemporaryDirectory(dir=w.SCRATCH) as d:
        for n, x in (("key", key), ("sig", t.extractfile(m).read()), ("data", raw)): open(f"{d}/{n}", "wb").write(x)
        good = subprocess.run(["openssl", "dgst", "-sha1", "-verify", f"{d}/key", "-signature", f"{d}/sig", f"{d}/data"], capture_output=True, text=True).stdout.strip()
    t = tarfile.open(fileobj=io.BytesIO(index)); i = t.next(); parts = sorted(t.extractfile(i).read().decode().split("\n\n")); return f"{good} {m.name == '.SIGN.RSA.' + name} {i.name}\n" + "\n\n".join(parts)
AU = lambda who, b, path="/v3.22/main": ask(who, "PUT", at("alpine", path), b); A1 = "/v3.22/main/x86_64/"; keyed = lambda base: (*load(base, at("alpine", "/key"), N)[:1], None, None, "PUBLIC KEY" in load(base, at("alpine", "/key"), N)[1].decode()); keyed.__doc__ = "Alpine's key"
ALPINE = [G("alpine", A1 + "APKINDEX.tar.gz"), AU(N, apk()), AU(R, apk()), AU(D, apk()), AU(D, apk()), AU(D, apk(version="1.1-r0", signed=False)), AU(D, apk(arch="aarch64")), AU(D, apk("plain", "2.0", more="install_if = web-x\nprovider_priority = 7\nprovides = other\n")), AU(D, apk("docs", "1.0", "noarch")), AU(D, apk("docs", "1.0", "noarch"), "/v3.22/other"), AU(D, apk(info="pkgname = x\n")), AU(D, apk(info="pkgver = 1\n")), AU(D, gz(tar([("x", b"")]))), AU(D, b"junk"), AU(D, b""), AU(D, apk(), "/%20/main"),
  keyed, *[look("alpine", f"/v3.22/{r}/{a}/APKINDEX.tar.gz", apkindex) for r, a in (("main", "x86_64"), ("main", "aarch64"), ("other", "x86_64"), ("none", "x86_64"))], G("alpine", A1 + "web-x-1.0-r1.apk", N), G("alpine", A1 + "web-x-9.apk"), G("alpine", "/v3.22/main/aarch64/docs-1.0.apk"), X("alpine", A1 + "web-x-1.0-r1.apk", N), X("alpine", A1 + "web-x-1.0-r1.apk"), X("alpine", A1 + "web-x-1.0-r1.apk"),
  X("alpine", "/v3.22/other/x86_64/docs-1.0.apk"), look("alpine", A1 + "APKINDEX.tar.gz", apkindex), G("alpine", "/v3.22/other/x86_64/APKINDEX.tar.gz")]

# Arch
def pkg(name="tool", version="1.0-1", arch="x86_64", pack=zst, more="", tree=True, info=None, files=()):
    i = info if info is not None else f"# Generated by makepkg\npkgname = {name}\npkgbase = {name}\npkgver = {version}\npkgdesc = A tool\nurl = https://example.org\nbuilddate = 1700000000\npackager = Drew <d@example.org>\nsize = 4096\narch = {arch}\nlicense = MIT\nlicense = GPL\ndepend = glibc>=2.38\ndepend = sh\noptdepend = git: for more\nprovides = tool-x=1.0\nxdata = pkgtype=pkg\n{more}"
    return pack(tar([(".PKGINFO", i.encode()), *([(".MTREE", b"x")] if tree else []), (".BUILDINFO", b""), ("usr/", None), ("usr/bin/", None), ("usr/bin/tool", b"x"), ("usr/bin/t", "tool"), ("usr/.hidden", b""), ("usr/share/" + "long/" * 24 + "name", b"y"), *files]))
def pacman(arch, group=""):
    def f(base, b, other):
        good = gpg(other("/repository.key"), other(f"{group}/{arch}/x.db.sig"), b); t = tarfile.open(fileobj=io.BytesIO(gzip.decompress(b))); out = []
        for m in t:
            s = t.extractfile(m).read().decode(); sig = re.search(r"%PGPSIG%\n(.*)\n", s)
            if sig: file = re.search(r"%FILENAME%\n(.*)\n", s)[1]; b2 = other(f"{group}/{arch}/{file}"); raw = base64.b64decode(sig[1]); s = s.replace(sig[1], f"good: {gpg(other('/repository.key'), raw, b2)}, the same: {raw == other(f'{group}/{arch}/{file}.sig')}")
            out.append(m.name + "\n" + s)
        return f"good: {good}\n" + "\n".join(sorted(out))
    return f
RU = lambda who, b, group="": ask(who, "PUT", at("arch", group), b)
def uid(kind):
    def step(base):
        with tempfile.TemporaryDirectory(dir=w.SCRATCH) as home:
            os.chmod(home, 0o700); r = subprocess.run(["gpg", "--homedir", home, "--batch", "--no-autostart", "--show-keys", "--with-colons"], input=load(base, at(kind, "/repository.key"), N)[1], capture_output=True).stdout.decode()
            return (200, None, None, w.norm("\n".join(x.split(":")[9] for x in r.splitlines() if x.startswith("uid")).encode()))
    step.__doc__ = f"whose key it is for {kind}"; return step
ARCH = [G("arch", "/x86_64/base.db"), RU(N, pkg()), RU(R, pkg()), RU(D, pkg()), RU(D, pkg()), RU(D, pkg(version="1:1.1-2", pack=xz)), RU(D, pkg(arch="aarch64", pack=gz)), RU(D, pkg("words", "3-1", "any")), RU(D, pkg(), "/extra/more"), RU(D, pkg("words", "3-1", "any"), "/any-only"), RU(D, pkg(pack=lambda b: b)), RU(D, pkg(tree=False)), RU(D, pkg(info="pkgname = x\nnothing = 1\n")), RU(D, pkg(info="pkgname = x\n")), RU(D, pkg(name="a b")), RU(D, pkg(version="1")), RU(D, pkg(more="backup = /etc/x\n")), RU(D, pkg(more="depend = a b\n")), RU(D, zst(b"junk")), RU(D, b"junk"), RU(D, b""),
  uid("arch"), *[look("arch", f"{g}/{a}/{f}", pacman(a, g)) for g, a, f in (("", "x86_64", "base.db"), ("", "aarch64", "base.db.tar.gz"), ("", "any", "x.files"), ("", "riscv64", "x.db"), ("/extra/more", "x86_64", "x.db"), ("/any-only", "x86_64", "x.db"), ("/none", "x86_64", "x.db"))],
  G("arch", "/x86_64/tool-1.0-1-x86_64.pkg.tar.zst", N), G("arch", "/x86_64/tool-1%3A1.1-2-x86_64.pkg.tar.xz"), G("arch", "/x86_64/tool-9-1-x86_64.pkg.tar.zst"), G("arch", "/x86_64/nothing"), G("arch", "/x"), H("arch", "/x86_64/tool-1.0-1-x86_64.pkg.tar.zst"), H("arch", "/repository.key"),
  X("arch", "/tool/1.0-1/x86_64", R), X("arch", "/tool/1:1.1-2/x86_64"), X("arch", "/tool/1:1.1-2/x86_64"), X("arch", "/tool/9-1/x86_64"), X("arch", "/tool/1.0-1"), look("arch", "/x86_64/x.db", pacman("x86_64")), X("arch", "/extra/more/tool/1.0-1/x86_64"), G("arch", "/extra/more/x86_64/x.db")]

# RPM and ALT
def header(entries, region):                # entries: tag => (type, values)
    table, data = b"", b""
    for tag, (kind, values) in sorted(entries.items()):
        size = {3: 2, 4: 4, 5: 8}.get(kind, 1); data += b"\0" * (-len(data) % size)
        table += struct.pack(">IIII", tag, kind, len(data), len(values)); data += values if kind == 7 else b"".join(v.encode() + b"\0" for v in values) if kind in (6, 8, 9) else b"".join(v.to_bytes(size, "big") for v in values)
    n = len(entries) + 1; table = struct.pack(">IIII", region, 7, len(data), 16) + table; data += struct.pack(">IIiI", region, 7, -16 * n, 16)
    return b"\x8e\xad\xe8\x01" + b"\0" * 4 + struct.pack(">II", n, len(data)) + table + data
def rpm(name="srv", version="1.0", release="1.el9", arch="x86_64", epoch=None, broken=False, more={}):
    files = ["srv", "conf", "etc-srv", "log"]
    h = header({1000: (6, [name]), 1001: (6, [version]), 1002: (6, [release]), **({1003: (4, [epoch])} if epoch else {}), 1004: (9, ["It serves <things> & \"more\""]), 1005: (9, ["Long\n\ttext"]), 1006: (4, [1700000000]), 1007: (6, ["builder.example.org"]), 1009: (4, [8192]), 1011: (6, ["Us"]), 1014: (6, ["MIT"]), 1015: (6, ["Drew <d@example.org>"]), 1016: (9, ["Unspecified"]), 1020: (6, ["https://example.org/srv"]), 1022: (6, [arch]), 1044: (6, [f"{name}-{version}-{release}.src.rpm"]),
      1030: (3, [0o100755, 0o100644, 0o040755, 0o100644]), 1034: (4, [1690000000, 1, 2, 3]), 1037: (4, [0, 1, 0, 64]), 1116: (4, [0, 1, 1, 2]), 1117: (8, files), 1118: (8, ["/usr/bin/", "/etc/", "/var/log/"]), 1080: (4, [1699999999, 1600000000]), 1081: (8, ["Drew - 1.0-1", "Robin - 0.9-1"]), 1082: (8, ["- new", "- first\n- more"]),
      1047: (8, [name, "config(srv)", "bare"]), 1112: (4, [8, 268435464, 0]), 1113: (8, [f"{version}-{release}", f"2:{version}-{release}", ""]), 1048: (4, [16384, 12, 10, 2, 4]), 1049: (8, ["/bin/sh", "libc", "old", "older", "newer"]), 1050: (8, ["", "2.34", "3", "4-1", "5"]), 1053: (4, [10]), 1054: (8, ["enemy"]), 1055: (8, ["1.0"]), 1090: (8, ["ancestor"]), 1114: (4, [2]), 1115: (8, ["0.5"]), **more}, 63)
    payload = gz(b"0707payload"); sig = header({269: (6, [sha(h, "sha1") if not broken else "0" * 40]), 273: (6, [sha(h) if not broken else "0" * 64]), 1000: (4, [len(h) + len(payload)]), 1004: (7, bytes.fromhex(sha(h + payload, "md5"))), 1007: (4, [12345])}, 62); sig += b"\0" * (-len(sig) % 8)
    lead = b"\xed\xab\xee\xdb\x03\x00\0\0\0\x01" + f"{name}-{version}-{release}".encode().ljust(66, b"\0")[:66] + b"\0\x01\0\x05" + b"\0" * 16; return lead + sig + h + payload
def repomd(group=""):
    def f(base, b, other):
        t = b.decode(); good = gpg(other("/repository.key"), other(group + "/repodata/repomd.xml.asc"), b)
        for kind, digest, opened, size, open_size in re.findall(r'<data type="(\w+)"><checksum type="sha256">(\w+)</checksum><open-checksum type="sha256">(\w+)</open-checksum>.*?<size>(\d+)</size><open-size>(\d+)</open-size>', t):
            x = other(f"{group}/repodata/{kind}.xml.gz"); good = f"{good} {sha(x) == digest and len(x) == int(size) and sha(gzip.decompress(x)) == opened and len(gzip.decompress(x)) == int(open_size)}"
        return re.sub(r"<timestamp>\d+</timestamp>", "", re.sub(r'(<checksum type="sha256">)\w+|(<open-checksum type="sha256">)\w+|(<(?:open-)?size>)\d+', r"\1\2\3…", t)) + f"\ngood: {good}"
    return f
def rpms(b):                                # the packages in any order
    m = re.match(r"(?s)(.*?<(?:metadata|filelists|otherdata)[^>]*>)(.*)(</\w+>)$", b); return m[1] + "\n".join(sorted(re.findall(r"(?s)<package .*?</package>", m[2]))) + m[3]
xml = lambda base, b, other: rpms(gzip.decompress(b).decode())
def signed_rpm(path):                       # what the server signed holds what was sent, and rpm's two signatures are right
    def f(base, b, other):
        def tags(at):
            n, size = struct.unpack(">II", b[at + 8:at + 16]); return {struct.unpack(">I", b[at + 16 + 16 * i:at + 20 + 16 * i])[0]: struct.unpack(">III", b[at + 20 + 16 * i:at + 32 + 16 * i]) for i in range(n)}, at + 16 + 16 * n, at + 16 + 16 * n + size
        t, data, end = tags(96); main = end + (-end % 8); _, _, stop = tags(main); get = lambda tag: b[data + t[tag][1]:data + t[tag][1] + t[tag][2]]; key = other("/repository.key")
        return f"{sorted(t)} header {gpg(key, get(268), b[main:stop])} all {gpg(key, get(1002), b[main:])} {sha(b[main:])}"
    return look("rpm", path, f)
MU = lambda who, b, group="", kind="rpm", more="": ask(who, "PUT", at(kind, group + "/upload" + more), b)
RPMS = [rpm(), rpm(version="1.1", release="2", epoch=3), rpm("noth", "2", "1", "noarch", more={1117: (8, []), 1116: (4, []), 1118: (8, []), 1030: (3, []), 1037: (4, []), 1034: (4, []), 1080: (4, []), 1081: (8, []), 1082: (8, [])})]
def rpm_steps(kind):
    file = (lambda g, n, v, a: f"{g}/package/{n}/{v}/{a}") if kind == "rpm" else (lambda g, n, v, a: f"{g or '/alt'}.repo/{a}/RPMS.classic/{n}-{v}.{a}.rpm")
    return [G(kind, "/any.repo"), G(kind, ".repo"), G(kind, "/el9/stable.repo"), MU(N, RPMS[0], kind=kind), MU(R, RPMS[0], kind=kind), *[MU(D, x, kind=kind) for x in (RPMS[0], *RPMS, b"junk", b"", RPMS[0][:300], rpm(broken=True))], MU(D, RPMS[0], "/el9/stable", kind), G(kind, file("", "srv", "1.0-1.el9", "x86_64"), N), G(kind, file("", "srv", "9-1", "x86_64")), G(kind, file("/none", "srv", "1.0-1.el9", "x86_64")), H(kind, file("", "srv", "1.0-1.el9", "x86_64")), G(kind, "/nothing")]
RPM = [*rpm_steps("rpm"), uid("rpm"), look("rpm", "/repodata/repomd.xml", repomd()), look("rpm", "/el9/stable/repodata/repomd.xml", repomd("/el9/stable")), *[look("rpm", f"{g}/repodata/{x}.xml.gz", xml) for g in ("", "/el9/stable") for x in ("primary", "filelists", "other")], G("rpm", "/none/repodata/repomd.xml"), H("rpm", "/repodata/repomd.xml"), H("rpm", "/repodata/none"),
  MU(D, rpm("sealed"), more="?sign=true"), signed_rpm("/package/sealed/1.0-1.el9/x86_64"), X("rpm", "/package/srv/1.0-1.el9/x86_64", R), X("rpm", "/package/srv/1.0-1.el9/x86_64"), X("rpm", "/package/srv/1.0-1.el9/x86_64"), look("rpm", "/repodata/primary.xml.gz", lambda b, x, o: re.sub(r'<checksum.*?</checksum>|package="\d+"', "", rpms(gzip.decompress(x).decode()))), X("rpm", "/el9/stable/package/srv/1.0-1.el9/x86_64")]
def alt_headers(base, b, other):            # by hand: Forgejo's own padding goes wrong after a list of texts
    out = []; at_ = 0
    if b[:1] == b"\xfd": b = lzma.decompress(b)
    while at_ < len(b):
        n, size = struct.unpack(">II", b[at_ + 8:at_ + 16]); data = b[at_ + 16 + 16 * n:at_ + 16 + 16 * n + size]; one = []
        for i in range(n):
            tag, kind, offset, count = struct.unpack(">IIII", b[at_ + 16 + 16 * i:at_ + 32 + 16 * i]); one.append(f"{tag} {kind} " + str(struct.unpack(f">{count}I", data[offset:offset + 4 * count]) if kind == 4 else data[offset:].split(b"\0")[:count]))
        out.append("\n".join(one)); at_ += 16 + 16 * n + size
    return "\n\n".join(sorted(out))
def alt_release(base, b, other):
    good = []
    for digest, size, name in re.findall(r" (\w{32}) (\d+) (base/\S+)", b.decode()): x = other(alt_release.at + "/" + name); good.append(sha(x, "md5") == digest and len(x) == int(size))
    return re.sub(r"(?m)^ [0-9a-f]+ \d+ ", " SUM ", re.sub(r"(Date|Codename): .*", r"\1: NOW", b.decode())) + str(good)
def alt_at(path): 
    def f(base, b, other): alt_release.at = path; return alt_release(base, b, other)
    return look("alt", path + "/base/release", f)
ALT = [*rpm_steps("alt"), *[look("alt", f"/{g}.repo/{a}/base/pkglist.classic{e}", alt_headers) for g, a in (("alt", "x86_64"), ("alt", "noarch"), ("el9/stable", "x86_64")) for e in ("", ".xz")], alt_at("/alt.repo/x86_64"), alt_at("/el9/stable.repo/x86_64"), look("alt", "/alt.repo/noarch/base/release.classic", lambda b, t, o: re.sub(r"Version: \d+", "Version: NOW", t.decode())), G("alt", "/alt.repo/none/base/release"),
  X("alt", "/alt.repo/x86_64/RPMS.classic/srv-1.0-1.el9.x86_64.rpm", N), X("alt", "/alt.repo/x86_64/RPMS.classic/srv-1.0-1.el9.x86_64.rpm"), X("alt", "/alt.repo/x86_64/RPMS.classic/srv-1.0-1.el9.x86_64.rpm"), look("alt", "/alt.repo/x86_64/base/pkglist.classic", alt_headers)]

# Conan
CF = b'from conan import ConanFile\nclass X(ConanFile):\n    name = "json-x"\n    author = "Drew"\n    license = ("MIT", "BSD")\n    homepage = "https://example.org/x"\n    url = "https://example.org/x.git"\n    description = "Reads"\n    topics = ("json", \'text\')\n'
CI = b"[settings]\narch=x86_64\nos=Linux\n\n[requires]\nzlib/1.3\n\n[options]\nshared=False\n[full_settings]\narch=x86_64\nbad\n[recipe_hash]\nabc\n[env]\nA=[1,2]\nB=c\n"
C1 = "/v1/files/json-x/1.0/_/_/0"; C2 = "/v2/conans/json-x/1.0/drew/stable"; V1 = "/v1/conans/json-x/1.0/_/_"; ID = "a" * 40; CP = lambda who, path, b: ask(who, "PUT", at("conan", path), b); PO = lambda who, path, b: ask(who, "POST", at("conan", path), b, Content_Type="application/json")
def token(base):
    code, t = load(base, at("conan", "/v2/users/authenticate")); h = {"Authorization": "Bearer " + t.decode()}; out = []
    for x in ("/v2/users/check_credentials", "/v2/conans/search?q=json-x"): r = urllib.request.urlopen(urllib.request.Request(base + at("conan", x), headers=h)); out.append(f"{r.status} {r.read().decode()}")
    try: out.append(urllib.request.urlopen(urllib.request.Request(base + at("conan", "/v2/users/check_credentials"), headers={"Authorization": "Bearer " + t.decode()[:-4] + "AAAA"})).status)
    except urllib.error.HTTPError as e: out.append(e.code)
    return (code, None, None, str(out))
token.__doc__ = "a token for Conan"
rv = lambda rev, file="conanfile.py": f"{C2}/revisions/{rev}/files/{file}"; pv = lambda rev, prev, file="conaninfo.txt", id=ID: f"{C2}/revisions/{rev}/packages/{id}/revisions/{prev}/files/{file}"
CONAN = [G("conan", "/v1/ping", N), G("conan", "/v2/ping"), G("conan", "/v1/users/authenticate", N), G("conan", "/v1/users/check_credentials", N), G("conan", "/v1/users/check_credentials"),
  CP(N, C1 + "/recipe/conanfile.py", CF), CP(R, C1 + "/recipe/conanfile.py", CF), PO(D, V1 + "/upload_urls", {"conanfile.py": 1, "conanmanifest.txt": 2, "other": 3}), PO(D, V1 + "/upload_urls", b"junk"), CP(D, C1 + "/recipe/conanfile.py", CF), CP(D, C1 + "/recipe/conanfile.py", CF), CP(D, C1 + "/recipe/conanmanifest.txt", b"1\n"), CP(D, C1 + "/recipe/evil.txt", b"1\n"), PO(D, V1 + f"/packages/{ID}/upload_urls", {"conaninfo.txt": 1, "conanfile.py": 1}), CP(D, C1 + f"/package/{ID}/0/conaninfo.txt", CI), CP(D, C1 + f"/package/{ID}/0/conan_package.tgz", p.tgz(x=b"1")), CP(D, C1 + f"/package/{ID}/0/conaninfo.txt", b"junk"),
  *[G("conan", V1 + x, N) for x in ("", "/search", "/digest", "/download_urls", f"/packages/{ID}", f"/packages/{ID}/digest", f"/packages/{ID}/download_urls", "/packages/none")], G("conan", C1 + "/recipe/conanfile.py"), G("conan", C1 + "/recipe/evil"), G("conan", C1 + f"/package/{ID}/0/conaninfo.txt"), G("conan", "/v1/conans/none/1.0/_/_"), G("conan", "/v1/conans/x/1.0/_/_"), G("conan", "/v1/conans/json-x/1.0/_/a-b"), G("conan", "/v1/conans/json-x/1.0/_/_/search"),
  CP(D, rv("r1"), CF), CP(D, pv("r1", "p1"), CI), CP(D, rv("r2"), CF.replace(b"Reads", b"Reads more")), CP(D, rv("r2", "conan_export.tgz"), p.tgz(y=b"2")), CP(D, pv("r2", "p2"), CI), CP(D, pv("r2", "p3", id="b1"), CI), CP(D, rv("r-2"), CF),
  *[G("conan", C2 + x) for x in ("/search", "/revisions/r1/search", "/revisions/none/search", "/revisions/r2/files", f"/revisions/r2/packages/{ID}/revisions/p2/files", "/revisions/none/files", f"/revisions/r1/packages/{ID}/revisions", "/revisions/r1/packages/none/revisions", f"/revisions/r1/packages/{ID}/latest", "/revisions/none/packages/x/latest")], G("conan", rv("r2")), G("conan", pv("r2", "p2")), G("conan", "/v2/conans/none/1.0/_/_/latest"), G("conan", "/v2/conans/none/1.0/_/_/revisions"),
  *[G("conan", "/v2/conans/search" + x) for x in ("?q=json-x", "?q=json*", "?q=json-x/2*", "?q=json-x/*@drew/*", "?q=none")], token, X("conan", C2 + f"/revisions/r2/packages/{ID}/revisions/p2", N), X("conan", C2 + f"/revisions/r2/packages/{ID}/revisions/p2"), X("conan", C2 + f"/revisions/r2/packages/{ID}/revisions/p2"), X("conan", C2 + "/revisions/r2/packages/b1"), X("conan", C2 + "/revisions/r2/packages"), X("conan", C2 + "/revisions/r1/packages"), X("conan", C2 + "/revisions/r1"), G("conan", C2 + "/revisions/r1/files"),
  PO(D, V1 + "/packages/delete", {"package_ids": [ID]}), G("conan", V1 + f"/packages/{ID}"), G("conan", V1), X("conan", C2), X("conan", C2), X("conan", "/v1/conans/none/1.0/_/_")]

KINDS = {"debian": DEBIAN, "alpine": ALPINE, "arch": ARCH, "rpm": RPM, "alt": ALT, "conan": CONAN}
only = [a for a in sys.argv[1:] if a in KINDS]; STEPS = [x for k, l in KINDS.items() if not only or k in only for x in l]
sent = {sha(x) for l in (DEBS, RPMS) for x in l}
def rows(f, t):
    l = p.rows(f, t)
    if t == "package_blob": l = ["…" for x in l if "hash" not in x]   # indexes are packed and signed by each server in its own way; what was sent is asked for again above
    l = [json.dumps({k: v for k, v in json.loads(x).items() if k not in ("id", "package_id", "version_id", "ref_id", "blob_id", "total_size", "download_count")}, sort_keys=True) if x != "…" else x for x in l]   # indexes are made in another order, and Forgejo counts HEAD as a download
    if t == "package_file": l = [x for x in l if not re.search(r'"name": "([\w-]+\.xml\.gz|repomd\.xml(\.asc)?|[\w-]+\.db\.sig)"', x)]   # Forgejo loses the index of all other RPMs when one group goes, and keeps a signature of none
    return sorted(re.sub(r"%PGPSIG%\\\\?n[A-Za-z0-9+/=]+", "%PGPSIG%", x) for x in l)
PAGES = [p.P, "/admin/packages", *[f"{p.P}/{x}" for x in ("debian/tool-x/1.1-1", "debian/tool-x/versions", "debian/lib-y/3.0", "alpine/web-x/1.1-r0", "alpine/docs/1.0", "arch/tool/1.0-1", "arch/words/3-1", "rpm/srv/3-1.1-2", "rpm/noth/2-1", "alt/srv/3-1.1-2", "conan/json-x/1.0")]]
def meant(who, method, path, fields, ref, ours):
    if "conan/v2/conans/search" in f"{who} {path}": return ref[0] == ours[0] and sorted(ref[3]) == sorted(ours[3])
    # what was deleted is gone from the index at once (Forgejo's still names it)
    if who.startswith("what ") and ref[0] == ours[0] == 200 and (n := {"debian/dists/trixie/main/binary-amd64/Packages": "1.0-2", "rpm/repodata/primary.xml.gz": 'ver="1.0" rel="1.el9"></version><summary>', "alt/alt.repo/x86_64/base/pkglist.classic": "1001 6 [b'1.0']"}.get(who.split()[1])): return n in ref[3] and n not in ours[3] and len(ours[3]) > 500
    return p.meant(who, method, path, fields, ref, ours)
w.MEANT = meant
if __name__ == "__main__":
    p.was = w.rows; w.rows = rows; w.IGNORED = (*w.IGNORED, "last_download_unix"); w.BY_ID = ["package_cleanup_rule", "repository"]; w.PAGE = lambda path, l, ours: [re.sub(r"/files/\d+|^[\d.]+ (?:Ki)?B$|^\d+$|data-id=\x22\d+\x22|Total size: .*", "…", x) for x in l]
    sys.exit(w.main(STEPS, p.TABLES, PAGES))
