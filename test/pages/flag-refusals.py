#!/usr/bin/env python3
"""flag-refusals.py [modules | image]: marks on repositories and hooks that git runs at a push: who may not, what is off unless app.ini says so, what a hook must
not learn, and pushes this server refuses. Alone: it starts the port (3018)."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
HOOK = "#!/bin/sh\necho own ran\nenv > ran-env\n"; G = "repos/drew/talk/hooks/git"; F = "repos/drew/talk/flags"; S = "/drew/talk/settings/hooks/git"
def again():                                 # on the same data
    subprocess.run(["podman", "restart", "-t", "3", "forgerbil-dev"], check=True, capture_output=True)
    for _ in range(150):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); return
        except OSError: time.sleep(.2)
hooks = lambda: sh("ls -R drew/talk.git/hooks 2>/dev/null; cat drew/talk.git/hooks/*/* 2>/dev/null")
def push(who, ref, repo="drew/talk"): return subprocess.run(["git", "-C", work.name + "/talk", "push", url(repo, who), "HEAD:" + ref], capture_output=True, text=True, env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0"))
ON = "[repository]\nENABLE_FLAGS = true\nSETTABLE_FLAGS = one\n[security]\nDISABLE_GIT_HOOKS = false\n"
start(); st = State("repository forgejo_repo_flag user"); was = hooks()
is_("off: an administrator writes no hook", {403}, {api("all", m, G + p, b) for m, p, b in (("GET", "", None), ("GET", "/update", None), ("PATCH", "/update", {"content": HOOK}), ("DELETE", "/update", None))})
is_("nor by the pages", {404}, {page("drew", S)[0], page("drew", S + "/update")[0], page("drew", S + "/update", {"content": HOOK})[0]}); is_("no link to it", False, "/hooks/git" in page("drew", "/drew/talk/settings")[1])
is_("off: no flags", {404}, {api("all", m, F + p, b) for m, p, b in (("GET", "", None), ("PUT", "", {"flags": ["x"]}), ("DELETE", "", None), ("PUT", "/x", None))}); is_("nor by the pages", {404}, {page("drew", "/drew/talk/flags")[0], page("drew", "/drew/talk/flags", {"flags": "one"})[0]})
is_("nothing was written", was, hooks()); st.unchanged("switched off")
start(ON); st = State("repository forgejo_repo_flag user")
for t in (None, "robin-all", "read-repo", "misc", "one-repo", "public-write"):
    is_(f"{t} writes no hook", True, {api(t, m, G + p, b) for m, p, b in (("PATCH", "/update", {"content": HOOK}), ("DELETE", "/update", None))} <= {401, 403, 404}); is_(f"{t} sets no flag", True, {api(t, m, F + p, b) for m, p, b in (("PUT", "", {"flags": ["x"]}), ("DELETE", "", None), ("PUT", "/x", None), ("DELETE", "/x", None))} <= {401, 403, 404})
for who in (None, "robin", "kim"): is_(f"{who} by the pages", True, {page(who, S + "/update", {"content": HOOK})[0], page(who, "/drew/talk/flags", {"flags": "one"})[0], page(who, S)[0], page(who, "/drew/talk/flags")[0]} <= {303, 404, 403})
is_("not from another site", {403}, {page("drew", S + "/update", {"content": HOOK}, **other_site)[0], page("drew", "/drew/talk/flags", {"flags": "one"}, **other_site)[0]})
for n in ("..%2F..%2Fconfig", "post-update", "proc-receive", "reference-transaction", "%2e%2e", "update.d", "UPDATE", ".new-update", "update%00"): is_(f"no hook {n}", True, api("all", "PATCH", f"{G}/{n}", {"content": HOOK}) in (400, 404) and page("drew", f"{S}/{n}", {"content": HOOK})[0] in (400, 404))
is_("a mark that isn't offered", 303, page("drew", "/drew/talk/flags", {"flags": "other"})[0]); is_("too long a one", {422}, {api("all", "PUT", F + "/" + "x" * 256), api("all", "PUT", F, {"flags": ["ok", "x" * 256]}), api("all", "PUT", F, {"flags": [""]}), api("all", "PUT", F, {"flags": "x"}), api("all", "PATCH", G + "/update", {"content": 5})})
is_("nothing was written", was, hooks()); st.unchanged("who may not")
# what a hook learns, and when it runs
for n in ("pre-receive", "update", "post-receive"): is_("a hook", 200, api("all", "PATCH", f"{G}/{n}", {"content": HOOK.replace("ran", "ran-" + n)}))
git("clone", "-q", url("drew/talk", "drew"), "talk"); git("-C", "talk", "commit", "-q", "--allow-empty", "-m", "x"); r = push("drew", "refs/heads/new"); is_("all three run", [0, 3], [r.returncode, r.stderr.count("own ran-")])
told = sh("cat drew/talk.git/ran-*"); is_("no secret is told", "", "".join(l for l in told.splitlines() if "FORGERBIL_PUSH" in l or "FORGERBIL_ADDRESS" in l)); is_("who pushed is", 3, told.count("GITEA_PUSHER_NAME=drew")); sh("rm drew/talk.git/ran-*")
api("all", "POST", "repos/drew/talk/branch_protections", {"rule_name": "kept", "enable_push": False}); r = push("drew", "refs/heads/kept"); is_("a push the rules refuse runs none", [True, 0, ""], [r.returncode != 0, r.stderr.count("own ran-"), sh("ls drew/talk.git/ran-* 2>/dev/null")])
r = push("kim", "refs/heads/kims"); is_("nor one of who may not write", [True, 0], [r.returncode != 0, r.stderr.count("own ran-")])
import urllib.request
for b in (b"", b"x", b"0" * 32 + b"\n", b"\xff\0"): is_("no push by that name", "", urllib.request.urlopen(urllib.request.Request(B + "/api/internal/pushing", b)).read().decode())
sh("printf 'x' > drew/talk.git/hooks/pre-receive.d/pre-receive"); r = push("drew", "refs/heads/broken"); is_("a hook that can't be run refuses the push", True, r.returncode != 0)
is_("switched off again", 204, api("all", "DELETE", G + "/pre-receive")); sh("sed -i 's/^DISABLE_GIT_HOOKS = false/DISABLE_GIT_HOOKS = true/' app.ini", "custom/conf"); again(); is_("off again", 403, api("all", "GET", G)); r = push("drew", "refs/heads/later"); is_("those that are there run, whatever app.ini says of writing them", [0, 2], [r.returncode, r.stderr.count("own ran-")])
# passwords kept in ways that aren't any
start()
for a in ("md5", "argon2$1", "bcrypt$x", "scrypt$3$1$1$50", "pbkdf2$x$50", "$"):
    db(f"UPDATE user SET passwd_hash_algo = '{a}', passwd = '' WHERE lower_name = 'kim'", True); is_(f"{a}: nobody signs in", True, {401, 429} >= {api("kim:" + w.PASS, "GET", "user"), api("kim:x", "GET", "user")})
done()
