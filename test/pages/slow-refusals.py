#!/usr/bin/env python3
"""slow-refusals.py [modules | image]: texts made to keep the server busy or to eat its memory, as comments, new issues, previews, by the API and as files:
each is answered in time, shown (as it is, if need be), and another page is answered meanwhile. A comment that is too long; long answers have one length, and
HEAD gets nothing behind the headers. Alone: it starts the port (3018). About five minutes."""
import http.client, os, sys, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import runner as rn
C = os.environ.get("PORT_CONTAINER", "forgerbil-dev"); I = "/drew/talk/issues"; MOST = 15; MEANWHILE = 6      # seconds: a text is given up after ten
start(); page("drew", I); page(None, I)
def memory():                                # of the whole container, in MB
    s = subprocess.run(["podman", "stats", "--no-stream", "--format", "{{.MemUsage}}", C], capture_output=True, text=True).stdout.split("/")[0].strip(); m = re.match(r"([\d.]+)\s*([kMG]?)i?B", s)
    return float(m[1]) * {"": 1e-6, "k": 1e-3, "M": 1, "G": 1000}[m[2]] if m else 0
def beside(name, f, most=MOST, **k):         # f done in time, and the list of issues, which asks the database, meanwhile
    out = {}; worst = [0]
    def go():
        t = time.time()
        try: out["r"] = f()
        except Exception as e: out["r"] = (0, repr(e), None)
        out["took"] = time.time() - t
    th = threading.Thread(target=go); th.start(); time.sleep(.1)
    while th.is_alive():
        t = time.time()
        try: s = page(None, I + "?state=all")[0]
        except Exception as e: s = repr(e)
        worst[0] = max(worst[0], time.time() - t)
        if s != 200: is_(f"{name}: another page meanwhile", 200, s); break
        th.join(.3)
    th.join(); is_(f"{name}: within {most} s", True, out["took"] <= most or out["took"]); is_(f"{name}: others wait at most {MEANWHILE} s", True, worst[0] <= MEANWHILE or worst[0]); return out["r"]
bold = lambda n: "".join(f"<b title={i}>" for i in range(n))
TEXTS = {"brackets behind an address": "http://a" + ")" * 200000, "addresses in brackets": "(http://" * 30000, "stars that nothing closes": "*a " * 40000 + "b_ " * 40000, "numbers": "#1 " * 60000, "numbers of others": "drew/sample#1 " * 15000, "names": " ".join(f"@u{i}" for i in range(30000)),
  "words like commits": " ".join(str(1000000 + i) for i in range(12000)), "headings": "# a\n" * 40000, "boxes to tick": "- [ ] a\n" * 30000, "quotes in quotes": ">" * 200000, "lists in lists": "- " * 100000, "stairs": "".join("  " * i + "- a\n" for i in range(500)), "a table of nothing": "|a" * 20000 + "|\n" + "|-" * 20000 + "|\n" + "|\n" * 20000,
  "notes that aren't": "!a^" * 80000, "notes": "[^a]" * 50000 + "\n\n[^a]: b\n", "short lines": "a\n" * 130000, "short lines of HTML": "<div>\n" + "a\n" * 125000, "one address, many links": "[a]: http://a/" + "b" * 50000 + "\n\n" + "[a] " * 40000, "tags never closed": "<div>" + bold(400) + "<p>x" * 50000, "a long title": '<div><b title="' + "x" * 50000 + '">' + "<p>x" * 50000, "tags closed in a table only": "<div>" + bold(400) + "<table><tr><td>" + "</b>" * 400 + "</table>" + "<p>x" * 40000}
api("all", "POST", "repos/drew/talk/issues", {"title": "Slow", "body": "x"}); n = db("SELECT \"index\" FROM issue WHERE name = 'Slow'"); rest = memory()
for name, s in TEXTS.items():
    is_(f"{name} has an allowed length", True, len(s) <= 262144)
    r = beside(f"{name}, a comment", lambda: page("drew", f"{I}/{n}/comments", {"content": s})); is_(f"{name}: taken", 200, r[0]); id = db("SELECT max(id) FROM comment WHERE type = 0")
    r = beside(f"{name}, shown", lambda: page("drew", f"{I}/{n}")); is_(f"{name}: shown", (200, True), (r[0], f'id="issuecomment-{id}"' in r[1]))
    api("all", "DELETE", f"repos/drew/talk/issues/comments/{id}")
    if name in ("brackets behind an address", "numbers", "quotes in quotes", "tags never closed"):
        is_(f"{name}, by the API", 201, beside(f"{name}, by the API", lambda: (api("all", "POST", f"repos/drew/talk/issues/{n}/comments", {"body": s}),))[0]); db(f"DELETE FROM comment WHERE type = 0 AND length(content) > 50000", True)
        is_(f"{name}, a new issue", 200, beside(f"{name}, a new issue", lambda: page("drew", I + "/new", {"title": "Slow too", "content": s}))[0]); is_(f"{name}, a preview", 200, beside(f"{name}, a preview", lambda: page("drew", "/drew/talk/markup", {"mode": "comment", "text": s}))[0])
        is_(f"{name}, the API's Markdown", True, beside(f"{name}, the API's Markdown", lambda: (api("all", "POST", "markdown", {"text": s, "mode": "gfm", "context": "drew/talk"}),))[0] in (200, 422))
    is_(f"{name}: the memory stays", True, memory() < rest + 1500 or memory())
# as files, up to a megabyte
api("all", "POST", "user/repos", {"name": "slow", "auto_init": True, "default_branch": "main"})
ORG = {"a macro": "#+MACRO: m " + "$1" * 200000 + "\n\n{{{m(" + "A" * 400000 + ")}}}\n", "a link": "#+LINK: x " + "%s" * 100000 + "\n\n[[x:" + "A" * 200000 + "]]\n", "contents": "#+TOC: headlines 0\n" * 25000 + "* \n" * 160000, "a keyword": "#+AUTHOR: somebody\n" * 50000}
for i, (name, s) in enumerate([(k, v * (1000000 // len(v)) if k in ("numbers", "headings", "boxes to tick", "short lines", "short lines of HTML") else v) for k, v in TEXTS.items()] + list(ORG.items())):
    f = f"f{i}.{'org' if name in ORG else 'md'}"; is_(f"{f} is written", 201, api("all", "POST", f"repos/drew/slow/contents/{f}", {"content": b64(s), "message": f, "branch": "main"}))
    r = beside(f"{name}, a file", lambda: page(None, f"/drew/slow/src/branch/main/{f}"), MOST + 5); is_(f"{name}: the file is shown", 200, r[0]); is_(f"{name}: the memory stays after the file", True, memory() < rest + 1500 or memory())
    if name in ORG: is_(f"{name}: as plain text", True, "lines-code" in r[1] or "plain-text" in r[1] or "lines-num" in r[1])
# an honest one is as it was, whatever came before it
api("all", "POST", f"repos/drew/talk/issues/{n}/comments", {"body": "Closes nothing: #1, @robin, **bold** and\n\n- [ ] a box"}); r = page("drew", f"{I}/{n}")[1]; is_("an honest one", [True] * 4, [x in r for x in ('class="ref-issue"', 'class="mention"', "<strong>bold</strong>", "data-source-position=")])
# what a text names is found when it was read before the transaction, too
api("all", "POST", "repos/drew/talk/issues", {"title": "Named", "body": "x"}); m = db("SELECT \"index\" FROM issue WHERE name = 'Named'"); refs = lambda: int(db(f"SELECT count(*) FROM comment c JOIN issue i ON i.id = c.issue_id WHERE i.name = 'Named' AND c.type IN (3, 5)"))
for k, f in enumerate((lambda: page("drew", f"{I}/{n}/comments", {"content": f"see #{m}"}), lambda: api("all", "POST", f"repos/drew/talk/issues/{n}/comments", {"body": f"see #{m}"}), lambda: page("drew", I + "/new", {"title": "By page", "content": f"see #{m}"}), lambda: api("all", "POST", "repos/drew/talk/issues", {"title": "By API", "body": f"see #{m}"}), lambda: page("drew", f"{I}/{n}/title", {"title": f"see #{m}"}))): f(); is_(f"named, way {k}", k + 1, refs())
# too long
long = "x" * 262145; before = db("SELECT count(*), (SELECT count(*) FROM issue) FROM comment")
r = page("drew", f"{I}/{n}/comments", {"content": long}); is_("a comment that is too long, and it is said", (400, True), (r[0], "262144" in r[1])); r = page("drew", I + "/new", {"title": "Long", "content": long}); is_("an issue", (400, True), (r[0], "262144" in r[1]))
cid = db("SELECT max(id) FROM comment WHERE type = 0"); is_("a changed comment", 400, page("drew", f"/drew/talk/comments/{cid}", {"content": long, "content_version": "0"})[0]); is_("a changed issue", 400, page("drew", f"{I}/{n}/content", {"content": long, "content_version": "0"})[0])
is_("by the API", [422] * 4, [api("all", "POST", f"repos/drew/talk/issues/{n}/comments", {"body": long}), api("all", "POST", "repos/drew/talk/issues", {"title": "Long", "body": long}), api("all", "PATCH", f"repos/drew/talk/issues/{n}", {"body": long}), api("all", "PATCH", f"repos/drew/talk/issues/comments/{cid}", {"body": long})])
is_("nothing of it was kept", before, db("SELECT count(*), (SELECT count(*) FROM issue) FROM comment")); is_("the longest one is taken", 201, api("all", "POST", f"repos/drew/talk/issues/{n}/comments", {"body": "words " * 43690}))
# long answers: one length only, nothing behind the headers of HEAD
A = "drew/slowacts"; api("all", "POST", "user/repos", {"name": A[5:], "auto_init": True, "default_branch": "main"}); api("all", "PATCH", "repos/" + A, {"has_actions": True})
t = json.loads(api("all", "GET", f"repos/{A}/actions/runners/registration-token", None, False)[1])["token"]; v = rn.Runner(B).call("Register", {"name": "slow", "token": t, "labels": ["docker"], "ephemeral": False})["runner"]; near = rn.Runner(B, v["uuid"], v["token"])
api("all", "POST", f"repos/{A}/contents/.forgejo/workflows/ci.yml", {"content": b64("on: push\njobs: {a: {runs-on: docker, steps: [{run: ls}]}}\n"), "message": "ci", "branch": "main"}); one = None
for _ in range(60):
    one = near.fetch()
    if one: break
    time.sleep(.3)
one = one[0] if isinstance(one, list) else one; near.log(one["id"], 0, ["a line of the log"] * 5000); near.state(one["id"], 1, [(1, 0, 5000)]); job = db("SELECT max(id) FROM action_run_job")
rel = json.loads(api("all", "POST", "repos/drew/slow/releases", {"tag_name": "v1", "target_commitish": "main"}, False)[1])["id"]; P = "xYz"
is_("a file for the release", 201, urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/repos/drew/slow/releases/{rel}/assets?name=big.txt", (f'--{P}\r\nContent-Disposition: form-data; name="attachment"; filename="big.txt"\r\n\r\n' + "x" * 1000000 + f"\r\n--{P}--\r\n").encode(), {"Content-Type": f"multipart/form-data; boundary={P}", "Authorization": "token " + TOKENS["all"]})).status)
for name, path in (("a log", f"/{A}/actions/runs/1/jobs/0/attempt/1/logs"), ("a log by the API", f"/api/v1/repos/{A}/actions/jobs/{job}/logs"), ("a release's file", "/drew/slow/releases/download/v1/big.txt"), ("an archive", "/drew/slow/archive/main.zip")):
    for gzip in ({}, {"Accept-Encoding": "gzip"}):
        h = http.client.HTTPConnection(B[7:], timeout=30); h.request("GET", path, headers=gzip); r = h.getresponse(); body = r.read(); lengths = [k.lower() for k, _ in r.getheaders() if k.lower() in ("content-length", "transfer-encoding")]; is_(f"{name}, {gzip}", (200, 1, True), (r.status, len(lengths), len(body) > 100))
        h.request("HEAD", path, headers=gzip); r = h.getresponse(); r.read(); is_(f"{name} with HEAD, {gzip}", 200, r.status); is_("and no two lengths", True, len(r.headers.get_all("Content-Length") or []) <= 1); raw = h.sock
        if raw is not None:                  # the connection goes on: the next answer has to be the next one
            raw.sendall(f"GET /api/healthz HTTP/1.1\r\nHost: {B[7:]}\r\nConnection: close\r\n\r\n".encode()); raw.settimeout(20); got = b""
            while (x := raw.recv(65536)): got += x
            is_(f"after {name} the next answer, {gzip}", (True, 1), (got.startswith(b"HTTP/1.1 200"), got.count(b"HTTP/1.1 ")))
# many words sought in many comments: each comment is looked at once for each word, and only so many words count
db("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000) INSERT INTO issue (repo_id, \"index\", poster_id, name, content, is_closed, is_pull, created_unix, updated_unix) SELECT (SELECT id FROM repository WHERE lower_name = 'slow'), i, 1, 'many ' || i, 'words', FALSE, FALSE, 1, 1 FROM n", True)
db("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 10) INSERT INTO comment (type, poster_id, issue_id, content, created_unix, updated_unix) SELECT 0, 1, issue.id, 'other words ' || i, 1, 1 FROM issue, n WHERE issue.name LIKE 'many %'", True)
for name, q in (("one word", "zebra"), ("many words", "+".join(f"zq{i}" for i in range(1500)))): is_(f"a search for {name}", 200, beside(f"a search for {name}", lambda: page(None, f"/drew/slow/issues?q={q}"), 5)[0])
# what whoever pushes writes: subjects and messages without end, signs that nobody sees by the million, an owners' file that is all work
D = work.name + "/slow"; is_("cloned", True, git("clone", "-q", url("drew/slow", "drew"), "slow"))
for i in range(30): open(D + "/m", "w").write((" ".join(f"{i:03x}{j:05x}" for j in range(10000)) + "\n\n" + " ".join(f"{i:03x}{j:05x}" for j in range(2000)) + "\n") if i % 2 else "a" + "#1 @drew " * 20000 + "\n\n" + "x" * 200000); git("-C", "slow", "commit", "-q", "--allow-empty", "-F", "m")
open(D + "/odd.txt", "w").write("\x01" * 7000000); open(D + "/CODEOWNERS", "w").write("".join(f"((a{{1000}}){{9}}|{i}) @drew\n" for i in range(1000)) + "x " + "@nobody" * 1 + " @u" * 100000 + "\n"); git("-C", "slow", "add", "odd.txt", "CODEOWNERS"); git("-C", "slow", "commit", "-qm", "odd"); is_("pushed", True, git("-C", "slow", "push", "-q", "origin", "HEAD:main")); was = memory()
for p in ("", "/commits/branch/main", "/branches", "/graph", "/src/branch/main/odd.txt", "/src/branch/main/CODEOWNERS", "/commit/main"): is_(f"{p}: shown", True, beside(f"what was pushed{p}", lambda: page(None, "/drew/slow" + p), 25)[0] in (200, 404)); is_(f"{p}: the memory stays", True, memory() < was + 1500 or memory())
later_push = db("SELECT count(*) FROM action WHERE op_type = 5"); time.sleep(1); is_("another push isn't held up", True, api("all", "POST", "repos/drew/talk/contents/after-slow", {"content": b64("x"), "message": "x"}) == 201); end = time.time() + 90
while db("SELECT count(*) FROM action WHERE op_type = 5") == later_push and time.time() < end: time.sleep(1)
is_("and is told of", True, time.time() < end)
# a body that comes byte by byte costs no 64 KB for each
b = b"content=" + b"x" * 20000; h = http.client.HTTPConnection(B[7:], timeout=60); t = time.time(); h.request("POST", "/user/login", (b[i:i + 1] for i in range(len(b))), {"Content-Type": "application/x-www-form-urlencoded", "Origin": B, "Transfer-Encoding": "chunked"}, encode_chunked=True); is_("a body in pieces of one byte", True, h.getresponse().status < 500 and time.time() - t < 30)
is_("the server is there", 200, page(None, "/")[0]); done()
