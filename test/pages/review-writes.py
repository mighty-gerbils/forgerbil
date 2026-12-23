#!/usr/bin/env python3
"""review-writes.py [-v]: writes.py for reviews of pull requests: remarks on lines, before and after the lines move, answers, submitting,
resolving, asking for a review, dismissing one, files seen."""
import difflib, importlib.util, os, re, sys, threading, time
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("pulls", os.path.join(os.path.dirname(os.path.abspath(__file__)), "pull-writes.py")); p = importlib.util.module_from_spec(s); s.loader.exec_module(p)
w, post, D, R, N, T, P, pushing, pause = p.w, p.post, p.D, p.R, p.N, p.T, p.P, p.pushing, p.pause
BASE, CLEAN, FIRST, CLASH = "ea0a1e42bd26303c2ec01923ce97db3ff61c9656", "65acc7ca4435a30f4d185fa14f6e626810c6aa45", "a942b3b6a8c16cf0670c3c2649c319a63e338c34", "0deedbc5a3097fc423d465e91247cb8e03fab988"
openers = {}; looks = []; lock = threading.Lock()
def look(who, path):                         # a page as it is between two steps
    def step(base):
        time.sleep(2)                      # notifications come a moment later
        with lock: o = openers.get((base, who)) or openers.setdefault((base, who), w.compare.opener(base, (who, w.PASS) if who else None))
        r = w.compare.fetch(o, base, path); l = [re.sub(r"localhost:301[789]|\d\d:\d\d:\d\d", "HOST", re.sub(r'(datetime|title)="[^"]*\d\d:\d\d[^"]*"', "", w.LABEL(w.FOLDER[base], x))) for x in w.compare.pieces(r[1], r[2])]
        seen[base, step.__doc__] = l; return (r[0], None, None, f"{len(l)} pieces, " + str(hash("\n".join(l))))
    looks.append(1); step.__doc__ = f"{who} looks at {path} ({len(looks)})"; return step
seen = {}
def say(who, n, line, content, path="poem.txt", side="proposed", before=BASE, after=CLEAN, origin="diff", **k):
    return post(who, P(n, "files/reviews/comments"), {"origin": origin, "before_commit_id": before, "latest_commit_id": after, "side": side, "line": str(line), "extra_lines_count": str(k.pop("extra", 0)), "path": path, "content": content, "diff_start_cid": "", "diff_end_cid": "", "diff_base_cid": "", **k})
submit = lambda who, n, kind, content="", commit=CLEAN, at="files": post(who, P(n, at + "/reviews/submit"), {"type": kind, "content": content, "commit_id": commit})
single = {"single_review": "true"}
review_id = lambda issue, who: (lambda base: str(w.ask(base, f"SELECT max(r.id) FROM review r JOIN issue i ON i.id = r.issue_id WHERE i.repo_id = 5 AND i.\"index\" = {issue} AND r.reviewer_id = {who} AND r.type <> 4")))
comment_id = lambda words: (lambda base: str(w.ask(base, f"SELECT max(id) FROM comment WHERE content = '{words}'")))
def ask(base, sql):
    return p.subprocess.run(["podman", "unshare", "sqlite3", "-readonly", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
w.ask = ask
request = lambda who, n, action, whom: post(who, T + "/issues/request_review", {"action": action, "id": str(whom), "issue_ids": str(w.ask(w.REF, f"SELECT id FROM issue WHERE repo_id = 5 AND \"index\" = {n}"))}, "form")
def what_forgejo_misses(base):               # "Line three" is no longer there; looking that up breaks off in Forgejo ("ResolveCurrentLine failed" in its log)
    if base == w.REF: p.subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/ref-copy/data/forgejo.db", "UPDATE comment SET invalidated = 1, updated_unix = unixepoch() WHERE type = 21 AND commit_sha = '" + FIRST + "' AND line = 3 OR content = 'Three lines'"], check=True)
    return (0, None, None, "")
def forget(base): p.known.clear(); return (0, None, None, "")   # the names of commits, asked for before the last ones were made
STEPS = [
  say(D, 30, 3, "A new line, @robin, see #1", **single), say(D, 30, 3, "The old line", side="previous", **single), say(D, 30, 1, "Not changed", **single), say(D, 30, 1, "Not changed, on the left", side="previous", **single), say(D, 30, 2, "Three lines", extra=2, **single), say(D, 30, 2, "Three old lines", side="previous", extra=2, **single),
  say(D, 30, 30, "Far from any change", **single), say(D, 30, 1, "Of a new file", path="new.txt", **single), say(D, 30, 3, "In its first commit", after=FIRST, **single), say(D, 30, 3, "", **single), say(D, 30, 3, "Too long", extra=50, **single),
  say(D, 30, 3, "An answer", reply=review_id(30, 1), **single), say(D, 30, 3, "From the conversation", origin="timeline", before="", after="", reply=lambda base: str(ask(base, "SELECT review_id FROM comment WHERE content = 'A new line, @robin, see #1'")), **single),
  say(R, 31, 20, "To be sent later, @drew", after=CLASH), look(D, T + "/pulls/31"), look(D, T + "/pulls/31/files"), look(R, T + "/pulls/31/files"), say(R, 31, 20, "This too, fixes #3", side="previous", after=CLASH), say(R, 31, 21, "And *this*", after=CLASH),
  submit(R, 31, "approve", "Good.\n\nSee #2, @drew", CLASH), submit(D, 31, "approve", "", CLASH), submit(D, 31, "reject", "No", CLASH), submit(D, 31, "comment", "My own words", CLASH), submit(D, 31, "comment", "  ", CLASH),
  submit(D, 30, "reject", ""), submit(D, 30, "reject", "Not yet"), submit(D, 30, "approve", ""), submit(D, 30, "", "Only words"), submit(D, 30, "approve", "Of the first", FIRST, "commits/" + FIRST), look(D, T + "/pulls/30/commits/" + FIRST),
  post(R, T + "/issues/resolve_conversation", {"origin": "diff", "action": "Resolve", "comment_id": comment_id("Not changed")}, "form"), post(D, T + "/issues/resolve_conversation", {"origin": "timeline", "action": "Resolve", "comment_id": comment_id("The old line")}, "form"),
  post(D, T + "/issues/resolve_conversation", {"origin": "timeline", "action": "UnResolve", "comment_id": comment_id("The old line")}, "form"), post(D, T + "/issues/resolve_conversation", {"origin": "diff", "action": "Dance", "comment_id": comment_id("The old line")}, "form"),
  request(D, 30, "attach", 1), request(D, 31, "attach", 2), request(D, 31, "attach", 2), look(R, T + "/pulls/31"), request(D, 31, "detach", 2), request(D, 30, "attach", 2), request(R, 30, "attach", 1), request(R, 30, "detach", 1), request(D, 34, "attach", 1), request(D, 30, "clear", 1), request(D, 1, "attach", 2), request(D, 31, "attach", 999),
  post(D, P(30, "viewed-files"), {"files": {"poem.txt": True, "new.txt": False}, "headCommitSHA": CLEAN}, "json"), look(D, T + "/pulls/30/files"), post(R, P(30, "viewed-files"), {"files": {"poem.txt": True}, "headCommitSHA": CLEAN}, "json"),
  pushing("lines move", ("on", "clean", "o/clean"), ("write", "poem.txt", "Line 0\nLine 1\nLine 2\nLine three\nLine 4\nLine 5, changed\n" + "".join(f"Line {n}\n" for n in range(6, 41)), "One line more"), ("push", "clean")),
  look(D, T + "/pulls/30/files"), look(D, T + "/pulls/30/files?show-outdated=true"), look(D, T + "/pulls/30"), look(R, T + "/pulls/30/files"), look(D, T + "/pulls/30/files?style=split"), look(D, T + "/pulls/30/files?style=unified"),
  pushing("a line changes", ("on", "clean", "o/clean"), ("write", "poem.txt", "Line 0\nLine 1\nLine 2\nLine drei\n" + "".join(f"Line {n}\n" for n in range(4, 41)), "Another three"), ("push", "clean")), what_forgejo_misses,
  say(D, 30, 4, "After all that", after=lambda base: p.head_of("clean")(base), **single), say(D, 30, 3, "On an old commit", **single), submit(D, 30, "approve", "An old one"), submit(D, 30, "approve", "The new one", lambda base: p.head_of("clean")(base)),
  post(D, T + "/issues/dismiss_review", {"review_id": review_id(31, 2), "message": "Things changed"}, "form"), post(D, T + "/issues/dismiss_review", {"review_id": review_id(32, 2), "message": "No"}, "form"), post(R, T + "/issues/dismiss_review", {"review_id": review_id(30, 1), "message": "No"}, "form"),
  post(D, T + "/comments/{c}", {"content": "Edited", "content_version": "0"}), post(R, T + "/comments/{c}/reactions/react", {"content": "heart"}), say(R, 31, 22, "Never sent", after=CLASH), post(R, T + "/comments/{x}/delete".replace("{x}", "{c}")), post(D, T + "/comments/{c}/delete"),
  post(D, P(30, "files/reviews/new_comment"), method="GET"), post(D, P(30, f"files/reviews/new_comment?before_commit_id={FIRST}&after_commit_id={CLEAN}"), method="GET"), post(R, P(31, "files/reviews/new_comment"), method="GET"),
  p.merge(30, "merge"), pause(), submit(R, 31, "reject", "Now I see", CLASH), request(D, 30, "attach", 2), p.even, forget,
]
PAGES = [f"{T}/pulls/{n}{x}" for n in (30, 31, 32) for x in ("", "/files", "/files?show-outdated=true", "/commits")] + [f"{T}/issues/{n}" for n in (1, 2, 3)] + [T + "/pulls"]  # "/" shows only the newest, and those of one second in any order
TABLES = w.TABLES + ["review_state"]
if __name__ == "__main__":
    w.BY_ID.append("comment")                # here they come in order
    w.main(STEPS, TABLES, PAGES, p.before)
    for n in dict.fromkeys(k for _, k in seen):
        d = list(difflib.unified_diff(seen[w.REF, n], seen[w.OURS, n], "ref", "ours", lineterm="", n=0))
        if d: print("DIFF", n); [print("   ", l[:260]) for l in d[:14]]
