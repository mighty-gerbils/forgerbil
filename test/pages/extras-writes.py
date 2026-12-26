#!/usr/bin/env python3
"""extras-writes.py [-v]: writes.py for the small things: addresses of code from before they said what kind of name follows, HEAD, files by their id
or by themselves (render/), branches renamed from the page, notes beside commits, the history of a text and taking a version of it away, what the
pages' scripts ask (posters, suggestions, cards, a pull request's commits), feeds of an issue, deleting several, and settings of app.ini that change
words and limits. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/extras.ini."""
import importlib.util, json, os, re, sys, urllib.error, urllib.request
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
m = load("settings-writes"); p = load("flag-writes"); w, D, R, N, api, sent, push = m.w, m.D, m.R, m.N, m.api, m.sent, p.push; T = "/drew/talk"; K = "kim"
KEPT = ("Content-Type", "Location", "Content-Security-Policy", "Content-Disposition", "Etag")
def get(who, path, kept=("Content-Type", "Location")):   # as it comes, with some of its headers
    def step(base):
        try: r = (w.signed(base, who) if who else w.visitor()).open(urllib.request.Request(base + path, headers={"Accept": "text/html"}), timeout=30)
        except urllib.error.HTTPError as e: r = e
        t = r.read(); h = "".join(f"{k}: {r.headers.get(k)}\n" for k in kept if r.headers.get(k) and not (k == "Content-Type" and (r.status in (301, 303, 404) or path == "/robots.txt"))).replace("application/json; charset", "application/json;charset"); kind = r.headers.get("Content-Type") or ""
        if r.status in (301, 303, 404): t = b""                    # those pages are compared elsewhere
        if "json" in kind and t.strip()[:1] in (b"{", b"["): t = json.dumps(json.loads(t), indent=1, sort_keys=True).encode()
        s = "\n".join(w.compare.pieces(kind, t)) if "html" in kind else t.decode("utf8", "replace")
        s = re.sub(r"localhost(:|%3A|-)\d+", "HOST", h + s); s = re.sub(r"\d{4}-\d\d-\d\d[T ][\d:]+(?:[+-][\d:]+|Z)?|\w{3}, \d\d \w{3} \d{4} [\d:]+ [+-]?\w+", "WHEN", s)
        return (r.status, None, None, s)
    step.__doc__ = f"{who} gets {path}"; return step
SHA = "1ba7985665be6a2c2ee26d0d11094d854034a77e"; BLOB = "57eee804de0fab99b7b62bf47634a651a2baafac"; F = T + "/settings/rename_branch"
rename = lambda who, a, b, at=T: sent(who, at + "/settings/rename_branch", {"from": a, "to": b})
OLD = [T + "/" + k + "/" + r for k in ("src", "raw", "media", "commits") for r in ("main", "main/poem.txt", "clean/README.md", SHA + "/poem.txt", "poem.txt", "none/there", SHA[:8] + "/poem.txt", "branch/HEAD/poem.txt", "commit/HEAD/poem.txt", "HEAD/poem.txt", "tag/none/x")]
STEPS = [
  *[get(N, a) for a in OLD], get(N, T + "/src/branch/HEAD"), get(N, T + "/src/commit/HEAD"), get(N, T + "/commits/branch/HEAD"), get(N, T + "/blame/branch/HEAD/poem.txt"),
  *[get(N, f"{T}/{k}/blob/{i}", KEPT) for k in ("raw", "media") for i in (BLOB, SHA, "0" * 40, "x" * 40)], get(N, "/drew/-/code"), get(D, "/guild/-/code"), get(D, "/nobody/-/code"),
  *[get(N, f"{T}/render/{r}", KEPT) for r in ("branch/main/README.md", "branch/main/poem.txt", "commit/" + SHA + "/README.md", "branch/main/none.md", "branch/none/README.md", "branch/main")],
  # branches, renamed by the page
  rename(D, "clean", "tidy"), get(N, T + "/src/branch/clean/README.md"), get(N, T + "/raw/branch/clean/README.md"), get(N, T + "/src/branch/clean"), get(N, T + "/src/branch/tidy"), rename(D, "tidy", "clash"), rename(D, "nothing", "x"), rename(D, "tidy", "tidy"),
  rename(D, "tidy", "a..b"), rename(D, "", "x"), rename(D, "tidy", ""), rename(D, "tidy", "b" * 101), rename(R, "tidy", "robins"), rename(N, "tidy", "nobodys"), rename(D, "main", "trunk"), get(N, T + "/src/branch/main/poem.txt"), rename(D, "trunk", "main"), get(D, T + "/branches"),
  api(D, "POST", "/repos/drew/talk/branch_protections", {"rule_name": "kept*", "enable_push": False}), rename(D, "tidy", "kept-1"), rename(D, "tidy", "neat"), get(N, T + "/src/branch/clean/README.md"),
  # words beside a commit
  *[s for at in (T + "/commit/" + SHA, "{c}") for s in ([sent(D, at + "/notes", {"notes": "A *note*\n\nin two"}), get(D, at), sent(D, at + "/notes", {"notes": "Another"}), sent(R, at + "/notes", {"notes": "robin's"}), sent(K, at + "/notes", {"notes": "kim's"}), sent(N, at + "/notes", {"notes": "x"}),
     api(D, "GET", "/repos/drew/talk/git/notes/" + SHA), sent(R, at + "/notes/remove"), sent(D, at + "/notes/remove"), get(D, at)] if "{c}" not in at else [])], sent(D, T + "/commit/" + "0" * 40 + "/notes", {"notes": "x"}),
  # the history of a text
  sent(D, T + "/issues/2/content", {"content": "Second", "content_version": "0"}), sent(D, T + "/issues/2/content", {"content": "Third <b>", "content_version": "1"}), sent(D, T + "/comments/1", {"content": "Edited", "content_version": "0"}), sent(D, T + "/comments/1", {"content": "Again", "content_version": "1"}),
  *[get(who, T + "/issues/" + a) for who in (D, R, N) for a in ("2/content-history/overview", "2/content-history/list", "1/content-history/overview", "1/content-history/list?comment_id=1", "2/content-history/list?comment_id=0", "2/content-history/list?comment_id=1", "2/content-history/detail?history_id=1", "2/content-history/detail?history_id=2", "2/content-history/detail?history_id=3", "2/content-history/detail?history_id=999", "999/content-history/list")],
  sent(R, T + "/issues/2/content-history/soft-delete?comment_id=0&history_id=2"), sent(N, T + "/issues/2/content-history/soft-delete?comment_id=0&history_id=2"), sent(D, T + "/issues/2/content-history/soft-delete?comment_id=0&history_id=2"), get(D, T + "/issues/2/content-history/list"), get(D, T + "/issues/2/content-history/detail?history_id=2"),
  # what scripts ask
  *[get(who, T + a) for who in (D, N) for a in ("/issues/posters", "/issues/posters?q=ro", "/issues/posters?q=ROBIN%20", "/pulls/posters", "/pulls/posters?q=zzz", "/issues/suggestions", "/issues/suggestions?q=idea", "/issues/suggestions?q=30", "/issues/1/info", "/issues/30/info", "/pulls/30/info", "/issues/999/info", "/pulls/30/commits/list", "/pulls/32/commits/list", "/issues/1/commits/list")],
  *[get(who, T + a) for who in (D, N) for a in ("/issues/1.rss", "/issues/1.atom", "/pulls/30.rss", "/pulls/30.atom", "/issues/999.rss", "/issues/30.rss")],
  # small addresses of the server itself
  *[get(who, a) for who in (D, N) for a in ("/robots.txt", "/favicon.ico", "/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/ssh_info", "/manifest.json", "/.well-known/security.txt", "/.well-known/change-password", "/.well-known/none", "/swagger.v1.json", "/api/swagger", "/api/forgejo/swagger",
     "/api/forgejo/v1/version", "/api/v1/swagger", "/metrics", "/drew/talk?go-get=1", "/drew/talk/src/branch/main?go-get=1", "/nobody/none?go-get=1", "/drew?go-get=1")],
  # several at once
  sent(R, T + "/issues/delete", {"issue_ids": "12,13"}), sent(N, T + "/issues/delete", {"issue_ids": "12"}), sent(D, T + "/issues/delete", {"issue_ids": "12,13"}), sent(D, T + "/issues/delete", {"issue_ids": "12,999"}), sent(D, T + "/issues/delete", {"issue_ids": ""}), get(N, T + "/issues/12"),
  # what app.ini says of words and limits
  sent(D, T + "/issues/1/comments", {"content": "plain: fixes #2, closes #2, erledigt #2, Schließt: #2, wieder #3, reopens #3"}), get(D, T + "/issues/2"), get(D, T + "/pulls/30"), get(D, T + "/pulls/31/files"), get(D, T + "/commit/" + SHA), get(R, "/user/settings/account"), get(N, "/explore/repos"),
  push("robin pushes, and watches now", ("on", "robins", "o/main"), ("write", "r.txt", "".join(f"{n}\n" for n in range(9)), "Robin, closes #20, fixes #21"), ("push", "robins"), who="robin"), get(R, T + "/commits/branch/robins"), get(R, T + "/src/branch/robins"),
  *[api(D, "POST", "/repos/drew/talk/pulls/30/reviews", {"event": "COMMENT", "body": "x", "comments": [{"path": "poem.txt", "body": "lines", "new_position": 5, "extra_lines_count": n}]}) for n in (2, 3)],
]
if __name__ == "__main__": sys.exit(w.main(STEPS, ["branch", "renamed_branch", "issue", "comment", "issue_content_history", "watch", "repository", "pull_request", "protected_branch", "action", "notification"], [T + "/branches", T + "/issues", T + "/pulls/30"]))
