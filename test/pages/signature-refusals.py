#!/usr/bin/env python3
"""signature-refusals.py [modules | image]: whose signature counts: keys that name others, proofs over other words, spoilt signatures and commits, signatures
made for something else, hostile keys, keys taken away; and rules that want signed commits. SSH only on the image. Alone: it starts the port (3018)."""
import base64, os, random, re, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); random.seed(7); tmp = tempfile.TemporaryDirectory(); H = tmp.name + "/gpg"; W = tmp.name + "/w"; os.mkdir(H, 0o700); KEYS = "/user/settings/keys"; REPO = "repos/drew/talk/"
ENV = dict(os.environ, GNUPGHOME=H, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0")
def run(*c, text=None, env=ENV, check=True, raw=False): r = subprocess.run(c, input=text, capture_output=True, text=not raw, env=env, check=check, timeout=60); return r.stdout
gpg = lambda *c, text=None: run("gpg", "--batch", "--quiet", "--yes", "--pinentry-mode", "loopback", "--passphrase", "", *c, text=text)
IDS = {}
def key(name, uid, kind="ed25519", when=None):
    gpg(*(["--faked-system-time", when] if when else []), "--quick-gen-key", uid, kind, "sign", "1d" if when else "never"); IDS[name] = next(x.split(":")[9] for x in gpg("--with-colons", "--list-keys", "=" + uid).splitlines() if x.startswith("fpr"))
key("drew", "Drew <drew@example.test>", "rsa2048"); key("robin", "Robin <robin@example.test>"); key("false", "Not Drew <drew@example.test>"); key("old", "Old Drew <drew@example.test>", when="20200101T000000!"); key("gone", "Gone Drew <drew@example.test>")
armoured = lambda n: gpg("--armor", "--export", IDS[n]); token = lambda who: api({"drew": "all", "robin": "robin-all", "kim": "kim-all"}[who], "GET", "user/gpg_key_token", None, False)[1].strip()
signed = lambda n, text: gpg("--armor", "--detach-sign", "--local-user", IDS[n], text=text)
add = lambda who, text, sig=None, **h: page(who, KEYS, {"type": "gpg", "title": "none", "content": text, **({"signature": sig} if sig else {})}, **h)[0]
verify = lambda who, n, sig: page(who, KEYS, {"type": "verify_gpg", "title": "none", "content": IDS[n][-16:], "key_id": IDS[n][-16:], "signature": sig})[0]
rows = lambda: db("SELECT owner_id, key_id, verified FROM gpg_key ORDER BY id").split()
at = [1766300000]
def g(*c, who="drew", mail=None, text=None, raw=False):
    at[0] += 60; e = dict(ENV, GIT_AUTHOR_DATE=f"{at[0]} +0000", GIT_COMMITTER_DATE=f"{at[0]} +0000")
    for k in ("AUTHOR", "COMMITTER"): e[f"GIT_{k}_NAME"] = who.title(); e[f"GIT_{k}_EMAIL"] = mail or who + "@example.test"
    return run("git", "-C", W, *c, env=e, text=text, raw=raw)
def by(n): return ["-c", "gpg.format=ssh", "-c", f"user.signingKey={H}/{n}"] if os.path.exists(f"{H}/{n}") else ["-c", f"user.signingKey={IDS[n]}"]
def commit(n=None, **k):
    g(*(by(n) if n else []), "commit", "-q", "--allow-empty", "-m", f"by {n}", *(["-S"] if n else []), **k); return g("rev-parse", "HEAD").strip()
def made(b): return g("hash-object", "-t", "commit", "-w", "--stdin", "--literally", text=b, raw=True).decode().strip()
content = lambda i: g("cat-file", "commit", i, raw=True)
count = [0]
def there(*ids, who="drew"):                 # pushed, each to a branch of its own
    refs = []
    for i in ids: count[0] += 1; refs.append(f"{i}:refs/heads/try/{count[0]}")
    r = subprocess.run(["git", "-C", W, "push", "-q", url("drew/talk", who), *refs], capture_output=True, text=True, env=ENV, timeout=60); return r.returncode == 0
def said(i):                                 # => what the API says: right, whose
    s, t = api("all", "GET", REPO + "git/commits/" + i, None, False)
    if s != 200: return s
    v = json.loads(t)["commit"]["verification"]; return (v["verified"], (v.get("signer") or {}).get("username") or (v.get("signer") or {}).get("email", "").split("@")[0])
no = lambda i: (lambda x: isinstance(x, tuple) and x[0] is False)(said(i))
run("git", "clone", "-q", url("drew/talk", "drew"), W); g("checkout", "-q", "-B", "work", "origin/main")

# keys: whose they are
is_("drew's key", 303, add("drew", armoured("drew"), signed("drew", token("drew")))); is_("it is verified", True, any(r.startswith("1|" + IDS["drew"][-16:]) and r.endswith("|1") for r in rows())); was = rows()
is_("another's key, without proof", True, add("robin", armoured("drew")) in (200, 303)); is_("another's key, their proof", True, add("robin", armoured("drew"), signed("drew", token("drew"))) in (200, 303)); is_("a key that names drew", True, add("robin", armoured("false")) in (200, 303)); is_("a proof by another key", True, add("robin", armoured("robin"), signed("false", token("robin"))) in (200, 303))
is_("a proof over drew's word", True, add("robin", armoured("robin"), signed("robin", token("drew"))) in (200, 303)); is_("over nothing", True, add("robin", armoured("robin"), signed("robin", "")) in (200, 303)); is_("none of them is there", was, [r for r in rows() if not r.endswith("|0")]); is_("words of two people differ", True, token("drew") != token("robin"))
for who in (None,): is_("a visitor adds none", True, add(who, armoured("robin")) in (303, 401, 403, 404))
is_("not from another site", 403, add("robin", armoured("robin"), signed("robin", token("robin")), **other_site))
for t in ("read-repo", "misc", "read-issue", "read-user", "public", "one-repo", "write-org", None):
    is_(f"the token {t}", True, {api(t, "POST", "user/gpg_keys", {"armored_public_key": armoured("robin")}), api(t, "DELETE", "user/gpg_keys/1"), api(t, "POST", "user/gpg_key_verify", {"key_id": IDS["drew"][-16:], "armored_signature": "x"})} <= {401, 403, 404})
is_("robin's own", 303, add("robin", armoured("robin"), signed("robin", token("robin")))); mine = db(f"SELECT id FROM gpg_key WHERE key_id = '{IDS['drew'][-16:]}'").strip()
is_("robin takes drew's away", True, {page("robin", KEYS + "/delete?type=gpg", {"id": mine})[0], api("robin-all", "DELETE", f"user/gpg_keys/{mine}")} <= {200, 204, 303, 403, 404}); is_("it is there still", "1", db(f"SELECT count(*) FROM gpg_key WHERE id = {mine}").strip()); is_("nor does robin see it", 404, api("robin-all", "GET", f"user/gpg_keys/{mine}"))

# commits: whose they are
good, theirs, robins, both = commit("drew"), commit("false"), commit("robin"), commit("robin", who="robin"); bare = commit(); is_("pushed", True, there(good, theirs, robins, both, bare)); is_("drew's", (True, "drew"), said(good)); is_("robin's", (True, "robin"), said(both))
is_("a key that only names drew", False, said(theirs)[0]); is_("robin's key for drew's commit", False, said(robins) == (True, "drew")); is_("none", (False, ""), said(bare))
c = content(good); head, body = c.split(b"\n\n", 1); sig = re.search(rb"gpgsig (?:.*\n)(?: .*\n?)*", head + b"\n")[0]
tricks = {"another text": c.replace(b"by drew", b"by d.ew"), "another author": c.replace(b"author Drew", b"author Robin"), "another time": c.replace(b"committer Drew <drew@example.test> ", b"committer Drew <drew@example.test> 1"), "robin's name": c.replace(b"<drew@example.test>", b"<robin@example.test>"),
  "the signature in the message": content(bare).rstrip(b"\n") + b"\n\n" + sig, "a second one": head.replace(sig.rstrip(b"\n"), sig + sig.rstrip(b"\n")) + b"\n\nother\n", "for another commit": content(bare).replace(b"\n\n", b"\n" + sig + b"\n", 1), "none in it": c.replace(sig, b"gpgsig \n"), "one line": c.replace(sig, b"gpgsig -----BEGIN PGP SIGNATURE-----\n"),
  "another header after it": head + b"\nx-odd yes\n\n" + body, "encoding": head + b"\nencoding latin1\n\n" + body}
ids = {n: made(b) for n, b in tricks.items()}; is_("they arrive", True, there(*ids.values()))
for n, i in ids.items(): is_(f"{n} doesn't count", True, no(i))
# headers count in git's own order: a second author or committer, or a tree further down, is told by nobody
plain = content(bare); first = re.search(rb"author .*\n", plain)[0]; last = re.search(rb"committer .*\n", plain)[0]; ghost = lambda k: k + b" Robin <robin@example.test> 1766300000 +0000\n"; twice = made(plain.replace(first, first + ghost(b"author")).replace(last, last + ghost(b"committer") + b"tree " + b"1" * 40 + b"\n" + b"parent " + b"2" * 40 + b"\n"))
is_("nobody can push it", False, there(twice)); subprocess.run(["podman", "unshare", "git", "-C", f"{ROOT}/git/repositories/drew/talk.git", "hash-object", "-t", "commit", "-w", "--stdin", "--literally"], input=content(twice), check=True, capture_output=True, env=ENV); x = json.loads(api("all", "GET", REPO + "git/commits/" + twice, None, False)[1]); is_("what git says", ["drew@example.test", "drew@example.test", False, False], [x["commit"]["author"]["email"], x["commit"]["committer"]["email"], x["commit"]["tree"]["sha"] == "1" * 40, "2" * 40 in [p["sha"] for p in x["parents"]]])
# a bit here and there, in signature and text; none of them right, none breaks the page
raw = base64.b64decode(b"".join(l.strip() for l in sig.split(b"\n ")[1:] if l.strip() and not l.strip().startswith((b"-", b"="))) + b"===") if sig else b""
def armour(b): t = base64.b64encode(b); return b"gpgsig -----BEGIN PGP SIGNATURE-----\n \n" + b"".join(b" " + t[i:i + 64] + b"\n" for i in range(0, len(t), 64)) + b" -----END PGP SIGNATURE-----\n"
odd = []
for n in range(60):
    b = bytearray(raw); k = random.randrange(4)
    if k == 0: i = random.randrange(len(b)); b[i] ^= 1 << random.randrange(8)
    elif k == 1: b = b[:random.randrange(len(b))]
    elif k == 2: i = random.randrange(min(20, len(b))); b[i] = random.choice((0, 1, 127, 128, 192, 223, 224, 254, 255))
    else: b = bytearray(random.randbytes(random.randrange(1, 300)))
    odd.append(made(c.replace(sig, armour(bytes(b)))))
is_("sixty odd ones arrive", True, there(*odd)); is_("the same without a change", (True, "drew"), (there(x := made(c.replace(sig, armour(raw)))), said(x))[1])
right = [i for i in odd if not no(i) and said(i) != (True, "drew")]; is_("none breaks anything", [], right); flips = [i for i in odd if said(i) == (True, "drew")]; is_("what still counts has only what isn't signed changed", True, len(flips) < 8)
is_("their page", {200}, {page(None, f"/drew/talk/commit/{i}")[0] for i in odd[:15]})

# hostile keys
b = lambda *l: bytes(l); kinds = [b(0x99, 0xff, 0xff), b(0x99, 0, 0), b(0xc6, 0xff, 0xff, 0xff, 0xff, 0xff), b(0xc6, 254) * 50, b(0x98, 5, 4, 0, 0, 0, 0), b(0x99, 0, 12, 4, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0), b(0x99, 0, 14, 4, 0, 0, 0, 0, 1, 0, 1, 0, 0, 1, 0, 0), b"\x98\x04\x03\0\0\0" * 3000, b"\0" * 9, random.randbytes(5000)]
pub = lambda x: "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\n" + base64.b64encode(x).decode() + "\n-----END PGP PUBLIC KEY BLOCK-----"; real = base64.b64decode("".join(l for l in armoured("gone").splitlines()[2:-1] if not l.startswith("=")))
for n in range(40): x = bytearray(real); x[random.randrange(len(x))] ^= 1 << random.randrange(8); kinds.append(bytes(x))
now_ = [r for r in rows() if r.endswith("|1")]; got = {add("kim", pub(x)) for x in kinds}; is_("hostile keys", True, got <= {200, 303}); is_("none is verified", now_, [r for r in rows() if r.endswith("|1")])
for text in ("", "x", "-----BEGIN PGP PUBLIC KEY BLOCK-----", armoured("gone")[:200], gpg("--armor", "--export-secret-keys", IDS["gone"]), "\n" * 50000, "-----BEGIN PGP PUBLIC KEY BLOCK-----\n" * 5000): is_(f"no key {text[:20]!r}", True, add("kim", text) in (200, 303, 400))
is_("no private key is kept", "0", db("SELECT count(*) FROM gpg_key_import WHERE instr(content, 'PRIVATE') > 0").strip()); db("DELETE FROM gpg_key WHERE owner_id = 7", True)

# past its time, revoked, taken away
is_("a key past its time", True, add("drew", armoured("old")) in (200, 303))
late = commit("gone"); there(late); is_("not there yet", False, said(late)[0]); is_("then it is", 303, add("drew", armoured("gone"), signed("gone", token("drew")))); is_("counts", (True, "drew"), said(late))
g1 = db(f"SELECT id FROM gpg_key WHERE key_id = '{IDS['gone'][-16:]}'").strip(); is_("taken away", True, page("drew", KEYS + "/delete?type=gpg", {"id": g1})[0] in (200, 303)); is_("counts no more", False, said(late)[0])
gpg("--import", text=open(f"{H}/openpgp-revocs.d/{IDS['gone']}.rev").read().replace(":-----BEGIN", "-----BEGIN")); add("drew", armoured("gone"), signed("drew", token("drew"))); is_("a revoked one doesn't count", False, said(late)[0])
if mode == "image":
    for n in ("ed", "kims"): run("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", n, "-f", f"{H}/{n}")
    spub = lambda n: open(f"{H}/{n}.pub").read().strip(); s1 = commit("ed"); there(s1); is_("an SSH key nobody has", False, said(s1)[0]); page("drew", KEYS, {"type": "ssh", "title": "ed", "content": spub("ed")}); is_("not verified", False, said(s1)[0])
    mark = run("ssh-keygen", "-l", "-f", f"{H}/ed.pub").split()[1]; word = re.search(r"\b[0-9a-f]{64}\b", page("drew", KEYS + "?verify_ssh=" + urllib.parse.quote(mark, safe=""))[1])[0]
    ssign = lambda n, text, ns="localhost": run("ssh-keygen", "-Y", "sign", "-n", ns, "-f", f"{H}/{n}", text=text); prove = lambda who, s: page(who, KEYS, {"type": "verify_ssh", "title": "none", "content": spub("ed"), "fingerprint": mark, "signature": s})[0]; ok = lambda: db("SELECT verified FROM public_key WHERE name = 'ed'").strip()
    for n, s in (("another key", ssign("kims", word)), ("other words", ssign("ed", word + "x")), ("for git", ssign("ed", word, "git")), ("for files", ssign("ed", word, "file")), ("nothing", ""), ("odd", "-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\n-----END SSH SIGNATURE-----")): prove("drew", s); is_(f"a proof: {n}", "0", ok())
    prove("robin", ssign("ed", word)); is_("by robin", "0", ok()); prove("drew", ssign("ed", word)); is_("the right one", "1", ok()); is_("now it counts", (True, "drew"), said(s1))
    sc = content(s1); ss = re.search(rb"gpgsig (?:.*\n)(?: .*\n?)*", sc.split(b"\n\n", 1)[0] + b"\n")[0]; plain_ = sc.replace(ss, b"").decode()
    for ns in ("file", "localhost", "Git"): i = made(sc.replace(ss, b"gpgsig " + ssign("ed", plain_, ns).strip().replace("\n", "\n ").encode() + b"\n")); there(i); is_(f"made for {ns}", True, no(i))
    i = made(sc.replace(b"by ed", b"by eD")); there(i); is_("another text", True, no(i))
    # right, but by somebody who has no part in the repository: said as with GPG
    page("kim", KEYS, {"type": "ssh", "title": "kims", "content": spub("kims")}); mark = run("ssh-keygen", "-l", "-f", f"{H}/kims.pub").split()[1]; word = re.search(r"\b[0-9a-f]{64}\b", page("kim", KEYS + "?verify_ssh=" + urllib.parse.quote(mark, safe=""))[1])[0]
    page("kim", KEYS, {"type": "verify_ssh", "title": "none", "content": spub("kims"), "fingerprint": mark, "signature": ssign("kims", word)}); k1 = commit("kims", who="kim"); there(k1); is_("kim's counts", (True, "kim"), said(k1))
    trust = lambda i: "Signed by untrusted user" in page("drew", "/drew/talk/commit/" + i)[1]; is_("but kim isn't trusted here, drew is", (True, False), (trust(k1), trust(s1)))

# a rule
is_("a rule", 201, api("all", "POST", REPO + "branch_protections", {"rule_name": "strict*", "enable_push": True, "require_signed_commits": True}))
def into(*c, n="strict"): r = subprocess.run(["git", "-C", W, "push", "-q", "-f", url("drew/talk", "drew"), f"{c[0]}:refs/heads/{n}"], capture_output=True, text=True, env=ENV, timeout=60); return r.returncode == 0
g("checkout", "-q", "-B", "s", "origin/main"); a1 = commit("drew"); a2 = commit(); a3 = commit("drew"); g("checkout", "-q", "-B", "s2", a1); f1 = commit("false"); g("checkout", "-q", "-B", "s3", a1); x1 = made(content(commit("drew")).replace(b"by drew", b"by dreW"))
is_("signed", True, into(a1)); is_("one between isn't", False, into(a3)); is_("not signed", False, into(a2)); is_("by a key nobody proved", False, into(f1)); is_("spoilt", False, into(x1)); is_("a new branch with one", False, into(a2, n="strict-new"))
is_("by the API", True, api("all", "POST", REPO + "contents/no.txt", {"content": b64("x"), "message": "m", "branch": "strict"}) in (403, 409, 422)); is_("by the editor", True, page("drew", "/drew/talk/_new/strict", {"tree_path": "no.txt", "content": "x", "commit_choice": "direct", "last_commit": a1})[0] in (200, 403, 404)); is_("as it was", a1, sh("git -C drew/talk.git rev-parse strict").strip())
subprocess.run(["gpgconf", "--homedir", H, "--kill", "all"], capture_output=True); done()
