#!/usr/bin/env python3
"""found-refusals.py [modules | image]: what a comparison with a real forge's data showed, so that it can't come back: git's settings from [git.config], who last
changed a file, pictures as they are and what can't run in them, HEAD as a name, branches without a common start, feeds, tasks, sizes, languages. Alone: it starts
the port (3018) itself, by an address without "inet4:"; with "image" also git over SSH. A minute."""
import os, random, sys, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
port = B.rsplit(":", 1)[1]; os.environ["FORGERBIL_LISTEN"] = "0.0.0.0:3000" if mode == "image" else "127.0.0.1:" + port
R = "drew/found"; W = os.path.join(work.name, "found"); T0 = 1760000000; me = "drew:" + w.PASS; NONE = "0001-01-01T00:00:00Z"
log = lambda: (lambda r: r.stdout + r.stderr)(subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True))
def g(*a, at=T0, inp=None, **env):
    e = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0", "GIT_AUTHOR_DATE": f"{at} +0200", "GIT_COMMITTER_DATE": f"{at} +0200", **{k + n: v for k in ("GIT_AUTHOR_", "GIT_COMMITTER_") for n, v in (("NAME", "x"), ("EMAIL", "drew@example.test"))}, **env}
    r = subprocess.run(["git", *a], cwd=W if os.path.isdir(W) else work.name, capture_output=True, text=True, env=e, input=inp)
    if r.returncode: raise SystemExit(f"FAILED git {a}: {r.stderr[:300]}")
    return r.stdout.strip()
def put(name, text): os.makedirs(os.path.dirname(os.path.join(W, name)) or W, exist_ok=True); open(os.path.join(W, name), "w").write(text)
def commit(at, **files):
    for n, t in files.items(): put(n, t)
    g("add", "-A"); g("commit", "-qm", f"at {at - T0}", at=at); return g("rev-parse", "HEAD")
def head(who, path):                         # => status, headers, bytes
    try: r = (openers.get(who) or openers.setdefault(who, w.signed(B, who))).open(urllib.request.Request(B + path), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.headers, r.read()

# a file that Myers' way and the histogram's see differently
def two_texts():
    r = random.Random(7)
    while True:
        a = [r.choice("abcdefg") for _ in range(60)]; b = [x for x in a if r.random() > .3]; r.shuffle(c := b[:20]); b = c + b[20:] + [r.choice("abcdefg") for _ in range(10)]
        for n, l in (("one", a), ("two", b)): open(os.path.join(work.name, n), "w").write("\n".join(l) + "\n")
        out = [subprocess.run(["git", "diff", "--no-index", "--shortstat", "--diff-algorithm=" + k, "one", "two"], cwd=work.name, capture_output=True, text=True).stdout for k in ("myers", "histogram")]
        if out[0] != out[1]: return "\n".join(a) + "\n", "\n".join(b) + "\n", [tuple(map(int, re.findall(r"(\d+) (?:ins|del)", o))) for o in out]
ONE, TWO, (MYERS, HISTOGRAM) = two_texts(); SVG = '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"><script>alert(1)</script><rect width="9" height="9"/></svg>\n'
G = [f"g{i}.txt" for i in range(1, 10)]
g("init", "-q", "-b", "main", W)
commit(T0, **{n: "1\n" for n in G + ["f.txt"]}); g("switch", "-qc", "side"); commit(T0 + 30, **{"f.txt": "2\n"}); g("switch", "-q", "main"); F = commit(T0 + 10, **{"f.txt": "2\n"}); g("merge", "-q", "--no-ff", "-m", "both", "side", at=T0 + 40)
for i, n in enumerate(G): commit(T0 + 50 + i, **{n: "2\n"})
commit(T0 + 70, **{"diff.txt": ONE}); D = commit(T0 + 71, **{"diff.txt": TWO})
commit(T0 + 72, **{"pic.svg": SVG, "remark.svg": "<!-- a -->\n" + SVG, "page.html": "<html><script>alert(1)</script></html>\n", "page.xml": '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><script>alert(1)</script></html>\n', "fake.png": "no picture\n", "paper.pdf": "%PDF-1.4\n%text only\n", "song.ogg": "OggS\0" + "x" * 40, "size.txt": "x" * 41520 + "\n", "half.txt": "x" * 10751 + "\n"})
LAST = {n: g("log", "-1", "--format=%H", "main", "--", n) for n in g("ls-files").split("\n")}
is_("the test's own history", F, LAST["f.txt"])
for i in range(35): g("tag", "-a", f"t{i:02}", "-m", f"tag {i}", at=T0 + 100 + i // 2)
g("switch", "-q", "--orphan", "alone"); commit(T0 + 80, **{"alone.txt": "alone\n"}); g("switch", "-q", "main")
def bring():                                 # the same repository on a fresh port
    is_("a repository is made", 201, api(me, "POST", "user/repos", {"name": "found", "default_branch": "main"})); g("push", "-q", url(R, "drew"), "main", "side", "alone", "--tags")
    for _ in range(60):                      # what follows a push is done after the answer
        if db(f"SELECT count(*) FROM release WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'found')") == "35": break
        time.sleep(.25)
def counted(): t = page(None, f"/{R}/commit/{D}")[1]; return tuple(int((re.search(r"(\d+) " + k, re.sub(r"<[^>]*>", "", t)) or [0, "-1"])[1]) for k in ("addition", "deletion"))

ini = "[server]\nLFS_START_SERVER = true\n[git.config]\nuser.words = two  words and = more\ndiff.algorithm = myers\ncore.hooksPath = /tmp/none\nsafe.directory = /nowhere\nnodot = 1\n1.2 = x\n"
start(ini); bring()
is_("[git.config] says how to compare", MYERS, counted()); is_("names that are none are said", [1, 1], [log().count("[git.config] " + k + " ") for k in ("nodot", "1.2")])
is_("the hook runs all the same", 201, api(me, "POST", f"repos/{R}/branch_protections", {"rule_name": "side", "enable_push": False}))
r = subprocess.run(["git", "push", "-q", url(R, "drew"), "main~1:refs/heads/side", "-f"], cwd=W, capture_output=True, text=True, env={**os.environ, "GIT_TERMINAL_PROMPT": "0"}); is_("and refuses", (True, g("rev-parse", "side")), (r.returncode != 0, json.loads(api(me, "GET", f"repos/{R}/branches/side", None, False)[1])["commit"]["id"]))
if mode == "image":
    ssh = f"ssh -F /dev/null -o IdentitiesOnly=yes -o IdentityAgent=none -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o LogLevel=ERROR -o BatchMode=yes -i {w.SCRATCH}/keys/drew -p {int("3028")}"
    for _ in range(50):
        if subprocess.run(["ssh-keyscan", "-p", str(int("3028")), "127.0.0.1"], capture_output=True).stdout: break
        time.sleep(.2)
    U = f"ssh://git@127.0.0.1:{int("3028")}/{R}.git"; is_("SSH reads with blanks in a setting", True, "refs/heads/main" in g("ls-remote", U, GIT_SSH_COMMAND=ssh)); g("push", "-q", U, "main:refs/heads/by-ssh", GIT_SSH_COMMAND=ssh)
    is_("and writes", 200, api(me, "GET", f"repos/{R}/branches/by-ssh"))
tasks = {t["name"]: t for t in json.loads(api("all", "GET", "admin/cron?limit=50", None, False)[1])}; is_("LFS has its task when it is on", ("-", NONE), (tasks.get("gc_lfs", {}).get("schedule"), tasks.get("gc_lfs", {}).get("next")))

start("[ui.svg]\nENABLE_RENDER = false\n[actions]\nENABLED = false\n"); r = head(None, "/drew/diffs/raw/branch/main/box.svg"); is_("a picture not to be shown", ("image/svg+xml", True, "attachment"), (r[1]["Content-Type"], "sandbox" in r[1]["Content-Security-Policy"], r[1]["Content-Disposition"].split(";")[0]))
names = [t["name"] for t in json.loads(api("all", "GET", "admin/cron?limit=50", None, False)[1])]; is_("no tasks of what is off", [], [n for n in names if n in ("gc_lfs", "stop_zombie_tasks", "cleanup_actions", "cleanup_offline_runners", "remove_resolved_reports")])

start(); bring(); ID = db("SELECT id FROM repository WHERE lower_name = 'found'")
is_("as Forgejo compares", HISTOGRAM, counted())
seen = {html_name: m for html_name, m in ((x[1], re.search(r"/commit/([0-9a-f]{40})", x[0])) for x in re.finditer(r'(?s)<tr[^>]*data-entryname="([^"]*)".*?</tr>', page(None, "/" + R)[1]))}
is_("who last changed what", LAST, {n: m and m[1] for n, m in seen.items()})
is_("sizes", ["41 KiB", "11 KiB"], [(re.search(r">\s*([\d.]+ [KM]iB)\s*<", page(None, f"/{R}/src/branch/main/{n}")[1]) or [0, 0])[1] for n in ("size.txt", "half.txt")])
# pictures as they are: nothing in them may run
for at in (f"/{R}/raw/branch/main/", f"/{R}/media/branch/main/", f"/api/v1/repos/{R}/raw/"):
    for n, kind in (("pic.svg", "image/svg+xml"), ("remark.svg", "image/svg+xml"), ("page.html", "text/plain; charset=utf-8"), ("page.xml", "text/plain; charset=utf-8"), ("fake.png", "text/plain; charset=utf-8")):
        s, h, b = head(None, at + n); is_(at + n, (200, kind, "nosniff", True, ["inline"]), (s, h["Content-Type"], h["X-Content-Type-Options"], all(x in h["Content-Security-Policy"] for x in ("default-src 'none'", "sandbox")) and "allow-" not in h["Content-Security-Policy"], [x.split(";")[0] for x in h.get_all("Content-Disposition") or []]))
for n, kind, how in (("paper.pdf", "application/pdf", 'tag="pdf-object"'), ("song.ogg", "audio/ogg", "<audio controls")):
    r = head(None, f"/{R}/raw/branch/main/{n}"); is_(n, (200, kind, "nosniff", False), (r[0], r[1]["Content-Type"], r[1]["X-Content-Type-Options"], "sandbox" in (r[1]["Content-Security-Policy"] or ""))); is_(n + " in its page", True, how in page(None, f"/{R}/src/branch/main/{n}")[1])
t = page(None, f"/{R}/src/branch/main/pic.svg")[1]; is_("its page shows it, with a way to its source", (1, True, False), (t.count(f'<img src="/{R}/raw/branch/main/pic.svg">'), "?display=source" in t, "alert(1)" in t)); is_("and its source", (0, True, False), (lambda t: (t.count("<img src=\"/drew/found/raw"), "alert" in t, "<script>alert" in t))(page(None, f"/{R}/src/branch/main/pic.svg?display=source")[1]))
# HEAD as a name
for p, to in (("commits/HEAD", "commits/branch/main"), ("src/HEAD", "src/branch/main"), ("src/HEAD/f.txt", "src/branch/main/f.txt"), ("raw/HEAD/f.txt", "raw/branch/main/f.txt")): r = page(None, f"/{R}/{p}"); is_(p, (303, f"/{R}/{to}"), (r[0], (r[2] or "").replace(B, "")))
for p in ("side...HEAD", "HEAD...side", "HEAD", "HEAD~2...main", "main~1..HEAD"): is_("compare/" + p, 200, page(None, f"/{R}/compare/{p}")[0]); is_("by the API " + p, 200, api(None, "GET", f"repos/{R}/compare/{p}"))
for p in ("main...nope", "nope...HEAD", "main...nope~1", "main...HEAD@{1}", "main...HEAD^{tree}", "main...--all"): is_("compare/" + p, 404, page(None, f"/{R}/compare/{urllib.parse.quote(p)}")[0])
is_("HEAD is no branch to open a pull request from", True, api(me, "POST", f"repos/{R}/pulls", {"title": "x", "head": "HEAD", "base": "side"}) in (404, 422))
# no common start: what differs, but no commits and nothing to open
t = page("drew", f"/{R}/compare/main...alone")[1]; is_("branches that have nothing in common", (True, False, False), ("alone.txt" in t, "show-form" in t, g("rev-parse", "alone")[:10] in re.sub(r"(?s)^.*?</head>", "", t).split('id="diff-container"')[0].split("commits-table")[-1] and "commits-table" in t))
is_("while others can be proposed", True, "show-form" in page("drew", f"/{R}/compare/side...main")[1])
# tags, their feeds and dates
is_("all tags are in the feed", [35, 35], [page(None, f"/{R}/tags.{k}")[1].count(e) for k, e in (("rss", "<item>"), ("atom", "<entry>"))])
l = re.findall(r"tag:\s*'(t\d\d)'|data-value=\"(t\d\d)\"", page(None, f"/{R}/compare/side...main")[1]); l = [a or b for a, b in l]; is_("of the same second the newer comes first", l, sorted(l, key=lambda n: (-(int(n[1:]) // 2), -int(db(f"SELECT id FROM release WHERE repo_id = {ID} AND tag_name = '{n}'")))))
is_("a tag's time is in UTC", True, json.loads(api(None, "GET", f"repos/{R}/git/tags/{g('rev-parse', 't03')}", None, False)[1])["tagger"]["date"].endswith("Z"))
# a mirror's news say its commits, as a push does
db(f"INSERT INTO action (user_id, op_type, act_user_id, repo_id, comment_id, ref_name, is_private, content, created_unix) SELECT user_id, 18, act_user_id, repo_id, comment_id, ref_name, is_private, content, created_unix + 86400 FROM action WHERE repo_id = {ID} AND op_type = 5 AND ref_name = 'refs/heads/main'", True)
part = lambda x: [re.search(f"(?s)<{k}>(.*?)</{k}>", x)[1] for k in ("title", "link", "description")]
items = [part(x) for x in re.findall(r"(?s)<item>.*?</item>", page("drew", "/drew.rss")[1]) if R in x]; mirrored = [x for x in items if "mirror" in x[0]]
is_("a mirror's news", (2, True, True), (len(mirrored), any("/compare/" in x[1] and x[2].count("/commit/") > 1 for x in mirrored), all(x[1] for x in mirrored)))   # the pushes themselves are behind the 30 newest
# languages: small ones count, but have no line
db(f"DELETE FROM language_stat WHERE repo_id = {ID}", True)
for i, (n, size) in enumerate((("TypeScript", 1153810), ("JavaScript", 92773), ("CSS", 6509), ("Makefile", 5308), ("Shell", 4771), ("Dockerfile", 881), ("HTML", 533))): db(f"INSERT INTO language_stat (repo_id, commit_id, is_primary, language, size, created_unix) VALUES ({ID}, 'x', {'TRUE' if os.environ.get('FORGERBIL_PG') and not i else 'FALSE' if os.environ.get('FORGERBIL_PG') else int(not i)}, '{n}', {size}, 1)", True)
t = page(None, "/" + R)[1]; is_("languages", (True, False), ("91.3%" in t, re.search(r"Other|0\.1%", t.split("language-stats")[-1][:6000]) is not None))
# pages that asked a lambda for more than Forgejo's templates give
is_("authorized integrations", 200, page("drew", "/user/settings/authorized-integrations")[0])
# who asks the API without a name
for p, s in (("repos/drew/sample/push_mirrors", 403), ("users/robin/tokens", 403), ("users/nobody/tokens", 404), ("users/nobody/orgs", 404), ("users/robin/orgs", 401), ("repos/drew/empty/pulls/pinned", 404), ("repos/drew/empty/issues/pinned", 200), ("repos/drew/secret/push_mirrors", 404)): is_("a visitor at " + p, s, api(None, "GET", p))
is_("nor may they change any", [403, 403, 403], [api(None, "POST", "repos/drew/sample/push_mirrors", {}), api(None, "DELETE", "repos/drew/sample/push_mirrors/x"), api(None, "POST", "users/robin/tokens", {"name": "x"})]); is_("nor robin drew's", [403, 403], [api("robin:" + w.PASS, "GET", p) for p in ("repos/drew/sample/push_mirrors", "users/drew/tokens")])
is_("actions are on", 200, api(me, "GET", f"repos/{R}/actions/secrets")); api(me, "PATCH", f"repos/{R}", {"has_actions": False}); is_("and off", [404] * 3, [api(me, "GET", f"repos/{R}/actions/{k}") for k in ("secrets", "variables", "runners")])

# tasks: also those that are off, to be started by hand
r = json.loads(api("all", "GET", "admin/cron?limit=50", None, False)[1]); tasks = {t["name"]: t for t in r}; off = [n for n in tasks if tasks[n]["schedule"] == "-"]
is_("tasks that are off", ["delete_inactive_accounts", "git_gc_repos", "reinit_missing_repos", "delete_old_actions", "delete_old_system_notices", "rebuild_access_table", "cleanup_offline_runners"], off); is_("have no next time", {NONE}, {tasks[n]["next"] for n in off})
is_("those that are on have one", [], [n for n in tasks if n not in off and tasks[n]["next"] == NONE]); is_("no LFS, no reports: no tasks for them", [], [n for n in ("gc_lfs", "remove_resolved_reports") if n in tasks])
def run(name, by_page=False):
    is_(name + " starts", True, (page("drew", "/admin", {"op": name})[0] == 303) if by_page else api("all", "POST", "admin/cron/" + name, {}) == 204); time.sleep(1.5)
is_("only by the page", 404, api("all", "POST", "admin/cron/sync_repo_branches", {})); is_("and by administrators", 403, page("robin", "/admin", {"op": "sync_repo_tags"})[0])
now = int(time.time()); db(f"INSERT INTO action (user_id, op_type, act_user_id, repo_id, comment_id, ref_name, is_private, content, created_unix) SELECT user_id, op_type, act_user_id, repo_id, comment_id, ref_name, is_private, content, {now - 366 * 86400} FROM action", True)
young = db(f"SELECT count(*) FROM action WHERE created_unix >= {now - 364 * 86400}"); run("delete_old_actions"); is_("old news go, others stay", ("0", young), (db(f"SELECT count(*) FROM action WHERE created_unix < {now - 365 * 86400}"), db("SELECT count(*) FROM action")))
was = db("SELECT user_id, repo_id, mode FROM access ORDER BY 1, 2"); db("DELETE FROM access WHERE user_id = 2", True); run("rebuild_access_table"); is_("rights are worked out anew", was, db("SELECT user_id, repo_id, mode FROM access ORDER BY 1, 2"))
branches = lambda: db("SELECT repo_id, name, commit_id FROM branch WHERE NOT (is_deleted = TRUE) ORDER BY 1, 2" if os.environ.get("FORGERBIL_PG") else "SELECT repo_id, name, commit_id FROM branch WHERE is_deleted = 0 ORDER BY 1, 2"); tags = lambda: db(f"SELECT tag_name, sha1 FROM release WHERE repo_id = {ID} ORDER BY 1"); dates = lambda: db("SELECT id, updated_unix FROM repository ORDER BY 1")
run("sync_repo_branches", True); run("sync_repo_tags", True); b, t, d = branches(), tags(), dates()   # what the reference's own data lack is put right first
db(f"DELETE FROM branch WHERE repo_id = {ID} AND name = 'side'", True); db(f"UPDATE branch SET commit_id = '{'0' * 40}' WHERE repo_id = {ID} AND name = 'main'", True); run("sync_repo_branches", True); is_("branches as git has them", (b, d), (branches(), dates()))
db(f"DELETE FROM release WHERE repo_id = {ID} AND tag_name = 't05'", True); db(f"UPDATE release SET sha1 = '{'0' * 40}' WHERE repo_id = {ID} AND tag_name = 't06'", True); db(f"UPDATE release SET tag_name = 'gone', lower_tag_name = 'gone' WHERE repo_id = {ID} AND tag_name = 't07'", True); run("sync_repo_tags", True); is_("tags as git has them", t, tags())
sh("mv drew/found.git drew/found.aside"); run("sync_repo_branches", True); is_("a folder that isn't there changes no rows", b, branches())
others = "for r in */*.git; do [ $r = drew/found.git ] || git -C $r for-each-ref; done"; o = sh(others); run("reinit_missing_repos"); is_("it gets an empty one", ("true", ""), (sh("git -C drew/found.git rev-parse --is-bare-repository").strip(), sh("git -C drew/found.git for-each-ref"))); is_("the others are as they were", o, sh(others)); is_("nothing is left aside", "", sh("ls -a | grep forgerbil-new"))
is_("its page lives", 200, page(None, "/" + R)[0]); sh("rm -rf drew/found.git; mv drew/found.aside drew/found.git"); is_("and with its own again", 200, page(None, f"/{R}/src/branch/main/f.txt")[0])
is_("nobody but the disk is missing: nothing is made", "", (sh("mkdir ../aside; mv * ../aside/"), run("reinit_missing_repos"), sh("find . -name '*.git'"))[2]); sh("mv ../aside/* .; rmdir ../aside"); is_("which is said", "1", db("SELECT count(*) FROM notice WHERE description LIKE 'Task reinit_missing_repos%'"))

# the footer says which program this is, in every language, and to whom the version is a link; the API goes on giving Forgejo's number, which programs go by
def sent(path, lang="en-US"):               # as it comes: compare.py has every other answer say Forgejo
    try: r = urllib.request.urlopen(urllib.request.Request(B + path, headers={"Accept-Language": lang}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.as_sent().decode()
foot = lambda path="/", lang="en-US": " ".join(re.sub(r"<[^>]+>", " ", re.search(r'(?s)<footer.*?<div class="left-links"[^>]*>(.*?)</div>', sent(path, lang))[1]).split())
is_("the footer", True, bool(re.fullmatch(r"Powered by Forgerbil \( ?Forgejo 17\.0\.4 ?\) Page: \d+ms Template: \d+ms", foot()))); is_("an administrator's leads on", True, 'href="/admin/config">17.0.4</a>)' in page("drew", "/")[1]); is_("a visitor's doesn't", False, "/admin/config" in page(None, "/")[1])
is_("in German", True, "Forgerbil" in foot(lang="de-DE") and "Forgejo 17.0.4" in foot(lang="de-DE")); is_("the API's version", "17.0.4+gitea-1.22.0", json.loads(api("all", "GET", "version", None, False)[1])["version"])
# what is said of this program names it, in the pages of the image (tools/names.sh); what other programs go by stays Forgejo's
if mode == "image":
    rest = lambda path, lang="en-US": re.sub(r"(?s)<footer.*?</footer>", "", re.sub(r"X-Forgejo-\w+|Forgejo Runner", "", sent(path, lang)))
    is_("the first page leads to nothing of Forgejo's, and says what is ours", (False, True), ("forgejo.org" in rest("/"), 'href="/-/help/security"' in rest("/")))
    for l in ("en-US", "de-DE", "ru-RU", "zh-CN"): is_("words in " + l, [], [k for k in ("Forgejo",) if k in re.sub(r'content="[^"]*"|(?s:<title>.*?</title>)', "", rest("/user/login", l))])
    said = lambda path: subprocess.run(["podman", "exec", "forgerbil-dev", "sh", "-c", f"cd /usr/share/forgerbil && {path}"], capture_output=True, text=True).stdout
    is_("words that go on saying Forgejo", ["config.app_ver", "enable_update_checker_helper_forgejo", "secure_desc", "settings.web_hook_name_forgejo"], sorted(re.findall(r"(?m)^(\S+?)\s*=", re.sub(r"Forgejo[ -]?[Rr]unner", "", said("grep Forgejo options/locale/locale_en-US.ini | sed 's/Forgejo.[Rr]unner//g' | grep Forgejo")))))
    is_("the API's description", (True, False), ("Forgerbil API" in sent("/swagger.v1.json"), '"Forgejo API"' in sent("/swagger.v1.json"))); is_("logo and icons", [True] * 3, [b"gerbil" in x for x in (said("cat public/assets/img/logo.svg").encode(), said("cat templates/status/500.tmpl").encode(), said("cat public/assets/img/README.md").lower().encode())])
# a remark on a line that was taken away, from before Forgejo kept the lines with it: the page shows the rest
def remark(n):
    P = "repos/drew/sample"; old = b64(b"one\ntwo\nthree\n"); home = json.loads(api(me, "GET", P, None, False)[1])["default_branch"]; api(me, "POST", f"{P}/contents/old-remark-{n}", {"content": old, "message": "x", "branch": home})
    sha = json.loads(api(me, "GET", f"{P}/contents/old-remark-{n}", None, False)[1])["sha"]; api(me, "PUT", f"{P}/contents/old-remark-{n}", {"content": b64(b"one\nthree\n"), "sha": sha, "message": "y", "branch": home, "new_branch": f"old-remark-{n}"})
    k = json.loads(api(me, "POST", f"{P}/pulls", {"title": "old remark", "head": f"old-remark-{n}", "base": home}, False)[1])["number"]
    return k, api(me, "POST", f"{P}/pulls/{k}/reviews", {"event": "COMMENT", "body": "", "comments": [{"path": f"old-remark-{n}", "old_position": 2, "body": "why was this taken away"}]})
k, s = remark(1); seen = lambda: (lambda r: (r[0], "why was this taken away" in r[1]))(page("drew", f"/drew/sample/pulls/{k}/files")); is_("a remark on a line taken away", (200, 200, True), (s, *seen()))
db("UPDATE comment SET patch = '' WHERE id = (SELECT max(id) FROM comment WHERE type = 21)", True); is_("without its lines the page still comes", (200, False), seen()); is_("and the conversation", 200, page("drew", f"/drew/sample/pulls/{k}")[0])
# a folder that holds submodules, with an address, a relative one and none
X = "dcd677cd3e40860bdd27dfbdbf5e3ce46ab03813"; g("switch", "-q", "-c", "modules", "main")
put(".gitmodules", '[submodule "a"]\n\tpath = src/one\n\turl = https://u:secret@example.org/a/one.git\n[submodule "b"]\n\tpath = src/two\n\turl = ../other.git\n[submodule "c"]\n\tpath = src/bad\n\turl = javascript:alert(1)\n')
# and long files: nothing may copy the rest of one for each of its lines (git.cons.io stood still for that on 2026-12-30)
long = "".join(f"line {i} of a file that no colours are known for, as long as many are\n" for i in range(14000)); put("src/long.unknown", long); put("src/long.txi", "@c " + long.replace("line", "@code{line}")); put("src/long.h", "".join(f"#define NAME_{i} (OTHER_{i} + {i}) /* a remark */\n" for i in range(14000)))
g("add", "-A"); [g("update-index", "--add", "--cacheinfo", f"160000,{X},src/{n}") for n in ("one", "two", "bad", "none")]; g("commit", "-qm", "modules", at=T0 + 200); g("push", "-q", url(R, "drew"), "modules")
s, t = page(None, f"/{R}/src/branch/modules/src")[:2]
is_("a folder with submodules", (200, True, True, False, False, 4), (s, f'href="https://example.org/a/one/commit/{X}"' in t, f'/drew/other/commit/{X}"' in t, "secret" in t, "javascript:alert" in t, t.count(">" + X[:10] + "<") + len(re.findall(r"</span>" + X[:10], t))))
def beside(path):                            # => how long it took, and the longest that an ordinary page took meanwhile
    out = []; a = time.time(); h = threading.Thread(target=lambda: out.append((page(None, path)[0], time.time() - a))); h.start(); worst = 0
    while h.is_alive(): b = time.time(); page(None, "/" + R); worst = max(worst, time.time() - b); time.sleep(.05)
    return out[0][0], out[0][1], worst
for n, most in (("src/branch/modules/src/long.unknown", 3), ("src/branch/modules/src/long.txi", 6), ("blame/branch/modules/src/long.h", 9), ("blame/branch/modules/src/long.unknown", 9)):
    s, took, worst = beside(f"/{R}/{n}"); print(f"  {n}: {took:.1f} s, others at most {worst:.1f} s"); is_(f"{n} comes in time, and others beside it", (200, True, True), (s, took < most, worst < 3))
is_("the server lives", 200, page(None, "/" + R)[0])
done()
