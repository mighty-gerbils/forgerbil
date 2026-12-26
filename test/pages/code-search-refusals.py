#!/usr/bin/env python3
"""code-search-refusals.py [modules | image]: what a search in all code must not tell: files, names, counts and languages of repositories whose code
somebody can't read, now; and that the index goes with its repository, is made anew when damaged, and takes no question for more than words.
Alone: it starts the port (3018)."""
import os, re, sys, time, urllib.parse
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
INI = "[indexer]\nREPO_INDEXER_ENABLED = true\n"; INDEX = "data/indexers/forgerbil-code"
def put(full, path, text): is_(f"{full}/{path} is written", 201, api("all", "POST", f"repos/{full}/contents/{path}", {"content": b64(text), "message": "x", "branch": "main"}))
def ask_(who, q, where="/explore/code", **k): return page(who, where + "?" + urllib.parse.urlencode({"q": q, **k}))
def files(who, q, where="/explore/code", **k):
    st, t, _ = ask_(who, q, where, **k); return st if st != 200 else sorted(re.sub(r"<[^>]*>|\s+", "", h).replace("ViewFile", "") for h in re.findall(r'<span class="file tw-flex-1 tw-ml-2">(.*?)</span>', t, re.S))
def languages(who, q): return re.findall(r'</i>\s*([^<\n]+?)\s*<div class="detail">(\d+)<', ask_(who, q)[1])
def until(what, f, seconds=60):
    for _ in range(seconds * 2):
        if f(): return is_(what, True, True)
        time.sleep(.5)
    is_(what, True, False)
def number(full): o, n = full.split("/"); return db(f"SELECT id FROM repository WHERE owner_name = '{o}' AND lower_name = '{n}'")
start(INI)
W = "zyzzyvaCount"
for full, private in (("drew/zopen", False), ("drew/zhidden", True), ("guild/zclosed", True), ("cellar/zvault", False), ("hall/ztable", False)):
    o, n = full.split("/"); is_("make " + full, 201, api("all", "POST", "user/repos" if o == "drew" else f"orgs/{o}/repos", {"name": n, "private": private, "auto_init": True, "default_branch": "main"})); put(full, n + ".py", f"# {n}\n{W} = 1\n")
put("drew/zhidden", "only.rs", "fn rareWord() {}\n"); until("all is indexed", lambda: len(files("drew", W)) == 5 and files("drew", "rareWord"))
name = lambda *l: sorted(f"{x}-{x.split('/')[1]}.py" for x in l)
# who finds what
is_("a visitor", name("drew/zopen"), files(None, W)); is_("robin: not the hidden", False, any("zhidden" in x or "zclosed" in x for x in files("robin", W)))
is_("a visitor's languages", [("Python", "1")], languages(None, W)); is_("no language of what is hidden", [], languages(None, "rareWord")); is_("nor its word", False, "zhidden" in ask_(None, "rareWord")[1])
is_("asked for by language", [], files("robin", W, l="Rust")); is_("by path", [], files("robin", W, path="zhidden.py")); is_("page 2 of nothing", [], files(None, W, page=2))
for who in (None, "robin", "kim"): is_(f"{who}: the hidden repository's search", True, ask_(who, W, "/drew/zhidden/search")[0] in (303, 404)); is_(f"{who}: cellar's page", True, who == "robin" or ask_(who, W, "/cellar/-/code")[0] in (303, 404))
is_("drew's page for robin", ["drew/zopen-zopen.py"], files("robin", W, "/drew/-/code"))
# a team that sees issues but no code
t = json.loads(api("all", "POST", "orgs/guild/teams", {"name": "zissues", "units_map": {"repo.issues": "read"}}, status=False)[1])["id"]; api("all", "PUT", f"teams/{t}/members/kim"); api("all", "PUT", f"teams/{t}/repos/guild/zclosed")
is_("kim may see the repository", 200, page("kim", "/guild/zclosed/issues")[0]); is_("but doesn't find its code", False, any("zclosed" in x for x in files("kim", W))); is_("nor by the organisation", False, "zclosed" in str(files("kim", W, "/guild/-/code"))); is_("nor counts", True, all(int(n) <= 2 for _, n in languages("kim", W)))
# rights that come and go count at once
api("all", "PUT", "repos/drew/zhidden/collaborators/robin", {"permission": "read"}); is_("a collaborator finds it", True, "drew/zhidden-zhidden.py" in files("robin", W)); api("all", "DELETE", "repos/drew/zhidden/collaborators/robin"); is_("and no more", False, "zhidden" in str(files("robin", W)))
api("all", "PATCH", "repos/drew/zopen", {"private": True}); is_("made private", [], files(None, W)); api("all", "PATCH", "repos/drew/zopen", {"private": False}); is_("and public", name("drew/zopen"), files(None, W))
n = number("drew/zopen"); db(f"DELETE FROM repo_unit WHERE repo_id = {n} AND type = 1", True); is_("without the unit of code", [], files(None, W)); db(f"INSERT INTO repo_unit (repo_id, type, config, created_unix) VALUES ({n}, 1, '', 1)", True); is_("with it", name("drew/zopen"), files(None, W))
# what is asked is words, nothing else
for q in ('"', "'", '" OR code:zyzzyva', "zyzzyva*", "NEAR(zyzzyva count)", "code : zyzzyva", "{code} : x", "^zyzzyva", "a AND NOT b", "-zyzzyva", "%", "\\", "()", "漢", "\u0301", "x" * 9000, "a " * 5000, ";DROP TABLE words", "\ud7ff\U0010ffff"):
    for mode in ("exact", "union", "fuzzy", "regexp"): is_(f"asked {q[:30]!r} {mode}", 200, ask_("robin", q, mode=mode)[0])
is_("a NUL", 404, page(None, "/explore/code?q=a%00b")[0]); is_("nothing comes by an operator", [], files(None, "zzz* OR code:zyzzyva"))
for p in ("../../", "/", "%", "a' OR 1=1 --", "x" * 5000): is_(f"a path {p[:20]!r}", [] if p != "/" else name("drew/zopen"), files(None, W, path=p))
is_("a script stays text", False, "<script>alert(9)" in ask_(None, "<script>alert(9)</script>", path="<script>alert(9)</script>", l="<script>alert(9)</script>")[1]); put("drew/zopen", "evil.html", f"<script>alert(8)</script> {W}\n"); until("a file with a script", lambda: len(files(None, W)) == 2); is_("in a result too", False, "<script>alert(8)" in ask_(None, W)[1])
is_("many at once", {200}, set(many(12, lambda i: ask_(None, W, mode="union")[0])))
# what went from the code, or with its repository
put("drew/zopen", "secret.txt", "passwordOfMine = hunter\n"); until("a secret", lambda: files(None, "passwordOfMine"))
is_("a push by force", [True] * 4, [git("clone", "-q", url("drew/zopen", "drew"), "zopen"), git("-C", "zopen", "rm", "-q", "secret.txt"), git("-C", "zopen", "commit", "-q", "--amend", "--allow-empty", "-m", "without"), git("-C", "zopen", "push", "-q", "-f", "origin", "HEAD:refs/heads/main")]); until("is gone after a push by force", lambda: files(None, "passwordOfMine") == [], 20)
is_("only its owner opens the folder", "700", sh(f"stat -c %a {INDEX}", ".").strip()); is_("a file for it", f"{n}.db", sh(f"ls {INDEX} | grep '^{n}[.]db$'", ".").strip())
sh(f"head -c 9000 /dev/urandom > {INDEX}/{n}.db", "."); is_("a damaged one is no fault", 200, ask_(None, W)[0]); until("and made anew", lambda: "drew/zopen-zopen.py" in files(None, W), 20)
db(f"UPDATE repository SET created_unix = created_unix - 5 WHERE id = {n}", True); is_("another repository by the same number", [], files(None, W)); until("is read anew", lambda: "drew/zopen-zopen.py" in files(None, W), 20)
is_("deleted", 204, api("all", "DELETE", "repos/drew/zopen")); is_("is found no more", [], files(None, W)); until("and its file goes", lambda: not sh(f"ls {INDEX} | grep '^{n}[.]'", "."), 20)
for f in ({"action": "admin_index", "request_reindex_type": "code"},): is_("robin asks for no index", True, page("robin", "/drew/zhidden/settings", f)[0] in (303, 403, 404)); is_("nor who only administers theirs", True, page("robin", "/robin/talk/settings", f)[0] in (403, 404))
is_("nor a visitor, who isn't told that it is there", (404, 303), (page(None, "/drew/zhidden/settings", {"action": "admin_index"})[0], page(None, "/drew/sample/settings", {"action": "admin_index"})[0])); is_("the index isn't served", 404, page(None, f"/{INDEX}/1.db")[0])
# settings
start(INI + "REPO_INDEXER_INCLUDE = **.py\nREPO_INDEXER_EXCLUDE = no/**\n"); put("drew/sample", "yes.py", "zebraWord\n"); put("drew/sample", "no/a.py", "zebraWord\n"); put("drew/sample", "b.txt", "zebraWord\n"); until("include", lambda: files(None, "zebraWord")); time.sleep(3); is_("and exclude", ["drew/sample-yes.py"], files(None, "zebraWord"))
start(INI + "[service.explore]\nDISABLE_CODE_PAGE = true\n"); is_("the page switched off", 303, ask_(None, W)[0])
start(); is_("without an index", 303, ask_(None, W)[0]); is_("nor by name", 303, ask_(None, W, "/drew/-/code")[0]); is_("no link", False, "/explore/code" in page(None, "/explore/repos")[1]); is_("git's own search", 200, ask_(None, "a", "/drew/sample/search")[0]); done()
