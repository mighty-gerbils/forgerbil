#!/usr/bin/env python3
"""file-writes.py [-v]: writes.py for files of issues, pull requests, comments and reviews: uploads, forms, editing, deleting, the API, and what lies
on the disk. After tools/ref-copy.sh and a fresh port."""
import importlib.util, json, os, re, sys, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
r = load("release-writes"); a = load("api-writes"); a.w = r.w; w, p, kept, get, rest = r.w, r.p, r.kept, r.get, r.rest; a.kept = kept; D, R, N = r.D, r.R, r.N; I = "/drew/talk/issues"; A = "repos/drew/talk/issues"
a.TOKENS.update(drew=a.TOKENS["all"], robin=a.TOKENS["robin-all"], kim=a.TOKENS["kim-all"])
fill = lambda base, s: r.filled(base, s)
def sent(who, path, fields=(), keep=None, meant=None):   # keep: the number of the issue it leads to, or of the comment
    fields = list(fields.items()) if isinstance(fields, dict) else list(fields)
    def step(base):
        q = urllib.request.Request(base + fill(base, path), urllib.parse.urlencode([(k, fill(base, v)) for k, v in fields]).encode(), {"Origin": base, "Content-Type": "application/x-www-form-urlencoded"})
        try: x = r.who_asks(base, who).open(q, timeout=60)
        except urllib.error.HTTPError as e: x = e
        t = x.read(); said = r.tell(x, t); m = re.search(r"(\d+)\"?\}?\s*$", t.decode("utf8", "replace")) or re.search(r'issuecomment-(\d+)', t.decode("utf8", "replace"))
        if keep and m: kept[base, keep] = m[1]
        return (0, None, None, "as meant" if said[0] == meant[base == w.OURS] else f"not as meant {said}") if meant else said
    step.__doc__ = f"{who} sends {path} {str(fields)[:150]}"; return step
def upload(who, name, data, keep=None, field="file", meant=None, kind="issues"): return r.upload(who, name, data, keep, field, meant, f"/drew/talk/{kind}/attachments")
def attach(who, path, name, data, keep=None, meant=None, field="attachment"):   # by the API
    def step(base):
        body = b'--XyZ\r\nContent-Disposition: form-data; name="%s"; filename="%s"\r\nContent-Type: text/plain\r\n\r\n%s\r\n--XyZ--\r\n' % (field.encode(), name.encode(), data)
        try: x = urllib.request.urlopen(urllib.request.Request(f"{base}/api/v1/{fill(base, path)}", body, {"Content-Type": "multipart/form-data; boundary=XyZ", **({"Authorization": "token " + a.TOKENS[who]} if who else {})}), timeout=60)
        except urllib.error.HTTPError as e: x = e
        t = x.read().decode("utf8", "replace")
        if x.status < 300 and keep: v = json.loads(t); kept[base, keep] = v["id"]; kept[base, keep + "_uuid"] = v["uuid"]
        if meant: return (0, None, None, "as meant" if x.status == meant[base == w.OURS] else f"not as meant {x.status} {t[:200]}")
        return (x.status, None, None, a.flat(a.tidy(json.loads(t))) if x.status < 300 else "")
    step.__doc__ = f"{who} attaches {name} {path}"; return step
ask = a.ask; PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 40
rv = lambda n, more, who=D, sub="submit": sent(who, f"/drew/talk/pulls/{n}/files/reviews/{sub}", more)
STEPS = [
  # uploads: what may be one
  upload(D, "a.png", PNG, "a"), upload(D, "Größe & \xe4.txt", b"two" * 1000, "b"), upload(D, "c.pdf", b"%PDF-1", "c", kind="pulls"), upload(D, "gone.log", b"x", "gone"), upload(D, "x.exe", b"MZ"), upload(D, "x.png.exe", PNG), upload(D, "none", b"x"), upload(D, "UP.TXT", b"x", "up"), upload(N, "x.txt", b"x"), upload(R, "his.txt", b"his", "his"),
  upload(D, "x.txt", b"x", field="other", meant=(500, 400)), *[upload(D, f"{n}.txt", n.encode(), n) for n in ("d", "e", "f", "g", "h", "i", "j", "k", "l")],
  sent(D, I + "/attachments/remove", {"file": "{gone}"}), sent(D, I + "/attachments/remove", {"file": "{gone}"}), sent(R, I + "/attachments/remove", {"file": "{a}"}), sent(N, I + "/attachments/remove", {"file": "{a}"}), sent(D, "/drew/talk/pulls/attachments/remove", {"file": "{up}"}), get(D, "/attachments/{a}"), get(R, "/attachments/{a}"),
  # a new issue, a comment, one of files only
  sent(D, I + "/new", [("title", "With files"), ("content", "See ![a](/attachments/{a})"), ("files", "{a}"), ("files", "{b}")], "n"), rest, get(N, "/attachments/{a}"), get(N, I + "/{n}/attachments"), get(N, I + "/{n}/attachments/{b}"), get(D, I + "/99999/attachments"),
  sent(D, I + "/{n}/comments", [("content", "Said"), ("files", "{c}"), ("files", "{d}")], "m"), rest, sent(D, I + "/{n}/comments", [("content", ""), ("files", "{e}")], "only"), rest, sent(R, I + "/{n}/comments", [("content", "His"), ("files", "{his}")], "hm"), rest, sent(D, I + "/{n}/comments", [("content", ""), ("status", "close")]), rest,
  get(N, "/drew/talk/comments/{m}/attachments"), get(N, "/drew/talk/comments/{only}/attachments"), get(N, "/drew/talk/comments/99999/attachments"), get(N, "/drew/diffs/comments/{m}/attachments"),
  # changing: with the files that are to stay
  sent(D, I + "/{n}/content", [("content", "New words"), ("content_version", "0"), ("files[]", "{b}"), ("files[]", "{f}")]), sent(D, I + "/{n}/content", {"content": "A box", "content_version": "1", "ignore_attachments": "true"}), sent(D, I + "/{n}/content", [("content", "late"), ("content_version", "0"), ("files[]", "{b}")]),
  sent(D, "/drew/talk/comments/{m}", [("content", "Said again"), ("content_version", "0"), ("files[]", "{d}"), ("files[]", "{g}")]), sent(D, "/drew/talk/comments/{only}", {"content": "words now", "content_version": "0"}), sent(R, "/drew/talk/comments/{m}", {"content": "x", "content_version": "1"}), get(D, "/attachments/{a}"), get(D, "/attachments/{c}"), rest,
  # a review, a remark on a line, a pull request
  rv(30, [("content", "All of it"), ("type", "comment"), ("commit_id", ""), ("files", "{h}")]), rest, rv(30, [("content", ""), ("type", "comment"), ("commit_id", ""), ("files", "{i}")]), get(D, "/drew/talk/pulls/30"),
  sent(D, "/drew/talk/compare/clean...given-up", [("title", "Files too"), ("content", "x"), ("files", "{j}")], meant=None), rest,
  # by the API
  attach(D, A + "/{n}/assets", "api.txt", b"by api", "x1"), attach(D, A + "/{n}/assets?name=other.md", "api.txt", b"by api", "x2"), attach(D, A + "/{n}/assets?name=other.exe", "api.txt", b"by api"), attach(D, A + "/{n}/assets", "x.exe", b"MZ"), attach(R, A + "/{n}/assets", "api.txt", b"by api"), attach(None, A + "/{n}/assets", "api.txt", b"by api"), attach(D, A + "/{n}/assets", "api.txt", b"x", field="other", meant=(500, 400)), attach(D, A + "/99999/assets", "api.txt", b"x"),
  ask(N, "GET", A + "/{n}/assets"), ask(N, "GET", A + "/{n}/assets/{x1}"), ask(N, "GET", A + "/1/assets/{x1}"), ask(N, "GET", A + "/{n}/assets/99999"), ask(N, "GET", A + "/{n}"), ask(D, "PATCH", A + "/{n}/assets/{x1}", {"name": "named.txt"}), ask(D, "PATCH", A + "/{n}/assets/{x1}", {}), ask(R, "PATCH", A + "/{n}/assets/{x1}", {"name": "r.txt"}), ask(R, "DELETE", A + "/{n}/assets/{x1}"),
  attach(D, A + "/comments/{m}/assets", "of-it.txt", b"by api", "y1"), attach(R, A + "/comments/{hm}/assets", "of-his.txt", b"by api", "y2"), attach(D, A + "/comments/{hm}/assets", "of-his.txt", b"by api", "y3"), ask(N, "GET", A + "/comments/{m}/assets"), ask(N, "GET", A + "/comments/{m}/assets/{y1}"), ask(N, "GET", A + "/comments/{m}/assets/{x1}"), ask(N, "GET", A + "/comments/{m}"),
  ask(D, "PATCH", A + "/comments/{m}/assets/{y1}", {"name": "named.txt"}), ask(R, "DELETE", A + "/comments/{m}/assets/{y1}"), ask(D, "DELETE", A + "/comments/{m}/assets/{y1}"), ask(D, "DELETE", A + "/comments/{m}/assets/{y1}"), ask(D, "DELETE", A + "/{n}/assets/{x2}"), ask(R, "DELETE", A + "/comments/{hm}/assets/{y2}"), rest,
  get(D, I + "/{n}"), sent(D, "/drew/talk/comments/{only}/delete"), ask(D, "DELETE", A + "/comments/{m}"), get(N, "/attachments/{d}"), r.files_kept,
  # deleting with files
  sent(D, I + "/new", [("title", "To go"), ("content", "x"), ("files", "{k}")], "g1"), rest, sent(D, I + "/{g1}/delete"), sent(D, I + "/new", [("title", "To go too"), ("content", "x"), ("files", "{l}")], "g2"), rest, sent(D, I + "/{g2}/comments", [("content", "x"), ("files", "{up}")]), ask(D, "DELETE", A + "/{g2}"), get(D, "/attachments/{l}"), p.pause(1), r.files_kept, p.even,
]
PAGES = ["/drew/talk/pulls/36", "/drew/talk/issues/new", "/drew/talk/pulls/30", "/drew/talk/pulls/30/files", "/drew/talk/issues", "/"]
if __name__ == "__main__": sys.exit(w.main(STEPS, p.TABLES + ["attachment"], PAGES, p.before))
