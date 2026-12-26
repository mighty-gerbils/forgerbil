#!/usr/bin/env python3
"""pull-writes.py [-v] [-s: git over SSH (test/data/make-keys.py)]: writes.py for pushes and pull requests: real `git push`, opening, merging, updating, retargeting, cleaning up. The ids of
commits made by the servers differ by their times, so an id is shown as what its commit holds: files, parents, author, message."""
import hashlib, importlib.util, os, re, subprocess, sys, tempfile, threading, time
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
post, D, R, N, T, REF, OURS = w.post, w.D, w.R, w.N, w.T, w.REF, w.OURS
work = tempfile.TemporaryDirectory(dir=w.SCRATCH); known = {}
def git(base, *a, who="drew", check=True):
    env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0", GIT_AUTHOR_DATE="2026-12-21T09:00:00-0800", GIT_COMMITTER_DATE="2026-12-21T09:00:00-0800")
    for k in ("AUTHOR", "COMMITTER"): env[f"GIT_{k}_NAME"] = who.title(); env[f"GIT_{k}_EMAIL"] = who + "@example.test"
    r = subprocess.run(["git", "-C", f"{work.name}/{w.FOLDER[base]}", *a], env=env, capture_output=True, text=True, timeout=60)
    if check and r.returncode: raise RuntimeError(f"git {a}: {r.stderr}")
    return r
SSH = "-s" in sys.argv; PORT = {REF: 3029, OURS: 3028}
remote = lambda base, who="drew", repo="drew/talk": f"ssh://{who}@127.0.0.1:{PORT[base]}/{repo}.git" if SSH else f"http://{who}:{w.PASS}@{base[7:]}/{repo}.git"
if SSH:                                      # whose key it is says the name in the address; the server knows only the user git
    os.environ["GIT_SSH_COMMAND"] = "python3 -I " + work.name + "/ssh.py"; os.environ["GIT_SSH_VARIANT"] = "ssh"
    with open(work.name + "/ssh.py", "w") as f: f.write(f"""import os, sys
a = sys.argv[1:]; i = next(i for i, x in enumerate(a) if x.endswith("@127.0.0.1")); who = a[i].split("@")[0]; a[i] = "git@127.0.0.1"
os.execvp("ssh", ["ssh", "-F", "/dev/null", "-i", "{w.SCRATCH}/keys/" + who, "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "UserKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=no", "-o", "LogLevel=ERROR", *a])
""")
hints = lambda text: "".join(re.sub(r"https?://[^/]+/", "HOST/", l).rstrip() + "\n" for l in text.splitlines() if re.match("remote: (Create a new|Visit the|  http)", l))
def pushing(name, *does, who="drew", repo="drew/talk"):
    """does: ("on", branch, from) | ("write", file, text, message) | ("push", refspec …) | any git command"""
    def step(base):
        folder = f"{work.name}/{w.FOLDER[base]}"; out = ""
        for d in does:
            if d[0] == "on": git(base, "fetch", "-q", remote(base), "+refs/heads/*:refs/remotes/o/*"); git(base, "checkout", "-q", "-B", d[1], d[2])
            elif d[0] == "folder": os.makedirs(f"{folder}/{d[1]}", exist_ok=True)
            elif d[0] == "write": open(f"{folder}/{d[1]}", "w").write(d[2]); git(base, "add", "."); git(base, "commit", "-q", "-m", d[3], who=who)
            elif d[0] == "push": r = git(base, "push", "-q", remote(base, who, repo), *d[1:], check=False); out += f"push {r.returncode} " + (hints(r.stderr) if SSH else "")
            else: git(base, *d)
        pause()(base); return (0, None, None, out)
    step.__doc__ = "git: " + name; return step
def pause(_=0):                              # until no pull request is being looked at, three times in a row
    def step(base):
        still = 0; end = time.time() + 12; time.sleep(1.5)
        while still < 3 and time.time() < end:
            q = subprocess.run(["podman", "unshare", "sqlite3", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "SELECT count(*) FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.status = 1 AND p.has_merged = 0 AND i.is_closed = 0"], capture_output=True, text=True).stdout.strip()
            still = still + 1 if q == "0" else 0; time.sleep(0.15)
        return (0, None, None, "")
    step.__doc__ = "a pause"; return step
def head_of(branch, repo="drew/talk"): return lambda base: git(base, "ls-remote", remote(base, repo=repo), "refs/heads/" + branch).stdout[:40]
def label(folder, text):                     # ids of commits => a digest of what they hold
    names = known.get(folder)
    if names is None:
        names = known[folder] = {}; root = f"{w.SCRATCH}/{folder}/git/repositories"
        script = f'for r in {root}/*/*.git; do git -c safe.directory="*" -C $r cat-file --batch-all-objects --batch-check="%(objectname) %(objecttype)" | grep commit$ | cut -d" " -f1 | git -c safe.directory="*" -C $r log --no-walk=unsorted --stdin --format="%H%x01%T%x01%P%x01%an <%ae>%x01%cn <%ce>%x01%B%x02"; done'
        out = subprocess.run(["podman", "unshare", "sh", "-c", script], capture_output=True, text=True, check=True).stdout
        held = {p[0].strip(): p[1:] for p in (c.split("\x01") for c in out.split("\x02")) if len(p) > 5}
        def name(i):
            if i not in names: t = held.get(i); names[i] = i if t is None else hashlib.sha1("|".join([t[0], *map(name, t[1].split()), *t[2:4], re.sub(r"\b[0-9a-f]{40}\b", lambda m: name(m[0]), t[4])]).encode()).hexdigest()
            return names[i]
        for i in held: name(i)
        for i in held: names[i[:10]] = names[i][:10]; names[i[:7]] = names[i][:7]
    if folder == "ref-copy" or folder == "copy": text = re.sub(r"(issuecomment-|/comments/|data-(?:comment-)?id=\"|comment-|event-)\d+", r"\1N", text)
    text = re.sub(r"\\\"Timestamp\\\":\\\"[^\"]*Z\\\"", "(made here)", text)
    return re.sub(r"\b(?:[0-9a-f]{40}|[0-9a-f]{10}|[0-9a-f]{7})\b", lambda m: names.get(m[0], m[0]), text)
lock = threading.Lock()
def labelled(folder, text):
    with lock: return label(folder, text)
w.LABEL = labelled; w.BY_ID.remove("comment")
w.IGNORED = ("size", "git_size", "comment_id")   # how git packed it; and what follows a push comes at its own time, so comments have other numbers
def before():
    for b in (REF, OURS):
        subprocess.run(["git", "clone", "-q", remote(b), f"{work.name}/{w.FOLDER[b]}"], check=True, env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null"))
P = lambda n, a: f"{T}/pulls/{n}/{a}"; C = lambda s: f"{T}/compare/{s}"
merge = lambda n, style, who=D, **k: post(who, P(n, "merge"), {"do": style, "merge_title_field": "", "merge_message_field": "", **k})
# numbers: 1-34 are there; 30 clean, 31 clash (WIP), 34 given-up (closed)
def moved_while_closed(base):
    """39 was rebased while it was closed: reopening it writes a line for that push, in Forgejo nothing does"""
    def sql(q): return subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", q], check=True, capture_output=True, text=True).stdout.split()
    lines = f"FROM comment WHERE type = 29 AND content LIKE '%\"is_force_push\":true%' AND issue_id = (SELECT issue_id FROM pull_request WHERE base_repo_id = 5 AND \"index\" = 39) AND id > (SELECT max(id) FROM comment WHERE type = 2 AND issue_id = (SELECT issue_id FROM pull_request WHERE base_repo_id = 5 AND \"index\" = 39))"
    n = len(sql(f"SELECT id {lines}"))
    if base == w.OURS: sql(f"DELETE {lines}")
    return (0, None, None, "as meant" if n == (1 if base == w.OURS else 0) else f"{n} lines")
STEPS = [
  pushing("a branch", ("on", "feature", "o/main"), ("write", "feature.txt", "one\n", "Feature, part 1\n\ncloses #5"), ("write", "feature.txt", "one\ntwo\n", "Feature, part 2, see #6 & #30"), ("push", "feature")),
  post(D, C("main...feature"), {"title": "The *feature*", "content": "Closes #6, see #7.", "label_ids": "1", "assignee_ids": "2", "milestone_id": "1", "allow_maintainer_edit": "on"}),       # 35
  post(D, C("main...nowhere"), {"title": "Nothing"}), post(D, C("main...feature"), {"title": " "}), post(N, C("main...feature"), {"title": "Nobody"}),
  post(R, C("main...robin:from-fork"), {"title": "From the fork", "content": "Of robin", "allow_maintainer_edit": "on"}),                                                                     # 36
  pushing("more on it", ("write", "feature.txt", "one\ntwo\nthree\n", "Feature, part 3"), ("push", "feature")),
  pushing("by force", ("reset", "-q", "--hard", "HEAD~1"), ("write", "feature.txt", "one\ntwo\n3\n", "Feature, part 3 again"), ("push", "-f", "feature")),
  pushing("the fork", ("on", "from-fork", "o/main"), ("write", "fork-3.txt", "3\n", "Fork, part 3"), ("push", "from-fork"), who="robin", repo="robin/talk"),
  pushing("main", ("on", "main", "o/main"), ("write", "main.txt", "main\n", "On main, fixes #7, reopens #2"), ("write", "main.txt", "main 2\n", "On main, again"), ("push", "main")),
  pushing("tags", ("tag", "v1.0"), ("tag", "-a", "v1.1", "-m", "Version 1.1\n\nWords."), ("push", "v1.0", "v1.1")), pushing("a tag gone", ("push", ":refs/tags/v1.0")),
  merge(31, "merge"), post(D, P(31, "title"), {"title": "a clash"}), merge(31, "merge"), merge(30, "dance"), merge(30, "merge", head_commit_id="1" * 37), merge(30, "fast-forward-only"),
  merge(30, "merge", merge_title_field="Merged by hand", merge_message_field="With words.\n\nfixes #8"), pause(1.5), merge(30, "merge"), post(D, P(30, "cleanup")), post(D, P(30, "cleanup")),
  post(D, P(35, "update?style=merge")), pause(1.2), post(D, P(35, "update?style=merge")), merge(35, "squash", delete_branch_after_merge="on", head_commit_id=head_of("feature")), pause(1.5),
  pushing("two for two", ("on", "lower", "o/main"), ("write", "lower.txt", "1\n", "Lower 1"), ("write", "lower.txt", "2\n", "Lower 2"), ("push", "lower")), pushing("and on it", ("write", "upper.txt", "1\n", "Upper"), ("push", "HEAD:upper")), pushing("one more name", ("push", "HEAD~1:refs/heads/same")),
  post(D, C("main...lower"), {"title": "Lower"}), post(D, C("lower...upper"), {"title": "Upper"}), post(R, C("main...upper"), {"title": "Upper into main"}), pause(1),                       # 37 38 39
  post(D, f"{T}/pull/38/target_branch", {"target_branch": "main"}), post(D, f"{T}/pull/38/target_branch", {"target_branch": "same"}), post(D, f"{T}/pull/38/target_branch", {"target_branch": "nowhere"}), post(D, f"{T}/pull/38/target_branch", {"target_branch": ""}), post(D, f"{T}/pull/38/target_branch", {"target_branch": "lower"}), post(N, f"{T}/pull/38/target_branch", {"target_branch": "lower"}),
  post(D, P(39, "comments"), {"content": "", "status": "close"}), pushing("main moves", ("on", "main", "o/main"), ("write", "main.txt", "main 3\n", "On main, a third time"), ("push", "main")),
  merge(37, "rebase", delete_branch_after_merge="on"), pause(1.5), post(D, P(38, "update?style=rebase")), pause(1.2), merge(38, "rebase-merge", merge_title_field="Rebased & merged"), pause(1.5),
  post(D, P(39, "comments"), {"content": "", "status": "reopen"}), pause(1), moved_while_closed, post(D, P(39, "comments"), {"content": "", "status": "close"}), pushing("its branch gone", ("push", ":refs/heads/upper")), post(D, P(39, "comments"), {"content": "", "status": "reopen"}),
  post(D, P(34, "comments"), {"content": "", "status": "reopen"}), pause(1), pushing("a closed branch", ("push", ":refs/heads/given-up")),
  merge(36, "squash", who=R), pause(1.5), post(D, P(31, "delete")), post(D, P(33, "cleanup")), post(D, P(999, "merge")),
]
def even(base):
    """what isn't compared: how git packed it, and what the last look at a closed one said"""
    pause()(base); time.sleep(1); subprocess.run(["podman", "unshare", "sqlite3", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "PRAGMA busy_timeout = 5000; UPDATE repository SET size = 0, git_size = 0; UPDATE pull_request SET status = 2 WHERE issue_id IN (SELECT id FROM issue WHERE is_closed = 1)"], check=True, capture_output=True); return (0, None, None, "")
STEPS.append(even); w.ANY_ORDER = True        # comments of the same second come in either order
def fork_urls(steps):                        # the fork's address differs by server
    for i, st in enumerate(steps):
        if callable(st) and st.__doc__ == "git: the fork":
            def step(base, d="the fork"):
                git(base, "fetch", "-q", remote(base, "robin", "robin/talk"), "from-fork"); git(base, "checkout", "-q", "-B", "from-fork", "FETCH_HEAD")
                open(f"{work.name}/{w.FOLDER[base]}/fork-3.txt", "w").write("3\n"); git(base, "add", "."); git(base, "commit", "-q", "-m", "Fork, part 3", who="robin"); r = git(base, "push", "-q", remote(base, "robin", "robin/talk"), "from-fork", check=False); pause()(base); return (0, None, None, f"push {r.returncode}")
            step.__doc__ = st.__doc__; steps[i] = step
fork_urls(STEPS)
PAGES = [f"{T}/{k}/{n}" for k, l in (("pulls", (30, 32, 33, 34, 35, 36, 37, 38, 39)), ("issues", (2, 5, 6, 7, 8))) for n in l] + [f"{T}/pulls/{n}/{x}" for n in (30, 35, 36, 37, 38) for x in ("commits", "files")] + [T, T + "/pulls", T + "/pulls?state=closed", T + "/issues", "/"] + \
  [C(x) for x in ("", "main...clash", "main..clash", "clash...main", "main...main", "main...squash", "clash", "main...v1.1", "main...robin:from-fork", "main...robin/talk:from-fork", "main...nobody:x", "main...nowhere", "main...clash.diff", "main...clash?style=split", "main...same", "v1.1...main", "main...clash?file-only=true&files=poem.txt")]
TABLES = w.TABLES + ["branch", "release", "commit_status"]
if __name__ == "__main__": sys.exit(w.main(STEPS, TABLES, PAGES, before))
