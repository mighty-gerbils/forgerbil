#!/usr/bin/env python3
"""make-wiki.py: wikis on the reference (localhost:3017): drew/sample's with pages of every kind, guild/closed's with two, drew/shelf's, which everybody
who is signed in may write. Run once, after make-orgs.py and make-releases.py."""
import base64, json, sys, urllib.error, urllib.parse, urllib.request
B = "http://localhost:3017/api/v1"
def call(method, path, body=None, who="drew"):
    try:
        with urllib.request.urlopen(urllib.request.Request(B + path, None if body is None else json.dumps(body).encode(), {"Authorization": "Basic " + base64.b64encode(f"{who}:reference-Pass1".encode()).decode(), "Content-Type": "application/json"}, method=method), timeout=30) as r: t = r.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e: sys.exit(f"{method} {path}: {e.code} {e.read()[:200]}")
def page(repo, title, text, message="", **k): return call("POST", f"/repos/{repo}/wiki/new", {"title": title, "content_base64": base64.b64encode(text.encode()).decode(), "message": message}, **k)
def again(repo, name, text, title=None, message=""): return call("PATCH", f"/repos/{repo}/wiki/page/{name}", {"title": title or urllib.parse.unquote(name).replace("-", " "), "content_base64": base64.b64encode(text.encode()).decode(), "message": message})   # without a title Forgejo calls it "unnamed"
S = "drew/sample"
page(S, "Home", """# Welcome

[[Second Page]] [[Shown|Second Page]] [[Second Page|Shown]] [[with-dash]]s and [[title="A title"|Nowhere at all]], [[https://example.test/a|Away]], [[Away|https://example.test/b]]

[relative](Second-Page) [up](../src/branch/main/README.md) [root](/drew/talk) [anchor](#below) [out](https://example.test) ![picture](pic.png) [[pic.png]] [[pic.png|alt=an alt|title='a title']]

A task: #1, @robin, `[[not this]]` and [a [[b]] c](x). An [[open one and [[Nested]] and ]] [[]] [[a/b c]] [[a.b.pdf]] [[/root page]]

## Below <b>bold</b> *one*

### Deeper

## Below

- [ ] a box
""", "The first page")
page(S, "Second Page", "Words to find: needle.\nAnother needle.\nneedle three\nneedle four\n"); page(S, "with-dash", "---\ninclude_toc: true\ntitle: Dashes\n---\n\n# One\n\ntext\n\n## Two\n"); page(S, "100% Free & <b>", "Escaped name.\n")
page(S, "Notes/2026", "A slash in its name.\n"); page(S, "2000-01-02 meeting", "---\ninclude_toc: false\n---\n# Kept out\n"); page(S, "page.md", "Ends with .md\n"); page(S, "größe ☂", "Letters.\n"); page(S, "page10", "ten\n"); page(S, "page9", "nine\n")
page(S, "_Sidebar", "# Side\n\n- [[Home]]\n- [[Second Page]]\n"); page(S, "_Footer", "The *foot* [[Home]]\n")
for n in range(3): again(S, "Second-Page", f"Words to find: needle.\nAnother needle.\nneedle three\nneedle four\nChanged {n}\n", message=f"Change {n}")
again(S, "page9", "nine\n\nmoved\n", title="page 9 moved", message="Moved & <b>changed</b>\n\nWith a body")
page("guild/closed", "Home", "Of the guild. [[Plans]]\n"); page("guild/closed", "Plans", "Secret needle.\n")
call("PATCH", "/repos/drew/shelf", {"has_wiki": True, "globally_editable_wiki": True}); page("drew/shelf", "Home", "Everybody writes.\n"); page("drew/shelf", "By kim", "Hello.\n", who="kim")
print("made")
