#!/usr/bin/env python3
"""release-writes.py [-v]: writes.py for the pages of releases and tags: the forms, their files, uploads, deleting, archives and their counts.
After tools/ref-copy.sh and a fresh port, with drew/shelf in the data (test/data/make-releases.py)."""
import hashlib, importlib.util, io, os, re, sys, tarfile, time, urllib.error, urllib.parse, urllib.request, zipfile
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
p = load("pull-writes"); w = p.w; D, R, N = w.D, w.R, w.N; pause = p.pause
S = "/drew/shelf"; kept = {}; openers = {}; label = w.LABEL
plain = lambda text: re.sub(r"[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}", "UUID", text)
w.LABEL = lambda folder, text: plain(label(folder, text))
def rest(base): time.sleep(1.1); return (0, None, None, "")   # lists go by the second
def who_asks(base, who): return openers.get((base, who)) or openers.setdefault((base, who), w.signed(base, who) if who else urllib.request.build_opener(w.Stay()))
def ask(base, sql):
    return p.subprocess.run(["podman", "unshare", "sqlite3", "-readonly", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout.strip()
def filled(base, s): return re.sub(r"\{(\w+)\}", lambda m: str(kept.get((base, m[1]), "nothing")), s) if isinstance(s, str) else s
def release_id(tag): return lambda base: ask(base, f"SELECT max(id) FROM release WHERE tag_name = '{tag}'") or "0"
def words(body):                             # of a page: what it says went wrong, and what the form holds
    body = body.replace("form.TagName", "Tag name").replace("form.Title", "Release title")   # Forgejo has no words for these two
    l = re.findall(r'(?s)<div[^>]*flash-message[^>]*>.*?</div>', body) + re.findall(r'<input[^>]*name="(?:tag_name|title|tag_target)"[^>]*>', body)
    return "(a page) " + " | ".join(re.sub(r"\s+", " ", re.sub(r"<(?!input)[^>]*>", "", x)).strip() for x in l)
def tell(r, body):               # a note: "flash=success%3D…", escaped twice by Forgejo, once here
    t = w.norm(body); note = "; ".join(urllib.parse.unquote_plus(urllib.parse.unquote(c.split(";")[0]) if "%3D" in c.split(";")[0][:20] else c.split(";")[0]) for c in r.headers.get_all("Set-Cookie") or [] if c.startswith("flash="))
    if r.status >= 300: return r.status, None, r.headers.get("Location"), " " + note if len(note) > 6 else ""   # their words are their own
    return r.status, (r.headers.get("Content-Type") or "").split(";")[0], r.headers.get("Location"), (words(t) if "<!DOCTYPE" in t else plain(t.strip())) + (" " + note if len(note) > 6 else "")
def sent(who, path, fields=(), meant=None):  # a form; {name} in it is what an upload was called
    fields = list(fields.items()) if isinstance(fields, dict) else list(fields)
    def step(base):
        data = urllib.parse.urlencode([(filled(base, k), v(base) if callable(v) else filled(base, v)) for k, v in fields]).encode(); q = urllib.request.Request(base + path, data, {"Origin": base, "Content-Type": "application/x-www-form-urlencoded"})
        try: r = who_asks(base, who).open(q, timeout=60)
        except urllib.error.HTTPError as e: r = e
        said = tell(r, r.read()); return (0, None, None, "as meant" if said[0] == meant[base == w.OURS] else f"not as meant {said}") if meant else said
    step.__doc__ = f"{who} sends {path} {str([(k, v if isinstance(v, str) else '…') for k, v in fields])[:150]}"; return step
def upload(who, name, data, keep=None, field="file", meant=None, path=S + "/releases/attachments"):
    def step(base):
        body = b'--XyZ\r\nContent-Disposition: form-data; name="%s"; filename="%s"\r\nContent-Type: text/plain\r\n\r\n%s\r\n--XyZ--\r\n' % (field.encode(), name.encode(), data)
        try: r = who_asks(base, who).open(urllib.request.Request(base + path, body, {"Origin": base, "Content-Type": "multipart/form-data; boundary=XyZ"}), timeout=60)
        except urllib.error.HTTPError as e: r = e
        t = r.read()
        if r.status == 200 and keep: kept[base, keep] = w.json.loads(t)["uuid"]
        if meant: return (0, None, None, "as meant" if r.status == meant[base == w.OURS] else f"not as meant {r.status} {t[:200]}")
        return tell(r, t)
    step.__doc__ = f"{who} uploads {name} {len(data)}"; return step
def inside(name, b):                         # a tar's bytes depend on who packs it, what is in it doesn't
    if name.endswith(".tar.gz"): return sorted((i.name, i.mode, i.size, i.mtime, hashlib.sha1(t.extractfile(i).read()).hexdigest() if i.isfile() else "") for t in [tarfile.open(fileobj=io.BytesIO(b))] for i in t.getmembers())
    return hashlib.sha1(b).hexdigest()
def get(who, path, method="GET", length=True):
    def step(base):
        try: r = who_asks(base, who).open(urllib.request.Request(base + filled(base, path), method=method, data=b"" if method == "POST" else None, headers={"Origin": base}), timeout=60)
        except urllib.error.HTTPError as e: r = e
        b = r.read(); s = tell(r, b)
        if r.status == 200 and "/archive/" in path and method == "GET": s = (*s[:3], str(inside(path, b)) + str(r.headers.get("Content-Disposition")))
        elif s[3].startswith("(a page)") or s[0] >= 400: s = (s[0], None, s[2], "")
        return s
    step.__doc__ = f"{who} {method} {path}"; return step
def files_kept(base):                        # what is on the disk is what the database knows
    known = set(ask(base, "SELECT uuid FROM attachment WHERE external_url = ''").split()); l = p.subprocess.run(["podman", "unshare", "find", f"{w.SCRATCH}/{w.FOLDER[base]}/data/attachments", "-type", "f", "-printf", "%f\n"], capture_output=True, text=True).stdout.split()
    return (0, None, None, f"{len(known)} files, {len(set(l) ^ known)} astray")
NEW = S + "/releases/new"; good = {"tag_target": "main", "title": "T", "content": "C"}
def new(tag, who=D, **k): m = k.pop("meant", None); return sent(who, NEW, {"tag_name": tag, **good, **k}, m)
def edit(tag, who=D, more=(), **k): m = k.pop("meant", None); return sent(who, S + "/releases/edit/" + tag, list({"title": "T", "content": "C", **k}.items()) + list(more), m)
STEPS = [
  # what is wrong with a form
  new(""), new("a b"), new("x" * 256), new("a..b"), new("w1", title=""), new("w1", title="t" * 256), new("w1", tag_target="0" * 40), new("v1.0"), new("V1.0", content="other case"),
  sent(D, NEW, {"tag_name": "w1"}, meant=(200, 200)), new("-x"),
  # new ones
  new("n1", title="  Spaces  ", content="Notes, *with* #1 and @robin"), rest, new("n2", draft="Save draft", tag_target="side"), rest, new("n3/deep", prerelease="on", hide_archive_links="on"), rest, new("n4", add_tag_msg="on", title="Words", content="for the\n\ntag"), rest,
  new("only-a-tag", title="Now a release", content="x"), rest, new("with-words", title="Of a tag with words", add_tag_msg="on"), rest, new("n2"), rest,
  # a tag alone
  new("t1", tag_only="Create tag", title=""), new("t2", tag_only="1", add_tag_msg="on", title="A title", content="of it"), new("t3", tag_only="1", tag_target="nowhere", meant=(500, 200)), new("t 4", tag_only="1"), new("<i>t5&amp;", tag_only="1"), new("<i>n5&amp;", title="<b>x</b> & \"y\""),
  # files
  upload(D, "one.txt", b"one", "one"), upload(D, "Größe & \xe4.txt", b"two" * 1000, "two"), upload(D, "three.txt", b"3", "three"), upload(D, "no.txt", b"no", "no"), upload(R, "his.txt", b"x"), upload(N, "x.txt", b"x"), upload(D, "x.txt", b"x", field="other", meant=(500, 400)),
  sent(D, S + "/releases/attachments/remove", {"file": "{no}"}), sent(D, S + "/releases/attachments/remove", {"file": "{no}"}), sent(R, S + "/releases/attachments/remove", {"file": "{three}"}), sent(D, S + "/releases/attachments/remove", {"file": "x"}),
  sent(D, NEW, [("tag_name", "f1"), *good.items(), ("files", "{one}"), ("files", "{two}"), ("attachment-new-name-0", "Outside"), ("attachment-new-exturl-0", "https://example.test/x?a=1&b=2")]), rest,
  get(N, S + "/releases/download/f1/one.txt"), get(N, "/attachments/{one}"), get(N, S + "/releases/attachments/{one}"), get(D, "/attachments/{three}"), get(N, "/attachments/{three}"),
  edit("f1", title="F one", more=[("attachment-del-{one}", "true"), ("attachment-del-{two}", "false"), ("attachment-edit-name-{two}", "renamed.txt"), ("files", "{three}")]), get(N, "/attachments/{one}"), get(N, S + "/releases/download/f1/renamed.txt"), get(N, S + "/releases/download/f1/one.txt"),
  edit("f1", more=[("attachment-new-name-7", "More"), ("attachment-new-exturl-7", "http://example.test/more")]), edit("f1", more=[("attachment-new-name-7", "Bad"), ("attachment-new-exturl-7", "ftp://example.test/<b>more</b>&amp;")]), get(N, S + "/releases/download/f1/More"), files_kept,
  # changing
  edit("n1", title="", meant=(200, 200)), edit("n1", title="t" * 256, meant=(200, 200)), edit("n1", title="Better", content="And *longer*", prerelease="on"), edit("n1", title="Better", content="And *longer*", hide_archive_links="on"), edit("n2", title="Published"), edit("n3/deep", draft="1"), edit("t1"), edit("nothing"), edit("n1", who=R), edit("n1", who=N),
  get(R, S + "/releases/tag/n3/deep"), edit("v2.0", title="No draft any more"), rest, get(N, S + "/releases/latest"), get(D, S + "/tags/list"),
  # archives
  *[get(N, f"{S}/archive/{n}{e}") for n in ("v1.0", "main", "side/v1", "side") for e in (".zip", ".tar.gz")], get(N, S + "/archive/v1.0.zip"), get(N, S + "/archive/v1.0.bundle", length=False), get(N, S + "/archive/nothing.zip"), get(N, S + "/archive/v1.0.rar"), get(N, "/drew/secret/archive/main.zip"),
  get(N, S + "/archive/v1.0.zip", "HEAD"), get(N, S + "/releases/download/v1.0/setup.exe", "HEAD"), get(N, S + "/releases/download/v1.0/setup.exe"), get(N, S + "/releases/tag/v1.0", "HEAD"),
  *[get(N, f"/api/v1/repos/drew/shelf/archive/{n}") for n in ("v1.0.zip", "side/v1.tar.gz", "main.bundle", "nothing.zip", "v1.0.rar")], get(R, "/api/v1/repos/drew/secret/archive/main.zip"),
  # deleting
  sent(R, S + "/releases/delete", {"id": release_id("n1")}), sent(N, S + "/releases/delete", {"id": release_id("n1")}), sent(D, S + "/releases/delete", {"id": release_id("n1")}), sent(D, S + "/releases/delete", {"id": release_id("f1")}), sent(D, S + "/releases/delete", {"id": "99999"}), sent(D, S + "/releases/delete", {"id": "x"}),
  sent(D, S + "/tags/delete", {"id": release_id("n1")}), sent(R, S + "/tags/delete", {"id": release_id("t1")}), sent(D, S + "/tags/delete", {"id": release_id("t1")}), sent(D, S + "/tags/delete", {"id": release_id("v1.0")}), sent(D, "/drew/talk/tags/delete", {"id": release_id("t2")}), pause(1), files_kept, get(N, "/attachments/{two}"),
  p.even,
]
PAGES = [S, S + "/releases", S + "/releases?page=2", S + "/tags", S + "/releases/tag/n4", S + "/releases/tag/f1", S + "/releases/tag/with-words", S + "/releases/tag/v2.0", S + "/releases/edit/n2", S + "/releases/edit/n3/deep", S + "/releases/new", S + "/releases/new?tag=t2", "/"]
if __name__ == "__main__": sys.exit(w.main(STEPS, p.TABLES + ["attachment", "repo_archive_download_count"], PAGES, p.before))
