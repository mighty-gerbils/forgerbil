#!/usr/bin/env python3
"""writes.py [-v]: does the same things to a copy of the reference (3019, tools/ref-copy.sh) and to the port (3018), both fresh, and compares
the answers, then the rows of the databases, then the pages. -v shows every answer. HOOKS=1: compares what webhooks are told besides (hooked.py)."""
from collections import Counter
import datetime, difflib, importlib.util, json, os, re, sqlite3, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
s = importlib.util.spec_from_file_location("compare", os.path.join(os.path.dirname(os.path.abspath(__file__)), "compare.py")); compare = importlib.util.module_from_spec(s); s.loader.exec_module(compare)
REF, OURS = "http://localhost:3019", "http://localhost:3018"
SCRATCH = os.path.expanduser("~/.cache/forgerbil-scratch"); T = "/drew/talk"; PASS = "reference-Pass1"
class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a): return None
def signed(base, user):
    o = compare.opener(base, (user, PASS)); jar = next(h for h in o.handlers if isinstance(h, urllib.request.HTTPCookieProcessor))
    o = urllib.request.build_opener(jar, Stay())
    if LANGS: send(o, base, "POST", "/user/settings/appearance/language", {"language": LANGS.get(user, "pt-BR")}, "form")
    return o
# LANGS=1: everybody reads another language, and what the pages say of each change is compared too
LANGS = {"drew": "de-DE", "robin": "ru-RU", "kim": "fr-FR", None: "zh-CN"} if os.environ.get("LANGS") else {}
def visitor(): o = urllib.request.build_opener(Stay()); o.addheaders += [("Accept-Language", LANGS[None])] if LANGS else []; return o
def told(r, body):
    l = [urllib.parse.unquote_plus(urllib.parse.unquote_plus(c.split(";")[0].split("=", 1)[1])) for c in r.headers.get_all("Set-Cookie") or [] if "flash" in c.split("=")[0]] + re.findall(r'<div id="flash-message" class="ui[^>]*>(.*?)</div>', body.decode("utf8", "replace"), re.S)
    return "\n".join(re.sub(r"\s+", " ", x).strip() for x in l)
def send(o, base, method, path, fields, kind):
    h = {"Origin": base, "Accept": "*/*"}
    if fields is None: data = b"" if method == "POST" else None
    elif kind == "json": data = json.dumps(fields).encode(); h["Content-Type"] = "application/json"
    elif kind == "form": data = urllib.parse.urlencode(fields, doseq=True).encode(); h["Content-Type"] = "application/x-www-form-urlencoded"
    else:
        b = "----formboundary7MA4YWxk"; h["Content-Type"] = "multipart/form-data; boundary=" + b
        data = "".join(f'--{b}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n' for k, v in fields.items()).encode() + f"--{b}--\r\n".encode()
    try: r = o.open(urllib.request.Request(base + path, data=data, method=method, headers=h), timeout=30)
    except urllib.error.HTTPError as e: r = e
    body = r.read(); r.told = told(r, body) if LANGS else ""; send.told[base] = r.told
    return r.status, r.headers.get("Content-Type"), r.headers.get("Location"), body
send.told = {}
D, R, N = "drew", "robin", None
def post(who, path, fields=None, kind="parts", method="POST"): return who, method, path, fields, kind
I = lambda n, a: f"{T}/issues/{n}/{a}"
STEPS = [
  post(D, T + "/issues/new", {"title": "A *new* `issue` #2", "content": "See #1, @robin and drew/sample#1.\n\n- [ ] do it", "label_ids": "1,3", "assignee_ids": "1,2", "milestone_id": "1"}),
  post(R, T + "/issues/new", {"title": "  Robin's  ", "content": ""}), post(D, T + "/issues/new", {"title": "   ", "content": "x"}), post(D, T + "/issues/new", {"title": "x" * 256}),
  post(N, T + "/issues/new", {"title": "nobody"}), post(D, T + "/issues/new", {"title": "Sent plainly", "content": "Fixes #1"}, "form"),
  post(R, I(2, "comments"), {"content": "A remark, @drew: `code` <script>x</script> #1"}), post(D, I(2, "comments"), {"content": "And closed.", "status": "close"}), post(D, I(2, "comments"), {"content": "", "status": "reopen"}),
  post(D, I(2, "comments"), {"content": ""}), post(R, I(4, "comments"), {"content": "locked, but I may write"}), post(N, I(2, "comments"), {"content": "nobody"}), post(D, I(999, "comments"), {"content": "nowhere"}),
  post(D, I(2, "comments"), {"content": "", "status": "close"}), post(D, I(2, "comments"), {"content": "", "status": "close"}), post(R, I(2, "comments"), {"content": "again", "status": "reopen"}),
  post(D, I(1, "comments"), {"content": "", "status": "close"}), # depends on 4
  post(D, I(2, "title"), {"title": " A better title "}), post(D, I(2, "title"), {"title": " "}), post(D, I(2, "title"), {"title": "y" * 256}), post(D, I(2, "title"), {"title": "A better title"}),
  post(D, I(2, "content"), {"content": "New **text** with #3", "content_version": "0"}), post(D, I(2, "content"), {"content": "Too late", "content_version": "0"}), post(D, I(2, "content"), {"content": "Third", "content_version": "1"}),
  post(D, I(2, "deadline"), {"due_date": "2027-05-06T00:00:00.000Z"}, "json"), post(D, I(2, "deadline"), {"due_date": "2027-05-07T00:00:00.000Z"}, "json"), post(D, I(2, "deadline"), {"due_date": None}, "json"),
  post(R, I(5, "watch"), {"watch": "true"}), post(R, I(5, "watch"), {"watch": "false"}),
  post(D, I(5, "lock"), {"reason": "Nonsense"}), post(D, I(5, "lock"), {"reason": "Spam"}), post(D, I(5, "lock"), {"reason": "Spam"}), post(D, I(5, "unlock")), post(D, I(5, "unlock")), post(D, I(5, "lock"), {"reason": ""}),
  post(D, I(5, "pin")), post(D, I(6, "pin")), post(D, I(7, "pin")), post(D, T + "/issues/move_pin", {"id": 5, "position": 1}, "json"), post(D, T + "/issues/unpin/6", None, method="DELETE"), post(R, I(8, "pin")), post(D, I(7, "pin")),
  post(R, I(1, "reactions/react"), {"content": "rocket"}), post(R, I(1, "reactions/react"), {"content": "rocket"}), post(R, I(1, "reactions/unreact"), {"content": "rocket"}), post(R, I(1, "reactions/react"), {"content": "poop"}), post(D, I(6, "reactions/react"), {"content": "eyes"}), post(D, I(6, "reactions/unreact"), {"content": "eyes"}),
  post(D, T + "/issues/labels", {"action": "attach", "id": "1", "issue_ids": "6,7"}), post(D, T + "/issues/labels", {"action": "toggle", "id": "3", "issue_ids": "6"}), post(D, T + "/issues/labels", {"action": "toggle", "id": "4", "issue_ids": "6"}), post(D, T + "/issues/labels", {"action": "toggle", "id": "1", "issue_ids": "6"}),
  post(D, T + "/issues/labels", {"action": "detach", "id": "1", "issue_ids": "7"}), post(D, T + "/issues/labels", {"action": "clear", "id": "", "issue_ids": "6"}), post(D, T + "/issues/labels", {"action": "attach", "id": "999", "issue_ids": "6"}),
  post(D, T + "/issues/milestone", {"id": "1", "issue_ids": "8,9"}), post(D, T + "/issues/milestone", {"id": "2", "issue_ids": "8"}), post(D, T + "/issues/milestone", {"id": "0", "issue_ids": "9"}), post(D, T + "/issues/milestone?htmx=true", {"id": "1", "issue_ids": "9", "htmx": "true"}),
  post(D, T + "/issues/assignee", {"action": "", "id": "2", "issue_ids": "8,9"}), post(D, T + "/issues/assignee", {"action": "", "id": "2", "issue_ids": "9"}), post(D, T + "/issues/assignee", {"action": "clear", "id": "", "issue_ids": "8"}), post(D, T + "/issues/assignee", {"action": "", "id": "1", "issue_ids": "8"}),
  post(D, T + "/issues/status", {"action": "close", "issue_ids": "10,11"}), post(R, T + "/issues/status", {"action": "open", "issue_ids": "10"}), post(D, T + "/issues/status", {"action": "close", "issue_ids": "1"}),
  post(D, T + "/comments/{c}", {"content": "Edited remark #5", "content_version": "0"}), post(D, T + "/comments/{c}", {"content": "Late", "content_version": "0"}), post(R, T + "/comments/{c}/reactions/react", {"content": "heart"}),
  post(D, T + "/comments/{c}/delete"), post(D, T + "/comments/99999/delete"), post(D, I(12, "delete")), post(R, I(13, "delete")),
  post(D, f"{T}/pulls/30/comments", {"content": "On a pull request, fixes #2"}), post(D, f"{T}/pulls/30/title", {"title": "WIP: Better lines"}), post(D, f"{T}/pulls/31/comments", {"content": "", "status": "close"}), post(D, f"{T}/pulls/32/comments", {"content": "", "status": "reopen"}),
  post(D, T + "/labels/new", {"title": "New <b>label</b>", "description": "A :bulb:", "color": "#ABC", "exclusive": "on"}, "form"), post(D, T + "/labels/new", {"title": "", "color": "#ABC"}, "form"), post(D, T + "/labels/new", {"title": "l" * 51, "color": "#ABC"}, "form"), post(D, T + "/labels/new", {"title": "l", "color": ""}, "form"),
  post(D, T + "/labels/edit", {"id": "5", "title": "darker", "description": "", "color": "222222", "is_archived": "on"}, "form"), post(D, T + "/labels/edit", {"id": "999", "title": "darker", "color": "222222"}, "form"), post(D, T + "/labels/delete?id=4"), post(D, T + "/labels/delete", {"id": "4"}),
  post(D, "/drew/sample/labels/initialize", {"template_name": "Advanced"}, "form"), post(D, "/drew/diffs/labels/initialize", {"template_name": "Default"}, "form"), post(D, "/drew/diffs/labels/initialize", {"template_name": "../x"}, "form"),
  post(D, T + "/milestones/new", {"title": " Third & last ", "content": "For #1", "deadline": "2027-08-09"}, "form"), post(D, T + "/milestones/new", {"title": "No date", "content": "", "deadline": ""}, "form"), post(D, T + "/milestones/new", {"title": "", "deadline": ""}, "form"), post(D, T + "/milestones/new", {"title": "a", "deadline": "2027-13-45"}, "form"),
  post(D, T + "/milestones/3/edit", {"title": "Third", "content": "Changed", "deadline": "2027-08-10"}, "form"), post(D, T + "/milestones/99/edit", {"title": "Third"}, "form"), post(D, T + "/milestones/3/close"), post(D, T + "/milestones/3/close"), post(D, T + "/milestones/2/open"), post(D, T + "/milestones/99/open"), post(D, T + "/milestones/3/dance"), post(D, T + "/milestones/delete", {"id": "2"}), post(N, T + "/milestones/delete", {"id": "1"}),
  post(D, T + "/markup", {"mode": "comment", "context": T, "text": "**b** #1 @robin <script>x</script>"}), post(D, T + "/markup", {"mode": "gfm", "context": T, "text": "- [ ] x\n\n#1"}),
]
PAGES = [f"{T}/issues/{n}" for n in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 35, 36, 37)] + [f"{T}/pulls/{n}" for n in (30, 31, 32)] + [T + "/issues", T + "/issues?state=closed", T + "/pulls", "/", T + "/issues/new", T + "/issues/new?milestone=1&title=a&body=b"] + [T + x for x in ("/labels", "/labels?sort=mostissues", "/milestones", "/milestones?state=closed", "/milestones?q=first&sort=name", "/milestones/new", "/milestones/3/edit", "/milestones/99/edit", "/milestone/1", "/milestone/1?state=closed", "/milestone/3", "/milestone/99")] + ["/drew/sample/labels", "/drew/diffs/labels", "/drew/markdown/labels", "/drew/markdown/milestones"]
TABLES = "issue comment issue_user issue_label issue_assignees issue_watch reaction label milestone notification action repository issue_content_history review issue_index issue_dependency pull_request".split()
ANY_ORDER = False; IGNORED = (); BY_ID = "issue comment label milestone repository pull_request review".split()
LABEL = lambda folder, text: text          # another test's way to name what differs by its nature
FOLDER = {REF: "ref-copy", OURS: "copy"}
def rows(folder, table):
    # through podman: the files belong to the container's users
    out = subprocess.run(["podman", "unshare", "sqlite3", "-json", f"{SCRATCH}/{folder}/data/forgejo.db", f"SELECT * FROM `{table}`"], capture_output=True, text=True, check=True).stdout.replace("Forgerbil", "Forgejo")
    keep = table in BY_ID; l = []
    for r in json.loads(out or "[]"):
        for k in IGNORED: r.pop(k, None)
        if r.get("has_merged"): r.pop("status", None)      # whatever the last look at it said
        for k in list(r):
            if k.endswith("_unix") and r[k] and k != "deadline_unix": r[k] = "a time" if r[k] < START else "now"
        if r.get("commit_time", 0) >= START: r["commit_time"] = "now"
        if (r.get("deleted") or 0) > 10**9: r["deleted"] = "now"
        if "created" in r: r["created"] = "now" if r["created"] > START * 10**9 else "a time"
        if not keep: r.pop("id", None)
        l.append(LABEL(folder, json.dumps(r, sort_keys=True)))
    return l if keep else sorted(l)
norm = lambda b: re.sub(r"localhost:301[789]", "HOST", re.sub(r'datetime=\\?"[^"]*"|\\?"[^"]*">now|content="\d{4}-\d\d-\d\dT[^"]*"', "", b.decode("utf8", "replace")))
def answers(base, o, steps):                # what one server says to each; a step may also be a function of its address
    cs = {}; out = []
    for step in steps:
        if callable(step):
            # Forgejo cuts the connection when it refuses without reading what was sent, and then the answer may be lost: asked once more
            try:
                try: out.append(step(base))
                except OSError as e:
                    if base != REF or "ConnectionResetError" not in repr(e): raise
                    out.append(step(base))
            except OSError as e: out.append((0, None, None, f"no answer from {base}: {e!r} at {time.time():.2f}"))   # says which one, and goes on
            continue
        who, method, path, fields, kind = step; fields = {k: v(base) if callable(v) else v for k, v in fields.items()} if fields else fields
        st, ct, loc, body = send(o[base, who], base, method, path.replace("{c}", cs.get("c", "0")), fields, kind); body = norm(body); m = re.search(r"issuecomment-(\d+)", body)
        if m: cs.setdefault("c", m[1])
        out.append((st, ct.split(";")[0] if ct else ct, loc, ("(a page)" if "<!DOCTYPE" in body else body.strip()) + (norm(b"\nsaid: " + send.told[base].encode()) if LANGS and send.told[base] else "")))
    return out
MEANT = lambda who, method, path, fields, ref, ours: False   # a test says here which answers differ on purpose; for a step that is a procedure who is what it says of itself
def PAGE(path, lines, ours): return lines   # what of a page is compared; tests put their own here
def main(STEPS=STEPS, TABLES=TABLES, PAGES=PAGES, before=lambda: None):
    global START
    from concurrent.futures import ThreadPoolExecutor
    class Known(dict):                       # others sign in when they are first asked for
        def __missing__(self, k): self[k] = signed(*k); return self[k]
    START = int(time.time()); bad = 0; o = Known({(b, u): signed(b, u) if u else visitor() for b in (REF, OURS) for u in (D, R, N)}); before()
    hooked = importlib.util.spec_from_file_location("hooked", os.path.join(os.path.dirname(os.path.abspath(__file__)), "hooked.py")) if os.environ.get("HOOKS") else None
    if hooked: h = importlib.util.module_from_spec(hooked); hooked.loader.exec_module(h); here = __import__("types").SimpleNamespace(**globals()); h.start(here)
    with ThreadPoolExecutor(2) as pool: said = list(pool.map(lambda b: answers(b, o, STEPS), (REF, OURS)))
    for step, *a in zip(STEPS, *said):
        who, method, path, fields, kind = (step.__doc__, "", "", "", "") if callable(step) else step
        a = [tuple(LABEL(FOLDER[b], x) if isinstance(x, str) else x for x in v) for b, v in zip((REF, OURS), a)]
        a = [tuple(re.sub(r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d", "TIME", x) if isinstance(x, str) else x for x in v) for v in a]
        a = [tuple(re.sub(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:Z|[+-]\d\d:\d\d)", lambda m: "NOW" if datetime.datetime.fromisoformat(m[0]).timestamp() >= START - 60 else m[0], x) if isinstance(x, str) else x for x in v) for v in a]
        same = a[0] == a[1] or (not callable(step) and a[0][0] >= 400 and a[1][0] >= 400 and "json" not in str(a[0][1])) or ("/markup" in path and a[0][3] == a[1][3]) or bool(MEANT(who, method, path, fields, *a)); bad += not same
        if not same or "-v" in sys.argv: print("same" if same else "DIFF", f"{who} {method} {path} {str(fields)[:90]}\n    ref  {str(a[0])[:int(os.environ.get("WIDE") or 700)]}" + ("" if same else f"\n    ours {str(a[1])[:int(os.environ.get("WIDE") or 700)]}"))
        if not same and all(len(str(x[3])) > 400 for x in a): [print("       ", l[:int(os.environ.get("WIDE") or 300)]) for l in list(difflib.unified_diff(*(x[3].split("\n") for x in a), "ref", "ours", lineterm="", n=0))[:16]]
    time.sleep(2)
    for b in (REF, OURS): compare.fetch(o[b, D], b, "/drew/sample/labels")   # takes the last note ("deleted"), if there still is one
    # Forgejo means to delete a comment's lines in the feed with it (DeleteComment), but they stay; the port deletes them
    subprocess.run(["podman", "unshare", "sqlite3", f"{SCRATCH}/ref-copy/data/forgejo.db", "DELETE FROM action WHERE comment_id > 0 AND comment_id NOT IN (SELECT id FROM comment)"], check=True)
    for t in TABLES:
        x, y = rows("ref-copy", t), rows("copy", t)
        if x == y: continue
        bad += 1; print("DIFF table", t, len(x), len(y)); shown = 0
        if t in BY_ID:
            X, Y = ({json.loads(r)["id"]: json.loads(r) for r in l} for l in (x, y))
            for k in sorted(set(X) | set(Y)):
                p, q = X.get(k), Y.get(k)
                if p != q and shown < 8: shown += 1; print("   ", k, f"only {'ref' if p else 'ours'} {str(p or q)[:300]}" if not (p and q) else {c: (p.get(c), q.get(c)) for c in {**p, **q} if p.get(c) != q.get(c)})
        else:
            for l, n in ((sorted((Counter(x) - Counter(y)).elements()), "ref "), (sorted((Counter(y) - Counter(x)).elements()), "ours")): [print("   ", n, r[:int(os.environ.get("WIDE") or 420)]) for r in l[:5]]

    for p in PAGES:
        a, b = (compare.fetch(o[x, D], x, p) for x in (REF, OURS)); clean = lambda r, base: [re.sub(r"localhost:301[789]|\d\d:\d\d:\d\d", "HOST", re.sub(r'(datetime|title)="[^"]*\d\d:\d\d[^"]*"', "", LABEL(FOLDER[base], x))) for x in compare.pieces(r[1], r[2])]
        if a[0] == b[0] and 300 <= a[0] < 400: continue       # Forgejo writes a link besides the header
        if ANY_ORDER and a[0] == b[0] and sorted(clean(a, REF)) == sorted(clean(b, OURS)): continue
        d = [l for l in difflib.unified_diff(PAGE(p, clean(a, REF), False), PAGE(p, clean(b, OURS), True), "ref", "ours", lineterm="", n=0)] if a[0] == b[0] else [f"{a[0]} {b[0]}"]
        if d: bad += 1; print("DIFF page", p); [print("   ", l[:260]) for l in d[:14]]
    if hooked: bad += h.compare(here)
    print(f"{len(STEPS)} steps, {len(TABLES)} tables, {len(PAGES)} pages: {bad} differ"); return bad > 0
if __name__ == "__main__": sys.exit(main())
