#!/usr/bin/env python3
"""bring-writes.py [-v]: writes.py for repositories brought here with their issues, pull requests, releases …: from a GitHub, a GitLab, a OneDev, a Pagure and
a Bitbucket Data Center (forges.py, in each server's own network) and from the server itself, as Gitea and as Forgejo. After tools/ref-copy.sh and a fresh port on the image, both with
FORGERBIL_INI=test/pages/bring.ini. Not from Codebase: Forgejo asks api3.codebasehq.com whatever address is typed (see bring-refusals.py)."""
import importlib.util, json, os, re, subprocess, sys
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(HERE, name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
m = load("mirror-writes"); h = load("hook-writes"); w, sent, ask, get, D, R, N, rest, refs = m.w, m.sent, m.ask, m.get, m.D, m.R, m.N, m.rest, m.refs; running = []
def listen():
    m.f.p.before()
    for b, c in h.CONTAINER.items():
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
        p = subprocess.Popen([*([] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]), sys.executable, "-I", HERE + "/forges.py"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); p.stdout.readline(); running.append(p)
HUB, LAB, OWN = "http://localhost:18101/octo/cat", "http://localhost:18102/group/sub/cat", "http://localhost:3000/drew/talk"; DEV, PAG, BUCKET = "http://localhost:18104/cat", "http://localhost:18106/cat", "http://localhost:18107/scm/cats/cat.git"; ALL = "wiki issues pull_requests labels milestones releases".split(); ON = {k: "on" for k in ALL}; YES = {k: True for k in ALL}
form = lambda who, service, addr, name, **k: sent(who, "/repo/migrate", {"service": str(service), "uid": "1" if who == D else "2", "clone_addr": addr, "repo_name": name, **k})
take = lambda who, service, addr, name, meant=None, **k: ask(who, "POST", "repos/migrate", {"clone_addr": addr, "repo_name": name, "service": service, **k}, meant=meant)
def link(base): # robin signs in at that GitHub as number 102
    q = "INSERT INTO external_login_user (external_id, user_id, login_source_id, raw_data, provider, email, name, first_name, last_name, nick_name, description, avatar_url, location, access_token, access_token_secret, refresh_token, expires_at) SELECT '102', 2, id, '{}', 'github', '', '', '', '', '', '', '', '', '', '', '', '2030-01-01 00:00:00' FROM login_source WHERE name = 'github'"
    r = subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", q], capture_output=True, text=True); return (0, None, None, r.stderr)
SOURCE = {"type": "6", "name": "github", "oauth2_provider": "github", "oauth2_key": "k", "oauth2_secret": "s", "oauth2_use_custom_url": "on", "oauth2_auth_url": "http://localhost:18101/login/oauth/authorize", "oauth2_token_url": "http://localhost:18101/login/oauth/access_token", "oauth2_profile_url": "http://localhost:18101/api/v3/user", "oauth2_email_url": "http://localhost:18101/api/v3/user/emails", "is_active": "on"}
STEPS = [
  get(D, "/repo/migrate"), *[get(D, f"/repo/migrate?service_type={n}") for n in (2, 3, 4, 5, 6, 7, 8, 9, 10, 11)], get(D, "/repo/migrate?service_type=2&mirror=1&issues=1&wiki=1&private=1"),
  sent(D, "/admin/auths/new", SOURCE), link,
  form(D, 2, HUB, "hub", auth_token="token-1", **ON), rest, refs("drew/hub", "drew/hub.wiki"), form(D, 4, LAB, "lab", auth_token="token-2", **ON), rest, refs("drew/lab"),
  form(D, 2, HUB, "hub", **ON), form(D, 2, "", "x", **ON), form(D, 2, "ftp://x/y/z", "x", **ON),
  take(D, "github", HUB + ".git", "hub2", issues=True), take(D, "github", HUB, "hub3", pull_requests=True, labels=True, description="Mine"), take(D, "github", HUB, "hub4", mirror=True, issues=True, wiki=True, mirror_interval="1h"), take(R, "gitlab", LAB + ".git", "lab2", pull_requests=True), take(D, "gitlab", LAB, "lab3", issues=True, milestones=True, releases=True, private=True), rest,
  take(D, "gitea", OWN, "tea", auth_token=m.f.a.TOKENS["drew"], **YES), take(D, "forgejo", OWN + ".git", "forge", auth_username="robin", auth_password=w.PASS, issues=True, labels=True), form(D, 9, "http://localhost:3000/drew/shelf", "shelf2", auth_token=m.f.a.TOKENS["drew"], **ON), rest, refs("drew/tea", "drew/shelf2"),
  get(D, "/drew/hub/issues/1"), get(N, "/drew/hub/pulls/3/files"), sent(D, "/drew/hub/issues/1/comments", {"content": "Here now"}), rest, sent(D, "/drew/hub/issues/new", {"title": "The next", "content": "x"}), rest,
  ask(D, "GET", "repos/drew/hub"), ask(D, "GET", "repos/drew/hub/issues/3/comments"), ask(D, "GET", "repos/drew/hub/pulls/3"), ask(D, "GET", "repos/drew/hub/pulls/3/reviews"), ask(D, "GET", "repos/drew/hub/releases"), ask(D, "GET", "repos/drew/lab/issues/4/timeline"), ask(N, "GET", "repos/drew/lab/pulls/5"),
  form(D, 6, DEV, "dev", **ON), rest, form(D, 10, PAG, "pag", **ON), rest, form(D, 11, BUCKET, "bucket", auth_token="token-3", **ON), rest, refs("drew/dev", "drew/pag", "drew/bucket"),
  take(D, "onedev", DEV, "dev2", issues=True, milestones=True), take(D, "pagure", PAG, "pag2", auth_token="tok", private=True, **YES), take(R, "bitbucketdc", BUCKET, "bucket2", auth_username="bea", auth_password="x", pull_requests=True), rest,
  form(D, 6, "", "x", **ON), form(D, 10, "ftp://x/y", "x", **ON), form(D, 11, BUCKET, "bucket", **ON), get(D, "/drew/bucket/pulls/3/files"), ask(D, "GET", "repos/drew/dev/issues/1/comments"), ask(D, "GET", "repos/drew/pag/issues/1"), ask(D, "GET", "repos/drew/bucket/issues/3/comments"), ask(D, "GET", "repos/drew/bucket/pulls/3/reviews"),
]
label = w.LABEL
def named(folder, text):
    text = label(folder, text)
    if text.startswith("{"):
        v = json.loads(text)
        if "is_locked" in v: v["poster"] = v.get("poster_id")
        # meant: a picture that came stays (Forgejo writes over it); closed milestones are counted; a fork's pull request has no branch here (Forgejo makes <owner>/<name>, we say <owner>:<name> and flow 1),
        # and how far it is ahead is known; a remark is its writer's, not the reviewer's
        # an open issue from Pagure has no time at which it was closed (in Forgejo the year 1)
        if v.get("is_closed") in (0, False) and "closed_unix" in v: v["closed_unix"] = 0
        if "num_closed_milestones" in v: v.update(num_closed_milestones=0, avatar="")
        if "completeness" in v: v["updated_unix"] = 0
        if "commits_ahead" in v: v.update(commits_ahead=0, commits_behind=0, status=0 if v.get("head_repo_id") else v["status"]); v["head_branch"] = re.sub("^(unknown repository|(hacker|mouse|_HACKER|robin)[/:].*|feature)$", "a fork's", v["head_branch"]); v["flow"] = 0 if v["head_branch"] == "a fork's" else v.get("flow"); v["merged_unix"] = v["merged_unix"] if v.get("has_merged") else 0
        if v.get("type") == 21: v.update(original_author="", original_author_id=0)
        text = json.dumps(v, sort_keys=True)
    # the same in the API's answers; a review's Ghost is said not to be active, any other's is
    return re.sub(r'"(unknown repository|(hacker|mouse|_HACKER)[/:]feature|robin[/:][^"]*|feature|refs/pull/\d+/head)"', '"a fork\'s"', re.sub(r'(\.(?:mergeable|user\.active|original_author|original_author_id|avatar_url|milestone\.updated_at)): .*|^(\.updated_at): .*(?=\n\.closed_at: null)', r"\1\2", re.sub(r'\n[0-9a-f]{40} commit\trefs/heads/(hacker|mouse|_HACKER|robin)/[^\n]+', '', text))) if text.startswith((".", "[", "drew/")) else text
def seen(path, lines, ours):                   # and of the pages
    s = "\n".join(lines); s = re.sub(r'<svg aria-hidden="true" class="svg octicon-repo" height="24".*?</svg>|<img alt="drew/\w+" class="ui avatar[^>]*>', "PICTURE", s, flags=re.S)
    s = re.sub(r'<div class="item" data-id="refs/heads/(?:hacker|mouse|_HACKER)/.*?</div>\n?', "", s, flags=re.S); s = re.sub(r"data-issue-id=\"\d+\"|data-tooltip-content=\"git: [^\"]*\"", "", s); s = re.sub(r"(?m)^\d+$(?=\n(?:KiB|Branches|branches))", "n", s); return re.sub(r"unknown(?: |%20)repository|(?:hacker|mouse|_HACKER)[/:]feature", "a fork's", s).split("\n")
w.PAGE = seen
# the answer has the topics, wiki and releases there are now (Forgejo: from before)
now = lambda s: re.sub(r"\n\.topics.*|\n\.has_(wiki|releases): .*", "", s)
w.MEANT = lambda who, method, path, fields, ref, ours: path == "repos/migrate" and ref[:3] == ours[:3] and now(ref[3]) == now(ours[3])
w.LABEL = named
TABLES = ["repository", "repo_unit", "mirror", "milestone", "label", "issue", "issue_label", "comment", "reaction", "review", "pull_request", "release", "attachment", "branch", "issue_index", "topic", "repo_topic", "action", "task"]
PAGES = ["/drew/hub", "/drew/hub/issues?state=all", "/drew/hub/pulls?state=all", "/drew/hub/releases", "/drew/hub/labels", "/drew/hub/milestones", *[f"/drew/hub/issues/{n}" for n in (1, 2)], *[f"/drew/hub/pulls/{n}" for n in (3, 4, 5, 6, 7)], "/drew/hub/pulls/3/files", "/drew/lab", "/drew/lab/issues", "/drew/lab/issues/4", "/drew/lab/pulls/5", "/drew/lab/pulls/6", "/drew/lab/pulls/7", "/drew/lab/releases", "/drew/tea/issues", "/drew/tea/pulls/30", "/drew/shelf2/releases", *[f"/drew/dev/{x}" for x in ("issues?state=all", "issues/1", "issues/2", "pulls/3", "pulls/4", "pulls/5", "milestones", "labels")], *[f"/drew/pag/{x}" for x in ("issues?state=all", "issues/1", "issues/2", "pulls/3", "pulls/4", "pulls/5", "milestones", "labels")], "/drew/pag2/issues", *[f"/drew/bucket/{x}" for x in ("pulls?state=all", "pulls/3", "pulls/3/files", "pulls/4", "pulls/5", "pulls/6")], "/drew"]
if __name__ == "__main__":
    try: sys.exit(w.main(STEPS, TABLES, PAGES, listen))
    finally: [p.stdin.close() for p in running]
