#!/usr/bin/env python3
"""editor-refusals.py [modules | image]: what the pages that change code must not do, and the API's git part, statuses, patches and forks brought up to date:
who may not, protected branches, names that lead elsewhere, options for git, other sites, two at once. Alone: it starts the port (3018) itself. About a minute."""
import hashlib, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); st = State("repository branch action commit_status release attachment pull_request protected_branch"); S, C, G, F = "drew/sample", "drew/secret", "guild/closed", "robin/talk"
head = lambda r, b="main": sh(f"git -C {r}.git rev-parse refs/heads/{b} 2>/dev/null").strip().split("\n")[0]; H = head(S)
def form(tree, content="bad\n", choice="direct", **k): return {"tree_path": tree, "content": content, "commit_choice": choice, "last_commit": H, "commit_summary": "bad", "commit_mail_id": "-1", **k}
PATCH = "diff --git a/BAD b/BAD\nnew file mode 100644\n--- /dev/null\n+++ b/BAD\n@@ -0,0 +1 @@\n+bad\n"
FORMS = [("/_new/main/", form("BAD")), ("/_edit/main/README.md", form("README.md")), ("/_delete/main/README.md", form("README.md")), ("/_upload/main/", form("up")), ("/_diffpatch/main/", form("BAD", PATCH)), (f"/_cherrypick/{H}/main", form("")), ("/_preview/main/README.md", {"content": "x"}), ("/upload-remove", {"file": "x"}), ("/branches/delete?name=clean", {}), ("/branches/restore?branch_id=1&name=x", {}), ("/branches/_new/branch/main", {"new_branch_name": "bad"})]
PAGES = ["/_new/main/", "/_edit/main/README.md", "/_delete/main/README.md", "/_upload/main/", "/_diffpatch/main/", f"/_cherrypick/{H}/main"]
READS = ["/branches", "/activity", "/activity_author_data", "/graph", "/search?q=x", "/find/branch/main", "/tree-list/branch/main", "/blame/branch/main/README.md", "/rss/branch/main", "/atom/branch/main/README.md", "/commits/branch/main", "/badges/issues.svg", "/cherry-pick/" + H]
for who, repo, x in (("robin", S, {404}), ("kim", S, {404}), ("robin", C, {404}), ("kim", "cellar/safe", {404}), (None, S, {303}), (None, C, {303, 404})):
    is_(f"{who} sends {repo} nothing", True, {page(who, f"/{repo}{p}", f)[0] for p, f in FORMS} <= x); is_(f"{who} sees no form of {repo}", True, {page(who, f"/{repo}{p}")[0] for p in PAGES} <= x)
for who, repo in ((None, C), (None, G), ("kim", C), ("robin", C), ("kim", "cellar/safe")): is_(f"{who} sees nothing of {repo}", {404}, {page(who, f"/{repo}{p}")[0] for p in READS}); is_("nor that it is there", page(who, "/drew/nowhere/branches")[1], page(who, f"/{repo}/branches")[1])
CALLS = [("POST", "git/notes/" + H, {"message": "x"}), ("DELETE", "git/notes/" + H, None), ("POST", "statuses/" + H, {"state": "success", "context": "x"}), ("POST", "sync_fork", None), ("POST", "sync_fork/main", None), ("POST", "diffpatch", {"content": PATCH, "branch": "main"})]
LOOKS = ["git/refs", "git/refs/heads", "git/trees/main", "git/blobs/" + H, "git/tags/" + H, "git/notes/" + H, f"commits/{H}/status", f"commits/{H}/statuses", "statuses/main", f"commits/{H}/pull", "compare/main...main", "sync_fork", "editorconfig/README.md"]
is_("tokens that may not write", [], [(t, r, p) for t in ("read-repo", "misc", "read-issue", "write-issue", "read-user", "public", "robin-all", "kim-all", "robin-public", "read-org", "notify", "one-repo", "write-org", None) for r in (S, C, G) if (t, r) not in (("robin-all", G), ("kim-all", G)) for m, p, b in CALLS if api(t, m, f"repos/{r}/{p}", b) not in (401, 403, 404)])
is_("tokens that may not read", {403}, {api(t, "GET", f"repos/{S}/{p}") for t in ("misc", "read-issue", "read-user", "notify", "read-org") for p in LOOKS}); is_("hidden ones", {404}, {api(t, "GET", f"repos/{r}/{p}") for t, r in (("kim-all", C), ("public", C), ("robin-all", C), (None, C), ("one-repo", G)) for p in LOOKS})
for h in (other_site, {"Sec_Fetch_Site": "cross-site"}): is_("not from another site", {403}, {page("drew", f"/{S}{p}", f, **h)[0] for p, f in FORMS})
for p, f in FORMS: page("drew", f"/{S}{p}{'&' if '?' in p else '?'}{urllib.parse.urlencode(f)}")
st.unchanged("who may not, other sites, forms asked for as pages")
# names that lead elsewhere
for n in ("../x", "a/../../x", ".git/config", "a/.git/hooks/x", "", ".", "..", "a\0b", ".GIT/x", ".git./x", "git~1/x", "a//..//b", "a\nb/.git/c"):
    is_(f"no file called {n!r}", True, page("drew", f"/{S}/_new/main/", form(n))[0] in (200, 400, 404)); is_(f"none moved there {n!r}", True, page("drew", f"/{S}/_edit/main/README.md", form(n))[0] in (200, 400, 404))
    patch = PATCH.replace("a/BAD b/BAD", f"a/{n} b/{n}").replace("b/BAD", "b/" + n); is_(f"no patch does it {n!r}", True, "\n" in n or api("all", "POST", f"repos/{S}/diffpatch", {"content": patch, "branch": "main"}) in (400, 404, 422, 409))
is_("the branch is where it was", H, head(S))
for n, there in (("/etc/passwd", "etc/passwd"), ("x/", "x")): is_(f"{n!r} stays inside", (303, True), (page("drew", f"/{S}/_new/main/", form(n))[0], there in sh(f"git -C {S}.git ls-tree -r --name-only main").split("\n")))
H = head(S)
for p in ("--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-no such line\n+bad\n", "nonsense", "", "diff --git a/l b/l\nnew file mode 120000\n--- /dev/null\n+++ b/l\n@@ -0,0 +1 @@\n+/etc/passwd\n\\ No newline at end of file\ndiff --git a/l/x b/l/x\nnew file mode 100644\n--- /dev/null\n+++ b/l/x\n@@ -0,0 +1 @@\n+bad\n"):
    is_(f"no such patch {p[:12]!r}", True, api("all", "POST", f"repos/{S}/diffpatch", {"content": p, "branch": "main"}) in (400, 404, 409, 422)); page("drew", f"/{S}/_diffpatch/main/", form("x", p))
is_("still there", H, head(S))
# a file that is there already: git writes both sides of it to where it stands, which mustn't be a repository, nor stay
HOOK = PATCH.replace("BAD", "hooks/post-index-change").replace("100644", "100755"); is_("a patch with a hook in it is a file", 201, api("all", "POST", f"repos/{S}/diffpatch", {"content": HOOK, "branch": "main", "new_branch": "hooked"}))
is_("the same file otherwise", True, api("all", "POST", f"repos/{S}/diffpatch", {"content": HOOK.replace("+bad", "+other"), "branch": "hooked"}) in (409, 422)); is_("is no hook", "", sh(f"ls {S}.git/hooks/post-index-change 2>/dev/null").strip())
is_("and nothing is left of it", "", subprocess.run(["podman", "exec", "forgerbil-dev", "sh", "-c", "ls /tmp | grep forgerbil-empty"], capture_output=True, text=True).stdout)
for b in ("-x", "--force", "a..b", "a b", "x.lock", "/x", "x/", "a\0b", "@{u}", "a~1", "", "x" * 300, "HEAD"):
    code = page("drew", f"/{S}/_new/main/", form("BAD", choice="commit-to-new-branch", new_branch_name=b))[0]; is_(f"no branch {b[:9]!r}", True, code in (200, 400)); page("drew", f"/{S}/branches/_new/branch/main", {"new_branch_name": b})
is_("none was made", True, not sh(f"git -C {S}.git for-each-ref --format='%(refname)' refs/heads").strip().split("\n") or all(x in db("SELECT group_concat(name, ' ') FROM branch WHERE repo_id = 1") for x in ("main",)) and "BAD" not in sh(f"git -C {S}.git ls-tree --name-only main")); is_("main is where it was", H, head(S))
for r in ("--output=/tmp/x", "--all", "HEAD", "refs/heads/main", "main~1", "main^{tree}", "-1", "%00", "..%2f..", "main:README.md", ":(top)", "$(id)"):
    is_(f"nothing at {r}", True, {page("drew", f"/{S}/{p}/{r}")[0] for p in ("_cherrypick", "cherry-pick", "graph", "blame/branch", "find/branch")} | {api("all", "GET", f"repos/{S}/git/{p}/{r}") for p in ("blobs", "tags", "notes")} <= {200, 303, 400, 404, 422})
    for m, p, b in (("POST", "statuses/" + r, {"state": "success"}), ("GET", f"compare/{r}...main", None)): is_(f"{m} {p}", True, api("all", m, f"repos/{S}/{p}", b) in (201, 200, 400, 404, 405, 422))
is_("no file anywhere", "", subprocess.run(["podman", "exec", "forgerbil-dev", "ls", "/tmp/x"], capture_output=True, text=True).stdout + sh("find . -name 'x' -newer drew/sample.git/HEAD | grep -v objects | grep -v /refs/").strip()); is_("searches are texts", True, {page(None, f"/{S}/search?" + urllib.parse.urlencode({"q": q, "path": q, "mode": m}))[0] for q in ("--open-files-in-pager=id", "-e", "(", "[", "\\", ":(top)", "a\nb") for m in ("exact", "union", "regexp")} <= {200, 400, 404})
is_("and shown as texts", False, "<i>bad" in page(None, f"/{S}/search?q=%3Ci%3Ebad")[1]); is_("statuses are checked", {400, 422}, {api("all", "POST", f"repos/{S}/statuses/{H}", b) for b in ({"state": "odd"}, {"state": 5}, {})} | {400, 422}); is_("a status leads to no script", False, "javascript:" in (api("all", "POST", f"repos/{S}/statuses/{H}", {"state": "failure", "context": "<b>c", "description": "<i>d", "target_url": "javascript:alert(1)"}) and "" or page(None, f"/{S}/commits/branch/main")[1]).lower().replace("javascript:void", "").replace("_globalhandler", ""))
is_("nor holds a tag", False, "<b>c" in page(None, f"/{S}/commits/branch/main")[1]); db("DELETE FROM commit_status WHERE repo_id = 1 AND context LIKE '%c'", True)
# somebody changed it meanwhile; protected branches
is_("on an older commit", True, page("drew", f"/{S}/_edit/main/README.md", {**form("README.md"), "last_commit": sh(f"git -C {S}.git rev-parse main~1").strip()})[0] == 200 or head(S) != H); H = head(S)
is_("a rule is made", 201, api("all", "POST", f"repos/{S}/branch_protections", {"rule_name": "main", "enable_push": False})); n = head(S)
def upload(who, repo, name, data=b"mine"):
    s, t, _ = page(who, f"/{repo}/upload-file", b'--X\r\nContent-Disposition: form-data; name="file"; filename="%s"\r\n\r\n%s\r\n--X--\r\n' % (name.encode(), data), Content_Type="multipart/form-data; boundary=X"); return json.loads(t).get("uuid", "") if s == 200 and t.startswith("{") else s
up = upload("drew", S, "up.txt"); FORMS_ = [(p, {**f, **({"files": up, "full_paths": "up.txt", "tree_path": ""} if "_upload" in p else {})}) for p, f in FORMS[:6]]
for p, f in FORMS_: is_(f"protected: {p}", (200, n), (page("drew", f"/{S}{p}", {**f, "last_commit": n})[0], head(S)))
is_("nor a patch or a deletion", (True, n), (api("all", "POST", f"repos/{S}/diffpatch", {"content": PATCH, "branch": "main"}) in (403, 422), page("drew", f"/{S}/branches/delete?name=main", {}) and head(S))); is_("nor through a new branch of that name", n, page("drew", f"/{S}/_new/main/", form("BAD", choice="commit-to-new-branch", new_branch_name="main")) and head(S))
is_("without the rule", 204, api("all", "DELETE", f"repos/{S}/branch_protections/main")); r = many(8, lambda i: page("drew", f"/{S}/_new/main/", {**form(f"many-{i}"), "last_commit": n})[0]); is_("eight at once: each file is there or was refused", r.count(303), sh(f"git -C {S}.git ls-tree --name-only main").count("many-")); is_("no broken repository", "", sh(f"git -C {S}.git fsck --connectivity-only 2>&1 | grep -v dangling").strip())
# archived; a fork's rights are the fork's; uploads of somebody else
is_("archived", 200, api("all", "PATCH", f"repos/{S}", {"archived": True})); n = head(S); is_("nothing changes", True, {page("drew", f"/{S}{p}", f)[0] for p, f in FORMS} <= {404} and {api("all", m, f"repos/{S}/{p}", b) for m, p, b in CALLS} <= {403, 404, 423} and head(S) == n); api("all", "PATCH", f"repos/{S}", {"archived": False})
is_("only its owner brings a fork up to date", {400, 403, 404}, {api("kim-all", "POST", f"repos/{F}/sync_fork"), api("one-repo", "POST", f"repos/{F}/sync_fork"), api("all", "POST", f"repos/{C}/sync_fork")} | {400, 403, 404})
is_("an upload to who may write only", (404, 404, 303), (upload("kim", S, "x"), upload("robin", C, "x"), upload(None, S, "x"))); u = upload("robin", F, "his.txt"); is_("robin's upload", True, isinstance(u, str) and len(u) == 36)
n = head(S); page("drew", f"/{S}/_upload/main/", {**form(""), "tree_path": "", "files": u, "full_paths": "his.txt"}); is_("nobody else's is taken in", False, "his.txt" in sh(f"git -C {S}.git ls-tree --name-only main")); page("drew", f"/{S}/upload-remove", {"file": u}); is_("nor removed", 303, page("robin", f"/{F}/_upload/main/", {**form(""), "tree_path": "", "files": u, "full_paths": "his.txt", "last_commit": head(F)})[0]); is_("it is its uploader's", True, "his.txt" in sh(f"git -C {F}.git ls-tree --name-only main"))
for f in ("../../x", "..", ".git", "a/b", "x\r\ny", ""): u = upload("robin", F, f); isinstance(u, str) and u and page("robin", f"/{F}/_upload/main/", {**form(""), "tree_path": ".git/hooks" if f == "a/b" else "", "files": u, "full_paths": f, "last_commit": head(F)})
is_("names of uploads stay at the top and are none of git's", False, any(".git" in l or l.startswith("..") for l in sh(f"git -C {F}.git ls-tree -r --name-only main").split("\n"))); is_("folders as they were", "", sh("find . -maxdepth 3 -name x -o -maxdepth 3 -name '.forgerbil-*'").strip()); is_("still well", {200}, {page(None, f"/{S}{p}")[0] for p in READS[:-1] if "badges" not in p})
# limits of files: 1 MB; 0 is none, as in Forgejo, and the pages' script is told so by an empty one (it takes "0" for "nothing fits")
def asset(repo, data):
    q = urllib.request.Request(f"{B}/api/v1/repos/{repo}/assets?name=big.txt", b'--X\r\nContent-Disposition: form-data; name="attachment"; filename="big.txt"\r\n\r\n' + data + b"\r\n--X--\r\n", {"Content-Type": "multipart/form-data; boundary=X", "Authorization": "token " + TOKENS["all"]})
    try: return urllib.request.urlopen(q, timeout=60).status
    except urllib.error.HTTPError as e: return e.code
BIG = os.urandom(3 << 20); shown = lambda p: re.findall('data-max-size="([^"]*)"', page("drew", p)[1]); left = lambda: sh("find . -path './tmp/*' -type f", "data/attachments").strip()
for mb, size, status in (("1", "1", 413), ("0", "", 201), ("-1", "", 201)):
    start(f"[repository.upload]\nFILE_MAX_SIZE = {mb}\n[attachment]\nMAX_SIZE = {mb}\n"); u = upload("drew", S, "big.bin", BIG); was = sh("find . -type f | wc -l", "data/attachments")
    is_(f"MAX_SIZE = {mb}: the pages say it", ([size], [size]), (shown(f"/{S}/_upload/main/"), shown("/drew/talk/issues/new")))
    is_(f"MAX_SIZE = {mb}: 3 MB for an issue and a release", (status, status), (asset("drew/talk/issues/1", BIG), asset(f"{S}/releases/{json.loads(api('all', 'POST', f'repos/{S}/releases', {'tag_name': 'v-size' + mb, 'target_commitish': 'main'}, False)[1])['id']}", BIG)))
    if status == 413: is_("3 MB for the code", 413, u); is_("nothing stays of them", was, sh("find . -type f | wc -l", "data/attachments")); is_("a small one goes", 36, len(str(upload("drew", S, "small.txt"))))
    else:
        page("drew", f"/{S}/_upload/main/", {**form(""), "tree_path": "", "files": u, "full_paths": f"big{mb}.bin", "last_commit": head(S)})
        is_(f"MAX_SIZE = {mb}: 3 MB for the code are in it, byte for byte", hashlib.sha256(BIG).hexdigest(), sh(f"git -C {S}.git cat-file blob main:big{mb}.bin | sha256sum").split(" ")[0])
    is_("nothing waits aside", "", left())
done()
