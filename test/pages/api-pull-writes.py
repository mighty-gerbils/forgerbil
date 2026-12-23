#!/usr/bin/env python3
"""api-pull-writes.py [-v]: api-writes.py for pull requests: opening, changing, merging, updating, reviews; with real pushes in between, as in
pull-writes.py, whose way to name commits it uses. After tools/ref-copy.sh and a fresh port."""
import importlib.util, os, sys
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
p = load("pull-writes"); a = load("api-writes"); w = a.w = p.w; ask, D, R, N = a.ask, a.D, a.R, a.N; pushing, pause = p.pushing, p.pause
P = "repos/drew/talk/pulls"; I = "repos/drew/talk/issues"; one = lambda n, x="": f"{P}/{n}{x}"
merge = lambda n, do, who=D, meant=None, **k: ask(who, "POST", one(n, "/merge"), {"Do": do, **k}, meant=meant)
def merge_at(n, do, branch, **k):             # with the commit it was seen at
    def step(base): return ask(D, "POST", one(n, "/merge"), {"do": do, "head_commit_id": p.head_of(branch)(base), **k})(base)
    step.__doc__ = f"merge {n} by {do} as seen"; return step
rev = lambda n, x="": one(n, "/reviews" + x)
STEPS = [
  pushing("a branch", ("on", "feature", "o/main"), ("write", "feature.txt", "one\n", "Feature, part 1"), ("write", "feature.txt", "one\ntwo\n", "Feature, part 2, see #6"), ("push", "feature")),
  ask(D, "POST", P, {"head": "feature", "base": "main", "title": "The *feature*", "body": "Closes #6, see #7.", "labels": [1, 99], "assignees": ["robin"], "milestone": 1, "due_date": "2027-03-04T05:06:07Z"}),     # 35
  ask(R, "POST", P, {"head": "robin:from-fork", "base": "main", "title": "From the fork", "body": "Of robin"}),                                                                                             # 36
  ask(D, "POST", P, {"head": "feature", "base": "main", "title": "again"}), ask(D, "POST", P, {"head": "main", "base": "main", "title": "x"}), ask(D, "POST", P, {"head": "nowhere", "base": "main", "title": "x"}), ask(D, "POST", P, {"head": "main", "base": "nowhere", "title": "x"}), ask(D, "POST", P, {"head": "nobody:x", "base": "main", "title": "x"}),
  ask(D, "POST", P, {"head": "a:b:c", "base": "main", "title": "x"}), ask(D, "POST", P, {"head": "feature", "base": "main"}), ask(D, "POST", P, {}), ask(N, "POST", P, {"head": "feature", "base": "side", "title": "x"}), pause(1),
  ask(N, "GET", one(35, "/merge")), ask(D, "PATCH", one(35), {"title": "WIP: The feature", "body": "New", "assignees": ["drew"], "milestone": 0, "labels": [5, 2]}), merge(35, "merge"), ask(D, "PATCH", one(35), {"title": "The feature", "unset_due_date": True, "labels": []}), ask(D, "PATCH", one(35), {"state": "closed"}), merge(35, "merge"), ask(D, "PATCH", one(35), {"base": "clash"}), ask(D, "PATCH", one(35), {"state": "open"}), pause(1),
  ask(D, "PATCH", one(35), {"base": "nowhere"}), ask(D, "PATCH", one(35), {"assignee": "nobody"}), ask(D, "PATCH", one(999), {"title": "x"}), ask(N, "PATCH", one(35), {"title": "x"}), ask(D, "PATCH", one(32), {"state": "open"}), ask(R, "PATCH", one(36), {"title": "From robin's fork", "due_date": "2027-03-04T05:06:07Z"}),
  # reviews
  ask(R, "POST", rev(35), {"event": "COMMENT", "body": "Words, @drew"}, keep="r1"), ask(R, "POST", rev(35), {"event": "REQUEST_CHANGES", "body": "No", "comments": [{"path": "feature.txt", "new_position": 2, "body": "This **line**"}, {"path": "feature.txt", "new_position": 1, "extra_lines_count": 1, "body": "These two"}]}, keep="r2"), ask(R, "POST", rev(35), {"event": "APPROVED"}, keep="r3"),
  ask(D, "POST", rev(35), {"event": "APPROVED"}), ask(D, "POST", rev(35), {"event": "REQUEST_CHANGES", "body": "x"}), ask(R, "POST", rev(35), {"event": "COMMENT"}), ask(R, "POST", rev(35), {"event": "REQUEST_CHANGES"}), ask(R, "POST", rev(35), {"event": "COMMENT", "body": "x", "comments": [{"path": "feature.txt", "new_position": 1, "extra_lines_count": 99, "body": "x"}]}), ask(N, "POST", rev(35), {"event": "COMMENT", "body": "x"}), ask(R, "POST", rev(999), {"event": "COMMENT", "body": "x"}),
  ask(N, "GET", rev(35)), ask(D, "GET", rev(35) + "?page=2&limit=1"), ask(N, "GET", rev(35, "/{r2}")), ask(N, "GET", rev(35, "/{r2}/comments")), ask(N, "GET", rev(36, "/{r2}")), ask(N, "GET", rev(35, "/{r1}/comments")), ask(N, "GET", rev(34)), ask(N, "GET", rev(30)), ask(D, "GET", rev(31)),
  ask(D, "POST", rev(35, "/{r3}/dismissals"), {"message": "Not yet"}), ask(D, "POST", rev(35, "/{r3}/undismissals")), ask(D, "POST", rev(35, "/{r3}/dismissals"), {"message": "Once more", "priors": True}), ask(D, "POST", rev(35, "/{r1}/dismissals"), {"message": "x"}), ask(D, "POST", rev(35, "/999/dismissals"), {"message": "x"}), ask(N, "POST", rev(35, "/{r3}/dismissals"), {"message": "x"}),
  ask(R, "POST", rev(35, "/{r2}/comments"), {"path": "feature.txt", "new_position": 2, "body": "One more"}, keep="c1"), ask(N, "GET", rev(35, "/{r2}/comments/{c1}")), ask(R, "DELETE", rev(35, "/{r2}/comments/{c1}")), ask(R, "DELETE", rev(35, "/{r2}/comments/{c1}")), ask(N, "GET", rev(35, "/{r2}/comments/{c1}")),
  ask(R, "DELETE", rev(35, "/{r1}")), ask(R, "DELETE", rev(35, "/{r1}")), ask(N, "DELETE", rev(35, "/{r2}")), ask(R, "POST", rev(35, "/{r2}"), {"event": "APPROVED"}),
  ask(D, "POST", one(35, "/requested_reviewers"), {"reviewers": ["robin"]}), ask(D, "POST", one(35, "/requested_reviewers"), {"reviewers": ["robin"]}), ask(D, "DELETE", one(35, "/requested_reviewers"), {"reviewers": ["robin"]}), ask(D, "POST", one(35, "/requested_reviewers"), {"reviewers": ["drew"]}), ask(D, "POST", one(35, "/requested_reviewers"), {"reviewers": ["nobody"]}), ask(N, "POST", one(35, "/requested_reviewers"), {"reviewers": ["robin"]}), ask(D, "POST", one(35, "/requested_reviewers"), {}),
  ask(D, "POST", I + "/35/comments", {"body": "Forgejo counts them again now"}),
  # merging
  pushing("main", ("on", "main", "o/main"), ("write", "main.txt", "main\n", "On main"), ("push", "main")), ask(D, "POST", one(35, "/update")), pause(1.2), ask(D, "POST", one(35, "/update")), ask(N, "POST", one(35, "/update")), ask(D, "POST", one(999, "/update")),
  ask(D, "PATCH", one(31), {"title": "a clash"}), merge(31, "merge"), merge(30, "dance"), ask(D, "POST", one(30, "/merge"), {}), merge(30, "merge", head_commit_id="1" * 40), merge(30, "fast-forward-only", meant=(500, 405)), merge(30, "merge", who=N),
  merge(30, "merge", MergeTitleField="Merged through the API", MergeMessageField=" With words.\n\nfixes #8 "), pause(1.5), merge(30, "merge"), ask(N, "GET", one(30, "/merge")), ask(D, "PATCH", one(30), {"state": "closed"}), ask(D, "POST", one(30, "/update")), ask(D, "GET", one(30)),
  merge_at(35, "squash", "feature", delete_branch_after_merge=True), pause(1.5), ask(D, "GET", one(35)), merge(999, "merge"),
  pushing("two more", ("on", "lower", "o/main"), ("write", "lower.txt", "1\n", "Lower 1"), ("write", "lower.txt", "2\n", "Lower 2"), ("push", "lower")), pushing("and on it", ("write", "upper.txt", "1\n", "Upper"), ("push", "HEAD:upper")), ask(D, "POST", P, {"head": "lower", "base": "main", "title": "Lower"}), ask(D, "POST", P, {"head": "upper", "base": "main", "title": "Upper"}), pause(1),       # 37 38
  ask(D, "PATCH", one(38), {"base": "lower"}), pause(1), ask(D, "PATCH", one(38), {"base": "lower"}), pushing("main moves", ("on", "main", "o/main"), ("write", "main.txt", "main 2\n", "On main again"), ("push", "main")), ask(D, "POST", one(37, "/update?style=rebase")), pause(1.2), merge(37, "rebase-merge"), pause(1.5), merge(38, "rebase"), pause(1.5), ask(D, "GET", one(38)),
  p.even,
]
PAGES = [f"/drew/talk/pulls/{n}{x}" for n in (30, 35, 36, 37, 38) for x in ("", "/commits", "/files")] + [f"/drew/talk/issues/{n}" for n in (6, 7, 8)] + ["/drew/talk/pulls", "/drew/talk/pulls?state=closed", "/"]
if __name__ == "__main__": sys.exit(w.main(STEPS, p.TABLES, PAGES, p.before))
