#!/usr/bin/env python3
"""editor-writes.py [-v]: writes.py for changing code from the pages: new files, editing, moving, deleting, uploads, patches, cherry-picks and reverts, to the
same branch or a new one; branches made, deleted and brought back; patches and forks brought up to date by the API. After tools/ref-copy.sh and a fresh port."""
import importlib.util, os, re, subprocess, sys
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
f = load("file-writes"); w, p, sent, get, rest, ask, D, R, N = f.w, f.p, f.sent, f.get, f.rest, f.ask, f.D, f.R, f.N; T = "/drew/talk"; A = "repos/drew/talk/"; F = "/robin/talk"
fill = f.fill; f.fill = lambda base, s: s(base) if callable(s) else fill(base, s)
def now(branch="main", repo="drew/talk"): return lambda base: p.git(base, "ls-remote", p.remote(base, repo=repo), "refs/heads/" + branch).stdout[:40]
def old(n, branch="main"): return lambda base: subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", f"{w.SCRATCH}/{w.FOLDER[base]}/git/repositories/drew/talk.git", "rev-parse", f"refs/heads/{branch}~{n}"], capture_output=True, text=True).stdout.strip()
def form(path, content="Written.\n", branch="main", new=None, summary="", more="", **k):
    return {"tree_path": path, "content": content, "commit_summary": summary, "commit_message": more, "commit_choice": "commit-to-new-branch" if new else "direct", "new_branch_name": new or "", "last_commit": now(branch), "commit_mail_id": "-1", **k}
def edit(what, path, *a, who=D, repo=T, branch="main", **k): return sent(who, f"{repo}/{what}/{branch}/{path if what != '_new' else ''}", form(k.pop("to", path), *a, branch=branch, **k))
def uploaded(who, name, data, keep, repo=T): return f.r.upload(who, name, data, keep, "file", None, repo + "/upload-file")
def at_commit(kind, sha, branch="main", **k):   # cherry-pick or revert
    s = sent(D, "", form("", "", branch, **k, revert="true" if kind == "revert" else "false"))
    def step(base): return sent(D, f"{T}/_cherrypick/{sha(base)}/{branch}", form("", "", branch, **k, revert="true" if kind == "revert" else "false"))(base)
    step.__doc__ = f"{kind} on {branch} {k}"; return step
PATCH = "diff --git a/by-patch.txt b/by-patch.txt\nnew file mode 100644\nindex 0000000..ce01362\n--- /dev/null\n+++ b/by-patch.txt\n@@ -0,0 +1 @@\n+hello\n"
MOVE = lambda name: "diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1 +1 @@\n-hello\n+hallo\n" % ((name,) * 4)
STEPS = [
  # new files
  edit("_new", "one.txt"), rest, edit("_new", "deep/er/two.md", "# Two\r\n\r\nLines\r\n", summary="Add two", more="With words, #1 and @robin.\n\nFixes #2"), rest, edit("_new", "one.txt"), edit("_new", "README.md/x"), edit("_new", "deep"), edit("_new", ""), edit("_new", "../x"), edit("_new", ".git/config"), edit("_new", "empty.txt", ""), rest,
  edit("_new", "Größe &.txt", "ü"), rest, edit("_new", "signed.txt", signoff="on"), rest, edit("_new", "no.txt", who=N), edit("_new", "no.txt", who=R), edit("_new", "no.txt", branch="nowhere"), edit("_new", "on-new.txt", new="made-here"), rest, edit("_new", "x.txt", new="made-here"), edit("_new", "x.txt", new="a b"), edit("_new", "x.txt", new=""), edit("_new", "x.txt", new="main/x"),
  # editing, moving, both, too late
  edit("_edit", "one.txt", "Changed.\n"), rest, edit("_edit", "one.txt", "Changed.\n"), rest, edit("_edit", "one.txt", "Moved.\n", to="moved/one.txt"), rest, edit("_edit", "moved/one.txt", "Moved.\n", to="deep/er/two.md"), edit("_edit", "nothing.txt"), edit("_edit", "deep"), edit("_edit", "deep/er/two.md", "Late\n", last_commit=old(9)), rest, edit("_edit", "empty.txt", "Full\n", new="edited-here", summary="Fill it"), rest,
  sent(D, T + "/_preview/main/deep/er/two.md", {"content": "# Two\n\nOther lines\n"}), sent(D, T + "/_preview/main/deep/er/two.md", {"content": "# Two\n\nLines\n"}), sent(R, T + "/_preview/main/README.md", {"content": "x"}), get(D, T + "/_edit/main/deep/er/two.md"), get(D, T + "/_new/main/deep?filename=x/y.txt"), get(D, T + "/_edit/main/deep"), get(R, T + "/_edit/main/README.md"), get(N, T + "/_edit/main/README.md"), get(D, T + "/_edit/main/nothing"),
  # deleting
  edit("_delete", "empty.txt", summary="Away with it"), rest, edit("_delete", "empty.txt"), edit("_delete", "deep"), rest, edit("_delete", "moved/one.txt", new="deleted-here"), rest, edit("_delete", "README.md", who=R), get(D, T + "/_delete/main/README.md"),
  # uploads
  uploaded(D, "up.bin", b"\0\1\2" * 100, "u1"), uploaded(D, "up.txt", b"text\n", "u2"), uploaded(D, "README.md", b"# Another\n", "u3"), uploaded(D, "gone.txt", b"x", "u4"), uploaded(R, "his.txt", b"x", "u5"), sent(D, T + "/upload-remove", {"file": "{u4}"}),
  sent(D, T + "/_upload/main/", {**form("up", ""), "files": "{u1}"}), rest, sent(D, T + "/_upload/main/", {**form("", "", summary="Read this"), "files": "{u3}"}), rest, sent(D, T + "/_upload/main/", {**form("up", ""), "files": "{u4}"}), sent(D, T + "/_upload/main/", form("up", "")), sent(D, T + "/_upload/main/", {**form("README.md", ""), "files": "{u2}"}), sent(D, T + "/_upload/main/", {**form("up", "", new="uploaded-here"), "files": "{u2}"}), rest,
  # patches
  sent(D, T + "/_diffpatch/main/", form("patch", PATCH)), rest, sent(D, T + "/_diffpatch/main/", form("patch", PATCH)), sent(D, T + "/_diffpatch/main/", form("patch", "nonsense")), sent(D, T + "/_diffpatch/main/", form("patch", MOVE("by-patch.txt"), new="patched-here", summary="Hallo")), rest, sent(R, T + "/_diffpatch/main/", form("patch", PATCH)), get(D, T + "/_diffpatch/main/"),
  ask(D, "POST", A + "diffpatch", {"sha": "0" * 40, "content": MOVE("by-patch.txt"), "branch": "main", "message": "By the API"}), rest, ask(D, "POST", A + "diffpatch", {"sha": "0" * 40, "content": "x", "branch": "main"}), ask(D, "POST", A + "diffpatch", {"sha": "0" * 40, "content": PATCH, "branch": "nowhere"}), ask(R, "POST", A + "diffpatch", {"sha": "0" * 40, "content": PATCH, "branch": "main"}),
  # one commit elsewhere, and back
  at_commit("cherry-pick", old(0, "made-here"), "main"), rest, at_commit("cherry-pick", old(0, "made-here"), "main"), rest, at_commit("cherry-pick", old(0, "deleted-here"), "main", new="picked-here", summary="Pick"), rest, at_commit("revert", old(0), "main"), rest, at_commit("revert", old(3), "main", new="back-here"), rest, at_commit("cherry-pick", lambda b: "0" * 40, "main"),
  # branches
  sent(D, T + "/branches/_new/branch/main", {"new_branch_name": "b1"}), rest, sent(D, T + "/branches/_new/branch/main", {"new_branch_name": "b1"}), sent(D, T + "/branches/_new/branch/main", {"new_branch_name": "b1/x"}), sent(D, T + "/branches/_new/branch/main", {"new_branch_name": "a..b"}), sent(D, T + "/branches/_new/branch/main", {"new_branch_name": ""}), sent(D, T + "/branches/_new/branch/nowhere", {"new_branch_name": "b2"}),
  sent(D, T + "/branches/_new/branch/main", {"new_branch_name": "a-tag", "create_tag": "true"}), rest, sent(D, T + "/branches/_new/tag/a-tag", {"new_branch_name": "of-tag"}), rest, sent(R, T + "/branches/_new/branch/main", {"new_branch_name": "his"}), sent(N, T + "/branches/_new/branch/main", {"new_branch_name": "no"}),
  sent(D, T + "/branches/delete?name=b1", {}), rest, sent(D, T + "/branches/delete?name=b1", {}), sent(D, T + "/branches/delete?name=main", {}), sent(D, T + "/branches/delete?name=nowhere", {}), sent(R, T + "/branches/delete?name=of-tag", {}), get(D, T + "/branches"),
  sent(D, T + "/branches/restore", {"branch_id": lambda b: f.r.ask(b, "SELECT id FROM branch WHERE name = 'b1' AND is_deleted = 1"), "name": "b1"}), rest, sent(D, T + "/branches/restore", {"branch_id": "99999", "name": "b1"}), get(D, T + "/branches"),
  # a fork
  edit("_new", "in-fork.txt", who=R, repo=F, last_commit=now("main", "robin/talk")), rest, ask(R, "GET", "repos/robin/talk/sync_fork"), ask(R, "GET", "repos/robin/talk/sync_fork/main"), ask(R, "POST", "repos/robin/talk/sync_fork"), ask(R, "POST", "repos/robin/talk/sync_fork/main"), ask(D, "GET", A + "sync_fork"), ask(N, "POST", "repos/robin/talk/sync_fork"),
]
PAGES = [T, T + "/commits/branch/main", T + "/branches", T + "/src/branch/main/deep/er", T + "/src/branch/made-here", "/drew", T + "/tags", F]
def meant(who, method, path, fields, ref, ours):
    d = f"{who} {method} {path} {fields}"
    if "_upload/" in d: return ref[0] == ours[0] == 200 and "Failed to upload files" in ref[3] and "Failed to upload files" in ours[3]
    if "'../x'" in d: return ref[:3] == ours[:3] and "outside repository" in ref[3] and "filename is invalid" in ours[3]
    if "sync_fork" in d: return ref[0] == ours[0] == 200 or (ref[0], ours[0]) == (403, 401)          # the parent is at the other commit
    if "diffpatch" in d and ("'nonsense'" in d or '"content": "x"' in d or '"sha": "0000' in d): return (ref[0], ours[0]) in ((200, 200), (500, 422))      # why it doesn't fit, in other words
    return "/_edit/" in d and ref[0] == ours[0] == 200                                # why it can't be, in other words
w.MEANT = meant
every = w.rows; w.rows = lambda folder, table: [] if table == "upload" and folder.startswith("ref") else sorted(set(every(folder, table))) if table == "action" else every(folder, table)   # Forgejo tells of a branch brought back twice, and keeps the rows of what wasn't taken in
less = w.PAGE; w.PAGE = lambda path, lines, ours: [l for l in less(path, lines, ours) if "KiB" not in l and not re.fullmatch(r"[\d.]+", l)]   # what git makes of a repository on the disk
if __name__ == "__main__": sys.exit(w.main(STEPS, p.TABLES + ["upload"], PAGES, p.before))
