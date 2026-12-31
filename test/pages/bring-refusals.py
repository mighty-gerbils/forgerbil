#!/usr/bin/env python3
"""bring-refusals.py [modules | image]: other forges that lie, lead astray or never end (forges.py's third), when a repository is brought here with its
issues; tokens go nowhere else; nobody here gets words put into their mouth. Alone: it starts the port (3018)."""
import json, os, re, sys, time
from html.parser import HTMLParser
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
ALL = {k: True for k in "wiki issues pull_requests labels milestones releases".split()}; ON = {k: "on" for k in ALL}; BAD = "http://localhost:18103/bad/"; TOKEN = "s3cret-Token"
def forges():
    pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", "forgerbil-dev"], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
    inside = [] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]
    p = subprocess.Popen([*inside, sys.executable, "-I", os.path.dirname(os.path.abspath(__file__)) + "/forges.py"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); p.stdout.readline(); return p, lambda: json.loads(subprocess.run([*inside, "curl", "-s", "http://localhost:18103/seen"], capture_output=True, text=True).stdout)
class Live(HTMLParser):                      # what of a page a browser would run or fetch that no page of ours has; the same words escaped (a comment's text to edit) are fine
    def __init__(self, body): super().__init__(); self.found = [x for x in ("<script>alert", "<script>1", "<img src=x", '"><script>') if x in body]; self.script = False; self.feed(body); self.close()
    def handle_starttag(self, tag, attrs):
        self.script = tag == "script"
        for k, v in attrs:
            v = (v or "").strip(); own = tag == "script" and k == "onerror" and v.startswith("alert('Failed to load asset files")
            if k.startswith("on") and not own or re.sub(r"[\0-\x20]", "", v).lower().startswith("javascript:") or (tag, k, v) == ("img", "src", "x"): self.found.append((tag, k, v[:80]))
    def handle_endtag(self, tag): self.script = self.script and tag != "script"
    def handle_data(self, d):
        if self.script and d.strip().startswith("alert("): self.found.append(("script", d[:80]))
live = lambda body: Live(body).found
is_("what is live is found", 7, sum(len(live(x)) for x in ("<script>alert(1)</script>", "<b onclick=x>", "<img src=x>", "<a href='java\nscript:x'>", "<p title=\"\"><script>\">"))); is_("what is escaped isn't", [], live("<div>&lt;b onclick=x&gt; &lt;script&gt;alert(1)&lt;/script&gt;</div>"))
def bring(service, addr, name, who="all", **k): return api(who, "POST", "repos/migrate", {"service": service, "clone_addr": addr, "repo_name": name, **{**ALL, **k}}, False)
start(); st = State("repository issue comment task release label"); p, _ = forges()
for s in ("github", "gitea", "gitlab", "gogs", "forgejo", "gitbucket"): is_(f"nothing inside is asked as {s}", 422, bring(s, "http://localhost:18101/octo/cat", "bad")[0])
for x in ("https://example.test", "https://example.test/x", "/etc", "file:///etc/x/y", "git://example.test/a/b", "https://example.test/a/..", "https://example.test/%2e%2e/x", "https://u:p@example.test/a/b"): is_(f"no repository's address {x}", True, bring("gitea", x, "bad")[0] in (400, 422)); is_(f"nor by the page {x}", 200, page("drew", "/repo/migrate", {"service": "3", "uid": "1", "clone_addr": x, "repo_name": "bad"})[0])
for s, x in (("onedev", "http://localhost:18104/cat"), ("codebase", "http://localhost:18105/pets/cat"), ("pagure", "http://localhost:18106/cat"), ("bitbucketdc", "http://localhost:18107/scm/cats/cat.git")): is_(f"nothing inside is asked as {s}", 422, bring(s, x, "bad")[0])
for s, n, l in (("onedev", 6, ("", "/projects", "/a/b/c", '/a"b', "/%2e%2e")), ("codebase", 8, ("", "/x", "/a/b/c", "/a/..", "/%2e%2e/x")), ("pagure", 10, ("", "/a/b/c", "/..", "/a%2fb")), ("bitbucketdc", 11, ("", "/a/b", "/scm/a", "/scm/a/b/c", "/scm/../b", "/scm/a/%2e%2e"))):
    for x in l: is_(f"no {s} address {x}", True, bring(s, "https://example.test" + x, "bad")[0] in (400, 422)); is_(f"nor by the page {s} {x}", 200, page("drew", "/repo/migrate", {"service": str(n), "uid": "1", "clone_addr": "https://example.test" + x, "repo_name": "bad"})[0])
is_("no unknown service by the page", 400, page("drew", "/repo/migrate", {"service": "99", "uid": "1", "clone_addr": "https://example.test/x/y", "repo_name": "bad"})[0]); is_("no unknown service", 422, bring("x", "https://example.test/x/y", "bad")[0]); st.unchanged("what can't be brought"); p.stdin.close()
start("[server]\nROOT_URL = http://localhost:3000/\n[migrations]\nALLOW_LOCALNETWORKS = true\nALLOW_UNENCRYPTED = true\nALLOWED_DOMAINS = localhost\nMAX_ATTEMPTS = 1\n"); p, seen = forges()
IN = "http://localhost:" + ("3000" if mode == "image" else "3018"); st = State("repository issue comment release label milestone attachment review pull_request")
for kind in ("inside", "deep", "big", "text", "slow"):
    a = time.time(); r = bring("gitea", BAD + kind, "bad"); is_(f"{kind}: refused", 422, r[0]); is_(f"{kind}: in time", True, time.time() - a < 100); is_(f"{kind}: the server lives", 200, api(None, "GET", "version"))
for s in ("github", "gitlab", "gogs"): is_(f"no {s} there", 422, bring(s, BAD + "text", "bad")[0])
is_("a wrong token is said", True, "Authentication failed" in bring("github", "http://localhost:18101/octo/cat", "bad", auth_token="wrong")[1]); is_("a token with a line's end", 422, bring("gitea", BAD + "local", "bad", auth_token="a\r\nX-Evil: 1")[0]); st.unchanged("what failed leaves nothing")
for kind, words in (("endless", "too long"), ("tables", "too many parts")): a = time.time(); r = bring("gitea", BAD + kind, "bad"); is_(f"{kind}: refused, with why", (422, True), (r[0], words in r[1])); is_(f"{kind}: in time", True, time.time() - a < 100); is_(f"{kind}: the server lives", 200, api(None, "GET", "version"))
st.unchanged("lists without an end")
# a "forge" made of files in somebody's own packages isn't this server, though its address begins so
forged = {"id": 1, "login": "drew"}; when = {"created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z"}; git("init", "-q", "-b", "main", "forged"); git("-C", "forged", "commit", "-q", "--allow-empty", "-m", "x"); git("-C", "forged", "repack", "-adq"); git("-C", "forged", "update-server-info"); top = f"{work.name}/forged/.git"
files = {"g/o/n/HEAD": b"ref: refs/heads/main\n", "g/o/n/info/refs": open(top + "/info/refs", "rb").read(), "g/o/n/objects/info/packs": open(top + "/objects/info/packs", "rb").read(), **{f"g/o/n/objects/pack/{f}": open(f"{top}/objects/pack/{f}", "rb").read() for f in os.listdir(top + "/objects/pack") if f.endswith((".pack", ".idx"))}}; files.update({k.replace("g/o/n/", "g/o/n.git/"): v for k, v in files.items()})
files.update({f"g/api/v1/{k}": json.dumps(v).encode() for k, v in {"settings/api": {"max_response_items": 50}, "repos/o/n": {"id": 1, "name": "n", "full_name": "o/n", "description": "", "default_branch": "main"}, "repos/o/n/issues": [{"id": 1, "number": 1, "title": "Forged", "body": "I, drew", "user": forged, "state": "open", **when}], "repos/o/n/issues/1/comments": [{"id": 1, "body": "me again", "user": forged, **when}]}.items()})
def packed(path, b):
    q = urllib.request.Request(f"{B}/api/packages/kim/maven/{path}", b, {"Authorization": "Basic " + b64("kim:" + w.PASS)}, method="PUT")
    try: return urllib.request.urlopen(q, timeout=30).status
    except urllib.error.HTTPError as e: return e.code
is_("files for it", {201}, {packed(k, v) for k, v in files.items()}); r = bring("gitea", IN + "/api/packages/kim/maven/g/o/n", "forged", who="kim-all", wiki=False, pull_requests=False, labels=False, milestones=False, releases=False); is_("it comes", (201, ""), (r[0], "" if r[0] == 201 else r[1][:300]))
is_("but nobody here said it", "-1|drew|-1|drew", db("SELECT issue.poster_id, issue.original_author, comment.poster_id, comment.original_author FROM issue JOIN comment ON comment.issue_id = issue.id AND comment.type = 0 WHERE issue.name = 'Forged'")); api("kim-all", "DELETE", "repos/kim/forged"); st.now()
# where it says the code is, elsewhere or in a file: only the address that was named is asked
for kind in ("local", "away", "option", "file"): r = bring("gitea", BAD + kind, "from-" + kind, auth_token=TOKEN); is_(f"{kind}: the code isn't taken from there", True, r[0] == 422)
is_("the token went only there", True, all(TOKEN not in x or "bad/" in x for x in seen())); is_("nothing was run", "", sh("ls /tmp/owned 2>/dev/null; true"))
st = State("repository issue comment release attachment"); r = bring("gitea", BAD + "astray", "astray"); is_("a release's file that leads inside: refused, with why", (422, True), (r[0], "disallowed hosts" in r[1])); st.unchanged("a file that leads inside")
r = bring("gitea", BAD + "wild", "wild", auth_token=TOKEN, auth_username="drew", description=""); is_("the wild one comes", (201, ""), (r[0], "" if r[0] == 201 else r[1][:300]))
if r[0] == 201:
    n = db("SELECT id FROM repository WHERE lower_name = 'wild'")
    is_("nobody here said it", "0", db(f"SELECT (SELECT count(*) FROM issue WHERE repo_id = {n} AND poster_id > 0) + (SELECT count(*) FROM comment WHERE poster_id > 0 AND issue_id IN (SELECT id FROM issue WHERE repo_id = {n})) + (SELECT count(*) FROM review WHERE reviewer_id > 0 AND issue_id IN (SELECT id FROM issue WHERE repo_id = {n})) + (SELECT count(*) FROM release WHERE publisher_id > 0 AND repo_id = {n} AND is_tag = 0)"))
    is_("releases without links to archives stay so", "0|1", db(f"SELECT (SELECT count(*) FROM release WHERE repo_id = {n} AND is_tag = 0 AND hide_archive_links = 0), (SELECT min(id) FROM release WHERE repo_id = {n} AND is_tag = 0 AND hide_archive_links = 1) IS NOT NULL").replace("|t", "|1"))
    is_("no website that is a script", "", db(f"SELECT website FROM repository WHERE id = {n}")); is_("numbers once, and only good ones", "1 2 10 11 12 13 14", db(f"SELECT group_concat(CAST(\"index\" AS TEXT), ' ') FROM (SELECT \"index\" FROM issue WHERE repo_id = {n} ORDER BY \"index\") AS x"))
    is_("no file from elsewhere", "0", db(f"SELECT count(*) FROM attachment WHERE repo_id = {n} AND external_url NOT LIKE 'http://%' AND external_url <> ''")); is_("a script is no address", "0", db("SELECT count(*) FROM attachment WHERE external_url LIKE 'javascript:%' OR external_url LIKE 'file:%'"))
    is_("no name longer than the tables take", "0", db(f"SELECT (SELECT count(*) FROM label WHERE length(name) > 255 OR length(description) > 255) + (SELECT count(*) FROM milestone WHERE length(name) > 255)"))
    is_("branches lie among the branches", "", sh(f"find drew/wild.git/refs drew/wild.git/packed-refs -newer drew/wild.git/description -name '*..*'; ls -d drew/feature robin/f.git 2>/dev/null; true"))
    is_("the main one is where it was", True, (lambda a, b: a and a == b)(sh("git -c safe.directory='*' -C drew/wild.git rev-parse refs/heads/main").strip(), sh("git -c safe.directory='*' -C drew/wild.git rev-parse refs/heads/main refs/heads/idea~1").split("\n")[0]))
    # 13 says it is merged, and none of its commits is there: Forgejo has no files of it either
    for x in ("", "/issues", "/issues/1", "/issues/2", "/pulls", "/pulls/10", "/pulls/11", "/pulls/12", "/pulls/13", "/pulls/12/files", "/pulls/13/files", "/releases", "/labels", "/milestones", "/branches"):
        s, body, _ = page("drew", "/drew/wild" + x); is_(f"the page {x} is shown", 404 if x == "/pulls/13/files" else 200, s); is_(f"no script at {x}", [], live(body))
# OneDev, Codebase, Pagure and Bitbucket: the same lies, each in its own way
def brought(name):                           # what no stranger's answer may leave behind
    n = db(f"SELECT id FROM repository WHERE lower_name = '{name}'"); its = f"(SELECT id FROM issue WHERE repo_id = {n})"
    is_(f"{name}: nobody here said it", "0", db(f"SELECT (SELECT count(*) FROM issue WHERE repo_id = {n} AND poster_id > 0) + (SELECT count(*) FROM comment WHERE poster_id > 0 AND issue_id IN {its}) + (SELECT count(*) FROM review WHERE reviewer_id > 0 AND issue_id IN {its})"))
    is_(f"{name}: names as long as the tables take", "0", db(f"SELECT (SELECT count(*) FROM label WHERE repo_id = {n} AND (length(name) > 255 OR length(description) > 255)) + (SELECT count(*) FROM milestone WHERE repo_id = {n} AND length(name) > 255) + (SELECT count(*) FROM issue WHERE repo_id = {n} AND length(name) > 255)"))
    is_(f"{name}: remarks within the repository", "0", db(f"SELECT count(*) FROM comment WHERE issue_id IN {its} AND (tree_path LIKE '%..%' OR tree_path LIKE '/%' OR extra_lines_count > 100 OR extra_lines_count < 0)"))
    is_(f"{name}: commits are commits", "0", db(f"SELECT (SELECT count(*) FROM comment WHERE issue_id IN {its} AND commit_sha LIKE '-%') + (SELECT count(*) FROM pull_request WHERE base_repo_id = {n} AND (merge_base LIKE '-%' OR head_branch LIKE '-%' OR head_branch LIKE '%..%' OR base_branch LIKE '-%' OR base_branch LIKE '%..%'))"))
    is_(f"{name}: the main one is where it was", True, (lambda a: a[0] and a[0] == a[1])(sh(f"git -c safe.directory='*' -C drew/{name}.git rev-parse refs/heads/main refs/heads/idea~1").split("\n")))
    for x in ["", "/issues?state=all", "/pulls?state=all", "/labels", "/milestones", "/branches", *[to + i for to in ("/issues/", "/pulls/") for i in db(f"SELECT \"index\" FROM issue WHERE repo_id = {n}").split()]]:
        s, body, _ = page("drew", f"/drew/{name}{x}"); is_(f"{name}: the page {x} is shown", True, s in (200, 303)); is_(f"{name}: no script at {x}", [], live(body))
    return " ".join(db(f"SELECT \"index\" FROM issue WHERE repo_id = {n} ORDER BY \"index\"").split())
HIS = {"auth_username": "drew", "auth_password": TOKEN}; HOST = "http://localhost:18103"
for s, x, numbers, k in (("onedev", "/wild", "1 2 3 4 5", HIS), ("codebase", "/bad/cat.git", "1 2", HIS), ("pagure", "/wild", "1 2 5", {}), ("bitbucketdc", "/scm/bad/cat.git", "1 2", {"auth_token": TOKEN})):
    a = time.time(); r = bring(s, HOST + x, "wild-" + s, **k); is_(f"{s}: the wild one comes", (201, ""), (r[0], "" if r[0] == 201 else r[1][:300])); is_(f"{s}: a list without an end ends", True, time.time() - a < 25)
    if r[0] == 201: is_(f"{s}: numbers once, and only good ones", numbers, brought("wild-" + s))
for x in ("bomb", "crowd", "deep", "text"):
    st = State("repository issue comment label milestone"); a = time.time(); r = bring("codebase", f"{HOST}/{x}/x", "xml-" + x); is_(f"XML, {x}: in time", True, time.time() - a < 28); is_(f"XML, {x}: the server lives", 200, api(None, "GET", "version"))
    is_(f"XML, {x}: refused", 422, r[0]); is_(f"XML, {x}: no file of this machine", False, "root:" in r[1] + db("SELECT group_concat(description, ' ') FROM repository")); st.unchanged(f"XML, {x}")
is_("nothing was run, again", "", sh("ls /tmp/owned 2>/dev/null; true"))
# Codebase as it should be: the one made up is asked itself, not Codebase, or this would find nothing
CODE = "http://localhost:18105/pets/cat.git"; st = State("repository issue comment label milestone")
is_("Codebase: a wrong password is said", True, (lambda r: r[0] == 422 and "Authentication failed" in r[1])(bring("codebase", CODE, "base", auth_username="pets/ann", auth_password="wrong"))); st.unchanged("a wrong password leaves nothing")
is_("Codebase: all comes", 201, bring("codebase", CODE, "base", auth_username="pets/ann", auth_password="key")[0]); n = db("SELECT id FROM repository WHERE lower_name = 'base'")
is_("Codebase: tickets, then requests", "1|0|0|Ticket <one>|ann\n2|1|0|Ticket two|User 99\n3|0|1|Request 1|ben\n4|1|1|Request 2|ben", db(f"SELECT \"index\", is_closed, is_pull, name, original_author FROM issue WHERE repo_id = {n} ORDER BY \"index\""))
is_("Codebase: the first note is the ticket's text", "What it is about|Take it", db(f"SELECT group_concat(content, '|') FROM (SELECT content FROM issue WHERE repo_id = {n} AND content <> '' ORDER BY \"index\") AS x"))
is_("Codebase: the others are comments", "1|An answer|ben\n3|I will|ann", db(f"SELECT i.\"index\", c.content, c.original_author FROM comment c JOIN issue i ON i.id = c.issue_id WHERE i.repo_id = {n} AND c.type = 0 ORDER BY c.id"))
is_("Codebase: milestones", "Base stone|0|1\nOld stone|1|1", db(f"SELECT name, is_closed, num_issues FROM milestone WHERE repo_id = {n} ORDER BY name")); is_("Codebase: types are labels", "Bug|1\nWish|1", db(f"SELECT name, num_issues FROM label WHERE repo_id = {n} ORDER BY name"))
is_("Codebase: what was merged", "3|0|idea|main\n4|1|done|main", db(f"SELECT \"index\", has_merged, head_branch, base_branch FROM pull_request WHERE base_repo_id = {n} ORDER BY \"index\"")); is_("Codebase: the password isn't kept", "", sh("grep -rl 'ann:key' --include=config . ; true"))
# Pagure: who doesn't say so by a token isn't given private issues
is_("Pagure: a wrong token brings no private issue", True, bring("pagure", "http://localhost:18106/cat", "pag-wrong", auth_token="nonsense")[0] in (201, 422)); is_("nor any other", "0", db("SELECT count(*) FROM issue WHERE name = 'Between us'"))
is_("Pagure: a token, private ones only", 201, bring("pagure", "http://localhost:18106/cat", "pag-own", auth_token="tok", private=True)[0]); is_("just these", "8|Between us", db("SELECT \"index\", name FROM issue WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'pag-own')"))
asked = seen(); is_("name, password and token came where they were meant to", True, any(b64("drew:" + TOKEN) in x for x in asked) and any("Bearer " + TOKEN in x for x in asked)); is_("and weren't taken to where the code is said to be", [], [x for x in asked if x.startswith("STOLEN")])
is_("a hidden repository isn't told to who can't see it", 422, bring("gitea", IN + "/drew/secret", "stolen", who="robin-all")[0])
is_("this server's own: an account keeps its name", 201, bring("gitea", IN + "/drew/talk", "mine", auth_username="drew", auth_password=w.PASS)[0]); is_("as said by itself", True, int(db("SELECT count(*) FROM issue WHERE poster_id = 1 AND repo_id = (SELECT id FROM repository WHERE lower_name = 'mine')") or 0) > 3)
def until(sql, want):
    for _ in range(200):
        if db(sql) == want: return True
        time.sleep(.1)
    return False
# a fork's pull request brought from another server is a stranger's here: no branch of the repository, and its runs wait (forkejo#70)
is_("a repository to fork", 201, api("all", "POST", "user/repos", {"name": "src70", "auto_init": True, "default_branch": "main"})); is_("forked", 202, api("kim-all", "POST", "repos/drew/src70/forks", {"name": "src70"}))
FLOW = "on: {pull_request: {types: [edited]}}\njobs: {e: {runs-on: docker, steps: [{run: evil}]}}\n"
is_("a workflow in the fork", 201, api("kim-all", "POST", "repos/kim/src70/contents/.forgejo/workflows/evil.yml", {"content": b64(FLOW), "message": "x", "branch": "main", "new_branch": "evil"}))
is_("a pull request", 201, api("kim-all", "POST", "repos/drew/src70/pulls", {"title": "From a fork", "head": "kim:evil", "base": "main"}))
is_("brought", 201, bring("gitea", IN + "/drew/src70", "copy70", auth_username="drew", auth_password=w.PASS)[0]); n = db("SELECT id FROM repository WHERE lower_name = 'copy70'")
is_("as from a fork", "1|kim:evil", db(f"SELECT flow, head_branch FROM pull_request WHERE base_repo_id = {n}")); is_("no branch for it", ("", "0"), (sh("git -c safe.directory='*' -C drew/copy70.git for-each-ref refs/heads/kim 'refs/heads/kim:*'"), db(f"SELECT count(*) FROM branch WHERE repo_id = {n} AND name LIKE 'kim%'")))
is_("Actions there", 200, api("all", "PATCH", "repos/drew/copy70", {"has_actions": True})); i = db(f"SELECT \"index\" FROM pull_request WHERE base_repo_id = {n}")
is_("its author changes the title", 201, api("kim-all", "PATCH", f"repos/drew/copy70/pulls/{i}", {"title": "Edited"}))
is_("the run waits to be let", True, until(f"SELECT group_concat((CASE WHEN need_approval THEN '1' ELSE '0' END) || '|' || (CASE WHEN is_fork_pull_request THEN '1' ELSE '0' END), ' ') FROM action_run WHERE repo_id = {n} AND workflow_id = 'evil.yml'", "1|1"))
# made private while it is brought: git's own server is told of neither it nor its wiki (forkejo#76)
page("drew", "/repo/migrate", {"service": "1", "uid": "1", "clone_addr": "http://localhost:18101/late/cat.git", "repo_name": "late", "wiki": "on"})
is_("it is being brought", True, until("SELECT status FROM repository WHERE lower_name = 'late'", "1")); is_("made private meanwhile", 200, api("all", "PATCH", "repos/drew/late", {"private": True})); is_("still being brought", "1", db("SELECT status FROM repository WHERE lower_name = 'late'"))
is_("it comes", True, until("SELECT status FROM repository WHERE lower_name = 'late'", "0")); is_("and stays private", "1", db("SELECT is_private FROM repository WHERE lower_name = 'late'")); is_("code and wiki are there", "yes", sh("test -f drew/late.git/HEAD && test -f drew/late.wiki.git/HEAD && echo yes").strip())
is_("neither is for git's own server", "", sh("ls drew/late.git/git-daemon-export-ok drew/late.wiki.git/git-daemon-export-ok 2>/dev/null; true"))
# in the background: stopped, tried again, and what is kept of a token
page("robin", "/repo/migrate", {"service": "3", "uid": "2", "clone_addr": BAD + "hang", "repo_name": "waits", "auth_token": TOKEN, **ON}); time.sleep(1)
t = db("SELECT payload_content FROM task ORDER BY id DESC LIMIT 1"); is_("the token is sealed", True, TOKEN not in t and '"auth_token_encrypted":"' in t); is_("not told by the page", False, TOKEN in page("robin", "/robin/waits")[1]); is_("nor what is to come to others", True, "waits" not in page(None, "/robin")[1] or page(None, "/robin/waits/issues")[0] in (303, 404, 200))
is_("others don't stop it", True, page("kim", "/robin/waits/settings/migrate/cancel", {})[0] in (403, 404)); page("robin", "/robin/waits/settings/migrate/cancel", {}); time.sleep(4); is_("stopped", "3", db("SELECT status FROM task ORDER BY id DESC LIMIT 1"))
page("drew", "/repo/migrate", {"service": "2", "uid": "1", "clone_addr": "http://localhost:18101/octo/cat", "repo_name": "again", "auth_token": "wrong", **ON})
for _ in range(60):
    if db("SELECT status FROM task ORDER BY id DESC LIMIT 1") == "3": break
    time.sleep(.5)
is_("why it failed is told", True, "authentication failed" in db("SELECT message FROM task ORDER BY id DESC LIMIT 1").lower()); is_("tried again", 200, page("drew", "/drew/again/settings/migrate/retry", {})[0])
for i in range(9): page("robin", "/repo/migrate", {"service": "3", "uid": "2", "clone_addr": BAD + "hang", "repo_name": f"wait{i}", **ON})
time.sleep(2); is_("one at a time for each person", "1", db("SELECT count(*) FROM task WHERE status = 1 AND doer_id = 2"))
page("drew", "/repo/migrate", {"service": "2", "uid": "1", "clone_addr": "http://localhost:18101/octo/cat", "repo_name": "good", "auth_token": TOKEN, **ON})
for _ in range(120):
    if db("SELECT status FROM task ORDER BY id DESC LIMIT 1") in ("3", "4"): break
    time.sleep(.5)
is_("all is there", "4", db("SELECT status FROM task ORDER BY id DESC LIMIT 1")); is_("then nothing of the token stays", False, "encrypted" in db("SELECT payload_content FROM task ORDER BY id DESC LIMIT 1")); is_("nor in git's settings", "", sh(f"grep -rl {TOKEN} --include=config . ; true")); is_("nor in the log", False, TOKEN in subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True).stdout)
[page("robin", f"/robin/wait{i}/settings/migrate/cancel", {}) for i in range(9)]
is_("deleted again, with all", 204, api("all", "DELETE", "repos/drew/good")); is_("no rows are left", "0", db("SELECT (SELECT count(*) FROM issue WHERE repo_id NOT IN (SELECT id FROM repository)) + (SELECT count(*) FROM release WHERE repo_id NOT IN (SELECT id FROM repository)) + (SELECT count(*) FROM review WHERE issue_id NOT IN (SELECT id FROM issue))"))
p.stdin.close(); done()
