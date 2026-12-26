#!/usr/bin/env python3
"""small-refusals.py [modules | image]: programs that run are seen and stopped by administrators only, and only the server's own; lastcommit, short names, feeds,
old attachments, archives and an issue's branch tell and do nothing for who may not. Alone: it starts the port (3018) itself. Half a minute."""
import os, socket, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start("[cors]\nX_FRAME_OPTIONS = DENY\n[mailer]\nUSE_CLIENT_CERT = true\n[log]\nMODE = console, file\n"); M = "/admin/monitor/stacktrace"; SECRET = "/drew/secret"; T = "/drew/talk"
log = lambda: (lambda r: r.stdout + r.stderr)(subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True))
is_("what isn't there is said", (1, 1, 0), tuple(log().count(x) for x in ("mailer.USE_CLIENT_CERT: ", "log.MODE = file: ", "log.MODE = console: ")))

# a clone that never says all it wants: git waits for the rest
host, port = B[7:].split(":"); body = b"0032want 062c37e57079684458e5caa45946f5b41237df65\n"
s = socket.create_connection((host, int(port)), 10); s.sendall(b"POST /drew/sample.git/git-upload-pack HTTP/1.1\r\nHost: " + B[7:].encode() + b"\r\nContent-Type: application/x-git-upload-pack-request\r\nContent-Length: 100000\r\n\r\n" + body)
def running():                               # => the ids of what is a git upload-pack, as the page has them
    for _ in range(25):
        t = page("drew", M + "?show=process")[1]; l = re.findall(r'data-url="[^"]*/cancel/([0-9]+-[0-9]+)"[^>]*data-name="([^"]*)"', t); l = [i for i, n in l if "upload-pack" in n]
        if l: return l
        time.sleep(.2)
    return []
ids = running(); is_("a clone is seen", True, len(ids) > 0); one = ids[0] if ids else "1-1"
is_("who isn't an administrator", [303, 403, 303, 403], [f(who) for f in (lambda u: page(u, M + "?show=process")[0], lambda u: page(u, f"{M}/cancel/{one}", {})[0]) for who in (None, "robin")])
is_("nor from another site", 403, page("drew", f"{M}/cancel/{one}", {}, **other_site)[0]); is_("nor as a page", 404, page("drew", f"{M}/cancel/{one}")[0]); is_("it still runs", True, one in running())
pid = one.split("-")[0]
for x in ("1", "0", "-1", "1-0", pid, pid + "-1", "0" + one, one + "x", "self", "..", "%2e%2e", "9" * 30 + "-1"): is_(f"nothing is stopped by {x}", True, page("drew", f"{M}/cancel/{x}", {})[0] in (200, 404))
is_("the server lives", 200, page(None, "/api/healthz")[0]); is_("so does the clone", True, one in running())
r = page("drew", f"{M}/cancel/{one}", {}); is_("an administrator stops it", (200, M), (r[0], json.loads(r[1]).get("redirect")))
for _ in range(40):
    if one not in page("drew", M + "?show=process")[1]: break
    time.sleep(.25)
is_("it is gone", False, one in page("drew", M + "?show=process")[1]); is_("the server lives on", 200, page(None, "/api/healthz")[0]); is_("and serves clones", True, git("clone", "-q", url("drew/sample", None), "after")); s.close()
is_("threads are still listed", True, page("drew", M + "?show=stacktrace")[1].count('class="header"') > 3)

# a repository somebody can't see: the same as none
for who in (None, "robin"):
    for p in ("/lastcommit/main", "/lastcommit/HEAD", "/src/commit/main", "/raw/commit/main/README.md", "/issues/1.rss", "/pulls/1.atom", "/attachments/" + "0" * 36):
        a, b = page(who, SECRET + p), page(who, "/drew/none" + p); is_(f"{who} at {p}", (404, 404), (a[0], b[0]))
    for k in ("tarball", "zipball", "bundle"): is_(f"{k} for {who}", (404, 404), (api(who and "robin-all", "GET", f"repos/drew/secret/{k}/main"), api(who and "robin-all", "GET", f"repos/drew/none/{k}/main")))
is_("a team's feed is its organisation's own", True, {api(who, "GET", f"teams/{n}/activities/feeds") for who in (None, "robin-all", "one-repo", "read-repo") for n in db("SELECT id FROM team WHERE org_id NOT IN (SELECT org_id FROM org_user WHERE uid = 2)").split()} <= {401, 403, 404})
# names that are more than a name
for n in ("--all", "-n1", "main^{tree}", "main:README.md", "main@{1}", "refs%2Fheads%2Fmain", "..", "@{u}", "%00main", "main%0d%0aX: y", "refs/pull/30/head"):
    for k in ("src/commit", "raw/commit", "lastcommit"): r = page(None, f"/drew/sample/{k}/{urllib.parse.quote(n, safe='%')}"); is_(f"{k} {n!r}", True, r[0] in (400, 404))
r = urllib.request.urlopen(B + "/drew/sample/src/commit/main?x=;,y", timeout=30)
is_("a question can't add to the header", (1, False), (r.headers.get("Link", "").count(";"), "," in r.headers.get("Link", "")))
is_("no frames", "DENY", r.headers.get("X-Frame-Options"))

# feeds and the branch of an issue go by the unit's rights
is_("pull requests switched off", 200, api("all", "PATCH", "repos/drew/talk", {"has_pull_requests": False})); is_("their feeds too", (404, 404, 200), (page(None, T + "/issues/30.rss")[0], page(None, T + "/pulls/30.rss")[0], page(None, T + "/issues/1.rss")[0])); api("all", "PATCH", "repos/drew/talk", {"has_pull_requests": True})
st = State("issue comment"); R = {"ref": "refs/heads/main"}
is_("no branch by who may not", True, {page(None, T + "/issues/1/ref", R)[0], page("kim", T + "/issues/1/ref", R)[0]} <= {303, 403, 404}); is_("nor from another site", 403, page("drew", T + "/issues/1/ref", R, **other_site)[0])
is_("nor one that isn't there", {422}, {page("drew", T + "/issues/1/ref", {"ref": x})[0] for x in ("main", "refs/heads/none", "refs/pull/30/head", "<b>", "x" * 5000)}); is_("nor of a pull request", 403, page("drew", T + "/issues/30/ref", R)[0]); st.unchanged("an issue's branch")
how_many = lambda: int(db("SELECT count(*) FROM comment WHERE type = 33")); n = how_many(); is_("the branch chosen, and the same again", ([200, 200], 1), ([page("drew", T + "/issues/1/ref", R)[0] for _ in range(2)], how_many() - n))
is_("archived", 200, api("all", "PATCH", "repos/drew/talk", {"archived": True})); is_("no change there", True, page("drew", T + "/issues/1/ref", R)[0] in (403, 404, 423))
is_("nothing went wrong inside", [], [l for l in log().split("\n") if " 500 " in l][:3])
done()
