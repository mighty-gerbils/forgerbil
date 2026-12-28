#!/usr/bin/env python3
"""protection-writes.py [-v] [-w: the words of the API's refusals too]: writes.py for rules about branches and tags: made by the API and by the pages of
settings, then tried: with real pushes, files, branches, tags and releases by the API, reviews and merging. After tools/ref-copy.sh and a fresh port."""
import base64, importlib.util, json, os, re, subprocess, sys, urllib.parse
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
p = load("pull-writes"); a = load("api-writes"); f = load("release-writes"); label = p.w.LABEL; w = a.w = f.w = p.w; f.p = p; ask, D, R, N, pause = a.ask, a.D, a.R, a.N, p.pause
def sent(who, *x):                           # pages know names, the API tokens; Forgejo doesn't escape a rule's name in an address
    step = f.sent({D: "drew", R: "robin"}.get(who), *x)
    def go(base): r = step(base); return (*r[:2], urllib.parse.unquote_plus(r[2] or ""), r[3])
    go.__doc__ = step.__doc__; return go
inner = w.LABEL                              # numbers of releases go by when a push was followed up
w.LABEL = lambda folder, text: re.sub(r"(releases/|^\.id: )\d+", r"\1N", inner(folder, text))
b64 = lambda s: base64.b64encode(s.encode()).decode(); A = "repos/drew/talk/"; B = A + "branch_protections"; G = A + "tag_protections"; P = A + "pulls"; O = "repos/guild/closed/"; S = "/drew/talk/settings"
def push(name, *does, who="drew", repo="drew/talk", settle=0):   # pull-writes.py's, with what the server says of a refusal
    """does: ("on", branch, from) | ("write", file, text, message) | ("push", refspec …) | any git command"""
    def step(base):
        folder = f"{p.work.name}/{w.FOLDER[base]}"; out = ""
        for d in does:
            if d[0] == "on": p.git(base, "fetch", "-q", p.remote(base, repo=repo), "+refs/heads/*:refs/remotes/o/*"); p.git(base, "checkout", "-q", "-B", d[1], d[2])
            elif d[0] == "write": os.makedirs(os.path.dirname(f"{folder}/{d[1]}"), exist_ok=True); open(f"{folder}/{d[1]}", "w").write(d[2]); p.git(base, "add", "."); p.git(base, "commit", "-q", "-m", d[3], who=who)
            elif d[0] == "push":
                r = p.git(base, "push", "-q", p.remote(base, who, repo), *d[1:], check=False)
                out += f"push {r.returncode} " + " ".join(l[8:].strip() for l in r.stderr.replace("Forgerbil:", "Forgejo:").splitlines() if re.match("remote: Forgejo:", l)) + "\n"
            else: p.git(base, *d)
        settle and pause()(base); return (0, None, None, out)
    step.__doc__ = "git: " + name; return step
def said(state, context, sha):               # what another program says of a commit: as rows, since the port has no address for it yet
    def step(base):
        i = sha(base); q = f"""INSERT INTO commit_status ("index", repo_id, state, sha, target_url, description, context_hash, context, creator_id, created_unix, updated_unix) SELECT coalesce(max("index"), 0) + 1, 5, '{state}', '{i}', 'http://ci.example.test/1', 'It is {state}', '{context}', '{context}', 1, {w.START}, {w.START} FROM commit_status WHERE repo_id = 5 AND sha = '{i}'"""
        subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", q], check=True, capture_output=True); return (0, None, None, "")
    step.__doc__ = f"{context} says {state}"; return step
merge = lambda n, who=D, do="merge", **k: ask(who, "POST", f"{P}/{n}/merge", {"do": do, **k})
review = lambda n, event, who=R, **k: ask(who, "POST", f"{P}/{n}/reviews", {"event": event, "body": "Words", **k})
def settle(base):                            # until the pull requests were looked at with the new rule
    import time; end = time.time() + 6; still = 0; time.sleep(0.2)
    while still < 3 and time.time() < end:
        q = subprocess.run(["podman", "unshare", "sqlite3", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "SELECT count(*) FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.status = 1 AND p.has_merged = 0 AND i.is_closed = 0"], capture_output=True, text=True).stdout.strip(); still = still + 1 if q == "0" else 0; time.sleep(0.05)
def forget(base):                            # the lists of commits on the pages don't show yet what other programs said
    subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "DELETE FROM commit_status"], check=True, capture_output=True); return (0, None, None, "")
def known(base): f.kept[base, "rule"] = f.ask(base, "SELECT max(id) FROM protected_branch WHERE repo_id = 5"); return (0, None, None, "")
def rule(name, **k):
    step = ask(D, "PATCH", f"{B}/{name}", k)
    def go(base): r = step(base); settle(base); return r
    go.__doc__ = step.__doc__; return go
look = lambda n: lambda base: (lambda r: (0, None, None, "\n".join(re.sub(r"\s+", " ", re.sub(r"<[^>]*>", " ", x)).strip() for x in re.findall(r'(?s)<div class="item[^"]*">.*?</div>', "".join(re.findall(r'(?s)<div class="ui attached merge-section.*?</div>\s*</div>\s*</div>', r))))))(w.norm(f.who_asks(base, "drew").open(f"{base}/drew/talk/pulls/{n}").read()))
file = lambda who, path, **k: ask(who, "POST", f"{A}contents/{path}", {"content": b64("x\n"), "message": "By the API", **k})
STEPS = [
  # rules by the API
  ask(D, "GET", B), ask(R, "GET", B), ask(N, "GET", B, meant=(401, 401)), ask(D, "GET", B + "/main"), ask(D, "POST", B, {}), ask(D, "POST", B, {"branch_name": "main", "enable_push": False, "required_approvals": 1}), ask(D, "POST", B, {"rule_name": "main"}), ask(R, "POST", B, {"rule_name": "x"}), ask(R, "PATCH", B + "/main", {"enable_push": True}), ask(R, "DELETE", B + "/main"),
  ask(D, "POST", B, {"rule_name": "release/*", "enable_push": True, "enable_push_whitelist": True, "push_whitelist_usernames": ["robin", "kim"], "push_whitelist_deploy_keys": True, "enable_merge_whitelist": True, "merge_whitelist_usernames": ["drew"], "enable_approvals_whitelist": True, "approvals_whitelist_username": ["robin", "kim"], "protected_file_patterns": "*.lock;vault/**", "unprotected_file_patterns": "docs/**"}),
  ask(D, "POST", B, {"rule_name": "x", "push_whitelist_usernames": ["nobody"]}), ask(D, "POST", B, {"rule_name": "many", "enable_push": True, "push_whitelist_teams": ["coders"], "enable_status_check": True, "status_check_contexts": ["ci/*", "lint"], "required_approvals": -3, "block_on_rejected_reviews": True, "block_on_official_review_requests": True, "block_on_outdated_branch": True, "dismiss_stale_approvals": True, "ignore_stale_approvals": True, "require_signed_commits": True, "apply_to_admins": True}),
  ask(D, "GET", B), ask(D, "GET", B + "/release%2F*"), ask(D, "PATCH", B + "/many", {"enable_push": False, "status_check_contexts": []}), ask(D, "PATCH", B + "/many", {"enable_push": True, "enable_push_whitelist": True, "push_whitelist_deploy_keys": True, "push_whitelist_usernames": ["robin"], "required_approvals": -1}), ask(D, "PATCH", B + "/many", {}), ask(D, "PATCH", B + "/many", {"enable_push": True, "push_whitelist_usernames": [], "protected_file_patterns": "a;b"}), ask(D, "PATCH", B + "/none", {}),
  ask(D, "PATCH", B + "/many", {"push_whitelist_usernames": ["nobody"]}), ask(D, "DELETE", B + "/many"), ask(D, "DELETE", B + "/many"),
  ask(D, "GET", O + "branch_protections"), ask(D, "POST", O + "branch_protections", {"rule_name": "main", "enable_push": True, "enable_push_whitelist": True, "push_whitelist_teams": ["coders", "readers", "chiefs"], "merge_whitelist_teams": ["Owners"], "approvals_whitelist_teams": ["triage"]}), ask(D, "POST", O + "branch_protections", {"rule_name": "y", "push_whitelist_teams": ["nobodies"]}), ask(R, "GET", O + "branch_protections"),
  # rules by the pages
  f.rest,
  sent(D, S + "/branches/edit", {"rule_name": ""}), sent(D, S + "/branches/edit", {"rule_name": "main", "enable_push": "all"}), sent(D, S + "/branches/edit", {"rule_name": "by/hand", "required_approvals": "-1"}), sent(D, S + "/branches/edit", {"rule_name": "by/hand", "enable_status_check": "on", "status_check_contexts": " \r\n"}),
  sent(D, S + "/branches/edit", {"rule_name": "by/{hand,foot}", "rule_id": "0", "enable_push": "whitelist", "whitelist_users": "1,2,7", "whitelist_deploy_keys": "on", "enable_merge_whitelist": "true", "merge_whitelist_users": "2", "enable_status_check": "on", "status_check_contexts": " ci/* \r\nlint\r\n", "required_approvals": "2", "enable_approvals_whitelist": "on", "approvals_whitelist_users": "2,7", "block_on_rejected_reviews": "on", "dismiss_stale_approvals": "on", "protected_file_patterns": "*.lock", "apply_to_admins": "on"}),
  known, sent(D, S + "/branches/edit", {"rule_name": "release/*", "rule_id": "{rule}", "enable_push": "all"}), sent(D, S + "/branches/edit", {"rule_name": "by/foot & more", "rule_id": "{rule}", "enable_push": "none", "required_approvals": "x"}), sent(R, S + "/branches/edit", {"rule_name": "z"}), sent(N, S + "/branches/edit", {"rule_name": "z"}),
  sent(R, S + "/branches/{rule}/delete"), sent(D, S + "/branches/{rule}/delete"), sent(D, S + "/branches/{rule}/delete"), sent(D, S + "/branches/0/delete"),
  # pushes
  push("to a closed branch", ("on", "work", "o/main"), ("write", "a.txt", "1\n", "A"), ("push", "HEAD:main")), push("by force", ("push", "-f", "HEAD:main")), push("a new one, free", ("push", "HEAD:free")), f.rest, push("release by drew", ("push", "HEAD:release/1")), push("release by robin", ("push", "HEAD:release/1"), who="robin"),
  push("a kept file", ("write", "x/yarn.lock", "1\n", "Lock"), ("push", "HEAD:release/1"), who="robin"), push("a kept file among others", ("reset", "-q", "--hard", "HEAD~1"), ("write", "vault/x", "1\n", "Vault"), ("write", "b.txt", "1\n", "B"), ("push", "HEAD:release/1"), who="robin"),
  push("free files", ("reset", "-q", "--hard", "HEAD~2"), ("write", "docs/deep/x.md", "1\n", "Docs"), ("push", "HEAD:release/1")), push("free and other files", ("write", "docs/y.md", "1\n", "Docs 2"), ("write", "c.txt", "1\n", "C"), ("push", "HEAD:release/1")), push("back", ("push", "-f", "HEAD~2:release/1"), who="robin"), push("gone", ("push", ":release/1"), who="robin"),
  push("several, one refused", ("push", "HEAD:free2", "HEAD:main")), push("deeper than the star", ("push", "HEAD:release/1.x/y")), push("the letters' case", ("push", "HEAD:Main")), push("the first branch gone", ("push", ":main")),
  push("a team's", ("on", "guild", "o/main"), ("write", "g.txt", "1\n", "G"), ("push", "HEAD:main"), who="robin", repo="guild/closed"), push("not in the team", ("write", "g.txt", "2\n", "G"), ("push", "HEAD:main"), repo="guild/closed"),
  # files, branches by the API
  ask(D, "GET", A + "branches/main"), ask(R, "GET", A + "branches/main"), ask(N, "GET", A + "branches/main"), ask(R, "GET", A + "branches/release/1"), ask(D, "GET", A + "branches/release/1"), ask(R, "GET", O + "branches"),
  file(D, "api.txt"), f.rest, file(D, "api.txt", new_branch="patch"), f.rest, file(D, "api.txt", branch="release/1"), file(R, "api.txt", branch="release/1"), file(R, "api/yarn.lock", branch="release/1"), file(D, "docs/api.md", branch="release/1"), file(D, "docs/yarn.lock", branch="release/1"), file(D, "z.txt", new_branch="release/2"),
  ask(D, "POST", A + "branches", {"new_branch_name": "release/3"}, meant=(500, 403)), ask(R, "POST", A + "branches", {"new_branch_name": "release/3"}), ask(D, "DELETE", A + "branches/release/3"), ask(D, "DELETE", A + "branches/main"), ask(D, "DELETE", A + "branches/free2", meant=(500, 404)),
  ask(R, "PATCH", A + "branches/release/3", {"name": "third"}), ask(D, "PATCH", A + "branches/free", {"name": "release/free"}), ask(D, "POST", B, {"rule_name": "patch", "enable_push": True}), ask(R, "PATCH", A + "branches/patch", {"name": "patch-2"}), ask(D, "PATCH", A + "branches/patch", {"name": "patch-2"}), ask(D, "GET", B + "/patch-2"), ask(D, "DELETE", B + "/patch-2"),
  # merging into main: one approval needed
  push("two changes", ("on", "one", "o/main"), ("write", "one.txt", "1\n", "One"), ("push", "one"), ("on", "two", "o/main"), ("write", "two.lock", "2\n", "Two"), ("push", "two"), settle=1),
  ask(D, "POST", P, {"head": "one", "base": "main", "title": "One"}), ask(R, "POST", P, {"head": "two", "base": "main", "title": "Two"}), pause(1), look(35), merge(35), merge(35, who=R), merge(35, who=R, force_merge=True), review(35, "APPROVED"), look(35), ask(D, "GET", f"{P}/35/reviews"),
  push("one more on it", ("on", "one", "o/one"), ("write", "one.txt", "2\n", "One 2"), ("push", "one"), settle=1), ask(D, "GET", f"{P}/35/reviews"), rule("main", ignore_stale_approvals=True), look(35), merge(35), review(35, "REQUEST_CHANGES"), rule("main", required_approvals=0, block_on_rejected_reviews=True), look(35), merge(35),
  review(35, "APPROVED"), look(35), rule("main", dismiss_stale_approvals=True, required_approvals=1), push("a third on it", ("write", "one.txt", "3\n", "One 3"), ("push", "one"), settle=1), ask(D, "GET", f"{P}/35/reviews"), look(35), merge(35),
  rule("main", required_approvals=0, enable_status_check=True, status_check_contexts=["ci/*", "lint"]), look(35), merge(35), said("success", "ci/a", p.head_of("one")), merge(35), said("failure", "lint", p.head_of("one")), look(35), merge(35), said("success", "lint", p.head_of("one")), said("pending", "other", p.head_of("one")), look(35),
  rule("main", enable_merge_whitelist=True, merge_whitelist_usernames=["robin"]), look(35), merge(35), rule("main", enable_merge_whitelist=False), rule("main", protected_file_patterns="*.LOCK"), push("on it, so that Forgejo looks again", ("on", "two", "o/two"), ("write", "more-1.txt", "1\n", "More"), ("push", "two"), settle=1), look(36), ask(D, "GET", f"{P}/36"), merge(36),
  rule("main", enable_status_check=False, apply_to_admins=True), merge(36), ask(R, "POST", f"{P}/35/requested_reviewers", {"reviewers": ["drew"]}), ask(D, "POST", f"{P}/35/requested_reviewers", {"reviewers": ["robin"]}), rule("main", block_on_official_review_requests=True), look(35), merge(35), review(35, "APPROVED"),
  rule("main", enable_push=True), push("main itself", ("on", "main", "o/main"), ("write", "m.txt", "1\n", "Main"), ("push", "main"), settle=1), rule("main", enable_push=False, block_on_outdated_branch=True), look(35), merge(35), ask(D, "POST", f"{P}/35/update"), pause(1), look(35), sent(D, "/drew/talk/pulls/36/merge", {"do": "merge"}), merge(35), pause(1.5),
  rule("main", protected_file_patterns="", block_on_outdated_branch=False, require_signed_commits=True, apply_to_admins=False), look(36), merge(36), merge(36, force_merge=True), sent(D, "/drew/talk/pulls/36/merge", {"do": "merge", "force_merge": "true"}), rule("main", require_signed_commits=False, protected_file_patterns="*.lock"), push("on it, so that Forgejo looks again", ("on", "two", "o/two"), ("write", "more-2.txt", "1\n", "More"), ("push", "two"), settle=1), merge(36, who=R, force_merge=True), merge(36), merge(36, force_merge=True), pause(1.5),
  # tags
  ask(D, "GET", G), ask(R, "GET", G), ask(D, "POST", G, {}), ask(D, "POST", G, {"name_pattern": "v*"}), ask(D, "POST", G, {"name_pattern": " v* ", "whitelist_usernames": ["robin"]}, keep="v"), ask(D, "POST", G, {"name_pattern": "v*", "whitelist_usernames": ["drew"]}), ask(D, "POST", G, {"name_pattern": "x", "whitelist_usernames": ["nobody"]}), ask(D, "POST", G, {"name_pattern": "x", "whitelist_teams": ["coders"]}, keep="x"),
  ask(D, "GET", G + "/{v}"), ask(D, "GET", G + "/99"), ask(D, "PATCH", G + "/{x}", {"name_pattern": "/^x[0-9]+$/", "whitelist_usernames": ["drew", "robin"]}), ask(D, "PATCH", G + "/99", {}), ask(D, "PATCH", G + "/{x}", {}), ask(R, "DELETE", G + "/{x}"), ask(D, "GET", G), ask(D, "POST", O + "tag_protections", {"name_pattern": "*", "whitelist_teams": ["coders"], "whitelist_usernames": ["kim"]}), ask(D, "POST", O + "tag_protections", {"name_pattern": "z", "whitelist_teams": ["none"]}),
  sent(D, S + "/tags", {"name_pattern": ""}), sent(D, S + "/tags", {"name_pattern": "by-hand-*", "allowlist_users": "2,7"}), sent(D, S + "/tags", {"name_pattern": "nobody", "allowlist_users": ""}), sent(D, S + "/tags/4", {"name_pattern": "by-hand", "allowlist_users": "1", "allowlist_teams": ""}), sent(D, S + "/tags/99", {"name_pattern": "z"}), sent(R, S + "/tags", {"name_pattern": "z"}), sent(D, S + "/tags/delete", {"id": "5"}), sent(D, S + "/tags/delete", {"id": "99"}), sent(R, S + "/tags/delete", {"id": "4"}),
  push("tags", ("tag", "v7"), ("push", "v7")), push("tags by robin", ("push", "v7"), who="robin"), push("a tag gone", ("push", ":refs/tags/v7")), push("a tag moved", ("push", "-f", "HEAD~1:refs/tags/v7")), push("another", ("tag", "x12"), ("tag", "x"), ("push", "x12", "x")), push("a team's tag", ("on", "guild", "o/main"), ("tag", "t1"), ("push", "t1"), who="robin", repo="guild/closed"), push("not theirs", ("tag", "t2"), ("push", "t2"), repo="guild/closed"),
  ask(D, "POST", A + "tags", {"tag_name": "v2"}), ask(R, "POST", A + "tags", {"tag_name": "v2"}), ask(D, "DELETE", A + "tags/v2"), ask(R, "DELETE", A + "tags/v2"), ask(D, "POST", A + "releases", {"tag_name": "v3"}), ask(D, "POST", A + "releases", {"tag_name": "v3", "draft": True}, keep="d"), ask(D, "PATCH", A + "releases/{d}", {"draft": False}, meant=(500, 422)), ask(R, "POST", A + "releases", {"tag_name": "v4"}), ask(D, "POST", A + "releases", {"tag_name": "v7", "name": "Of a tag that is there"}),
  sent(D, "/drew/talk/releases/new", {"tag_name": "v5", "tag_target": "main", "title": "Five"}), sent(D, "/drew/talk/releases/new", {"tag_name": "v5", "tag_target": "main", "title": "Five", "tag_only": "1"}), sent(D, "/drew/talk/tags/delete", {"id": f.release_id("v7")}), ask(D, "DELETE", G + "/{x}"), ask(D, "DELETE", G + "/{x}"),
  # where everything begins
  sent(D, S + "/branches", {"action": "default_branch", "branch": "nowhere"}), sent(D, S + "/branches", {"action": "other"}), sent(R, S + "/branches", {"action": "default_branch", "branch": "one"}), sent(D, "/drew/markdown/settings/branches", {"action": "default_branch", "branch": "main"}), sent(D, "/drew/diffs/settings/branches", {"action": "default_branch", "branch": "side"}),
  ask(D, "GET", B), ask(D, "GET", G), ask(D, "GET", A + "branches?limit=50"), forget, p.even,
]
PAGES = [f"/drew/{r}/settings/{x}" for r in ("talk", "sample") for x in ("branches", "branches/edit", "tags")] + [S + "/branches/edit?rule_name=" + x for x in ("main", "release%2F*", "none")] + [S + "/tags/" + x for x in ("1", "4", "99")] + [f"/guild/closed/settings/{x}" for x in ("branches", "branches/edit?rule_name=main", "tags", "tags/3")] + \
  [f"/drew/talk/pulls/{n}" for n in (30, 35, 36)] + ["/drew/talk/pulls/36/files", "/drew/talk/tags", "/drew/talk/releases", "/drew/talk", "/drew/empty/settings/tags", "/drew/empty/settings/branches", "/guild/closed"]
if __name__ == "__main__": sys.exit(w.main(STEPS, p.TABLES + ["protected_branch", "protected_tag", "renamed_branch"], PAGES, p.before))
