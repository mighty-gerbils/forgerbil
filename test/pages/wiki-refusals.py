#!/usr/bin/env python3
"""wiki-refusals.py [modules | image]: what wikis must not do: pages, API and git of who may not, tokens, names that lead elsewhere, other sites, two at once;
and that the right to the wiki gives none to the code, nor the other way round. Alone: it starts the port (3018) itself. About a minute."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); st = State("repository repo_unit access branch action"); S, C, G, H, T = "drew/sample", "drew/secret", "guild/closed", "drew/shelf", "drew/talk"
READ = ["/wiki", "/wiki/Home", "/wiki/?action=_pages", "/wiki/Home?action=_revision", "/wiki/search?q=needle", "/wiki/raw/Home"]; WRITE = [("/wiki?action=_new", {"title": "Bad", "content": "x"}), ("/wiki/Home?action=_edit", {"title": "Home", "content": "bad"}), ("/wiki/Home?action=_delete", {}), ("/wiki/Home", {"title": "Home", "content": "bad"})]
CALLS = [("POST", "/wiki/new", {"title": "Bad", "content_base64": b64("x")}), ("PATCH", "/wiki/page/Home", {"title": "Home", "content_base64": b64("bad")}), ("DELETE", "/wiki/page/Home", None)]; LOOKS = ["/wiki/pages", "/wiki/page/Home", "/wiki/revisions/Home"]
for who, repo, r, x in ((None, S, 200, 303), ("robin", S, 200, 404), ("kim", S, 200, 404), (None, G, 404, 404), ("kim", G, 404, 404), ("robin", C, 404, 404), (None, "drew/nowhere", 404, 404), ("kim", "cellar/safe", 404, 404)):
    is_(f"{who} reads {repo}'s wiki", {r}, {page(who, f"/{repo}{p}")[0] for p in READ}); is_(f"{who} writes {repo}'s wiki", {x}, {page(who, f"/{repo}{p}", f)[0] for p, f in WRITE})
    is_(f"{who} at {repo}'s forms", {404}, {page(who, f"/{repo}/wiki{p}")[0] for p in ("?action=_new", "/Home?action=_edit")})
is_("nothing of a hidden wiki is told", False, any("needle" in page("kim", f"/{G}{p}")[1] or "Of the guild" in page("kim", f"/{G}{p}")[1] for p in READ))
for t in ("read-repo", "misc", "read-issue", "write-issue", "read-user", "public", "robin-all", "kim-all", "robin-public", "read-org", "notify", "one-repo", "one-write", "write-org", "public-write", None):
    is_(f"the token {t} writes", True, {api(t, m, f"repos/{r}{p}", b) for r in (S, C, G) for m, p, b in CALLS if (t, r) not in (("public-write", S), ("one-write", C), ("robin-all", G))} <= {401, 403, 404})
is_("tokens that may not read here", {403}, {api(t, "GET", f"repos/{S}{p}") for t in ("misc", "read-issue", "read-user", "notify", "read-org") for p in LOOKS}); is_("hidden ones", {404}, {api(t, "GET", f"repos/{r}{p}") for t, r in (("kim-all", G), ("public", G), ("public", C), ("robin-all", C), (None, G)) for p in LOOKS})
for h in (other_site, {"Sec_Fetch_Site": "cross-site"}): is_("not from another site", {403}, {page("drew", f"/{S}{p}", f, **h)[0] for p, f in WRITE})
for p, _ in WRITE: page("drew", f"/{S}{p}&title=Bad&content=x" if "?" in p else f"/{S}{p}")
st.unchanged("who may not, and other sites")
# git
def pushes(user, repo, wiki=".wiki", secret=None, ref="HEAD:main"):
    import shutil; shutil.rmtree(work.name + "/r", ignore_errors=True); os.mkdir(work.name + "/r"); open(work.name + "/r/Bad.md", "w").write("bad\n")
    git("-C", "r", "init", "-q", "-b", "main"); git("-C", "r", "add", "."); git("-C", "r", "commit", "-qm", "bad"); return git("-C", "r", "push", "-q", "-f", url(repo + wiki, user, secret), ref)
def adds(user, repo):                        # as the pages do it: one more page
    import shutil; shutil.rmtree(work.name + "/r", ignore_errors=True)
    if not git("clone", "-q", url(repo + ".wiki", user), "r"): return False
    open(work.name + "/r/More.md", "w").write("more\n"); git("-C", "r", "add", "."); git("-C", "r", "commit", "-qm", "more"); return git("-C", "r", "push", "-q", "origin", "HEAD:main")
for who, repo in (("robin", S), ("kim", S), ("robin", C), ("kim", G), (None, S), (None, H)): is_(f"{who} pushes to {repo}.wiki", False, pushes(who, repo))
for who, repo in (("kim", G), ("robin", C), (None, G), ("robin", "drew/empty"), ("kim", T)): is_(f"{who} clones {repo}.wiki, hidden or not there", False, git("ls-remote", url(repo + ".wiki", who)))
is_("a token that may only read", False, pushes("drew", S, secret=TOKENS["read-repo"])); is_("a token without the code", False, git("ls-remote", url(G + ".wiki", "drew", TOKENS["read-issue"])))
for ref in ("HEAD:refs/pull/1/head", "HEAD:refs/for/main"): is_("no " + ref, False, pushes("drew", S, ref=ref))
is_("who may write a wiki everybody writes, writes no code there", (True, False), (adds("kim", H), pushes("kim", H, "")));
refs = lambda: sh(f"git -C {H}.wiki.git for-each-ref"); before = refs(); is_("nor wipes what the wiki was, or adds branches and tags", {False}, {pushes("kim", H, ref=x) for x in ("HEAD:main", ":main", "HEAD:other", "HEAD:refs/tags/v1", "HEAD:refs/notes/x")}); is_("the wiki is as it was", before, refs()); is_("its owner may", True, pushes("drew", H, ref="HEAD:other")); is_("nor by the pages", {404}, {page("kim", f"/{H}{p}")[0] for p in ("/_new/main/", "/settings", "/_edit/main/README.md")})
is_("nor by the API", True, api("kim-all", "POST", f"repos/{H}/contents/x", {"content": b64("x"), "message": "x"}) in (403, 404)); is_("a restricted one doesn't write it", (404, 404), (db("UPDATE user SET is_restricted = 1 WHERE lower_name = 'kim'", True) and 0 or page("kim", f"/{H}/wiki?action=_new")[0], page("kim", f"/{H}/wiki?action=_new", {"title": "x", "content": "x"})[0]))
db("UPDATE user SET is_restricted = 0 WHERE lower_name = 'kim'", True); st.now()
# a private repository's wiki isn't everybody's
db("UPDATE repo_unit SET default_permissions = 3 WHERE type = 5 AND repo_id IN (SELECT id FROM repository WHERE lower_name IN ('secret', 'closed'))", True); is_("everybody's, but hidden", {404}, {page("kim", f"/{r}/wiki{q}", f)[0] for r in (C, G) for q, f in (("", None), ("?action=_new", {"title": "x", "content": "x"}))}); is_("and by git", False, pushes("kim", G)); st.now()
# names: always one file at the top of the wiki, whatever is asked for
files = lambda r: set(sh(f"git -C {r}.wiki.git ls-tree -r -z --name-only main | tr '\\0' '\\n'").strip().split("\n"))
for n in ("../../../x", "..", ".git", ".git/config", "a/b/c", "a\\..\\b", "-rf", "--all", "$(id)", "a\nb", "%2e%2e%2fx", "%00", "x\ty", ":(top)", "x" * 300, "CON", "\u202egnp.exe", "'; DROP TABLE user"):
    before = files("drew/empty") if os.path.exists(f"{ROOT}/git/repositories/drew/empty.wiki.git") else set(); code = page("drew", "/drew/empty/wiki?action=_new", {"title": n, "content": "text"})[0]
    new = files("drew/empty") - before - {""}; is_(f"a page called {n[:20]!r}", True, code in (200, 303, 400) and len(new) <= 1 and not any("/" in f and not f.startswith('"') or f.startswith(".git/") for f in new))
    is_(f"the same by the API {n[:20]!r}", True, api("all", "POST", "repos/drew/empty/wiki/new", {"title": n, "content_base64": b64("x")}) in (201, 400, 422))
is_("no NUL", True, page("drew", "/drew/empty/wiki?action=_new", {"title": "a\0b", "content": "x"})[0] == 400 and api("all", "POST", "repos/drew/empty/wiki/new", {"title": "a\0b", "content_base64": "eA=="}) == 422)
for p in ("/..%2f..%2fsample.git%2fconfig", "/%2e%2e/%2e%2e/x", "/raw/..%2f..%2fconfig", "/raw/%2e%2e%2fHEAD", "/raw/HEAD", "/raw/--help", "/raw/%2500", "/raw/%00", "/commit/--output=x", "/commit/HEAD", "/raw/:(top)Home.md"): is_(f"nothing at {p}", True, page("drew", f"/{S}/wiki{p}")[0] in (303, 400, 404))
is_("a commit of the code isn't one of the wiki", 404, page("drew", f"/{S}/wiki/commit/" + sh("git -C drew/sample.git rev-parse HEAD").strip())[0])
is_("nor the other way round", 404, page("drew", f"/{S}/commit/" + sh("git -C drew/sample.wiki.git rev-parse main").strip())[0])
# what a page says is made safe
BAD = "<script>alert(1)</script>\n\n[[javascript:alert(1)]] [[x|javascript:alert(1)]] [[title=\"><script>x</script>|y]] [[a.png|alt=\"onerror=alert(1)]] [[<img src=x onerror=alert(1)>]]\n\n[a](javascript:alert(1))\n\n# <img src=x onerror=alert(1)>\n"
page("drew", "/drew/empty/wiki?action=_new", {"title": "<script>alert(1)</script>", "content": BAD}); page("drew", "/drew/empty/wiki?action=_new", {"title": "_Sidebar", "content": BAD})
for p in ("/%3Cscript%3Ealert%281%29%3C%2Fscript%3E", "?action=_pages", "/search?q=alert", "/_Sidebar", "/%3Cscript%3Ealert%281%29%3C%2Fscript%3E?action=_revision", "/%3Cscript%3Ealert%281%29%3C%2Fscript%3E?action=_edit"):
    c, t, _ = page("kim" if "_edit" not in p else "drew", "/drew/empty/wiki" + p); is_(f"safe: {p[:30]}", (200, False), (c, bool(re.search(r'<script>(alert|x)|<img[^>]*\sonerror|href="\s*javascript:', t))))
is_("raw is never a page", True, (lambda r: "text/html" not in (r.headers["Content-Type"] or "") and "sandbox" in (r.headers.get("Content-Security-Policy") or ""))(urllib.request.urlopen(B + "/drew/empty/wiki/raw/%3Cscript%3Ealert%281%29%3C%2Fscript%3E")))
# two at once: both or one, and the wiki stays whole
is_("ten new pages at once", [303] * 10, many(10, lambda n: page("drew", f"/{T}/wiki?action=_new", {"title": f"At once {n}", "content": "x"})[0])); is_("all there", 10, len(files(T)))
r = many(8, lambda n: page("drew", f"/{T}/wiki?action=_new", {"title": "The same", "content": str(n)})[0]); is_("the same page eight times", 1, r.count(303)); is_("whole", "", sh(f"git -C {T}.wiki.git fsck 2>&1 | grep -v dangling"))
is_("no page takes another's place", ("200", "x"), (str(page("drew", f"/{T}/wiki/The-same?action=_edit", {"title": "At once 1", "content": "taken"})[0]), sh(f"git -C {T}.wiki.git show 'main:At-once-1.md'").strip()))
for d in ("[" * 100000, "[[" * 50000, "[[a" * 30000, "[[a|b" * 20000 + "]]"):
    t0 = time.time(); page("drew", f"/{T}/markup", {"text": d, "mode": "comment", "wiki": "true"}); is_("a hostile text is quickly read", True, time.time() - t0 < 6)
is_("nothing is left in /tmp", "", subprocess.run(["podman", "exec", "forgerbil-dev", "sh", "-c", "ls /tmp | grep forgerbil-index"], capture_output=True, text=True).stdout)
# the unit off: nothing but its owner's data stays
api("all", "PATCH", f"repos/{S}", {"has_wiki": False}); is_("off", {404}, {page("drew", f"/{S}{p}")[0] for p in READ} | {api("all", "GET", f"repos/{S}{p}") for p in LOOKS}); is_("off, by git", (False, False), (git("ls-remote", url(S + ".wiki", "drew")), pushes("drew", S)))
start("[quota]\nENABLED = true\n[quota.default]\nTOTAL = 0\n"); is_("no room for more by git either", False, adds("drew", S))
done()
