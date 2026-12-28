#!/usr/bin/env python3
"""small-writes.py [-v]: writes.py for what was still missing in small: names of branches and tags, short ids and HEAD where a commit's id belongs, with the
header that names the page for good; lastcommit/…; pages of a repository with nothing in it; feeds of pull requests by both addresses; the branch an issue is
about (choosing the same again writes nothing here: small-refusals.py); old addresses of attachments; tarball, zipball and bundle in the API; COMMITS_RANGE_SIZE, X_FRAME_OPTIONS and STATIC_CACHE_TIME.
After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/small.ini."""
import importlib.util, json, os, re, sys, urllib.error, urllib.request
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
e = load("extras-writes"); w, D, R, N, api, sent, get = e.w, e.D, e.R, e.N, e.api, e.sent, e.get; S = "/drew/sample"; T = "/drew/talk"; K = "kim"
SHA = "062c37e57079684458e5caa45946f5b41237df65"; WITH = ("Content-Type", "Location", "Link"); FRAME = ("X-Frame-Options", "Cache-Control")
NAMES = ["main", "v1.0", "feature", "062c", SHA[:10], SHA, "HEAD", "062", "nope", "abcdef12", "heads", "refs~1", "main~1", SHA.upper()[:10]]
def whole(who, path, uuid=None):             # what is loaded: its headers, and whether there is anything
    def step(base):
        try: r = (w.signed(base, who) if who else w.visitor()).open(urllib.request.Request(base + path.format(e.m.m.ask(base, uuid) if uuid else "")), timeout=60)
        except urllib.error.HTTPError as x: return x.code, None, None, ""
        return r.status, None, None, f"{r.headers.get('Content-Type')} {r.headers.get('Content-Disposition')} {len(r.read()) > 0}"
    step.__doc__ = f"{who} loads {path}"; return step
ref = lambda who, n, r, at=T: sent(who, f"{at}/issues/{n}/ref", {"ref": r})
STEPS = [
  *[get(N, f"{S}/{k}/commit/{n}/README.md", WITH) for n in NAMES for k in ("src", "raw", "media", "blame", "render", "commits")], *[get(N, f"{S}/{k}/commit/{n}", WITH) for n in NAMES for k in ("src", "commits")], get(N, S + "/src/commit/main/src?display=source&x=1", WITH),
  *[get(N, f"{S}/lastcommit/{n}{p}", WITH) for n in NAMES for p in ("", "/src")], *[get(N, S + "/lastcommit" + p, WITH) for p in ("", "/", "/main/README.md", "/main/none", "/commit/main", f"/{SHA}/")],
  # nothing in it yet
  *[get(who, "/drew/empty" + p) for who in (N, D) for p in ("", "/src/branch/main", "/src/branch/x/y", "/src/tag/x", "/src/commit/abcdef", "/src/foo", "/src", "/_new", "/_new/", "/_new/main", "/raw/branch/main/x", "/commits/branch/main")],
  # feeds
  *[get(who, f"{T}/{k}/{n}.{f}") for who in (N, D) for k in ("issues", "pulls") for n in (1, 30, 999) for f in ("rss", "atom")],
  # the branch an issue is about
  ref(D, 1, "refs/heads/main"), get(N, T + "/issues/1"), ref(D, 1, ""), ref(R, 1, "refs/heads/main"), ref(K, 1, "refs/heads/main"), ref(N, 1, "refs/heads/main"), ref(D, 30, "refs/heads/main"), ref(D, 999, "refs/heads/main"), get(D, T + "/issues/1"),
  # by the API, the kind first
  *[whole(who, f"/api/v1/repos/drew/{r}/{k}/{n}") for who in (N, D) for r in ("sample", "empty", "secret") for k in ("tarball", "zipball", "bundle") for n in ("main", "v1.0")],
  # an attachment, by its address of old
  *[whole(who, "/drew/talk/attachments/{}", "SELECT uuid FROM attachment ORDER BY id LIMIT 1") for who in (N, D)], *[whole(D, "/drew/talk/attachments/" + x) for x in ("none", "0" * 36)],
  *[api(who, "GET", f"/teams/{n}/activities/feeds{q}") for who in (D, R, K) for n in range(1, 5) for q in ("", "?limit=2&page=2", "?date=2026-12-23")],
  # settings
  *[get(N, a, FRAME) for a in ("/drew", "/user/login", "/api/v1/version", "/assets/img/forgejo.svg", "/robots.txt", "/manifest.json")], get(N, S + "/commits/branch/main?page=2"), get(N, T + "/commits/branch/main"), get(N, T + "/commits/branch/main?page=2"),
]
PG = bool(os.environ.get("FORGERBIL_PG"))
def line(a, b, name):                        # Forgejo goes on calling a commit as the address does, also in what it calls a permalink; the port says its id
    data = lambda s: re.sub(r"'refName': \"[^\"]*\", 'commitIdShort': \"[^\"]*\"", "", s); link = lambda s: re.sub(r'"(/drew/sample/src/commit/)(?:TOKEN|[0-9a-f]{10}|' + re.escape(name) + r')(/[^"]*)"', r'"\1ID\2"', s)
    few = lambda s: re.sub(r'(-extensions=")([^"]*)"', lambda m: m[1] + ",".join(sorted(m[2].split(","))) + '"', s)   # in any order in Forgejo
    return a == b or a == name and re.fullmatch(r"[0-9a-f]{10}", b) or "branchDropdownDataList" in a and data(a) == data(b) or 'role="menuitem"' in a and "TOKEN" in b and link(a) == link(b) or few(a) == few(b)
def meant(who, method, path, fields, ref, ours):
    if "/api/v1/repos/drew/empty/" in who: return (ref[0], ours[0]) == (500, 404)
    if "~" in who: return ours[0] == 404     # no other of git's words than an id, HEAD, a branch or a tag
    if ref[0] == ours[0] == 404: return True # the header Link of a page that isn't there
    if PG:                                   # there Forgejo leaves what happened in one second in any order (the port: the newer first), and asks for a UUID that isn't one
        if "/attachments/" in who and (ref[0], ours[0]) == (500, 404): return True
        entries = lambda s: sorted(re.sub(r"\s|&#xA;", "", x) for x in re.split(r"<item>|<entry>|</item>|</entry>", s))
        if re.search(r"\.(rss|atom)$", who) and ref[0] == ours[0] and entries(ref[3]) == entries(ours[3]): return True
        if "/activities/feeds" in who and ref[:3] == ours[:3]:
            a, b = (sorted(json.dumps(x, sort_keys=True) for x in json.loads(s[3])) for s in (ref, ours)); return a == b or "page=2" in who and len(a) == len(b)
    if re.search(r"\.(rss|atom)$", who): bare = lambda s: re.sub(r"\s|&#xA;", "", s); return ref[0] == ours[0] and bare(ref[3]) == bare(ours[3])   # new lines between HTML's elements
    a, b = ref[3].split("\n"), ours[3].split("\n"); m = re.search(r"/commit/([^/?]+)", who); return ref[:3] == ours[:3] and len(a) == len(b) and all(line(x, y, m[1] if m else "\0") for x, y in zip(a, b))
w.MEANT = meant
if __name__ == "__main__": sys.exit(w.main(STEPS, ["issue", "comment"], [T + "/issues"]))
