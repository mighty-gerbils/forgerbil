#!/usr/bin/env python3
"""own-key-refusals.py [image]: the server's own key signs only what the server makes and app.ini's rules allow: names borrowed from it, its signature on
other words, its public key as somebody's own, a key that isn't there, rules that aren't met; its private part is told to nobody. On the image only (gpg).
Alone: it starts the port (3018)."""
import base64, os, re, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
tmp = tempfile.TemporaryDirectory(); H = tmp.name + "/gpg"; W = tmp.name + "/w"; os.mkdir(H, 0o700); REPO = "repos/drew/talk/"; KEYS = "/user/settings/keys"
ENV = dict(os.environ, GNUPGHOME=H, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0", GIT_AUTHOR_NAME="The Forge", GIT_AUTHOR_EMAIL="forge@example.test", GIT_COMMITTER_NAME="The Forge", GIT_COMMITTER_EMAIL="forge@example.test")
def run(*c, data=None): return subprocess.run(c, input=data, capture_output=True, env=ENV, check=True, timeout=60).stdout
def key(): run("gpg", "--batch", "--quiet", "--passphrase", "", "--quick-gen-key", "--yes", "The Forge <forge@example.test>", "ed25519", "sign", "never"); return [x.split(":")[9] for x in run("gpg", "--with-colons", "--list-keys").decode().splitlines() if x.startswith("fpr")]
OWN = key()[0]; OTHER = next(k for k in key() if k != OWN); SECRET = run("gpg", "--batch", "--export-secret-keys", OWN); PUBLIC = run("gpg", "--armor", "--export", OWN).decode()
INI = "[repository.signing]\nSIGNING_KEY = " + "%s\nSIGNING_NAME = The Forge\nSIGNING_EMAIL = forge@example.test\nINITIAL_COMMIT = always\nCRUD_ACTIONS = %s\nWIKI = always\nMERGES = always\n"
def begin(name, rules):                      # the key is there before it is first asked for
    start(INI % (name, rules)); subprocess.run(["podman", "exec", "-i", "forgerbil-dev", "sh", "-c", "umask 077; mkdir -p /var/lib/gitea/data/home/.gnupg && GNUPGHOME=/var/lib/gitea/data/home/.gnupg gpg --batch --quiet --import"], input=SECRET, check=True, capture_output=True)
n = [0]
def change(who="all", repo=REPO):            # a file made by the API => the commit's id
    n[0] += 1; r = api(who, "POST", f"{repo}contents/own-{n[0]}.txt", {"content": base64.b64encode(b"x").decode(), "message": "By the server", "branch": "main"}, False); return json.loads(r[1])["commit"]["sha"] if r[0] == 201 else r
def said(i): v = json.loads(api("all", "GET", f"{REPO}git/commits/{i}", None, False)[1])["commit"]["verification"]; return v["verified"], (v.get("signer") or {}).get("email")
raw = lambda i: sh(f"git -c safe.directory='*' -C drew/talk.git cat-file commit {i}")
def git(*c, data=None): return run("git", "-C", W, *c, data=data).decode().strip()
def pushed(i, branch): git("push", "-q", url("drew/talk", "drew"), f"{i}:refs/heads/{branch}"); return said(i)

begin(OWN, "always"); good = change(); is_("the server's own commit", (True, "forge@example.test"), said(good)); is_("is signed", True, "BEGIN PGP SIGNATURE" in raw(good))
seen = api(None, "GET", "signing-key.gpg", None, False); is_("its key is told", True, "BEGIN PGP PUBLIC KEY BLOCK" in seen[1]); is_("never the private part", False, "PRIVATE" in seen[1])
run("git", "clone", "-q", url("drew/talk", "drew"), W)
git("commit", "-q", "--allow-empty", "-m", "Under its name"); is_("its name alone proves nothing", False, pushed(git("rev-parse", "HEAD"), "name")[0])
git("-c", "user.signingKey=" + OTHER, "commit", "-q", "--allow-empty", "-S", "-m", "By another key of that name"); is_("nor does another key with its name", False, pushed(git("rev-parse", "HEAD"), "other")[0])
b = run("git", "-C", W, "cat-file", "commit", good); forged = git("hash-object", "-t", "commit", "-w", "--stdin", data=b.replace(b"By the server", b"By a stranger")); is_("its signature on other words", False, pushed(forged, "words")[0])
is_("the right one still is right", (True, "forge@example.test"), said(good))
# its public key as one's own
page("robin", KEYS, {"type": "gpg", "title": "mine", "content": PUBLIC}); is_("robin's key isn't proved", "0", db("SELECT count(*) FROM gpg_key WHERE verified = 1 AND owner_id = 2")); is_("the server's commits stay the server's", "forge@example.test", said(good)[1])
sig = "\n".join(l[1:] if l.startswith(" ") else l[7:] for l in re.search(r"gpgsig (?:.|\n)*?-----END PGP SIGNATURE-----", raw(good))[0].split("\n")); page("robin", KEYS, {"type": "verify_gpg", "title": "none", "content": OWN[-16:], "key_id": OWN[-16:], "signature": sig}); is_("nor by a signature of the server's", "0", db("SELECT count(*) FROM gpg_key WHERE verified = 1 AND owner_id = 2"))
# who may not write gets nothing signed
is_("a stranger's change", True, change("kim-all")[0] in (403, 404)); is_("and nobody's", True, change(None)[0] in (401, 403, 404))
# rules that aren't met, keys that aren't there
begin(OWN, "twofa"); i = change(); is_("without a second factor", False, said(i)[0]); is_("it isn't signed", False, "gpgsig" in raw(i)); begin(OWN, "pubkey, twofa"); is_("two rules, one met at most", False, said(change())[0]); begin(OWN, "never"); is_("never", False, said(change())[0]); begin(OWN, "alway"); is_("a rule nobody knows", False, said(change())[0])
for name in ("nobody@example.test", "--export-secret-keys", "-a", "none"): begin(name, "always"); i = change(); is_(f"the key {name}: the change is made", 40, len(i)); is_(f"the key {name}: unsigned", False, "gpgsig" in raw(i)); is_(f"the key {name}: no key is told", False, "PRIVATE" in api(None, "GET", "signing-key.gpg", None, False)[1])
is_("nothing of it in the log", False, "PRIVATE KEY" in subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True).stdout)
done()
