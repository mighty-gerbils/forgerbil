#!/usr/bin/env python3
"""flag-writes.py [-v] [-s: git over SSH]: writes.py for marks on repositories, for hooks that git runs at a push (written by pages and API, then run by real pushes) and
for passwords kept in older ways. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/flags.ini."""
import importlib.util, os, re, subprocess, sys, urllib.error
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
m = load("settings-writes"); p = load("pull-writes"); w, D, R, N, api, sent = m.w, m.D, m.R, m.N, m.api, m.sent
def sent(who, path, fields):                 # where it leads: whole or from the root on is the same; what a page that leads on holds isn't seen by anybody
    return leads(m.sent(who, path, fields))
def get(who, path): return leads(w.post(who, path, None, method="GET"))
class Openers(dict):
    def __missing__(self, k): return w.signed(*k) if k[1] else w.visitor()
def leads(step):
    if isinstance(step, tuple): plain = step; step = lambda base: w.answers(base, Openers(), [plain])[0]; step.__doc__ = f"{plain[0]} {plain[3] and 'sends' or 'gets'} {plain[2]} {str(plain[3])[:80]}"
    def one(base): s, k, to, b = step(base); return (s, None, (to or "").removeprefix(base), b if b and "flash" in b else None) if s == 303 else (s, k, to, b)
    one.__doc__ = step.__doc__; return one
def sql(q, words):
    def step(base): r = subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", q], capture_output=True, text=True); return (0, None, None, r.stdout + r.stderr)
    step.__doc__ = words; return step
def sh(script, words):
    def step(base): r = subprocess.run(["podman", "unshare", "sh", "-c", f"cd {w.SCRATCH}/{w.FOLDER[base]}/git/repositories && {script}"], capture_output=True, text=True); return (0, None, None, r.stdout + r.stderr)
    step.__doc__ = words; return step
def push(words, *does, who="drew", repo="drew/talk"):   # with all that the server says
    def step(base):
        folder = f"{p.work.name}/{w.FOLDER[base]}"; out = ""
        if not os.path.exists(folder): os.makedirs(folder); p.git(base, "init", "-q", "-b", "main")
        for d in does:
            if d[0] == "on": p.git(base, "fetch", "-q", p.remote(base, repo=repo), "+refs/heads/*:refs/remotes/o/*"); p.git(base, "checkout", "-q", "-B", d[1], d[2])
            elif d[0] == "write": open(f"{folder}/{d[1]}", "w").write(d[2]); p.git(base, "add", "."); p.git(base, "commit", "-q", "-m", d[3], who=who)
            else:
                r = p.git(base, "push", "-q", p.remote(base, who, repo), *d[1:], check=False)
                out += f"push {r.returncode}\n" + "".join(l.rstrip() + "\n" for l in r.stderr.splitlines() if re.match(r"remote: (own|GITEA|[0-9a-f]{40} )| ! ", l))
        p.pause()(base); return (0, None, None, re.sub(r"http://\S+?:\d+/", "HOST/", out))
    step.__doc__ = "git: " + words; return step
F = "/repos/drew/talk/flags"; G = "/repos/drew/talk/hooks/git"; P = "/drew/talk/flags"; S = "/drew/talk/settings/hooks/git"
said = lambda what, code=0: f"#!/bin/sh\necho own {what} \"$@\"\nenv | grep '^GITEA_\\(REPO\\|PUSHER\\)' | grep -v 'EMAIL\\|IS_WIKI' | sort\ncat\nexit {code}\n"
def signs(who, words):                       # signing in with the page, as somebody who comes by
    def step(base):
        try: return (0, None, None, f"{w.signed(base, who).open(base + '/user/settings', timeout=30).status}")
        except urllib.error.HTTPError as e: return (0, None, None, f"not in: {e.code}")
    step.__doc__ = words; return step
S32 = "0123456789abcdef0123456789abcdef"; OLD = (("argon2$2$65536$8$50", S32, "9d6a8ee791726a3cd0a0e2a9ded64fef981dea7ce782efe24f4dcc325ebb82c1f6ad3bd192b80dc9b484945feebef1e80c05"), ("argon2", "AbCdEfGhIj", "a4499d81cca1e5e1998b84c64fd042b9d2fdd1c3f3153bc9397ac50ac27253571903e7ff89013d9edd6f5f1dff02ec45092d"),
  ("scrypt", S32, "7a54439187982c979eacf16eceeee398ba12174b639f7f705fe84212c772452e2f3e489d08efa9c761a38d5e9cab395dd19a"), ("bcrypt", S32, "$2a$10$4Wt7Kya.s7v41f87OdyaIeCR8T8.qFpo5kpu.qwgTCqStnQnFt582"), ("", "AbCdEfGhIj", "8bceefb52ae5e74adfd4b8e7a4aa33d82f13b4d983e662ab9f6d8590968f0831887c2f72751592f31bad12971cddd220d7a6"),
  ("argon2$2$65536$8$50", S32, "9d6a8ee791726a3cd0a0e2a9ded64fef981dea7ce782efe24f4dcc325ebb82c1f6ad3bd192b80dc9b484945feebef1e80c06"))
old = lambda a, salt, h: [sql(f"UPDATE \"user\" SET passwd_hash_algo = '{a}', salt = '{salt}', passwd = '{h}' WHERE lower_name = 'kim'", f"kim's password kept as {a or 'the oldest'}"), signs("kim", "kim signs in"),
  sql("SELECT passwd_hash_algo, length(salt), length(passwd) FROM \"user\" WHERE lower_name = 'kim'", "how it is kept now")]
STEPS = [
  api(D, "GET", F), api(R, "GET", F), api(N, "GET", F), api(D, "PUT", F, {"flags": ["one", "odd"]}), api(D, "GET", F), api(D, "GET", F + "/one"), api(D, "GET", F + "/two"), api(D, "PUT", F + "/two%20%3Cb%3E"), api(D, "PUT", F + "/one"), api(R, "PUT", F + "/mine"),
  api(D, "DELETE", F + "/one"), api(D, "DELETE", F + "/one"), api(D, "GET", F), get(D, P), get(R, P), get(N, P), get(D, "/drew/talk"), get(R, "/drew/talk"),
  sent(D, P, {"flags": "watched"}), get(D, P), sent(D, P, {}), get(D, P), sent(R, P, {"flags": "one"}), sent(N, P, {"flags": "one"}), api(D, "GET", F), api(D, "PUT", F, {"flags": ["one"]}), api(D, "DELETE", F), api(D, "GET", F),
  sql("UPDATE repository SET is_archived = TRUE WHERE id = 5", "archived"), sent(D, P, {"flags": "one"}), get(D, "/drew/talk"), sql("UPDATE repository SET is_archived = FALSE WHERE id = 5", "not any more"),
  # hooks that git runs
  api(D, "GET", G), api(R, "GET", G), api(N, "GET", G), api(D, "GET", G + "/update"), api(D, "GET", G + "/post-update"), get(D, S), get(D, S + "/update"), get(D, S + "/nothing"), get(R, S), get(R, S + "/update"), get(N, S), get(D, "/drew/talk/settings"),
  api(D, "PATCH", G + "/update", {"content": said("update").replace("cat\n", "")}), api(D, "PATCH", G + "/post-receive", {"content": said("post") + "\n"}), api(D, "GET", G), get(D, S), get(D, S + "/update"), sent(D, S + "/pre-receive", {"content": said("pre")}), sent(R, S + "/pre-receive", {"content": said("robin")}),
  api(R, "PATCH", G + "/update", {"content": "x"}), api(D, "PATCH", G + "/nothing", {"content": "x"}), api(D, "GET", G + "/pre-receive"), sh("cd drew/talk.git/hooks && ls -d *.d/* && cat */*", "what lies there"),
  push("with three hooks", ("on", "hooked", "o/main"), ("write", "a.txt", "a\n", "One"), ("push", "hooked", "hooked:other")), push("by robin", ("on", "robins", "o/main"), ("write", "r.txt", "a\n", "Robin"), ("push", "robins"), who="robin"),
  api(D, "PATCH", G + "/update", {"content": "#!/bin/sh\n[ \"$1\" != refs/heads/no ] || { echo own no; exit 3; }\n"}), push("one refused", ("on", "yes", "o/main"), ("write", "b.txt", "b\n", "Two"), ("push", "yes", "yes:no")),
  sent(D, S + "/pre-receive", {"content": "#!/bin/sh\necho own not today\nexit 1\n"}), push("all refused", ("push", "yes:never")), sh("printf '#!/bin/sh\\necho own second\\n' > drew/talk.git/hooks/pre-receive.d/another; chmod 755 drew/talk.git/hooks/pre-receive.d/another; printf 'echo own never\\n' > drew/talk.git/hooks/pre-receive.d/not", "two more in the folder"),
  api(D, "DELETE", G + "/pre-receive"), push("the second runs", ("push", "yes:late")), api(D, "DELETE", G + "/pre-receive"), sent(D, S + "/update", {"content": "  \n"}), api(D, "GET", G), push("for a pull request", ("on", "topic", "o/main"), ("write", "t.txt", "t\n", "Topic"), ("push", "HEAD:refs/for/main/topic")),
  # a template's
  sql("UPDATE repository SET is_template = TRUE WHERE id = 5", "a template"), api(R, "POST", "/repos/drew/talk/generate", {"owner": "robin", "name": "hooked", "git_hooks": True}), sh("cd robin/hooked.git/hooks && ls -d *.d/* && cat */*", "its hooks"),
  # trusted with it
  api(D, "PATCH", "/admin/users/robin", {"login_name": "robin", "source_id": 0, "allow_git_hook": True}), get(D, "/admin/users/2/edit"), api(R, "GET", "/repos/robin/hooked/hooks/git"), get(R, "/robin/hooked/settings/hooks/git"), api(R, "GET", G), api(R, "DELETE", "/repos/robin/hooked/hooks/git/post-receive"),
  # passwords
  *[s for o in OLD for s in old(*o)],
]
# meant: Forgejo leads back with the whole address, and shows a repository made of a template as it was before all of it was there
w.MEANT = lambda who, method, path, fields, ref, ours: (*ref[:2], re.sub(r"^http://localhost:301\d", "", ref[2] or ""), *ref[3:]) == (*ours[:2], ours[2] or "", *ours[3:]) or ("/generate" in who and ref[0] == ours[0] == 201) or ("robin gets /drew/talk/flags" in who and (ref[0], ours[0]) == (403, 404))
if __name__ == "__main__": sys.exit(w.main(STEPS, ["forgejo_repo_flag", "repository", "branch", "pull_request", "issue", "action"], [P, S, "/drew/talk"]))
