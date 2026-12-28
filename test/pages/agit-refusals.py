#!/usr/bin/env python3
"""agit-refusals.py [modules | image]: what pushing without a fork, maintainers' pushes to a fork, asking teams, reporting content and inviting people
must not do or tell. Starts the port itself, on fresh copies of the reference's data with test/data/make-tokens.py, make-orgs.py and make-fork.py."""
import importlib.util, os, re, subprocess, sys
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("tries", os.path.join(os.path.dirname(os.path.abspath(__file__)), "tries.py")); t = importlib.util.module_from_spec(s); s.loader.exec_module(t)
is_, db, page, api, git, url, start, sh, State, B, TOKENS = t.is_, t.db, t.page, t.api, t.git, t.url, t.start, t.sh, t.State, t.B, t.TOKENS; T = "/drew/talk"; A = "repos/drew/talk/"
settings = "\n[moderation]\nENABLED = true\n[service]\nADD_MEMBERS_BY_INVITATIONS = true\n"
start(settings)
refs = lambda repo="drew/talk": sh(f"git -c safe.directory='*' -C {repo}.git for-each-ref")
def run(*a): r = subprocess.run(["git", "-C", t.work.name + "/c", "-c", "user.name=x", "-c", "user.email=x@example.test", *a], capture_output=True, text=True, env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0")); return r.returncode, r.stderr
def push(who, repo, *what, secret=None): return run("push", url(repo, who, secret), *what)
def refused(name, words, *a, **k):
    was = refs(), db("SELECT count(*), max(id) FROM pull_request"); code, said = push(*a, **k); is_(name, (True, True), (code != 0, words in said)) if words not in said or not code else is_(name, 0, 0)
    is_("nothing moved: " + name, was, (refs(), db("SELECT count(*), max(id) FROM pull_request")))
def commit(name): open(f"{t.work.name}/c/{name}", "w").write(name + "\n"); run("add", "."); is_("commit " + name, 0, run("commit", "-q", "-m", "Adds " + name)[0])
subprocess.run(["git", "clone", "-q", url("drew/talk", "drew"), t.work.name + "/c"], check=True); run("checkout", "-q", "-B", "w", "origin/main"); commit("a.txt")

# who only reads
for what in ("HEAD:refs/heads/new", "HEAD:refs/tags/new", "HEAD:refs/heads/main", ":refs/heads/main", ":refs/tags/v1", "HEAD:refs/notes/x", "HEAD:refs/for", "HEAD:refs/heads/refs/for/main/x"): refused("kim pushes " + what, "", "kim", "drew/talk", what)
refused("a branch beside a proposal takes both", "not allowed", "kim", "drew/talk", "HEAD:refs/for/main/both", "HEAD:refs/heads/new")
for what in ("HEAD:refs/pull/30/head", "HEAD:refs/pull/30/merge", "HEAD:refs/pull/999/head", "HEAD:refs/pull/0/head", ":refs/pull/30/head", "HEAD:refs/pull/x"): refused("kim pushes " + what, "", "kim", "drew/talk", what)
for what in ("HEAD:refs/for/nowhere/x", ":refs/for/main/x", "HEAD:refs/for/main", "HEAD:refs/for/main/a..b", "HEAD:refs/for/main/" + "x" * 230, "HEAD:refs/for/"): refused("kim proposes " + what[:50], "", "kim", "drew/talk", what)
is_("nobody without a name", True, push(None, "drew/talk", "HEAD:refs/for/main/x")[0] != 0); refused("nor of what they can't see", "not found", "kim", "drew/secret", "HEAD:refs/for/main/x")
refused("a token that only reads", "", "kim", "drew/talk", "HEAD:refs/for/main/x", secret=TOKENS["read-repo"]); refused("nothing in it", "already contains", "kim", "drew/talk", "origin/main:refs/for/main/x")
is_("a proposal", 0, push("kim", "drew/talk", "HEAD:refs/for/main/mine", "-o", "title=<script>alert(1)</script>", "-o", "description=x <img src=x onerror=alert(1)>")[0]); n = db("SELECT \"index\" FROM issue WHERE is_pull = 1 AND poster_id = 7 ORDER BY id DESC LIMIT 1")
x = page("drew", f"{T}/pulls/{n}")[1]; is_("no HTML of a push's", (False, False, True), ("<script>alert(1)" in x, "<img src=x onerror" in x, "&lt;script&gt;alert(1)" in x))
is_("its branch is nobody's", "", sh("git -c safe.directory='*' -C drew/talk.git for-each-ref refs/heads/kim")); is_("nor offered to be deleted", False, f"{T}/pulls/{n}/cleanup" in x)
for who, what in (("robin", "HEAD:refs/for/main/kim/mine"),): commit("b.txt"); is_("another's topic is one's own", 0, push(who, "drew/talk", what)[0]); is_("not kim's", "2", db("SELECT count(*) FROM pull_request WHERE flow = 1")); is_("in their name", "robin/kim/mine", db("SELECT head_branch FROM pull_request ORDER BY id DESC LIMIT 1"))
db("DELETE FROM collaboration WHERE user_id = 2 AND repo_id = 5; DELETE FROM access WHERE user_id = 2 AND repo_id = 5", True)
refused("robin pushes kim's", "", "robin", "drew/talk", f"HEAD:refs/pull/{n}/head")
is_("kim pushes it by its number", 0, push("kim", "drew/talk", f"HEAD:refs/pull/{n}/head")[0]); commit("c.txt")
run("checkout", "-q", "-B", "other", "origin/main"); commit("d.txt"); refused("not what doesn't follow", "", "kim", "drew/talk", "HEAD:refs/for/main/mine"); run("checkout", "-q", "w")
page("drew", f"{T}/pulls/{n}/comments", {"content": "", "status": "close"}); refused("nor a closed one", "", "kim", "drew/talk", f"HEAD:refs/pull/{n}/head")
db("INSERT INTO forgejo_blocked_user (block_id, user_id, created_unix) VALUES (7, 1, 1)", True); refused("who is blocked", "", "kim", "drew/talk", "HEAD:refs/for/main/blocked"); db("DELETE FROM forgejo_blocked_user", True)
db("UPDATE repository SET is_archived = 1 WHERE id = 5", True); refused("an archived repository", "", "kim", "drew/talk", "HEAD:refs/for/main/late"); db("UPDATE repository SET is_archived = 0 WHERE id = 5", True)
db("UPDATE repo_unit SET type = 99 WHERE repo_id = 5 AND type = 3", True); refused("without pull requests", "", "kim", "drew/talk", "HEAD:refs/for/main/none"); db("UPDATE repo_unit SET type = 3 WHERE repo_id = 5 AND type = 99", True)
refused("a repository made private by a push", "", "drew", "drew/talk", "-o", "repo.private=true", "HEAD:refs/heads/opt"); is_("it isn't", "0", db("SELECT is_private FROM repository WHERE id = 5"))
for path in ("push", "receive"): was = refs(); is_(f"the hook's own address {path}", [False, False], [x.split("\n")[0].strip() == "ok" for x in (page("drew", "/api/internal/" + path, b"0000")[1], page(None, "/api/internal/" + path, b"x\n00000000")[1])]); is_("and nothing moves", was, refs())
def quiet(): return t.db("SELECT count(*) FROM pull_request WHERE status = 1 AND has_merged = 0")

# maintainers in a fork
P = lambda fork, **k: api("robin-all", "POST", A + "pulls", {"head": "robin:from-fork", "base": "main", "title": "From the fork"}, False)
st, body = P(0); is_("a pull request from the fork", 201, st); m = re.search(r'"number":\s*(\d+)', body)[1]
is_("allowed by who opened it", 201, api("robin-all", "PATCH", f"{A}pulls/{m}", {"allow_maintainer_edit": True})); is_("not by who doesn't write there", 403, api("kim-all", "PATCH", f"{A}pulls/{m}", {"allow_maintainer_edit": True}))
run("fetch", "-q", url("robin/talk", "robin"), "from-fork"); run("checkout", "-q", "-B", "ff", "FETCH_HEAD"); commit("by-drew.txt")
db("UPDATE user SET is_admin = 0 WHERE id = 1", True)   # drew is an administrator, who may everything
def fork(name, who, *what):
    was = refs("robin/talk"); code, _ = push(who, "robin/talk", *what); is_("in the fork: " + name, (True, was), (code != 0, refs("robin/talk")))
fork("a stranger", "kim", "HEAD:from-fork"); fork("another branch", "drew", "HEAD:other"); fork("a tag", "drew", "HEAD:refs/tags/x"); fork("its home", "drew", "HEAD:main"); fork("both at once", "drew", "HEAD:from-fork", "HEAD:other")
is_("the maintainer, there", 0, push("drew", "robin/talk", "HEAD:from-fork")[0]); fork("deleting it", "drew", ":from-fork")
is_("no rights besides", [404, 404, 403], [page("drew", "/robin/talk/settings")[0], page("drew", "/robin/talk/_new/other")[0], api("all", "POST", "repos/robin/talk/contents/x.txt", {"content": "eA==", "branch": "other"})])
commit("again.txt"); api("robin-all", "PATCH", f"{A}pulls/{m}", {"allow_maintainer_edit": False}); fork("when it isn't allowed any more", "drew", "HEAD:from-fork"); api("robin-all", "PATCH", f"{A}pulls/{m}", {"allow_maintainer_edit": True})
api("robin-all", "PATCH", f"{A}pulls/{m}", {"state": "closed"}); fork("when it is closed", "drew", "HEAD:from-fork"); db("UPDATE user SET is_admin = 1 WHERE id = 1", True)

# teams
is_("no team of another's", (True, "0"), (api("all", "POST", f"{A}pulls/30/requested_reviewers", {"team_reviewers": ["coders"]}) < 500, db("SELECT count(*) FROM review WHERE reviewer_team_id > 0"))); is_("nor by its number", True, page("drew", T + "/issues/request_review", {"action": "attach", "id": "-7", "issue_ids": "30"})[0] >= 400 or db("SELECT count(*) FROM review WHERE reviewer_team_id > 0") == "0")

# what is wrong with a CODEOWNERS file: a hidden organisation is as one that isn't there
sign = lambda org: api("all", "POST", A + "contents/docs/CODEOWNERS", {"content": t.b64(f".* @{org}/owners\n"), "branch": "main", "new_branch": "owned-" + org}); faulty = lambda org: re.findall(r"incorrect codeowner \w+|no users/groups matched", page("kim", f"{T}/src/branch/owned-{org}/docs/CODEOWNERS")[1])
is_("two files", (201, 201), (sign("cellar"), sign("nowhere"))); is_("the same is said of both", (True, True), (bool(faulty("nowhere")), faulty("cellar") == faulty("nowhere")))

# reports
S = State("abuse_report abuse_report_shadow_copy"); R = lambda who, kind, id, **k: page(who, "/report_abuse", {"content_id": id, "content_type": kind, "abuse_category": "2", "remarks": "Long enough to be taken as words.", **k})
secret = db("SELECT id FROM issue WHERE repo_id = 2 LIMIT 1") or "0"
for who, kind, id in (("robin", 2, 2), ("robin", 3, secret), ("kim", 2, 15), ("kim", 4, 0), ("kim", 9, 1), ("kim", 1, 7), ("kim", 1, "1 OR 1"), ("kim", 1, "9" * 40)): R(who, kind, id); S.unchanged(f"{who} reports {kind} {id}")
plain = db("SELECT id FROM comment WHERE type NOT IN (0, 21, 22, 32) LIMIT 1"); R("kim", 4, plain); S.unchanged("what has no words"); R("kim", 1, 1, abuse_category="7"); S.unchanged("an unknown kind of abuse")
is_("a visitor is sent to sign in", (303, "/user/login"), (lambda x: (x[0], x[2]))(R(None, 1, 1))); S.unchanged("a visitor")
is_("from another site", True, page("kim", "/report_abuse", {"content_id": 1, "content_type": 1, "abuse_category": 2, "remarks": "Long enough to be taken as words."}, Origin="https://evil.test")[0] >= 400); S.unchanged("another site")
evil = "<img src=x onerror=alert(1)> and more words"; R("kim", 1, 2, remarks=evil); is_("a report", "1", db("SELECT count(*) FROM abuse_report")); R("kim", 1, 2); is_("once only", "1", db("SELECT count(*) FROM abuse_report"))
for path in ("/admin/moderation/reports", "/admin/moderation/reports/type/1/id/2"): x = page("drew", path)[1]; is_("no HTML of a report's", (False, True), ("<img src=x" in x, "&lt;img" in x)); is_("not for others", [403, 303], [page(w, path)[0] for w in ("robin", None)])
S.now(); F = lambda **k: {"content_type": 1, "content_id": 2, **k}
is_("only administrators act", [403, 303], [page(w, "/admin/abuse_reports/act", F(report_action=1, content_action=2))[0] for w in ("robin", None)]); is_("an action of another kind", 400, page("drew", "/admin/abuse_reports/act", F(content_action=5))[0]); is_("no numbers", 400, page("drew", "/admin/abuse_reports/act", F(content_action="x"))[0])
for f in ({"content_id": 1, "content_action": 2}, {"content_id": 1, "content_action": 1}): page("drew", "/admin/abuse_reports/act", F(**f)); is_("not oneself", "0", db("SELECT prohibit_login FROM user WHERE id = 1"))
S.unchanged("wrong actions"); db("UPDATE user SET is_admin = 1 WHERE id = 2", True); page("drew", "/admin/abuse_reports/act", F(content_action=2, report_action=1)); is_("no administrator", "1", db("SELECT count(*) FROM user WHERE id = 2")); db("UPDATE user SET is_admin = 0 WHERE id = 2", True)
page("drew", "/admin/abuse_reports/act", F(content_action=1)); is_("who is suspended gets nothing", [403, True], [api("robin-all", "GET", "user"), push("robin", "robin/talk", "HEAD:refs/heads/late")[0] != 0]); db("UPDATE user SET prohibit_login = 0 WHERE id = 2", True); t.openers.clear(); t.openers[None] = t.urllib.request.build_opener(t.w.Stay())

# invitations: kim isn't in cellar
add = lambda who, team, name, org="cellar": page(who, f"/org/{org}/teams/{team}/action/add", {"uname": name}); count = lambda: db("SELECT count(*) FROM team_invite"); inside = lambda: db("SELECT count(*) FROM team_user WHERE team_id = 11 AND uid = 7")
is_("only owners invite", [404, 404, "0"], [add("kim", "coders", "robin", "guild")[0], add("robin", "keepers", "kim")[0], count()]); add("drew", "keepers", "kim"); is_("an invitation, not a member", ("1", "0"), (count(), inside()))
is_("the API invites too, and once", (True, "1", "0"), (api("all", "PUT", "teams/11/members/kim") < 500, count(), inside()))
tok = db("SELECT token FROM team_invite"); L = "/org/invite/" + tok; is_("a long secret", True, len(tok) >= 22); is_("whose it isn't", [404, 404, 404], [page("robin", L)[0], page("robin", L, {})[0], page("robin", L + "/decline", {})[0]]); is_("a visitor signs in", 303, page(None, L, {})[0]); is_("it is still there", "1", count())
is_("the secret is shown to nobody else", [False] * 3, [tok in page(w, p)[1] for w, p in (("drew", "/org/cellar/teams/keepers"), ("drew", "/cellar"), ("drew", "/org/cellar/members"))]); is_("nor unknown ones", [404] * 4, [page("kim", "/org/invite/" + x)[0] for x in ("x", "%00", "'", tok[:-1])]); is_("only POST takes it", (200, "0"), (page("kim", L)[0], inside()))
is_("from another site", True, page("kim", L, {}, Origin="https://evil.test")[0] >= 400); db("UPDATE team_invite SET expiry_unix = 1", True); is_("not when it is over", [404, 404], [page("kim", L)[0], page("kim", L, {})[0]]); db("UPDATE team_invite SET expiry_unix = NULL", True)
is_("then kim takes it", (303, "1", "0"), (page("kim", L, {})[0], inside(), count())); is_("once", 404, page("kim", L, {})[0])
is_("no mail, no invitation by address", "0", (add("drew", "keepers", "a@example.test"), count())[1])

# without reports
start(); is_("nothing of it when it is off", [404, 404, 404, 404], [page("kim", "/report_abuse?type=user&id=2")[0], page("kim", "/report_abuse", {"content_id": 2})[0], page("drew", "/admin/moderation/reports")[0], page("drew", "/admin/abuse_reports/act", F(report_action=1))[0]])
is_("nor offered", False, "report_abuse" in page("kim", "/robin")[1])
t.done()
