#!/usr/bin/env python3
"""release-refusals.py: what the pages of releases, their files and archives must not do. Alone, on a fresh port (3018) with the tokens of
test/data/make-tokens.py and drew/shelf (make-releases.py): it changes the copy's database."""
import importlib.util, json, os, re, socket, sys, time, urllib.parse
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("rw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "release-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w = m.w; B = w.OURS; D, R, N, S = m.D, m.R, m.N, m.S; TOKENS = json.load(open(f"{w.SCRATCH}/tokens.json")); bad = count = 0
def is_(name, want, got):
    global bad, count; count += 1
    if want != got: bad += 1; print(f"FAILED {name}: {str(got)[:300]}, not {want}")
def db(sql, write=False): return m.p.subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[B]}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
def state(): return "\n".join(db(f"SELECT * FROM {t} ORDER BY 1, 2, 3") for t in ("release", "attachment", "action", "repo_archive_download_count", "repository")) + str(m.files_kept(B)[3]) + refs()
def refs(): return m.p.subprocess.run(["podman", "unshare", "sh", "-c", f"for r in {w.SCRATCH}/{w.FOLDER[B]}/git/repositories/drew/*.git; do git -c safe.directory='*' -C $r for-each-ref; done"], capture_output=True, text=True, check=True).stdout
def ask(who, path, form=None, method=None, headers={}, token=None, name="drew"):
    h = {**({} if form is None else {"Origin": B, "Content-Type": "application/x-www-form-urlencoded"}), **headers}
    if token: h["Authorization"] = "Basic " + __import__("base64").b64encode(f"{name}:{TOKENS.get(token, token)}".encode()).decode() if name else "token " + TOKENS[token]
    try: r = m.who_asks(B, who).open(m.urllib.request.Request(B + path, None if form is None else urllib.parse.urlencode(form).encode(), h, method=method), timeout=60)
    except m.urllib.error.HTTPError as e: r = e
    return r.status, r.read(), r.headers
status = lambda *a, **k: ask(*a, **k)[0]
def unchanged(what, was): now = state(); is_("nothing changed: " + what, True, now == was)
def upload(who, name, data, repo=S, **h):
    b = b'--XyZ\r\nContent-Disposition: form-data; name="file"; filename="%s"\r\n\r\n%s\r\n--XyZ--\r\n' % (name.encode(), data)
    try: r = m.who_asks(B, who).open(m.urllib.request.Request(B + repo + "/releases/attachments", b, {"Origin": B, "Content-Type": "multipart/form-data; boundary=XyZ", **h}), timeout=60)
    except m.urllib.error.HTTPError as e: r = e
    t = r.read(); return r.status, (json.loads(t).get("uuid") if r.status == 200 else t)
rid = lambda tag, repo="shelf": db(f"SELECT r.id FROM release r JOIN repository p ON p.id = r.repo_id WHERE p.lower_name = '{repo}' AND r.tag_name = '{tag}'")
form = {"tag_name": "z1", "tag_target": "main", "title": "T", "content": "C"}; gone = (404,)
CHANGES = [("/releases/new", form), ("/releases/edit/v1.0", form), ("/releases/delete", {"id": rid("v1.0")}), ("/tags/delete", {"id": rid("v1.0")}), ("/releases/attachments/remove", {"file": db("SELECT uuid FROM attachment LIMIT 1")})]
# who may not
was = state()
for p, f in CHANGES:
    is_("a reader: " + p, 404 if "remove" not in p else 404, status(R, S + p, f)); is_("a visitor is sent to sign in: " + p, 303, status(N, S + p, f)); is_("a link changes nothing: " + p, True, status(D, S + p + "?" + urllib.parse.urlencode(f)) in (200, 404))
    is_("another site's form: " + p, 403, status(D, S + p, f, headers={"Sec-Fetch-Site": "cross-site"})); is_("another origin's: " + p, 403, status(D, S + p, f, headers={"Origin": "http://evil.test"})); is_("a private repository isn't there: " + p, 404, status(R, "/drew/secret" + p, f))
    is_("a token is no session for a form: " + p, True, status(N, S + p, f, token="all") in (303, 401, 403, 404))
is_("a reader's upload", 404, upload(R, "x.txt", b"x")[0]); is_("a visitor's", 303, upload(N, "x.txt", b"x")[0]); is_("another site's", 403, upload(D, "x.txt", b"x", **{"Sec-Fetch-Site": "cross-site"})[0]); is_("into a private one", 404, upload(R, "x.txt", b"x", "/drew/secret")[0])
for p in ("/releases/new", "/releases/edit/v1.0"): is_("no form for a reader: " + p, 404, status(R, S + p)); is_("nor a visitor: " + p, 303, status(N, S + p))
unchanged("who may not", was)
# drafts
for who in (R, N):
    is_("a draft isn't there", 404, status(who, S + "/releases/tag/v2.0")); is_("nor its file", 404, status(who, S + "/releases/download/v2.0/draft.txt")); is_("nor by its own name", 404, status(who, "/attachments/" + db("SELECT uuid FROM attachment WHERE name = 'draft.txt'")))
    for p in ("/releases", "/releases.rss", "/releases.atom", "/tags", "/tags.rss", "/tags/list", "/releases?q=draft", "/releases?q=soon"): is_("a draft isn't told of in " + p, False, b"Still a draft" in ask(who, S + p)[1] or b">v2.0<" in ask(who, S + p)[1])
# robin writes the code of guild/closed, but has no right to its releases: a tag goes, a release with its files doesn't
def call(method, path, fields=None):
    try: return m.urllib.request.urlopen(m.urllib.request.Request(f"{B}/api/v1/{path}", None if fields is None else json.dumps(fields).encode(), {"Content-Type": "application/json", "Authorization": "token " + TOKENS["all"]}, method=method), timeout=60).status
    except m.urllib.error.HTTPError as e: return e.code
call("POST", "repos/guild/closed/contents/for-a-tag", {"content": "eA==", "message": "x"}); is_("a release of the guild's", 201, call("POST", "repos/guild/closed/releases", {"tag_name": "kept"})); is_("and a tag", 201, call("POST", "repos/guild/closed/tags", {"tag_name": "loose"}))
is_("no release goes with its tag", 404, status(R, "/guild/closed/tags/delete", {"id": rid("kept", "closed")})); is_("it is there", True, rid("kept", "closed") != ""); is_("a tag alone goes", (200, ""), (status(R, "/guild/closed/tags/delete", {"id": rid("loose", "closed")}), rid("loose", "closed")))
# odd forms
was = state()
for t in ("../x", "x.lock", "a//b", "/a", "a/", "HEAD^", "a:b", "a\nb", "@{1}", "a\x7fb", "--force", "refs/heads/../x", "\x00"): is_("no such tag: " + repr(t), 200 if t != "\x00" else 400, 200 if (s := status(D, S + "/releases/new", {**form, "tag_name": t})) == 200 else s)
for t in ("", "nowhere", "--all", "main:a.txt", "0" * 40, "v1.0:", "../../secret.git/HEAD", "main..side", "\x00"): s = status(D, S + "/releases/new", {**form, "tag_target": t}); is_("no such place: " + repr(t), True, s in (200, 400))
for a in ("javascript:alert(1)", "ftp://x.test/a", "file:///etc/passwd", "//x.test/a", "", "x", "http://", "https://x.test/a\r\nX: y", " data:text/html,x"):
    is_("no such address: " + a, 200, status(D, S + "/releases/new", {**form, "attachment-new-name-0": "x", "attachment-new-exturl-0": a})); is_("nor when changing: " + a, 200, status(D, S + "/releases/edit/v1.0", {**form, "attachment-new-name-0": "x", "attachment-new-exturl-0": a}))
for i in ("0", "-1", "x", "", "99999999999999999999", rid("v1.0") + " OR 1=1"): is_("no such release: " + i, 404, status(D, S + "/releases/delete", {"id": i})); is_("no such tag's: " + i, 404, status(D, S + "/tags/delete", {"id": i}))
is_("another repository's release", 404, status(D, "/drew/talk/releases/delete", {"id": rid("v1.0")})); is_("another repository's tag", 404, status(D, "/drew/talk/tags/delete", {"id": rid("v1.0")}))
for p in (S + "/releases?q=%00", S + "/releases/tag/%00", "/drew/%00", "/%00/x", "/drew/shelf/src/branch/%00", "/drew/talk/issues?labels=%00", "/drew/talk/issues/1?x=%00", "/?%00=1", "/drew/shelf.git/info/refs?service=git-upload-pack&x=%00", "/api/v1/repos/drew/%00", "/api/v1/users/%00"): is_("a NUL is nowhere: " + p, 404, status(D, p))
for p in ("/api/v1/user", "/drew/secret/archive/main.zip", "/drew/secret.git/info/refs?service=git-upload-pack"):
    for who in ("dr\0ew:x", "drew:\0", "\0:"): is_(f"nor who asks: {p} {who!r}", True, status(N, p, headers={"Authorization": "Basic " + __import__("base64").b64encode(who.encode()).decode()}) in (401, 404))
for b, ct in ((b'--XyZ\r\nContent-Disposition: form-data; name="file"; filename="a\x00.txt"\r\n\r\nx\r\n--XyZ--\r\n', "multipart/form-data; boundary=XyZ"), (b"", "multipart/form-data; boundary=XyZ"), (b"--XyZ", "multipart/form-data; boundary=XyZ"), (b"x", "multipart/form-data"), (b"x", "text/plain"), (b'--XyZ\r\nContent-Disposition: form-data; name="file"; filename="a.txt"\r\n\r\nhalf a fi', "multipart/form-data; boundary=XyZ"), (b'--XyZ\r\nContent-Disposition: form-data; name="file"\r\n\r\nno file\r\n--XyZ--\r\n', "multipart/form-data; boundary=XyZ")):
    try: s = m.who_asks(B, D).open(m.urllib.request.Request(B + S + "/releases/attachments", b, {"Origin": B, "Content-Type": ct})).status
    except m.urllib.error.HTTPError as e: s = e.code
    is_(f"no upload: {b[:20]} {ct}", 400, s)
unchanged("odd forms", was)
# files of others: neither taken in, nor renamed, nor removed
db("INSERT OR REPLACE INTO collaboration (repo_id, user_id, mode, created_unix, updated_unix) SELECT id, 2, 2, 1, 1 FROM repository WHERE lower_name IN ('shelf', 'talk')", True); db("INSERT OR REPLACE INTO access (user_id, repo_id, mode) SELECT 2, id, 2 FROM repository WHERE lower_name IN ('shelf', 'talk')", True)
mine, his, elsewhere = upload(D, "mine.txt", b"mine")[1], upload(R, "his.txt", b"his")[1], upload(D, "elsewhere.txt", b"e", "/drew/talk")[1]; released = db("SELECT uuid FROM attachment WHERE name = 'setup.exe'")
files = lambda: db(f"SELECT uuid, release_id, name, external_url FROM attachment WHERE uuid IN ('{mine}', '{his}', '{elsewhere}', '{released}') ORDER BY uuid"); was = files()
is_("robin may write now", 303, status(R, S + "/releases/new", {**form, "tag_name": "z2", "files": mine})); is_("but drew's upload stays drew's", was, files())
for u in (his, elsewhere, released, "x", "../../../custom/conf/app.ini", mine[:-1] + "%", "' OR 1=1 --"):
    for f in ({"files": u}, {f"attachment-del-{u}": "true"}, {f"attachment-edit-name-{u}": "taken"}, {f"attachment-edit-name-{u}": "x", f"attachment-edit-exturl-{u}": "http://evil.test/"}): is_(f"a form that names another's file: {f}", 303, status(D, S + "/releases/edit/v1.1-rc", {**form, **f}))
is_("other files stay as they are", was, files()); is_("another's upload can't be dropped", 403, status(D, S + "/releases/attachments/remove", {"file": his})); is_("nor one of another repository", 400, status(D, S + "/releases/attachments/remove", {"file": elsewhere})); is_("still there", was, files())
is_("nor what a release has, by the address for issues", 400, status(D, S + "/issues/attachments/remove", {"file": released})); is_("nor by that for releases", 400, status(D, S + "/releases/attachments/remove", {"file": released})); is_("it stays", was, files())
is_("an upload is its uploader's alone", (404, 404, 200), (status(N, "/attachments/" + mine), status(R, "/attachments/" + mine), status(D, "/attachments/" + mine)))
is_("a name with a path is only a name", "passwd", db(f"SELECT name FROM attachment WHERE uuid = '{upload(D, '../../../etc/passwd', b'x')[1]}'"))
# what is written is shown, not run
bad_text = '<script>alert(1)</script><img src=x onerror=y>'
s = status(D, S + "/releases/new", {**form, "tag_name": "<b>z3", "title": bad_text, "content": bad_text + "[x](javascript:z)", "add_tag_msg": "on", "attachment-new-name-0": bad_text, "attachment-new-exturl-0": "https://x.test/?a=1&b='onclick=y'"}); is_("a hostile release", 303, s)
for p in ("/releases", "/releases/tag/%3Cb%3Ez3", "/releases/edit/%3Cb%3Ez3", "/releases/edit/%3Cb%3Ez3?x=1", "/tags", "/releases?q=%22%3E%3Cscript%3Ealert(1)", "/releases/new?tag=%3Cb%3Ez3"): t = ask(D, S + p)[1].decode(); is_("is escaped in " + p, None, re.search(r'<script>(alert|y)|<img[^>]*onerror|href="javascript|<b>z3', t))
for p in ("/releases.rss", "/releases.atom", "/tags.rss", "/tags.atom"):
    t = ask(N, S + p)[1].decode(); is_("is escaped in " + p, None, re.search(r'<script>|onerror=y>', t)); __import__("xml.dom.minidom").dom.minidom.parseString(t)
# archives
for p in ("/archive/", "/archive/.zip", "/archive/--output=x.zip", "/archive/--remote=x.tar.gz", "/archive/main:dir.zip", "/archive/../../secret/main.zip", "/archive/main.tar", "/archive/main^{tree}.zip", "/archive/HEAD..side.zip", "/archive/%00.zip", "/archive/v2.0.zip", "/archive/:a.txt.zip"): is_("no archive: " + p, True, status(D, S + urllib.parse.quote(p, "/%")) in (400, 404))
is_("the hidden file isn't in an archive", ["shelf/", "shelf/.gitattributes", "shelf/README.md", "shelf/a.txt", "shelf/dir/", "shelf/dir/run.sh", "shelf/later.txt"], sorted(m.zipfile.ZipFile(m.io.BytesIO(ask(N, S + "/archive/main.zip")[1])).namelist()))
is_("nothing is left in /tmp", "", m.p.subprocess.run(["podman", "exec", os.environ.get("PORT_CONTAINER", "forgerbil-dev"), "sh", "-c", "ls -d /tmp/forgerbil-bundle-* 2>/dev/null"], capture_output=True, text=True).stdout)
# a private repository with something in it: the token "one-write" is for drew/secret, so shelf changes names with it
r_shelf = "(SELECT id FROM repository WHERE lower_name = 'shelf')"
PUBLIC = ["", "/src/branch/main", "/raw/branch/main/a.txt", "/media/branch/main/a.txt", "/archive/main.zip", "/archive/v1.0.tar.gz", "/archive/main.bundle", "/releases", "/releases/tag/v1.0", "/releases/latest", "/releases/download/v1.0/setup.exe", "/releases/attachments/" + released, "/tags", "/tags/list", "/releases.rss", "/releases.atom", "/tags.rss", "/tags.atom", "/commits/branch/main", "/issues", "/pulls", "/labels", "/milestones"]
for p in PUBLIC: is_("a public repository's " + p, True, status(N, S + p) in (200, 303))
db(f"DELETE FROM access WHERE repo_id = {r_shelf}", True); db(f"DELETE FROM collaboration WHERE repo_id = {r_shelf}", True); db(f"UPDATE repository SET is_private = 1 WHERE id = {r_shelf}", True)
for p in PUBLIC: is_("now private, its owner's", True, status(D, S + p) in (200, 303)); [is_(f"now private, {who}: {p}", 404, status(who, S + p)) for who in (R, N)]
for who in (R, N): is_("a private file by its own name", 404, status(who, "/attachments/" + released)); is_("asking whether an archive is ready", 404, status(who, S + "/archive/main.zip", {}))
FILES = ("/archive/main.zip", "/raw/branch/main/a.txt", "/media/branch/main/a.txt", "/releases/download/v1.0/setup.exe")
for p in FILES:
    for tok, want in (("read-repo", 200), ("write-repo", 200), ("all", 200), ("one-write", 404), ("one-repo", 404), ("read-issue", 403), ("read-user", 403), ("public", 404)): is_(f"token {tok} for {p}", want, status(N, S + p, token=tok)); is_(f"token {tok} in a header for {p}", want, status(N, S + p, token=tok, name=None))
    is_("robin's token for " + p, 404, status(N, S + p, token="robin-all", name="robin")); is_("an unknown one for " + p, 401, status(N, S + p, token="0" * 40)); is_("a wrong password for " + p, 401, status(N, S + p, headers={"Authorization": "Basic ZHJldzp3cm9uZw=="}))
for p in PUBLIC:
    if p not in FILES and "archive" not in p and "attachments" not in p: is_("a token opens no page: " + p, 404, status(N, S + p, token="all")); is_("nor in the address: " + p, 404, status(N, S + p + "?token=" + TOKENS["all"]))
db(f"UPDATE repository SET is_private = 0 WHERE id = {r_shelf}", True)
# archives cut short are seen to be: an object is missing
was = db("SELECT count(*) FROM release"); path = f"{w.SCRATCH}/{w.FOLDER[B]}/git/repositories/drew/shelf.git"
oid = m.p.subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", path, "rev-parse", "main:dir/run.sh"], capture_output=True, text=True, check=True).stdout.strip(); loose = f"{path}/objects/{oid[:2]}/{oid[2:]}"
if m.p.subprocess.run(["podman", "unshare", "test", "-f", loose]).returncode == 0:
    m.p.subprocess.run(["podman", "unshare", "mv", loose, loose + ".away"], check=True)
    for e in (".zip", ".tar.gz", ".bundle"):
        try: r = ask(N, S + "/archive/main" + e); got = f"a whole answer {r[0]}"
        except Exception as x: got = "broken off"
        is_("an archive that fails half way" + e, True, got == "broken off" or got.endswith(("500", "404")))
    m.p.subprocess.run(["podman", "unshare", "mv", loose + ".away", loose], check=True)
else: is_("the object is a file of its own", True, False)
is_("and works again after", 200, status(N, S + "/archive/main.zip"))
# guarded, then archived
db(f"INSERT INTO protected_tag (repo_id, name_pattern) VALUES ({r_shelf}, '*')", True); was = state()
is_("no new release where tags are protected", 200, status(D, S + "/releases/new", form)); is_("nor a tag", 303, status(D, S + "/releases/new", {**form, "tag_only": "1"})); is_("nor deleting one", 200, status(D, S + "/tags/delete", {"id": rid("v1.0")})); unchanged("protected tags", was)
db("DELETE FROM protected_tag", True); db(f"UPDATE repository SET is_archived = 1 WHERE id = {r_shelf}", True); was = state()
for p, f in CHANGES: is_("archived: " + p, 404, status(D, S + p, f))
is_("archived: upload", 404, upload(D, "x.txt", b"x")[0]); is_("but it can be read", (200, 200), (status(N, S + "/releases"), status(N, S + "/tags"))); unchanged("an archived repository", was)
print(f"{count} tried, {bad} failed"); sys.exit(bad > 0)
