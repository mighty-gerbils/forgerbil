#!/usr/bin/env python3
"""cards.py: the pictures shown with links (…/-/summary-card, issues/N/summary-card, releases/summary-card/<tag>) beside the reference's, point by point
(ImageMagick), in two languages; and who gets none. After a fresh port, on the image."""
import os, re, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); REF = os.environ.get("REF", "http://localhost:3017")
def get(base, path, lang="en-US"):
    try: r = urllib.request.build_opener(w.Stay()).open(urllib.request.Request(base + path, headers={"Accept-Language": lang}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.headers.get("Content-Type"), r.read()
# pictures of people are left out: this reference can't reach itself by its own address, so it draws none
def differ(a, b, kind='', pictures=False):            # how many points are another shade by more than a tenth
    with tempfile.TemporaryDirectory() as d:
        for n, x in (("a", a), ("b", b)): open(f"{d}/{n}.png", "wb").write(x)
        if not pictures: subprocess.run(["magick", "mogrify", "-fill", "white", "-draw", "rectangle 924,60 1140,440", "-draw", "rectangle 60,470 145,540", f"{d}/a.png", f"{d}/b.png"] if "issues" in kind or "pulls" in kind else ["magick", "mogrify", "-fill", "white", "-draw", "rectangle 924,60 1140,440", f"{d}/a.png", f"{d}/b.png"], check=True)
        return int(float(subprocess.run(["magick", "compare", "-metric", "AE", "-fuzz", "10%", f"{d}/a.png", f"{d}/b.png", "null:"], capture_output=True, text=True).stderr.split()[0]))
CARDS = ["/drew/sample/-/summary-card", "/drew/talk/-/summary-card", "/drew/shelf/-/summary-card", "/drew/empty/-/summary-card", "/drew/markdown/-/summary-card", *(f"/drew/talk/{'pulls' if n in (4, 5) else 'issues'}/{n}/summary-card" for n in (1, 2, 3, 4, 5)),
         *("/drew/shelf/releases/summary-card/" + t for t in re.findall(r'"tag_name":"([^"]+)"', get(REF, "/api/v1/repos/drew/shelf/releases")[2].decode())[:4])]
for lang in ("en-US", "de-DE"):
    for c in CARDS:
        theirs, ours = get(REF, c, lang), get(B, c, lang); is_(f"{lang} {c}", theirs[:2], ours[:2])
        if theirs[0] == ours[0] == 200:
            if "KEEP" in os.environ: [open(f"{os.environ['KEEP']}/{c.strip('/').replace('/', '_')}-{lang}-{n}.png", "wb").write(x) for n, x in (("ref", theirs[2]), ("ours", ours[2]))]
            n = differ(theirs[2], ours[2], c); print(f"{n:6} of 720000 {lang} {c}"); is_(f"{lang} {c} looks alike", True, n < 2500)
blank = lambda: get(B, "/drew/sample/-/summary-card")[2]
was = blank(); is_("a face is drawn", True, differ(was, get(REF, "/drew/sample/-/summary-card")[2], pictures=True) > 5000); db("UPDATE repository SET description = 'another' WHERE lower_name = 'sample'", True); is_("a change shows at once", False, blank() == was)
for c in ("/drew/secret/-/summary-card", "/drew/nothing/-/summary-card", "/drew/talk/issues/99999/summary-card", "/drew/talk/issues/0/summary-card", "/drew/shelf/releases/summary-card/no-such", "/drew/shelf/releases/summary-card/", "/drew/sample/-/other"): is_("nothing at " + c, 404, get(B, c)[0])
db("INSERT INTO release (repo_id, publisher_id, tag_name, lower_tag_name, target, title, sha1, num_commits, is_draft, is_prerelease, is_tag, created_unix) SELECT id, 1, 'hidden-draft', 'hidden-draft', 'main', 'not yet', '', 0, TRUE, FALSE, FALSE, 1 FROM repository WHERE lower_name = 'shelf'", True)
is_("a draft has none for others", 404, page("robin", "/drew/shelf/releases/summary-card/hidden-draft")[0])
db("UPDATE issue SET name = 'a new title ' || '" + "W" * 240 + "' WHERE id = 1", True); is_("a very long title", 200, get(B, "/drew/talk/issues/1/summary-card")[0])
done()
