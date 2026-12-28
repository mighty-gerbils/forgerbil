#!/usr/bin/env python3
"""repo-refusals.py [modules | image]: what making repositories must not do, by the pages and the API: names that lead elsewhere, somebody else's accounts
and organisations, tokens that don't reach so far, templates that would write outside of the files, two at once, limits, and that nothing is left behind
by what failed. Alone: it starts the port (3018) anew for each set of settings. About half a minute."""
import base64, concurrent.futures, importlib.util, json, os, re, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
B = w.OURS; TOKENS = json.load(open(f"{w.SCRATCH}/tokens.json")); mode = (sys.argv[1:] or ["modules"])[0]; bad = count = 0; HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); ROOT = f"{w.SCRATCH}/{w.FOLDER[B]}"; b64 = lambda s: base64.b64encode(s.encode()).decode(); openers = {}
def is_(name, want, got):
    global bad, count; count += 1
    if want != got: bad += 1; print(f"FAILED {name}: {str(got)[:300]}, not {want}")
def db(sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{ROOT}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
def sh(script): return subprocess.run(["podman", "unshare", "sh", "-c", f"cd {ROOT}/git/repositories && {script}"], capture_output=True, text=True).stdout
def start(ini=""):
    openers.clear(); openers[None] = urllib.request.build_opener(w.Stay())
    with tempfile.NamedTemporaryFile("w", dir=w.SCRATCH) as f:
        f.write("\n" + ini); f.flush(); subprocess.run(["tools/serve.sh", mode], cwd=HERE, env={**os.environ, **({"FORGERBIL_INI": f.name} if ini else {})}, check=True, capture_output=True)
    for _ in range(100):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); return
        except OSError: time.sleep(.2)
    raise SystemExit("FAILED: the port doesn't start")
def page(who, path, form=None, **h):
    o = openers.get(who) or openers.setdefault(who, w.signed(B, who)); data = form if form is None or isinstance(form, bytes) else urllib.parse.urlencode(form).encode()
    try: r = o.open(urllib.request.Request(B + path, data, {**({} if form is None else {"Origin": B}), **{k.replace("_", "-"): v for k, v in h.items()}}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode("utf8", "replace"), r.headers.get("Location")
def api(who, method, path, fields=None, status=True):
    h = {"Content-Type": "application/json", **({"Authorization": "token " + TOKENS.get(who, who)} if who else {})}
    try: r = urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/{path}", None if fields is None else json.dumps(fields).encode(), h, method=method), timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read().decode("utf8", "replace"); return r.status if status else (r.status, t)
TABLES = "repository repo_unit access watch action branch release label team_repo collaboration topic repo_topic webhook protected_branch".split()
def state(): return "\n".join(t + ": " + db(f"SELECT * FROM {t} ORDER BY 1, 2") for t in TABLES) + db("SELECT id, num_repos FROM user ORDER BY id") + sh("find . -maxdepth 2 | sort")
one = dict(readme="Default", object_format_name="sha1", default_branch="main"); C = "/repo/create"
start(); was = state()
guild, hall, cellar = (int(db(f"SELECT id FROM user WHERE lower_name = '{n}'")) for n in ("guild", "hall", "cellar")); secret = int(db("SELECT id FROM repository WHERE lower_name = 'secret'"))
def unchanged(what): is_("nothing changed: " + what, [], sorted(set(state().split("\n")) ^ set(was.split("\n")))[:3])

# one .gitignore named very often is there once
is_("a list of the same", 303, page("drew", C, {**one, "uid": "1", "repo_name": "often", "auto_init": "on", "gitignores": ",".join(["Go"] * 100000)})[0]); is_("comes once", "1", sh("git -c safe.directory='*' -C drew/often.git show main:.gitignore | grep -c -- '# ---> Go'").strip()); is_("gone again", 204, api("all", "DELETE", "repos/drew/often")); was = state()

# names
for n in ("../x", "..", ".", "-", "a/b", "a\\b", "a\nb", "a\0b", "a b", "é", "x.git", "x.WIKI", "x.rss", "x.atom", "$(id)", "a" * 101, "", " ", "x%2fy", "--upload-pack=x;"):
    r = page("drew", C, {**one, "uid": "1", "repo_name": n}); is_(f"page, name {n[:20]!r}", True, r[0] in (200, 400) and (r[0] == 400 or "flash-error" in r[1]))
    is_(f"API, name {n[:20]!r}", True, api("all", "POST", "user/repos", {"name": n}) in (400, 422)); is_(f"fork, name {n[:20]!r}", True, api("robin-all", "POST", "repos/drew/sample/forks", {"name": n}) in (400, 409, 422))
    r = page("robin", "/drew/sample/fork", {"uid": "2", "repo_name": n}); is_(f"fork page, name {n[:20]!r}", True, r[0] in (200, 400) and (r[0] == 400 or "flash-error" in r[1]))
for k, v in (("default_branch", "../x"), ("default_branch", "-d"), ("default_branch", "a b"), ("default_branch", "x.lock"), ("default_branch", "refs//x"), ("default_branch", "/x"), ("object_format_name", "md5"), ("license", "../../../etc/passwd"), ("license", "../license/MIT"), ("gitignores", "../license/MIT"), ("gitignores", "Go,/etc/passwd"), ("issue_labels", "../x"), ("readme", "../../data/emoji")):
    r = page("drew", C, {**one, "uid": "1", "repo_name": "choice", "auto_init": "on", k: v}); is_(f"page, {k} {v}", True, r[0] == 200 and "flash-error" in r[1] and "root:" not in r[1])
    is_(f"API, {k} {v}", True, api("all", "POST", "user/repos", {"name": "choice", "auto_init": True, k: v}) in (400, 422))
unchanged("names and choices")

# who
for who, path, form, want in ((None, C, {"uid": "1"}, 303), ("robin", C, {"uid": "1"}, 403), ("robin", C, {"uid": "7"}, 403), ("robin", C, {"uid": str(hall)}, 403), ("robin", C, {"uid": str(cellar)}, 403), ("drew", C, {"uid": "2"}, 403), ("kim", C, {"uid": str(guild)}, 403),
                              (None, "/drew/sample/fork", {"uid": "1"}, 303), ("robin", "/drew/sample/fork", {"uid": "1"}, 403), ("robin", "/drew/sample/fork", {"uid": str(hall)}, 403), ("kim", "/drew/sample/fork", {"uid": str(guild)}, 403), ("robin", "/drew/secret/fork", {"uid": "2"}, 404), ("robin", "/drew/none/fork", {"uid": "2"}, 404)):
    is_(f"{who} sends {path} {form}", want, page(who, path, {**one, "repo_name": "theirs", **form})[0])
is_("another account isn't in the page either", True, "kim" not in page("robin", C + "?org=7")[1]); is_("nor may one ask for it", 403, page("robin", C + "?org=7")[0])
for who, path, want in ((None, "user/repos", 401), ("robin-all", "orgs/hall/repos", 403), ("robin-all", "orgs/cellar/repos", 403), ("robin-all", "orgs/none/repos", 404), (None, "orgs/guild/repos", 401), ("robin-all", "orgs/drew/repos", 404), ("robin-all", "org/hall/repos", 403)): is_(f"{who} POST {path}", want, api(who, "POST", path, {"name": "theirs"}))
for who, body, want in (("robin-all", {"organization": "hall"}, 403), ("robin-all", {"organization": "drew"}, 422), ("robin-all", {"organization": "none"}, 422), (None, {}, 401)): is_(f"{who} forks into {body}", want, api(who, "POST", "repos/drew/sample/forks", body))
is_("a private one can't be forked by who doesn't see it", (404, False), (lambda r: (r[0], "secret" in r[1]))(api("robin-all", "POST", "repos/drew/secret/forks", {}, False))); is_("nor its page", 404, page("robin", "/drew/secret/fork")[0]); is_("nor its forks be listed", [404, 404], [page("robin", "/drew/secret/forks")[0], api("robin-all", "GET", "repos/drew/secret/forks")])
is_("nor found by its number", [404, 404], [page("robin", f"/repo/fork/{secret}")[0], page("robin", "/repo/fork/99999")[0]]); is_("nor is it named as a template", False, ">secret<" in page("robin", f"{C}?template_id={secret}")[1])
is_("nor found", [False, False], ["secret" in page("robin", "/repo/search?q=secret" + x)[1] for x in ("", "&private=1&uid=1")]); is_("a visitor finds nothing", 303, page(None, "/repo/search?q=sample")[0])
is_("made by a page only when it is sent", [200, 200], [page("drew", C + "?uid=1&repo_name=got")[0], page("robin", "/drew/sample/fork?uid=2&repo_name=got")[0]])
for h in ({"Sec_Fetch_Site": "cross-site"}, {"Origin": "https://evil.test"}): is_(f"not from another site {h}", [403, 403], [page("drew", C, {**one, "uid": "1", "repo_name": "far"}, **h)[0], page("robin", "/drew/sample/fork", {"uid": "2", "repo_name": "far"}, **h)[0]])
unchanged("who may not")

# tokens
for t in TOKENS:
    if t in ("all", "robin-all", "kim-all"): continue
    r = {p: api(t, "POST", p, {"name": "by-token-" + t, "private": True}) for p in ("user/repos", "orgs/guild/repos", "repos/drew/markdown/forks")}
    for p, st in r.items():
        if st < 300 and (t, p[-5:]) != ("write-repo", "forks"): is_(f"the token {t} makes a private one at {p}", "refused", st)
print("tokens:", {t: [api(t, "POST", p, {}) for p in ("user/repos", "orgs/guild/repos")] for t in TOKENS}) if "-v" in sys.argv else None
is_("one that writes repositories may fork, as in Forgejo", True, "by-token-write-repo<" in page("drew", "/drew/markdown/forks")[1]); is_("others made nothing", "1", db("SELECT count(*) FROM repository WHERE lower_name LIKE 'by-token%'"))

# a template can't write anywhere but in its files
is_("mould", 201, api("all", "POST", "user/repos", {"name": "mould", "template": True, "auto_init": True, "default_branch": "main"}))
F = lambda l: [{"operation": "create", "path": n, "content": b64(t)} for n, t in l]
is_("its files", 201, api("all", "POST", "repos/drew/mould/contents", {"message": "x", "files": F([(".forgejo/template", "**\n"), ("a/$REPO_DESCRIPTION", "1"), ("b/x$REPO_DESCRIPTION", "2"), ("$REPO_DESCRIPTION/config", "3"), (".$REPO_DESCRIPTION/hooks", "4"), ("c/${REPO_DESCRIPTION}.md", "$REPO_DESCRIPTION"), ("plain.md", "$REPO_NAME")])}))
for i, (d, gone) in enumerate({"..": 1, "../../x": 1, ".git": 1, "git": 1, "/etc/x": 0, "a\\b": 0, ".GIT": 1, "GIT~1": 0, ".": 1, "x\ty": 0, "--help": 0, "": 1}.items()):
    r = api("all", "POST", "repos/drew/mould/generate", {"owner": "drew", "name": f"cast-{i}", "description": d, "git_content": True}); is_(f"generated with {d!r}", True, r in (201, 422))
    l = sh(f"git -c safe.directory='*' -C drew/cast-{i}.git ls-tree -r -z --name-only main 2>/dev/null").split("\0")
    is_(f"no name leads out: {d!r}", [], [n for n in l if any(p.lower() in (".git", "..", ".", "git~1x") for p in n.split("/")) or n.startswith("/") or "\\" in n]); is_(f"git finds nothing wrong: {d!r}", "", "" if r != 201 else re.sub(r"notice:.*", "", sh(f"git -c safe.directory='*' -C drew/cast-{i}.git fsck --strict 2>&1 | grep -v dangling")).strip())
sh("cd drew/mould.git && true"); git = tempfile.TemporaryDirectory(dir=w.SCRATCH)
def g(*a): return subprocess.run(["git", "-C", git.name, *a], env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0", GIT_AUTHOR_NAME="x", GIT_AUTHOR_EMAIL="x@example.test", GIT_COMMITTER_NAME="x", GIT_COMMITTER_EMAIL="x@example.test"), capture_output=True, text=True, check=True).stdout
g("clone", "-q", f"http://drew:{w.PASS}@{B[7:]}/drew/mould.git", "."); os.symlink("/etc/passwd", git.name + "/link.md"); os.remove(git.name + "/.forgejo/template"); open(git.name + "/list", "w").write("**\n"); os.symlink("../list", git.name + "/.forgejo/template"); g("add", "-A"); g("commit", "-q", "-m", "Links"); g("push", "-q", "origin", "HEAD")
is_("links", 201, api("all", "POST", "repos/drew/mould/generate", {"owner": "drew", "name": "linked", "description": "x", "git_content": True})); is_("a link stays a link, and is no list", ["/etc/passwd", "$REPO_NAME"], [sh(f"git -c safe.directory='*' -C drew/linked.git show main:{n}") for n in ("link.md", "plain.md")])
is_("the template lends nothing afterwards", "", sh("cat drew/linked.git/objects/info/alternates drew/cast-0.git/objects/info/alternates 2>/dev/null")); is_("hooks may be taken along, a taken name not", [201, True], [api("all", "POST", "repos/drew/mould/generate", {"owner": "drew", "name": "hooked", "git_hooks": True}), "flash-error" in page("drew", C, {**one, "uid": "1", "repo_name": "hooked", "repo_template": db("SELECT id FROM repository WHERE lower_name = 'mould'"), "git_hooks": "on"})[1]])
# what a template has besides its files: robin reads it, no more
is_("a webhook, a git hook and a rule with names", [201, 201], [api("all", "POST", "repos/drew/mould/hooks", {"type": "forgejo", "active": True, "events": ["push"], "config": {"url": "https://hooks.example.test/needle", "content_type": "json", "secret": "needle"}}), api("all", "POST", "repos/drew/mould/branch_protections", {"rule_name": "main", "enable_push": True, "enable_push_whitelist": True, "push_whitelist_usernames": ["drew"], "enable_merge_whitelist": True, "merge_whitelist_usernames": ["drew"]})])
sh("mkdir -p drew/mould.git/hooks/post-receive.d && printf '#!/bin/sh\\necho needle\\n' > drew/mould.git/hooks/post-receive.d/post-receive && chmod 755 drew/mould.git/hooks/post-receive.d/post-receive"); mid = db("SELECT id FROM repository WHERE lower_name = 'mould'")
for k in ("webhooks", "git_hooks"):
    is_(f"robin takes no {k} along", True, api("robin-all", "POST", "repos/drew/mould/generate", {"owner": "robin", "name": "took", "git_content": True, k: True}) in (400, 403, 409, 422)); r = page("robin", C, {**one, "uid": "2", "repo_name": "took", "repo_template": mid, "git_content": "on", k: "on"}); is_(f"nor by the page: {k}", (200, True), (r[0], "flash-error" in r[1]))
is_("nothing is there", ["0", "1", ""], [db("SELECT count(*) FROM repository WHERE lower_name = 'took'"), db("SELECT count(*) FROM webhook WHERE url LIKE '%needle'"), sh("ls -d robin/took.git 2>/dev/null")])
is_("rules come along", 201, api("robin-all", "POST", "repos/drew/mould/generate", {"owner": "robin", "name": "ruled", "git_content": True, "protected_branch": True})); is_("without who they name", ("main", [], []), (lambda r: (r["rule_name"], r["push_whitelist_usernames"], r["merge_whitelist_usernames"]))(json.loads(api("robin-all", "GET", "repos/robin/ruled/branch_protections/main", status=False)[1])))
is_("not even as numbers", {"[]"}, set(db("SELECT whitelist_user_i_ds, merge_whitelist_user_i_ds FROM protected_branch WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'ruled')").split("|"))); is_("still a list that lets nobody", "1", db("SELECT enable_whitelist FROM protected_branch WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'ruled')"))
is_("its administrator takes all", (201, "1", "2"), (api("all", "POST", "repos/drew/mould/generate", {"owner": "drew", "name": "took", "git_content": True, "webhooks": True, "git_hooks": True, "protected_branch": True}), db("SELECT count(*) FROM webhook WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'took')"), db("SELECT count(*) FROM webhook WHERE url LIKE '%needle'")))
is_("with the names", ["drew"], json.loads(api("all", "GET", "repos/drew/took/branch_protections/main", status=False)[1])["push_whitelist_usernames"])
db("UPDATE repository SET is_private = 1 WHERE lower_name = 'mould'", True); m = db("SELECT id FROM repository WHERE lower_name = 'mould'")
is_("a private template isn't for others", [404, 404, 404], [api("robin-all", "POST", "repos/drew/mould/generate", {"owner": "robin", "name": "x", "git_content": True}), page("robin", C, {**one, "uid": "2", "repo_name": "x", "repo_template": m, "git_content": "on"})[0], page("robin", C, {**one, "uid": "2", "repo_name": "x", "repo_template": "99999", "git_content": "on"})[0]])

# what is private stays so
is_("a private one made", 201, api("all", "POST", "orgs/guild/repos", {"name": "deep", "private": True, "auto_init": True, "default_branch": "main"})); r = api("all", "POST", "repos/guild/deep/forks", {}, False); is_("a fork of a private one is private", (202, True), (r[0], json.loads(r[1])["private"]))
r = page("drew", "/drew/mould/fork", {"uid": str(guild), "repo_name": "mould-2"}); is_("by the page too", "1", db("SELECT is_private FROM repository WHERE lower_name = 'mould-2'")); is_("and isn't seen", [404, 404], [page(None, "/guild/mould-2")[0], page("kim", "/drew/deep")[0]])
is_("not offered to git's daemon either", "", sh("ls drew/deep.git/git-daemon-export-ok guild/deep.git/git-daemon-export-ok guild/mould-2.git/git-daemon-export-ok 2>/dev/null"))
db("UPDATE repository SET is_private = 0 WHERE lower_name IN ('mould-2')", True); r = page("robin", "/guild/mould-2"); is_("a parent one can't see isn't named", (200, False), (r[0], "/drew/mould\"" in r[1])); r = api("robin-all", "GET", "repos/guild/mould-2", status=False); is_("by the API neither", (200, False), (r[0], "drew/mould" in r[1])); is_("its forks are listed by who sees them", 0, page("drew", "/drew/mould/forks")[1].count("nothing"))

# two at once: one is made, nothing of the other stays
def many(n, f):
    with concurrent.futures.ThreadPoolExecutor(n) as pool: return sorted(pool.map(f, range(n)))
is_("the same name eight times", [201] + [409] * 7, many(8, lambda i: api("all", "POST", "user/repos", {"name": "Race" if i % 2 else "race", "auto_init": True}))); is_("one row", "1", db("SELECT count(*) FROM repository WHERE lower_name = 'race'"))
is_("the same fork six times", [202] + [409] * 5, many(6, lambda i: api("kim-all" if "kim-all" in TOKENS else "robin-all", "POST", "repos/drew/diffs/forks", {"name": f"race-{i}"}))); is_("counted once", db("SELECT count(*) FROM repository WHERE fork_id = (SELECT id FROM repository WHERE lower_name = 'diffs' AND owner_id = 1)"), db("SELECT num_forks FROM repository WHERE lower_name = 'diffs' AND owner_id = 1"))
is_("the same generated five times", [201] + [409] * 4, many(5, lambda i: api("all", "POST", "repos/drew/mould/generate", {"owner": "drew", "name": "race-3", "git_content": True})))
is_("ten different ones", [201] * 10, many(10, lambda i: api("all", "POST", "user/repos", {"name": f"many-{i}", "auto_init": True})))

# a folder nobody knows of is left alone
sh("mkdir -p drew/left.git && echo mine > drew/left.git/file"); is_("a folder in the way", 409, api("all", "POST", "user/repos", {"name": "Left"})); r = page("drew", C, {**one, "uid": "1", "repo_name": "left"}); is_("said by the page", True, "flash-error" in r[1]); is_("forks too", 409, api("all", "POST", "repos/guild/open/forks", {"name": "left"}))
is_("and is as it was", ["mine\n", "0"], [sh("cat drew/left.git/file"), db("SELECT count(*) FROM repository WHERE lower_name = 'left'")]); sh("ln -s /tmp drew/linked-away.git"); is_("a link in the way", 409, api("all", "POST", "user/repos", {"name": "linked-away"})); is_("nothing aside is left", "", sh("ls -A | grep '^[.]'"))
is_("each row has its folder and counts are right", ["", ""], [" ".join(x for x in db("SELECT lower(owner_name) || '/' || lower_name FROM repository").split() if not sh(f"ls {x}.git/HEAD 2>/dev/null")), db("SELECT u.name FROM user u WHERE num_repos <> (SELECT count(*) FROM repository WHERE owner_id = u.id)")])

# settings
start("[repository]\nMAX_CREATION_LIMIT = 6\nALLOW_FORK_WITHOUT_MAXIMUM_LIMIT = false\nFORCE_PRIVATE = true\nDEFAULT_BRANCH = trunk\n")
have = int(db("SELECT num_repos FROM user WHERE lower_name = 'robin'")); is_("up to the limit", [201] * (6 - have), [api("robin-all", "POST", "user/repos", {"name": f"r{i}"}) for i in range(have, 6)]); is_("no further", [409, 409, 409], [api("robin-all", "POST", "user/repos", {"name": "over"}), api("robin-all", "POST", "repos/drew/sample/forks", {}), 409 if "flash-error" in page("robin", C, {**one, "uid": "2", "repo_name": "over"})[1] else 0])
is_("all are private", "0", db("SELECT count(*) FROM repository WHERE is_private = 0 AND name LIKE 'r_' AND owner_id = 2")); is_("their branch", "trunk", db("SELECT default_branch FROM repository WHERE name = 'r5' AND owner_id = 2")); is_("a limit at once", 0, sum(s < 300 for s in many(4, lambda i: api("robin-all", "POST", "user/repos", {"name": f"o{i}"}))))
start("[repository]\nDISABLE_FORKS = true\n"); is_("no forks", [404, 404, 404, 404], [page("robin", "/drew/sample/fork")[0], page("robin", "/drew/sample/fork", {"uid": "2", "repo_name": "x"})[0], api("robin-all", "POST", "repos/drew/sample/forks", {}), page("robin", "/repo/fork/1")[0]])
log = subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True); is_("no error in the log", "", "\n".join(l for l in (log.stdout + log.stderr).split("\n") if l.startswith("error"))[:300])
print(f"{count} checks, {bad} failed"); sys.exit(bad > 0)
