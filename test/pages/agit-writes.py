#!/usr/bin/env python3
"""agit-writes.py [-v] [-s: over SSH]: writes.py for pull requests that need no fork (refs/for/…), maintainers who change a fork's branch, teams
asked for a review and CODEOWNERS. After tools/ref-copy.sh and a fresh port, with test/data/make-fork.py's robin/talk and make-orgs.py's guild."""
import importlib.util, os, re, sys
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
p = load("pull-writes"); a = load("api-writes"); w = a.w = p.w; ask, D, R, N = a.ask, a.D, a.R, a.N; post, pushing, pause = w.post, p.pushing, p.pause; T = "/drew/talk"; G = "/guild/open"
P = lambda n, x: f"{T}/pulls/{n}/{x}"
def push(name, *what, who="robin", repo="drew/talk"):   # and what the server says to who pushes
    def step(base):
        r = p.git(base, "push", p.remote(base, who, repo), *what, check=False); pause()(base)
        said = [re.sub(r"https?://[^/ ]+/", "HOST/", l).rstrip() for l in r.stderr.replace("remote: Forgerbil:", "remote: Forgejo:").replace("https://forgejo.org/docs/v17.0/user/git-cli/agit-support/", "https://HOST/-/help/pull-requests#without-a-fork").splitlines()]
        return (0, None, None, f"{r.returncode}\n" + "\n".join(l for l in said if re.match(r"remote: *\S|.*(\[|->)", l) and "Processed" not in l and "Processing" not in l))
    step.__doc__ = f"push {name}: {' '.join(what)}"; return step
def tree(repo, ref, who="drew"):             # what is there now
    def step(base): r = p.git(base, "ls-remote", p.remote(base, who, repo), ref, check=False); return (0, None, None, r.stdout)
    step.__doc__ = f"{repo} {ref}"; return step
def commit(name, on, file, text, message, who="robin"): return pushing(name, ("on", name, on), ("write", file, text, message), who=who)
more = lambda file, text, message, who="robin": pushing("more", ("write", file, text, message), who=who)
owners = "# who is asked\n.*\\.go @robin\nsrc/.* kim @guild/readers\n!.*\\.md  drew\n"
STEPS = [
  # 35: robin, who isn't asked for a fork; 36 with words of its own; a third branch as the target
  commit("t1", "o/main", "agit.txt", "one\n", "By AGit, a title\n\nAnd its words, see #6."),
  push("without a topic", "HEAD:refs/for/main"), push("a new one", "HEAD:refs/for/main/first"), push("the same again", "HEAD:refs/for/main/first"), tree("drew/talk", "refs/pull/*"),
  more("agit.txt", "one\ntwo\n", "Second part"), push("more of it", "HEAD:refs/for/main/first"), push("by an option", "HEAD:refs/for/main", "-o", "topic=first"),
  pushing("another line", ("reset", "-q", "--hard", "HEAD~1"), ("write", "agit.txt", "one\n2\n", "Second part, otherwise")), push("not ahead", "HEAD:refs/for/main/first"), push("by force", "HEAD:refs/for/main/first", "-o", "force-push=true"),
  commit("t2", "o/main", "agit2.txt", "x\n", "Its title"), push("with words", "HEAD:refs/for/main", "-o", "topic=second", "-o", "title=A *better* title", "-o", "description=Words of its own, closes #7"),
  commit("t3", "o/main", "agit3.txt", "x\n", "Drew's own", who="drew"), push("by the owner", "HEAD:refs/for/main/third", who="drew"), push("nowhere", "HEAD:refs/for/nowhere/x"), push("nothing new", "o/main:refs/for/main/nothing"),
  push("a branch, by who can't write", "HEAD:refs/heads/x", who="robin", repo="drew/sample"),
  post("drew", P(35, "comments"), {"content": "Seen"}), post("drew", P(35, "merge"), {"do": "merge", "merge_title_field": "", "merge_message_field": ""}), pause(1), post("drew", P(36, "comments"), {"content": "", "status": "close"}),
  # maintainers in robin's fork
  post("robin", f"{T}/compare/main...robin:from-fork", {"title": "From the fork", "content": "", "allow_maintainer_edit": "on"}), pause(1),   # 38
  commit("m1", "o/main", "m.txt", "x\n", "Not on it", who="drew"),
  post("robin", P(38, "set_allow_maintainer_edit"), {"allow_maintainer_edit": "false"}), post("drew", P(38, "set_allow_maintainer_edit"), {"allow_maintainer_edit": "true"}), post("robin", P(38, "set_allow_maintainer_edit"), {"allow_maintainer_edit": "true"}),
  ask("all", "PATCH", "repos/drew/talk/pulls/38", {"allow_maintainer_edit": False}), ask("robin-all", "PATCH", "repos/drew/talk/pulls/38", {"allow_maintainer_edit": False}), ask("robin-all", "PATCH", "repos/drew/talk/pulls/38", {"allow_maintainer_edit": True}), ask("all", "GET", "repos/drew/talk/pulls/38"),
]
def maintain(base):                          # drew adds a commit to robin's branch
    r = [p.git(base, "fetch", "-q", p.remote(base, "drew", "robin/talk"), "from-fork", check=False), p.git(base, "checkout", "-q", "-B", "m2", "FETCH_HEAD", check=False)]
    open(f"{p.work.name}/{w.FOLDER[base]}/kept.txt", "a").write("by a maintainer\n"); p.git(base, "add", "."); p.git(base, "commit", "-q", "--allow-empty", "-m", "By a maintainer")
    r += [p.git(base, "push", "-q", p.remote(base, "drew", "robin/talk"), "HEAD:from-fork", check=False), p.git(base, "push", "-q", p.remote(base, "drew", "robin/talk"), "HEAD:other", check=False), p.git(base, "push", "-q", p.remote(base, "drew", "robin/talk"), "HEAD:refs/tags/mine", check=False)]
    pause()(base); return (0, None, None, str([x.returncode for x in r]))
maintain.__doc__ = "a maintainer's push"
STEPS += [maintain, ask("robin-all", "PATCH", "repos/drew/talk/pulls/38", {"allow_maintainer_edit": False}), maintain, ask("robin-all", "PATCH", "repos/drew/talk/pulls/38", {"allow_maintainer_edit": True}),
]
def guild(base):                             # CODEOWNERS on its home branch, and a branch with files of theirs
    g = lambda *x, **k: p.git(base, *x, **k); at = p.remote(base, "drew", "guild/open"); f = f"{p.work.name}/{w.FOLDER[base]}"
    g("fetch", "-q", at, "+refs/heads/*:refs/remotes/g/*"); home = sorted(l for l in g("for-each-ref", "--format=%(refname:short)", "refs/remotes/g").stdout.split())
    g("checkout", "-q", "-B", "gm", "g/main"); open(f + "/CODEOWNERS", "w").write(owners); g("add", "."); g("commit", "-q", "-m", "Owners"); r = [g("push", "-q", at, "HEAD:main", check=False).returncode]
    for branch, files in (("code", {"x.go": "package x\n", "src/a.txt": "a\n"}), ("words", {"w.md": "w\n"}), ("draft", {"y.go": "package y\n"})):
        g("checkout", "-q", "-B", "g-" + branch, "gm")
        for n, t in files.items(): os.makedirs(os.path.dirname(f + "/" + n) or f, exist_ok=True); open(f + "/" + n, "w").write(t)
        g("add", "."); g("commit", "-q", "-m", "On " + branch); r.append(g("push", "-q", at, "HEAD:" + branch, check=False).returncode)
    pause()(base); return (0, None, None, f"{home} {r}")
guild.__doc__ = "guild's branches"
GP = "repos/guild/open/pulls"
STEPS += [guild, ask("all", "POST", GP, {"head": "code", "base": "main", "title": "Code"}, keep="code"), ask("all", "POST", GP, {"head": "words", "base": "main", "title": "Words"}, keep="words"), ask("all", "POST", GP, {"head": "draft", "base": "main", "title": "WIP: Draft"}, keep="draft"), pause(1),
]
def of(branch):                              # the number of guild's pull request from a branch
    return lambda base: w_db(base, f"SELECT p.\"index\" FROM pull_request p WHERE p.head_branch = '{branch}' ORDER BY p.id DESC LIMIT 1")
def w_db(base, sql):
    import subprocess; return subprocess.run(["podman", "unshare", "sqlite3", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", sql], capture_output=True, text=True).stdout.strip()
def later(who, method, branch, rest, fields=None, **k):
    def step(base): return ask(who, method, f"{GP}/{of(branch)(base)}{rest}", fields, **k)(base)
    step.__doc__ = f"{who} {method} {branch}{rest} {fields}"; return step
def issue_of(branch): return lambda base: w_db(base, f"SELECT issue_id FROM pull_request WHERE head_branch = '{branch}' ORDER BY id DESC LIMIT 1")
def team(name): return lambda base: "-" + w_db(base, f"SELECT id FROM team WHERE org_id = 8 AND lower_name = '{name}'")
def reviewers(who, action, branch, whom): return post(who, G + "/issues/request_review", {"action": action, "id": whom, "issue_ids": issue_of(branch)}, "form")
STEPS += [
  later("all", "PATCH", "draft", "", {"title": "No draft any more"}), pause(.5), later("all", "GET", "code", ""), later("all", "GET", "code", "/reviews"), later("all", "GET", "draft", "/reviews"),
  reviewers("drew", "attach", "words", team("readers")), reviewers("drew", "attach", "words", team("readers")), reviewers("drew", "attach", "words", team("owners")), reviewers("drew", "detach", "words", team("owners")), reviewers(N, "attach", "words", team("owners")), reviewers("drew", "attach", "words", "-999"),
  later("all", "POST", "words", "/requested_reviewers", {"team_reviewers": ["nothing"]}), later("all", "POST", "words", "/requested_reviewers", {"team_reviewers": ["Owners"], "reviewers": ["robin"]}), later("all", "DELETE", "words", "/requested_reviewers", {"team_reviewers": ["Owners"]}),
  later("all", "GET", "words", ""), later("all", "GET", "words", "/reviews"), later("robin-all", "POST", "code", "/reviews", {"event": "APPROVED", "body": "Good"}), later("all", "GET", "code", "/reviews"), later("robin-all", "POST", "words", "/reviews", {"event": "REQUEST_CHANGES", "body": "Not yet"}), later("all", "GET", "words", ""),
]
STEPS.append(p.even)
w.ANY_ORDER = True
# git is told that a push by force was one; Forgejo doesn't
w.MEANT = lambda who, method, path, fields, ref, ours: who.startswith("push by force") and ref[3].split("\n")[:3] == ours[3].split("\n")[:3] and "(forced update)" in ours[3]
PAGES = [f"{T}/pulls/{n}{x}" for n in (35, 36, 37, 38) for x in ("", "/files", "/commits")] + [T + "/pulls", T + "/pulls?state=closed", "/robin/talk", "/robin/talk/src/branch/from-fork/kept.txt", G + "/pulls", G + "/src/branch/main/CODEOWNERS", "/robin/talk/src/branch/from-fork"]
if __name__ == "__main__": sys.exit(w.main(STEPS, w.TABLES + ["branch"], PAGES, p.before))
