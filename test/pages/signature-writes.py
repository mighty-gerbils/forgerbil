#!/usr/bin/env python3
"""signature-writes.py [-v]: writes.py for signatures: GPG and SSH keys made here by gpg and ssh-keygen are added, verified and removed by pages and API;
commits and tags signed with them, or wrongly, are pushed to both servers; what each says of them is compared, for each trust model, and what a
rule that wants signed commits lets through. After tools/ref-copy.sh and a fresh port."""
import html, importlib.util, os, re, subprocess, sys, time, urllib.parse
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
f = load("file-writes"); w, p, a, sent, get, rest, ask, D, R, N = f.w, f.p, f.a, f.sent, f.get, f.rest, f.ask, f.D, f.R, f.N
H = p.work.name + "/gpg"; W = p.work.name + "/signed"; os.mkdir(H, 0o700); ENV = dict(os.environ, GNUPGHOME=H, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0")
def run(*c, text=None, env=ENV, cwd=None, check=True): return subprocess.run(c, input=text, capture_output=True, text=True, env=env, cwd=cwd, check=check, timeout=60).stdout
gpg = lambda *c, text=None: run("gpg", "--batch", "--quiet", "--yes", "--pinentry-mode", "loopback", "--passphrase", "", *c, text=text)
IDS = {}
def key(name, uid, kind, usage="sign", sub=None, ends="never"):
    gpg("--quick-gen-key", uid, kind, usage, ends); l = [x.split(":") for x in gpg("--with-colons", "--list-keys", "=" + uid).splitlines()]; mark = next(x[9] for x in l if x[0] == "fpr")
    if sub: gpg("--quick-add-key", mark, sub, "sign", ends)
    IDS[name] = mark; return mark
key("rsa", "Drew <drew@example.test>", "rsa2048"); key("sub", "Drew (work) <DREW@example.test>", "ed25519", "cert", "ed25519"); key("p256", "Robin <robin@example.test>", "nistp256", ends="2y"); key("p384", "Robin Too <robin@example.test>", "nistp384")
key("away", "Away <away@elsewhere.test>", "ed25519"); key("stranger", "Stranger <stranger@elsewhere.test>", "ed25519")
for n in ("ed", "loose", "his"): run("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", n, "-f", f"{H}/{n}")
run("ssh-keygen", "-q", "-t", "ecdsa", "-b", "256", "-N", "", "-C", "ec", "-f", f"{H}/ec"); run("ssh-keygen", "-q", "-t", "rsa", "-b", "2048", "-N", "", "-C", "old", "-f", f"{H}/old")
pub = lambda n: open(f"{H}/{n}.pub").read().strip(); armoured = lambda *n: gpg("--armor", "--export", *(IDS[x] for x in n)); short = lambda n: IDS[n][-16:]
def signed(n, text): return gpg("--armor", "--detach-sign", "--local-user", IDS[n], text=text)
DONE = []; at = [1766300000]
def git(*c, who="drew", mail=None, text=None):
    at[0] += 60; e = dict(ENV, GIT_AUTHOR_DATE=f"{at[0]} +0100", GIT_COMMITTER_DATE=f"{at[0]} +0100")
    for k in ("AUTHOR", "COMMITTER"): e[f"GIT_{k}_NAME"] = who.title(); e[f"GIT_{k}_EMAIL"] = mail or who + "@example.test"
    return run("git", "-C", W, *c, env=e, text=text).strip()
def by(n): return ["-c", "gpg.format=ssh", "-c", f"user.signingKey={H}/{n}"] if os.path.exists(f"{H}/{n}") else ["-c", f"user.signingKey={IDS[n]}"]
def commit(name, n=None, **who):
    open(f"{W}/{name}.txt", "w").write(name + "\n"); git("add", "."); git(*(by(n) if n else []), "commit", "-q", "-m", f"{name}\n\nSigned with {n}.", *(["-S"] if n else []), **who); i = git("rev-parse", "HEAD"); DONE.append((name, i)); f.kept[w.REF, name] = f.kept[w.OURS, name] = i
def spoilt(name, how):                       # the last commit, changed after it was signed
    t = subprocess.run(["git", "-C", W, "cat-file", "commit", "HEAD"], capture_output=True, check=True, env=ENV).stdout; i = subprocess.run(["git", "-C", W, "hash-object", "-t", "commit", "-w", "--stdin"], input=how(t), capture_output=True, check=True, env=ENV).stdout.decode().strip()
    git("reset", "-q", "--hard", i); DONE.append((name, i)); f.kept[w.REF, name] = f.kept[w.OURS, name] = i
def make():
    run("git", "clone", "-q", p.remote(w.REF), W); git("checkout", "-q", "-B", "strict", "origin/main"); git("branch", "-q", "signed")
    commit("s-good", "rsa"); commit("s-ssh", "ed"); GOOD = git("rev-parse", "HEAD"); commit("s-bare"); BARE = git("rev-parse", "HEAD"); git("checkout", "-q", "-B", "strict-stranger", GOOD); commit("s-stranger", "stranger")
    git("checkout", "-q", "signed")
    commit("rsa", "rsa"); commit("sub", "sub"); commit("p256", "p256", who="robin"); commit("p384", "p384", who="robin"); commit("mine-as-robin", "rsa", who="robin"); commit("robins-as-mine", "p256"); commit("stranger", "stranger"); commit("away", "away")
    commit("nobody", "stranger", who="nobody", mail="nobody@elsewhere.test"); commit("ssh", "ed"); commit("ssh-loose", "loose"); commit("ssh-his", "his"); commit("ssh-ec", "ec"); commit("ssh-rsa", "old"); commit("bare"); commit("hidden", "rsa", mail="drew@noreply.localhost")
    commit("before", "rsa"); spoilt("spoilt", lambda t: t.replace(b"before", b"behind")); commit("before-ssh", "ed"); spoilt("spoilt-ssh", lambda t: t.replace(b"before-ssh", b"behind-ssh"))
    commit("odd", "rsa"); spoilt("cut", lambda t: re.sub(rb"(?s)gpgsig .*? -----END PGP SIGNATURE-----\n", b"gpgsig -----BEGIN PGP SIGNATURE-----\n \n iQ==\n -----END PGP SIGNATURE-----\n", t)); commit("last", "rsa")
    for n in ("rsa", "ed", "stranger", "p256"): git(*by(n), "tag", "-s", "-m", f"A tag by {n}\n\nwith words", "by-" + n)
    git("tag", "-a", "-m", "Only a tag", "by-none"); git("tag", "light")
    for n in ("by-rsa", "by-ed", "by-stranger", "by-none"): f.kept[w.REF, n] = f.kept[w.OURS, n] = git("rev-parse", "refs/tags/" + n)
def push(*what, who="drew"):
    def step(base):
        r = subprocess.run(["git", "-C", W, "push", "-q", p.remote(base, who), *what], capture_output=True, text=True, env=ENV, timeout=60); p.pause()(base)
        for _ in range(60 if "--tags" in what else 0):        # until its tags are known
            if f.r.ask(base, "SELECT count(*) FROM release WHERE lower_tag_name IN ('light', 'by-none', 'by-rsa', 'by-ed', 'by-p256', 'by-stranger')") == "6": break
            time.sleep(.2)
        return (0, None, None, f"push {r.returncode}")
    step.__doc__ = f"{who} pushes {what}"; return step
def a_token(base, who):
    import urllib.request
    return urllib.request.urlopen(urllib.request.Request(base + "/api/v1/user/gpg_key_token", headers={"Authorization": "token " + a.TOKENS["all" if who == D else "robin-all"]})).read().decode().strip()
def add(who, *names, by=None, spoil=lambda s: s, meant=None):
    def step(base): return sent(who, "/user/settings/keys", {"type": "gpg", "title": "none", "content": spoil(armoured(*names)), **({"signature": signed(by, a_token(base, who))} if by else {})}, meant=meant)(base)
    step.__doc__ = f"{who} adds {names} signed by {by}"; return step
def verify(who, name, by=None, meant=None):
    def step(base): return sent(who, "/user/settings/keys", {"type": "verify_gpg", "title": "none", "content": short(name), "key_id": short(name), "signature": signed(by or name, a_token(base, who))}, meant=meant)(base)
    step.__doc__ = f"{who} verifies {name} by {by}"; return step
def ssh(who, name, check=True):
    def step(base):
        x = sent(who, "/user/settings/keys", {"type": "ssh", "title": name, "content": pub(name)})(base)
        if not check: return x
        mark = run("ssh-keygen", "-l", "-f", f"{H}/{name}.pub").split()[1]; text = re.search(r"\b[0-9a-f]{64}\b", f.r.who_asks(base, who).open(base + "/user/settings/keys?verify_ssh=" + urllib.parse.quote(mark, safe="")).read().decode())
        if not text: return x                # it wasn't taken
        text = text[0]
        return sent(who, "/user/settings/keys", {"type": "verify_ssh", "title": "none", "content": pub(name), "fingerprint": mark, "signature": run("ssh-keygen", "-Y", "sign", "-n", "localhost", "-f", f"{H}/{name}", text=text)})(base)
    step.__doc__ = f"{who} adds the SSH key {name}, checked: {check}"; return step
def page(who, path):                         # all that a page says
    def step(base):
        x = w.compare.fetch(f.r.who_asks(base, who), base, f.fill(base, path)); t = [w.compare.pieces(x[1], x[2])] if x[0] == 200 else [[]]
        return (x[0], None, None, "\n".join(re.sub(r"git: \d+ KiB|^\d+$|\d\d:\d\d:\d\d|\b[0-9a-f]{64}\b", "…", re.sub(r'(datetime|title)="[^"]*\d\d:\d\d[^"]*"|value="[0-9a-f]{64}"', "", l)) for l in t[0]))
    step.__doc__ = f"{who} sees {path}"; return step
API = "repos/drew/talk/"; KEYS = "/user/settings/keys"
NAMES = "rsa sub p256 p384 mine-as-robin robins-as-mine stranger away nobody ssh ssh-loose ssh-his ssh-ec ssh-rsa bare hidden spoilt spoilt-ssh cut last".split()
def looks(who=N): return [page(who, "/drew/talk/commits/branch/signed"), page(who, "/drew/talk/tags"), *[page(who, "/drew/talk/commit/{%s}" % n) for n in NAMES]]
def trust(model): return sent(D, "/drew/talk/settings", {"action": "signing", "trust_model": model})
STEPS = [
  push("signed", "--tags"), *looks(),
  # keys
  add(D, "rsa"), add(D, "rsa"), add(R, "rsa"), add(R, "rsa", by="rsa"), add(D, "stranger", spoil=lambda s: "x"), add(D, "stranger", spoil=lambda s: ""), add(D, "sub"), add(R, "p256", "p384"), add(D, "away"), add(D, "away", by="stranger"), add(D, "away", by="away"), add(N, "p256"),
  ask(D, "GET", "user/gpg_keys"), ask(R, "GET", "users/drew/gpg_keys"), page(D, KEYS), page(R, KEYS), page(D, KEYS + "?verify_gpg=" + short("rsa")), page(N, "/drew.gpg"), page(N, "/kim.gpg"), *looks(),
  verify(D, "rsa", by="sub"), verify(D, "rsa"), verify(D, "sub"), page(D, KEYS), ssh(D, "ed"), ssh(D, "ec"), ssh(D, "old"), ssh(D, "loose", check=False), ssh(R, "his"), *looks(), *looks(D),
  # what the API says, and other pages
  *[ask(N, "GET", API + "git/commits/{%s}" % n) for n in NAMES], *[ask(N, "GET", API + "git/tags/{%s}" % n) for n in ("by-rsa", "by-ed", "by-stranger", "by-none")], ask(N, "GET", API + "branches/signed"), ask(N, "GET", API + "commits?sha=signed&limit=5"), page(N, "/drew/talk/releases"), page(N, "/drew/talk/src/branch/signed"), page(D, "/"),
  page(N, "/drew/talk/graph?branch=signed"), page(D, "/drew/talk/compare/main...signed"),
  # who is trusted
  trust("committer"), *looks(), trust("collaborator"), *looks(), trust("collaboratorcommitter"), *looks(), trust("default"),
  # a rule
  ask(D, "POST", API + "branch_protections", {"rule_name": "strict", "enable_push": True, "require_signed_commits": True}), push("refs/heads/strict~2:refs/heads/strict"), push("refs/heads/strict~1:refs/heads/strict"), push("refs/heads/strict:refs/heads/strict"), push("refs/heads/strict-stranger:refs/heads/strict"), page(N, "/drew/talk/commits/branch/strict"),
  # keys taken away
  *[sent(D, KEYS + "/delete?type=gpg", {"id": lambda base, n=n: f.r.ask(base, f"SELECT id FROM gpg_key WHERE key_id = '{short(n)}'")}) for n in ("sub", "sub")], ask(D, "GET", "user/gpg_keys"), *looks(), page(N, "/drew.gpg"),
]
def before(): make(); [f.kept.setdefault((b, "x"), "") for b in (w.REF, w.OURS)]
w.IGNORED = (*w.IGNORED, "added_unix")
w.MEANT = lambda who, method, path, fields, ref, ours: "invalid argument: no armored data found" in ref[3] and ref[:3] == ours[:3] and "this is no public key" in ours[3]
if __name__ == "__main__":
    fill = f.fill; f.fill = lambda base, s: s(base) if callable(s) else re.sub(r"\{([\w-]+)\}", lambda m: str(f.kept.get((base, m[1]), "nothing")), s) if isinstance(s, str) else s
    try: sys.exit(w.main(STEPS, p.TABLES + ["gpg_key", "gpg_key_import", "public_key"], ["/drew/talk/commits/branch/signed", "/drew/talk/tags"], before))
    finally: subprocess.run(["gpgconf", "--homedir", H, "--kill", "all"], capture_output=True)
