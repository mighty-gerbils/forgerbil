#!/usr/bin/env python3
"""mail-writes.py [-v]: writes.py for the mails about what happens: issues, comments, closing, assigning, pull requests, reviews, merging, releases,
repositories offered, collaborators, for people who watch, take part, are mentioned or want none. After tools/ref-copy.sh and a fresh port, both with
FORGERBIL_INI=test/mail/confirm.ini. About two minutes."""
import email.header, importlib.util, os, re, sys, time
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
f = load("file-writes"); g = load("signup-writes"); w, p, sent, ask, D, R, N = f.w, f.p, f.sent, f.ask, f.D, f.R, f.N; K = "kim"; T = "/drew/talk"; I = T + "/issues"; A = "repos/drew/talk/"
seen = {}
def mails(base):                             # those that came since the last time: to whom, headers, both parts
    old = seen.setdefault(base, set()); end = time.time() + 6; time.sleep(.5); l = g.letters(base); still = 0
    while time.time() < end and still < 4: time.sleep(.2); n = g.letters(base); still = still + 1 if len(n) == len(l) else 0; l = n
    out = []
    for name, first, e, parts in l:
        if name in old: continue
        old.add(name); parts = [re.sub(r"localhost:\d+", "HOST", x) for x in parts]; parts[0] = re.sub(r" ([,:.)])", r"\1", re.sub(r"\s*\*\s*", "*", re.sub(r"\s+", " ", parts[0]))).strip(); parts[1:] = [re.sub(r"\d\d:\d\d:\d\d", "TIME", re.sub(r"\s+", " ", x)).strip() for x in parts[1:]]
        head = sorted((k.lower(), "…" if k == "Date" else re.sub(r"autogen-\d+-[0-9a-f]+|(?<=/)\d{10,}(?=@)", "N", re.sub(r"localhost:\d+", "HOST", re.sub(r"boundary=\S+", "", str(email.header.make_header(email.header.decode_header(str(v))) if k == "Subject" else v))))) for k, v in e.items()); head = [h for h in head if h[0] != "list-id" or h[1] == "tests"]  # a header set in app.ini takes the place of one by the same name: Forgejo looks at capitals and sends both
        out.append("\n".join([first, *map(str, head), *parts]).replace("( /drew/", "( http://HOST/drew/").replace("( /robin", "( http://HOST/robin").replace('href="/', 'href="http://HOST/').replace(" : #", ": #"))  # a letter's links lead somewhere here; Forgejo's text part has them without the host
    return (0, None, None, "\n".join(sorted(out)))
mails.__doc__ = "the mails"
def then(*steps): return [x for s in steps for x in (s, mails)]
def pref(who, how): return sent(who, "/user/settings/account/email", {"_method": "NOTIFICATION", "preference": how})
def review(who, n, kind, text): return sent(who, f"{T}/pulls/{n}/files/reviews/submit", {"content": text, "type": kind, "commit_id": p.head_of("clean")})
def remark(who, n, line, text): return sent(who, f"{T}/pulls/{n}/files/reviews/comments", {"origin": "diff", "latest_commit_id": p.head_of("clean"), "before_commit_id": lambda b: f.r.ask(b, "SELECT merge_base FROM pull_request WHERE \"index\" = 30 AND base_repo_id = 5"), "side": "proposed", "line": str(line), "path": "poem.txt", "content": text, "single_review": "true"})
fill = f.fill; f.fill = lambda base, s: s(base) if callable(s) else fill(base, s)
STEPS = [mails, *then(
  sent(R, T + "/action/watch"), sent(K, T + "/action/watch"),
  sent(D, I + "/new", {"title": "To  all <b>who</b> watch :tada:", "content": "Hello @kim, see #1.\n\n- [ ] do it\n\n<script>x</script> ![p](/x.png) [l](docs)"}), sent(R, I + "/new", {"title": "Robin's", "content": ""}),
  sent(R, I + "/1/comments", {"content": "A **remark**, @drew: `code`"}), sent(D, I + "/1/comments", {"content": "And closed.", "status": "close"}), sent(D, I + "/1/comments", {"content": "", "status": "reopen"}), sent(D, I + "/1/comments", {"content": "", "status": "close"}),
  sent(D, I + "/assignee", {"action": "", "id": "2", "issue_ids": "8"}), sent(D, I + "/assignee", {"action": "", "id": "1", "issue_ids": "9"}), sent(D, I + "/labels", {"action": "attach", "id": "1", "issue_ids": "6"}), sent(D, I + "/1/title", {"title": "Another title"}),
  sent(D, I + "/5/lock", {"reason": "Spam"}), sent(D, I + "/1/watch", {"watch": "false"}), sent(R, I + "/1/comments", {"content": "Nobody mentioned"}),
  pref(K, "onmention"), sent(R, I + "/2/comments", {"content": "Not to kim"}), sent(R, I + "/2/comments", {"content": "To @kim and @drew and @nobody"}), pref(K, "disabled"), sent(R, I + "/2/comments", {"content": "To @kim, who wants none"}), pref(K, "andyourown"), sent(K, I + "/2/comments", {"content": "My own"}), pref(K, "enabled"),
  ask(D, "POST", A + "issues", {"title": "By the API", "body": "With @robin", "assignees": ["kim"]}), ask(D, "PATCH", A + "issues/2", {"state": "closed"}), ask(R, "POST", A + "issues/2/comments", {"body": "By the API"}),
  # pull requests
  sent(D, T + "/compare/clean...given-up", {"title": "A pull request", "content": "Fixes #3, @kim"}), sent(D, T + "/pulls/30/comments", {"content": "On it"}), remark(D, 30, 3, "On this *line*, @robin"), review(R, 30, "comment", "Some words"), review(D, 30, "reject", "Not so"), review(D, 30, "approve", "Good"),
  sent(D, I + "/request_review", {"action": "attach", "id": "2", "issue_ids": "31"}), sent(D, I + "/request_review", {"action": "detach", "id": "2", "issue_ids": "31"}), sent(D, T + "/pulls/31/comments", {"content": "", "status": "close"}), sent(D, T + "/pulls/31/comments", {"content": "", "status": "reopen"}), sent(D, T + "/pulls/31/title", {"title": "WIP: not yet"}),
  p.pushing("one line more", ("on", "clean", "o/clean"), ("write", "poem.txt", "Line 0\nLine 1\nLine 2\nLine drei\n" + "".join(f"Line {n}\n" for n in range(4, 41)), "Another three, #2"), ("push", "clean")), p.merge(30, "merge"),
  # releases, repositories, people
  sent(D, T + "/releases/new", {"tag_name": "v9", "tag_target": "main", "title": "Nine & <more>", "content": "What is *new*: #1"}), sent(D, T + "/releases/new", {"tag_name": "v10", "tag_target": "main", "title": "Draft", "content": "x", "draft": "Save draft"}), ask(D, "POST", A + "releases", {"tag_name": "v11", "name": "", "body": "pre", "prerelease": True}),
  sent(D, "/drew/sample/settings/collaboration", {"collaborator": "kim"}), ask(D, "PUT", "repos/drew/diffs/collaborators/robin", {"permission": "write"}), sent(D, "/drew/diffs/settings", {"action": "transfer", "repo_name": "drew/diffs", "new_owner_name": "robin"}), ask(D, "POST", "repos/drew/sample/transfer", {"new_owner": "kim"}),
  # a hidden one: kim may not read it, so none goes there
  sent(D, "/drew/secret/issues/new", {"title": "Hidden", "content": "To @kim and @robin"}), ask(D, "PUT", "repos/drew/secret/collaborators/kim", {"permission": "read"}), sent(D, "/drew/secret/issues/1/comments", {"content": "Now @kim may"}),
)]
if __name__ == "__main__": sys.exit(w.main(STEPS, ["notification", "issue_user", "issue_watch"], [], p.before))
