#!/usr/bin/env python3
"""repo-writes.py [-v]: writes.py for making repositories, by the pages and by the API: empty ones, with a first commit, from a template, forks. Compares
the answers, what lies on the disk (branches, files, the first commit, git's settings), the rows and the pages. After tools/ref-copy.sh and a fresh port."""
import importlib.util, json, os, re, subprocess, sys, tempfile
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
p = load("pull-writes"); a = load("api-writes"); f = load("release-writes"); w = a.w = f.w = p.w; f.p = p; ask, D, R, N, get, sent, b64 = a.ask, "drew", "robin", None, f.get, f.sent, lambda s: __import__("base64").b64encode(s if isinstance(s, bytes) else s.encode()).decode()
A, B = a.D, a.R
def words(body):                             # of a page: what it says went wrong, and what the form holds
    l = re.findall(r'(?s)<div[^>]*(?:flash-message|negative message)[^>]*>.*?</div>', body) + re.findall(r'<(?:input|textarea)[^>]*name="(?!_csrf|q")[^>]*>[^<]*', body) + re.findall(r'class="field error"|field error', body)
    return "(a page) " + "\n".join(re.sub(r"\s+", " ", re.sub(r"<(?!input|textarea)[^>]*>", "", x)).strip() for x in l)
f.words = words
def form(base, who, path):                   # a page as it is before anything is sent
    r = w.compare.fetch(f.who_asks(base, who), base, path); return r
def sql(what):
    def step(base): subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", what], check=True, capture_output=True); return (0, None, None, "")
    step.__doc__ = "rows: " + what[:80]; return step
def picture(base):                           # drew/mould gets one: nothing here can set it yet
    d = f"{w.SCRATCH}/{w.FOLDER[base]}/data/repo-avatars"; subprocess.run(["podman", "unshare", "sh", "-c", f"mkdir -p {d} && printf picture > {d}/1-abc && chmod -R a+rwX {d}"], check=True); return (0, None, None, "")
def disk(*repos):
    """what lies in a repository's folder; ids of commits as what they hold. logs: Forgejo writes down where branches were"""
    script = r'''cd "$1" || { echo gone; exit; }; g() { git -c safe.directory="*" "$@"; }; ls -A | grep -vx logs | sort | tr "\n" " "; echo; [ -s info/refs ] && cat HEAD; g config --list --file config | sort; cat info/refs; g for-each-ref; for b in $(g for-each-ref --format="%(refname)" refs/heads refs/tags | head -5); do echo "== $b"; g ls-tree -r $b; g log --max-count=3 --format="%an <%ae> %cn <%ce>%n%B" $b; done; g fsck --connectivity-only 2>&1 | grep -v dangling; cat objects/info/alternates 2>/dev/null; true'''
    def step(base):
        out = ""
        for r in repos: out += f"--- {r}\n" + subprocess.run(["podman", "unshare", "sh", "-c", script, "sh", f"{w.SCRATCH}/{w.FOLDER[base]}/git/repositories/{r}.git"], capture_output=True, text=True).stdout
        return (0, None, None, out)
    step.__doc__ = "on the disk: " + " ".join(repos); return step
new = lambda who, name, uid=1, meant=None, **k: sent(who, "/repo/create", {"uid": uid if callable(uid) else str(uid), "repo_name": name, "readme": "Default", "object_format_name": "sha1", "default_branch": "main", **k}, meant)
fork = lambda who, repo, name, uid, meant=None, **k: sent(who, f"/{repo}/fork", {"uid": uid if callable(uid) else str(uid), "repo_name": name, "fork_single_branch": "", **k}, meant)
def stale(step):                             # Forgejo's answer shows the row as it was before its watchers, branch, topics and size were set
    def go(base): r = step(base); return (*r[:3], re.sub(r"(?m)^\.(parent\.)?(watchers_count|default_branch|topics|updated_at|forks_count)\b.*\n?", "", r[3] or ""))
    go.__doc__ = step.__doc__; return go
make = lambda who, name, at="user/repos", meant=None, **k: ask(who, "POST", at, {"name": name, **k}, meant=meant)
gen = lambda who, name, owner="drew", of="drew/mould", meant=None, **k: stale(ask(who, "POST", f"repos/{of}/generate", {"owner": owner, "name": name, **k}, meant=meant))
into = lambda who, repo, meant=None, **k: stale(ask(who, "POST", f"repos/{repo}/forks", k, meant=meant))
G = 4                                        # guild; its number is looked up below
def guild(base): return f.ask(base, "SELECT id FROM user WHERE lower_name = 'guild'")
def hall(base): return f.ask(base, "SELECT id FROM user WHERE lower_name = 'hall'")
def mould(base): return f.ask(base, "SELECT id FROM repository WHERE lower_name = 'mould'")
FILLED = "Name: $REPO_NAME ${REPO_NAME_SNAKE} $REPO_NAME_KEBAB $REPO_NAME_CAMEL $REPO_NAME_PASCAL $REPO_NAME_LOWER $REPO_NAME_UPPER $REPO_NAME_TITLE\nBy: $REPO_OWNER ${REPO_OWNER_UPPER} of $TEMPLATE_OWNER/$TEMPLATE_NAME\n$REPO_DESCRIPTION | $TEMPLATE_DESCRIPTION\n$REPO_LINK $TEMPLATE_LINK $REPO_HTTPS_URL $TEMPLATE_HTTPS_URL\n$YEAR ${MONTH} $DAY $MONTH_ENGLISH ${MONTH_ENGLISH_UPPER}\n$UNKNOWN ${UNKNOWN} $$ $ ${} ${REPO_NAME $REPO_NAMES \\$REPO_NAME 5$\n"
def script(base):                            # what the API can't make: a file that can be run, and a link
    with tempfile.TemporaryDirectory(dir=w.SCRATCH) as d:
        g = lambda *l: subprocess.run(["git", "-c", "user.name=drew", "-c", "user.email=drew@example.test", *l], cwd=d, check=True, capture_output=True, env={**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_DATE": "2026-01-01T00:00:00Z", "GIT_COMMITTER_DATE": "2026-01-01T00:00:00Z"})
        g("clone", "-q", f"http://drew:{w.PASS}@{base[7:]}/drew/mould.git", "."); open(d + "/src/run.sh", "w").write("#!/bin/sh\necho $REPO_NAME\n"); os.chmod(d + "/src/run.sh", 0o755); os.symlink("../top.txt", d + "/src/link")
        g("add", "."); g("commit", "-q", "-m", "A script and a link"); g("push", "-q")
    return (0, None, None, "")
OWN = "# what is filled in\n\n**.md\nsrc/**\n  *.txt  \nbad[\nlink\n${REPO_NAME}/*\n"
def files(*l): return [{"operation": "create", "path": n, "content": b64(t)} for n, t in l]
STEPS = [
  # by the pages
  new(N, "nobody"), new(D, "plain"), new(D, "Plain"), new(D, "with space"), new(D, ""), new(D, ".."), new(D, "x.wiki"), new(D, "x.GIT"), new(D, "-"), new(D, "n" * 101), new(D, "long", description="d" * 2049), new(D, "branch", default_branch="a..b"),
  new(D, "branch", default_branch="b" * 101), new(D, "for robin", 2), new(D, "for-robin", 2), new(D, "no-uid", 0), new(D, "far-uid", 9999), new(R, "for-guild", guild, private="on", description="For the *guild*, by robin"), new(R, "for-hall", hall),
  new(D, "  Full.One_ ", private="on", description="All <b>of</b> it", auto_init="on", gitignores="Go,Python", license="MIT", issue_labels="Advanced", default_branch="trunk/one", template="on"),
  new(D, "told", description="A *b* :tada: \U0001f389 <i class=x>i</i> <script>s</script> <a href='https://a.test/x?a=1&b' target=_blank onclick=x>a</a> <a href='javascript:x'>j</a> <a href='/rel'>r</a> <img src=x class=emoji> `<b>` https://b.test/y. <h1>h</h1> <span class=emoji>s</span> <code>c</code> &lt;b&gt; :gitea:"),
  new(D, "hall-one", hall, auto_init="on", license="0BSD", gitignores="", issue_labels="Default", default_branch=""), new(D, "sixty-four", object_format_name="sha256", auto_init="on", license="BSD-4-Clause"), new(R, "gpl", 2, auto_init="on", license="GPL-3.0-or-later"),
  new(D, "ignored", license="MIT", gitignores="Go"), new(D, "bad-licence", auto_init="on", license="../../x", meant=(500, 200)), new(D, "bad-labels", issue_labels="nope", meant=(500, 200)),
  disk("drew/plain", "drew/full.one_", "hall/hall-one", "drew/sixty-four", "robin/gpl", "guild/for-guild", "drew/bad-licence", "drew/bad-labels"), f.rest,
  # by the API
  make(N, "x"), make(A, None), make(A, "a b"), make(A, "a" * 101), make(A, "."), make(A, "x.atom"), make(A, "x", description="d" * 2049), make(A, "x", default_branch="a b"), make(A, "x", object_format_name="sha1024"), make(A, "x", issue_labels="nope", meant=(422, 422)), make(A, "x", auto_init=True, readme="nope"),
  make(A, "api-plain"), make(A, "api-plain"), make(A, "Api-Full", private=True, description="By the API", auto_init=True, gitignores="Rust", license="Apache-2.0", issue_labels="Default", default_branch="dev", template=True, trust_model="committer"), make(B, "api-one", auto_init=True, trust_model="collaborator"), make(B, "api-two", trust_model="what"),
  make(A, "x", auto_init=True, license="nope", meant=(500, 422)), make(A, "x", auto_init=True, gitignores="nope", meant=(500, 422)), make(A, "x", object_format_name="md5", meant=(500, 422)),
  make(A, "of-guild", "orgs/guild/repos", auto_init=True), make(B, "of-guild-2", "orgs/guild/repos", private=True), make(B, "x", "orgs/hall/repos"), make(B, "of-hall", "org/hall/repos"), make(A, "of-hall", "org/hall/repos"), make(A, "x", "orgs/nobody/repos"), make(A, "x", "orgs/robin/repos"), make(N, "x", "orgs/guild/repos"), make(B, "x", "orgs/cellar/repos"),
  disk("drew/api-plain", "drew/api-full", "robin/api-one", "guild/of-guild", "guild/of-guild-2", "hall/of-hall"), f.rest,
  # a template
  make(A, "mould", description="The mould", template=True, auto_init=True, default_branch="base", issue_labels="Default"),
  ask(A, "POST", "repos/drew/mould/contents", {"message": "Files", "files": files((".forgejo/template", OWN), ("read.md", FILLED), ("src/${REPO_NAME_SNAKE}.c", FILLED), ("src/deep/$REPO_OWNER.h", "$REPO_NAME\n"), ("top.txt", "$REPO_NAME\n"), ("deep/not.txt", "$REPO_NAME\n"), ("kept.c", "$REPO_NAME\n"), ("bytes.md", b"\xff\xfe\x00$REPO_NAME\xe9\n"), ("${REPO_NAME}/x", "in\n"), (".gitea/template", "kept.c\n"))}),
  script, f.rest,
  ask(A, "POST", "repos/drew/mould/branches", {"new_branch_name": "other"}), sql("INSERT INTO topic (name, repo_count, created_unix, updated_unix) VALUES ('gerbil', 1, 1, 1), ('forge', 1, 1, 1)"), sql("INSERT INTO repo_topic (repo_id, topic_id) SELECT r.id, t.id FROM repository r, topic t WHERE r.lower_name = 'mould' AND t.name IN ('gerbil', 'forge')"),
  sql("INSERT INTO webhook (repo_id, owner_id, is_system_webhook, url, http_method, content_type, secret, events, is_active, type, meta, last_status, created_unix, updated_unix) SELECT id, 0, FALSE, 'http://example.test/hook', 'POST', 1, 's', '{\"push_only\":true}', TRUE, 'forgejo', '', 1, 1, 1 FROM repository WHERE lower_name = 'mould'"),
  sql("UPDATE repository SET topics = '[\"forge\",\"gerbil\"]' WHERE lower_name = 'mould'"), picture, sql("UPDATE repository SET avatar = '1-abc' WHERE lower_name = 'mould'"), ask(A, "POST", "repos/drew/mould/branch_protections", {"rule_name": "base", "required_approvals": 2, "enable_push": True}), f.rest,
  gen(A, "made", git_content=True, description="Made of it"), gen(A, "made", git_content=True), gen(A, "Made-All.of_it", git_content=True, topics=True, webhooks=True, avatar=True, labels=True, protected_branch=True, private=True, default_branch="first"), gen(A, "made-bare", topics=True), gen(A, "made-named", labels=True, default_branch="named"),
  gen(A, "x"), gen(A, "x", of="drew/sample", git_content=True), gen(A, "a b", git_content=True), gen(A, "..", git_content=True), gen(B, "x", git_content=True), gen(B, "robins", "robin", git_content=True), gen(B, "guilds", "guild", git_content=True), gen(B, "x", "hall", git_content=True), gen(A, "for-robin", "robin", git_content=True), gen(A, "x", "nobody", git_content=True), gen(N, "x", git_content=True),
  gen(B, "x", "robin", of="drew/api-full", git_content=True), gen(A, "of-empty", of="drew/full.one_", git_content=True, labels=True), new(D, "page-made", repo_template=mould, git_content="on", labels="on", description="By the page"), new(D, "page-none", repo_template=mould), new(D, "page-no", repo_template="1", git_content="on"), new(R, "page-gone", 2, repo_template="99999", git_content="on"),
  disk("drew/made", "drew/made-all.of_it", "drew/made-bare", "drew/made-named", "robin/robins", "guild/guilds", "robin/for-robin", "drew/of-empty", "drew/page-made"), f.rest,
  # forks
  fork(N, "drew/sample", "sample", 2), fork(R, "drew/sample", "", 2, meant=(200, 200)), fork(R, "drew/sample", "my.wiki", 2), fork(R, "drew/sample", "sample", 1), fork(R, "drew/sample", "sample", hall), fork(R, "drew/sample", "gpl", 2), fork(R, "drew/sample", "My-Sample", 2, description="Mine"), fork(R, "drew/sample", "again", 2), fork(R, "drew/talk", "talk", 2),
  fork(D, "drew/sample", "self", 1), fork(D, "drew/sample", "sample", hall), fork(D, "drew/sample", "guild-sample", guild), fork(R, "robin/my-sample", "x", guild), fork(R, "drew/empty", "x", 2), fork(R, "drew/full.one_", "x", 2), fork(D, "robin/my-sample", "back", 1), fork(R, "drew/mould", "one-branch", 2, fork_single_branch="other"), fork(D, "robin/robins", "of-none", 1, fork_single_branch="nowhere", meant=(500, 200)), f.rest,
  into(N, "drew/shelf"), into(B, "drew/shelf"), into(B, "drew/shelf"), into(B, "drew/diffs", name="Other-Diffs"), into(B, "drew/markdown", organization="guild"), into(B, "drew/markdown", organization="nobody"), into(B, "drew/markdown", organization="drew"), into(A, "guild/closed"), into(B, "guild/closed", name="closed"), into(A, "guild/closed", organization="hall", name="closed-too"),
  into(B, "drew/api-full"), into(B, "drew/hollow"), into(A, "robin/other-diffs", name="back"), into(B, "robin/other-diffs", name="twice"), into(B, "drew/mould", name="a b", meant=(409, 422)), into(A, "robin/api-one", name="a b", meant=(500, 422)), into(A, "robin/api-one", name="..", meant=(500, 422)),
  disk("robin/my-sample", "hall/sample", "guild/guild-sample", "robin/one-branch", "robin/shelf", "robin/other-diffs", "guild/markdown", "drew/closed", "robin/closed", "hall/closed-too", "robin/hollow"),
  *[ask(who, "GET", f"repos/{r}/forks", meant=(200, 200) if (who, r) == (A, "guild/closed") else None) for who in (A, B, N) for r in ("drew/sample", "guild/closed", "drew/empty", "drew/talk")], ask(A, "GET", "repos/drew/sample/forks?limit=1&page=2"),
  ask(A, "GET", "repos/drew/made-all.of_it"), ask(B, "GET", "repos/robin/my-sample"),
  # finding them
  *[get(who, "/repo/search" + q) for who in (D, R, N) for q in ("", "?q=made", "?q=made&template=1", "?template=true&limit=3", "?uid=1&sort=updated&order=desc&count_only=1", "?mode=fork&sort=alpha", "?mode=x", "?sort=x", "?sort=alpha&order=x", "?uid=2&exclusive=1&sort=id")],
  *[get(who, x) for who in (D, R, N) for x in ("/repo/fork/1", "/repo/fork/9999", "/repo/fork/5")],
  # what else: an account that may make one more only, and one that may make none
  sql("UPDATE user SET max_repo_creation = num_repos + 1 WHERE lower_name = 'robin'"), new(R, "last-one", 2), new(R, "one-more", 2), make(B, "one-more", meant=(500, 409)), get(R, "/repo/create"), sql("UPDATE user SET max_repo_creation = 0 WHERE lower_name = 'robin'"), new(R, "one-more", 2), get(R, "/repo/create"),
  # what only one of them does: Forgejo doesn't know the branches of what a template made until somebody looks; it counts languages at once and sends hooks
  sql("DELETE FROM branch WHERE repo_id IN (SELECT id FROM repository WHERE template_id > 0)"), sql("DELETE FROM language_stat WHERE repo_id IN (SELECT id FROM repository WHERE lower_name IN ('mould', 'one-branch'))"), sql("UPDATE webhook SET last_status = 0, updated_unix = 1"),
  p.even,
]
STEPS = [s for s in STEPS if s]
def level(base):                             # PostgreSQL doesn't give back the numbers of what was undone, and Forgejo begins to make what the port refuses first: the next number is the same on both sides again
    subprocess.run(["podman", "exec", "forgerbil-pg", "psql", "-U", "gitea", "-q", "-At", "-v", "ON_ERROR_STOP=1", w.FOLDER[base], "-c", "SELECT setval('repository_id_seq', (SELECT max(id) FROM repository))"], check=True, capture_output=True); return (0, None, None, "")
if os.environ.get("FORGERBIL_PG"): STEPS = [x for s in STEPS for x in (level, s)]
PAGES = ["/repo/create", "/repo/create?org=9999", "/repo/create?template_id=1", "/drew/sample/fork", "/robin/talk/fork", "/drew/empty/fork", "/robin/gpl/fork", "/drew/sample/forks", "/drew/empty/forks", "/drew/sample/forks?page=2", "/drew/plain", "/drew/told", "/drew/full.one_", "/hall/hall-one", "/drew/sixty-four", "/drew/made", "/drew/made-all.of_it", "/drew/made-bare",
  "/robin/my-sample", "/robin/shelf", "/robin/shelf/releases", "/robin/shelf/tags", "/drew/full.one_/labels", "/drew/sample", "/", "/drew/sample/compare/main...robin/My-Sample:main", "/robin/my-sample/pulls", "/robin/one-branch/src/branch/other", "/robin/talk", "/guild/guilds"]
TABLES = ["repository", "repo_unit", "access", "watch", "action", "branch", "release", "label", "team_repo", "collaboration", "user", "topic", "repo_topic", "language_stat", "protected_branch", "webhook", "repo_redirect", "notification"]
inner = w.LABEL; w.LABEL = lambda folder, text: re.sub(r"\b[0-9a-f]{64}\b", "SHA-256", inner(folder, text))
if __name__ == "__main__":
    w.IGNORED = w.IGNORED + ("rands", "salt", "passwd", "last_login_unix", "diff_view_style", "language", "pushed_unix")
    sys.exit(w.main(STEPS, TABLES, PAGES, p.before))
