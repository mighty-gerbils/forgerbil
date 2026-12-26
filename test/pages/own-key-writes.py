#!/usr/bin/env python3
"""own-key-writes.py [-v]: writes.py for what the server itself signs: files changed by pages and API, merges in every style, wikis, new repositories, for each trust
model and with a rule that wants signed commits; what both servers then say of each commit, and what git finds in it. After tools/ref-copy.sh and a fresh port, both with
FORGERBIL_INI=test/pages/own-key.ini (gpg; the key is made here) or test/pages/own-key-ssh.ini (the key of Forgejo's own SSH server)."""
import json, os, re, subprocess, sys, importlib.util
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
e = load("editor-writes"); f, w, p, sent, get, rest, ask, edit, D, R, N = e.f, e.w, e.p, e.sent, e.get, e.rest, e.ask, e.edit, e.D, e.R, e.N; a = f.a
SSH = "FORMAT = ssh" in open(os.environ.get("FORGERBIL_INI") or "test/pages/own-key.ini").read()
HOST = {w.REF: "forgerbil-ref-copy", w.OURS: "forgerbil-dev"}; H = p.work.name + "/gpg"; os.mkdir(H, 0o700); ENV = dict(os.environ, GNUPGHOME=H); API = "repos/drew/talk/"
b4 = p.before
def before():                                # one key for both servers, put where Forgejo looks for it
    b4()
    if SSH: return
    run = lambda *c, **k: subprocess.run(c, check=True, capture_output=True, env=ENV, timeout=120, **k).stdout
    run("gpg", "--batch", "--quiet", "--passphrase", "", "--quick-gen-key", "The Forge <forge@example.test>", "ed25519", "sign", "never"); secret = run("gpg", "--batch", "--export-secret-keys")
    for h in HOST.values(): run("podman", "exec", "-i", h, "sh", "-c", "umask 077; mkdir -p /var/lib/gitea/data/home/.gnupg && GNUPGHOME=/var/lib/gitea/data/home/.gnupg gpg --batch --quiet --import", input=secret)
def raw(base, repo, *c): return subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", f"{w.SCRATCH}/{w.FOLDER[base]}/git/repositories/{repo}.git", *c], capture_output=True, text=True).stdout
def told(base, path):
    import urllib.error, urllib.request
    try: return json.loads(urllib.request.urlopen(urllib.request.Request(f"{base}/api/v1/{path}", headers={"Authorization": "token " + a.TOKENS["all" if "robin/" not in path else "robin-all"]}), timeout=60).read())
    except urllib.error.HTTPError: return {}
def said(repo="drew/talk", branch="main", n=6, api=True):   # who made each commit, how it is signed, and what the API says of that
    def step(base):
        out = []
        for i in raw(base, repo, "rev-list", f"-{n}", "--topo-order", f"refs/heads/{branch}").split():
            t = raw(base, repo, "cat-file", "commit", i); head, _, words = t.partition("\n\n"); signed = "ssh" if "BEGIN SSH SIG" in head else "gpg" if "BEGIN PGP SIG" in head else "bare"
            v = told(base, f"repos/{repo}/git/commits/{i}").get("commit", {}).get("verification") or {} if api else {}
            out.append(" ".join([signed, *(re.sub(r" \d+ [+-]\d+$", "", l) for l in head.split("\n") if re.match("(author|committer) ", l)), repr(words), str(v.get("verified")), str(v.get("reason")), str(v.get("signer"))]))
        return (0, None, None, "\n".join(out))
    step.__doc__ = f"what is said of {repo} {branch}"; return step
def page(who, path):                         # all that a page says. Ten digits may be a commit that has no letter in its name, so they stay
    def step(base):
        x = w.compare.fetch(f.r.who_asks(base, who), base, f.fill(base, path)); t = w.compare.pieces(x[1], x[2]) if x[0] == 200 else []
        return (x[0], None, None, "\n".join(re.sub(r"git: \d+ KiB|^(?!\d{10}$)\d+$|\d\d:\d\d:\d\d|\b[0-9a-f]{64}\b", "…", re.sub(r'data-test-name="repo-size"[^>]*|^(?!\d{10}$)[\d.]+$|^(?:Ki)?B$|(data-(?:previewable|line-wrap)-extensions)="[^"]*"|(datetime|title)="[^"]*\d\d:\d\d[^"]*"|value="[0-9a-f]{64}"', "", l)) for l in t))
    step.__doc__ = f"{who} sees {path}"; return step
def text(who, path):                         # an address that answers with a text
    def step(base):
        import urllib.error
        try: x = f.r.who_asks(base, who).open(base + path, timeout=60)
        except urllib.error.HTTPError as err: x = err
        t = x.read().decode(); return (x.status, x.headers.get("Content-Type"), None, t if x.status == 200 else "")
    step.__doc__ = f"{who} reads {path}"; return step
def trust(model): return sent(D, "/drew/talk/settings", {"action": "signing", "trust_model": model})
def pull(branch, n, *files, who=D):          # a branch with files made by the server, or pushed when the name begins with "bare"
    steps = [ask(D, "POST", API + "branches", {"new_branch_name": branch, "old_branch_name": "main"})]
    steps += [p.pushing(f"{x} on {branch}", ("on", branch, "o/" + branch), ("write", x + ".txt", x + "\n", x), ("push", branch)) if x.startswith("bare") else put(x + ".txt", branch=branch) for x in files]
    return [*steps, ask(who, "POST", API + "pulls", {"head": branch, "base": "main", "title": branch.title()}), p.pause()]
import base64; b64 = lambda s: base64.b64encode(s.encode()).decode()
def put(path, who=D, branch="main", repo="drew/talk", **k): return ask(who, "POST", f"repos/{repo}/contents/{path}", {"content": b64(path + "\n"), "message": "Add " + path, "branch": branch, **k})
def merge(n, do, who=D, **k): return ask(who, "POST", f"{API}pulls/{n}/merge", {"do": do, **k})
def wiki(path, title, content, who=D): return sent(who, "/drew/talk/wiki" + path, {"title": title, "content": content, "message": ""})
box = lambda n, who=D: page(who, f"/drew/talk/pulls/{n}")
KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ" + "a" * 41 + "b"
def with_key(base):                          # drew gets a key of either kind: as a row, for no more than its being there counts
    q = f"INSERT INTO public_key (owner_id, name, fingerprint, content, mode, type, created_unix, updated_unix, verified) VALUES (1, 'made', 'SHA256:made', '{KEY}', 2, 1, 1766300000, 1766300000, FALSE)"
    subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", q], check=True, capture_output=True); return (0, None, None, "")
told_as = w.LABEL                            # no two signatures are the same, and what was signed has its time in it
w.LABEL = lambda folder, text: told_as(folder, re.sub(r"-----BEGIN (SSH|PGP) SIGNATURE-----.*?-----END \1 SIGNATURE-----", r"(signed \1)", re.sub(r"> \d{10} \+0000", "> NOW", text)))
def PAGE(path, lines, ours): return [re.sub(r"data-test-name=\"repo-size\"[^>]*|^[\d.]{1,5}$|^(?:Ki)?B$", "…", l) for l in lines]   # Forgejo counts a branch's commits now and then only
w.PAGE = PAGE
STEPS = [
  *[text(N, "/api/v1/" + x) for x in ("signing-key.gpg", "signing-key.ssh", API + "signing-key.gpg")], page(D, "/drew/talk/settings"), page(D, "/drew/talk/_new/main/"),
  # files
  edit("_new", "one.txt", "1\n"), rest, put("two.txt"), said(), with_key, page(D, "/drew/talk/_new/main/"), edit("_new", "three.txt", "3\n"), rest, put("four.txt"), put("five.txt", author={"name": "Kim", "email": "kim@example.test"}, committer={"name": "Robin", "email": "robin@example.test"}), put("six.txt", signoff=True), said(),
  edit("_edit", "three.txt", "3 again\n"), rest, sent(D, "/drew/talk/_delete/main/four.txt", e.form("four.txt")), rest, put("other.txt", new_branch="other"), said(), said(branch="other"), page(N, "/drew/talk/commits/branch/main"), page(D, "/drew/talk"), page(D, "/drew/talk/branches"),
  # merging, in each style
  *pull("alpha", 35, "a1", "a2"), box(35), box(35, R), merge(35, "merge"), rest, said(n=8), *pull("beta", 36, "b1", "b2"), put("aside.txt"), p.pause(), merge(36, "rebase"), rest, said(n=8), *pull("gamma", 37, "c1"), put("aside2.txt"), p.pause(), merge(37, "rebase-merge"), rest, said(n=8),
  *pull("delta", 38, "d1", "d2"), merge(38, "squash"), rest, said(n=8), *pull("bare", 39, "bare1"), box(39), merge(39, "squash"), rest, said(), *pull("bareness", 40, "bare2", "e1"), box(40), put("aside3.txt"), rest, ask(D, "POST", API + "pulls/40/update?style=merge"), rest, p.pause(), said(branch="bareness"), merge(40, "merge"), rest, said(), page(D, "/drew/talk/pulls/35"), page(D, "/drew/talk/pulls/38"),
  # who is trusted
  *[x for i, m in enumerate(("collaborator", "committer", "collaboratorcommitter")) for x in (trust(m), get(D, "/drew/talk/settings"), put(f"by-{m}.txt"), edit("_new", f"on-{m}.txt", "x\n"), rest, *pull("t" + m[-9:] + str(i), 41 + i, f"t{i}"), box(41 + i), merge(41 + i, ("merge", "squash", "rebase-merge")[i]), rest, said(n=8), page(N, "/drew/talk/commits/branch/main"))], trust("default"), get(D, "/drew/talk/settings"), said(n=20),
  # a rule that wants signed commits
  put("seven.txt"), ask(D, "POST", API + "branch_protections", {"rule_name": "main", "enable_push": True, "require_signed_commits": True}), put("eight.txt"), edit("_new", "nine.txt", "9\n"), rest, page(D, "/drew/talk/_new/main/"), page(D, "/drew/talk/_edit/main/two.txt"), *pull("strict", 44, "s1"), box(44), merge(44, "merge"), rest, *pull("lax", 45, "bare3"), box(45), merge(45, "merge"), merge(45, "squash"), rest, said(n=8),
  # wikis and new repositories
  wiki("?action=new", "Signed", "Words"), wiki("/Signed?action=edit", "Signed", "More words"), wiki("/Signed?action=delete", "", ""), said("drew/talk.wiki", api=False), wiki("?action=new", "His", "Words", who=R),
  ask(D, "POST", "user/repos", {"name": "begun", "auto_init": True, "readme": "Default"}), said("drew/begun"), ask(R, "POST", "user/repos", {"name": "his", "auto_init": True, "readme": "Default", "trust_model": "committer"}), said("robin/his"), page(N, "/drew/begun"), sent(D, "/drew/begun/wiki?action=new", {"title": "Home", "content": "x", "message": ""}), said("drew/begun.wiki", api=False),
  ask(D, "PATCH", "repos/drew/begun", {"template": True}), ask(D, "POST", "repos/drew/begun/generate", {"owner": "drew", "name": "after", "git_content": True}), rest, said("drew/after"), put("x.txt", repo="robin/his", who=R), said("robin/his"), page(N, "/robin/his/commits/branch/main"),
]
if __name__ == "__main__":
    try: sys.exit(w.main(STEPS, p.TABLES, ["/drew/talk/commits/branch/main", "/drew/talk", "/drew/talk/branches"], before))
    finally: subprocess.run(["gpgconf", "--homedir", H, "--kill", "all"], capture_output=True)
