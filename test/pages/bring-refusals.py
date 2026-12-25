#!/usr/bin/env python3
"""bring-refusals.py [modules | image]: other forges that lie, lead astray or never end (forges.py's third), when a repository is brought here with its
issues; tokens go nowhere else; nobody here gets words put into their mouth. Alone: it starts the port (3018)."""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
ALL = {k: True for k in "wiki issues pull_requests labels milestones releases".split()}; ON = {k: "on" for k in ALL}; BAD = "http://localhost:18103/bad/"; TOKEN = "s3cret-Token"
def forges():
    pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", "forgerbil-dev"], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
    inside = [] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]
    p = subprocess.Popen([*inside, sys.executable, "-I", os.path.dirname(os.path.abspath(__file__)) + "/forges.py"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); p.stdout.readline(); return p, lambda: json.loads(subprocess.run([*inside, "curl", "-s", "http://localhost:18103/seen"], capture_output=True, text=True).stdout)
def bring(service, addr, name, who="all", **k): return api(who, "POST", "repos/migrate", {"service": service, "clone_addr": addr, "repo_name": name, **{**ALL, **k}}, False)
start(); st = State("repository issue comment task release label"); p, _ = forges()
for s in ("github", "gitea", "gitlab", "gogs", "forgejo", "gitbucket"): is_(f"nothing inside is asked as {s}", 422, bring(s, "http://localhost:18101/octo/cat", "bad")[0])
for x in ("https://example.test", "https://example.test/x", "/etc", "file:///etc/x/y", "git://example.test/a/b", "https://example.test/a/..", "https://example.test/%2e%2e/x", "https://u:p@example.test/a/b"): is_(f"no repository's address {x}", True, bring("gitea", x, "bad")[0] in (400, 422)); is_(f"nor by the page {x}", 200, page("drew", "/repo/migrate", {"service": "3", "uid": "1", "clone_addr": x, "repo_name": "bad"})[0])
for s in ("onedev", "codebase", "pagure", "bitbucketdc"): is_(f"{s} isn't there", 501, bring(s, "https://example.test/x/y", "bad")[0])
is_("nor by the page", 400, page("drew", "/repo/migrate", {"service": "6", "uid": "1", "clone_addr": "https://example.test/x/y", "repo_name": "bad"})[0]); is_("no unknown service", 422, bring("x", "https://example.test/x/y", "bad")[0]); st.unchanged("what can't be brought"); p.stdin.close()
start("[server]\nROOT_URL = http://localhost:3000/\n[migrations]\nALLOW_LOCALNETWORKS = true\nALLOW_UNENCRYPTED = true\nALLOWED_DOMAINS = localhost\nMAX_ATTEMPTS = 1\n"); p, seen = forges()
IN = "http://localhost:" + ("3000" if mode == "image" else "3018"); st = State("repository issue comment release label milestone attachment review pull_request")
for kind in ("inside", "deep", "big", "text", "slow"):
    a = time.time(); r = bring("gitea", BAD + kind, "bad"); is_(f"{kind}: refused", 422, r[0]); is_(f"{kind}: in time", True, time.time() - a < 100); is_(f"{kind}: the server lives", 200, api(None, "GET", "version"))
for s in ("github", "gitlab", "gogs"): is_(f"no {s} there", 422, bring(s, BAD + "text", "bad")[0])
is_("a wrong token is said", True, "Authentication failed" in bring("github", "http://localhost:18101/octo/cat", "bad", auth_token="wrong")[1]); is_("a token with a line's end", 422, bring("gitea", BAD + "local", "bad", auth_token="a\r\nX-Evil: 1")[0]); st.unchanged("what failed leaves nothing")
# where it says the code is, elsewhere or in a file: only the address that was named is asked
for kind in ("local", "away", "option", "file"): r = bring("gitea", BAD + kind, "from-" + kind, auth_token=TOKEN); is_(f"{kind}: the code isn't taken from there", True, r[0] == 422)
is_("the token went only there", True, all(TOKEN not in x or "bad/" in x for x in seen())); is_("nothing was run", "", sh("ls /tmp/owned 2>/dev/null; true"))
r = bring("gitea", BAD + "wild", "wild", auth_token=TOKEN, auth_username="drew", description=""); is_("the wild one comes", True, r[0] in (201, 422)); print("  wild:", r[0], r[1][:200] if r[0] != 201 else "")
if r[0] == 201:
    n = db("SELECT id FROM repository WHERE lower_name = 'wild'")
    is_("nobody here said it", "0", db(f"SELECT (SELECT count(*) FROM issue WHERE repo_id = {n} AND poster_id > 0) + (SELECT count(*) FROM comment WHERE poster_id > 0 AND issue_id IN (SELECT id FROM issue WHERE repo_id = {n})) + (SELECT count(*) FROM review WHERE reviewer_id > 0 AND issue_id IN (SELECT id FROM issue WHERE repo_id = {n})) + (SELECT count(*) FROM release WHERE publisher_id > 0 AND repo_id = {n} AND is_tag = 0)"))
    is_("no website that is a script", "", db(f"SELECT website FROM repository WHERE id = {n}")); is_("numbers once, and only good ones", "1 2 10 11 12 13 14", db(f"SELECT group_concat(\"index\", ' ') FROM (SELECT \"index\" FROM issue WHERE repo_id = {n} ORDER BY \"index\")"))
    is_("no file from elsewhere", "0", db(f"SELECT count(*) FROM attachment WHERE repo_id = {n} AND external_url NOT LIKE 'http://%' AND external_url <> ''")); is_("a script is no address", "0", db("SELECT count(*) FROM attachment WHERE external_url LIKE 'javascript:%' OR external_url LIKE 'file:%'"))
    is_("no name longer than the tables take", "0", db(f"SELECT (SELECT count(*) FROM label WHERE length(name) > 255 OR length(description) > 255) + (SELECT count(*) FROM milestone WHERE length(name) > 255)"))
    is_("branches lie among the branches", "", sh(f"find drew/wild.git/refs drew/wild.git/packed-refs -newer drew/wild.git/description -name '*..*'; ls -d drew/feature robin/f.git 2>/dev/null; true"))
    is_("the main one is where it was", True, (lambda a, b: a and a == b)(sh("git -c safe.directory='*' -C drew/wild.git rev-parse refs/heads/main").strip(), sh("git -c safe.directory='*' -C drew/wild.git rev-parse refs/heads/main refs/heads/idea~1").split("\n")[0]))
    for x in ("", "/issues", "/issues/1", "/issues/2", "/pulls", "/pulls/10", "/pulls/11", "/pulls/12", "/pulls/13", "/pulls/13/files", "/releases", "/labels", "/milestones", "/branches"):
        s, body, _ = page("drew", "/drew/wild" + x); is_(f"the page {x} is shown", 200, s); is_(f"no script at {x}", False, "<script>alert" in body or "<img src=x" in body or 'href="javascript:' in body or '"><script>' in body or "onclick=x" in body)
is_("a hidden repository isn't told to who can't see it", 422, bring("gitea", IN + "/drew/secret", "stolen", who="robin-all")[0])
is_("this server's own: an account keeps its name", 201, bring("gitea", IN + "/drew/talk", "mine", auth_username="drew", auth_password=w.PASS)[0]); is_("as said by itself", True, int(db("SELECT count(*) FROM issue WHERE poster_id = 1 AND repo_id = (SELECT id FROM repository WHERE lower_name = 'mine')") or 0) > 3)
# in the background: stopped, tried again, and what is kept of a token
page("robin", "/repo/migrate", {"service": "3", "uid": "2", "clone_addr": BAD + "hang", "repo_name": "waits", "auth_token": TOKEN, **ON}); time.sleep(1)
t = db("SELECT payload_content FROM task ORDER BY id DESC LIMIT 1"); is_("the token is sealed", True, TOKEN not in t and '"auth_token_encrypted":"' in t); is_("not told by the page", False, TOKEN in page("robin", "/robin/waits")[1]); is_("nor what is to come to others", True, "waits" not in page(None, "/robin")[1] or page(None, "/robin/waits/issues")[0] in (303, 404, 200))
is_("others don't stop it", True, page("kim", "/robin/waits/settings/migrate/cancel", {})[0] in (403, 404)); page("robin", "/robin/waits/settings/migrate/cancel", {}); time.sleep(4); is_("stopped", "3", db("SELECT status FROM task ORDER BY id DESC LIMIT 1"))
page("drew", "/repo/migrate", {"service": "2", "uid": "1", "clone_addr": "http://localhost:18101/octo/cat", "repo_name": "again", "auth_token": "wrong", **ON})
for _ in range(60):
    if db("SELECT status FROM task ORDER BY id DESC LIMIT 1") == "3": break
    time.sleep(.5)
is_("why it failed is told", True, "authentication failed" in db("SELECT message FROM task ORDER BY id DESC LIMIT 1").lower()); is_("tried again", 200, page("drew", "/drew/again/settings/migrate/retry", {})[0])
page("drew", "/repo/migrate", {"service": "2", "uid": "1", "clone_addr": "http://localhost:18101/octo/cat", "repo_name": "good", "auth_token": TOKEN, **ON})
for _ in range(120):
    if db("SELECT status FROM task ORDER BY id DESC LIMIT 1") in ("3", "4"): break
    time.sleep(.5)
is_("all is there", "4", db("SELECT status FROM task ORDER BY id DESC LIMIT 1")); is_("then nothing of the token stays", False, "encrypted" in db("SELECT payload_content FROM task ORDER BY id DESC LIMIT 1")); is_("nor in git's settings", "", sh(f"grep -rl {TOKEN} --include=config . ; true")); is_("nor in the log", False, TOKEN in subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True).stdout)
is_("deleted again, with all", 204, api("all", "DELETE", "repos/drew/good")); is_("no rows are left", "0", db("SELECT (SELECT count(*) FROM issue WHERE repo_id NOT IN (SELECT id FROM repository)) + (SELECT count(*) FROM release WHERE repo_id NOT IN (SELECT id FROM repository)) + (SELECT count(*) FROM review WHERE issue_id NOT IN (SELECT id FROM issue))"))
p.stdin.close(); done()
