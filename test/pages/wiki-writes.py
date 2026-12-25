#!/usr/bin/env python3
"""wiki-writes.py [-v]: writes.py for wikis: pages made, changed, renamed and deleted by the pages and by the API, by who may and who may not, a wiki
that everybody may write, git over HTTP into one. After tools/ref-copy.sh and a fresh port (test/data/make-wiki.py, once, on the reference)."""
import base64, importlib.util, json, os, re, subprocess, sys, tempfile
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("sw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "settings-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w, D, R, K, N, api, sent, get = m.w, m.D, m.R, m.K, m.N, m.api, m.sent, m.get; b64 = lambda t: base64.b64encode(t.encode()).decode()
W = lambda repo, rest="": f"/{repo}/wiki{rest}"; S, T, E, H, C, G = "drew/sample", "drew/talk", "drew/empty", "drew/shelf", "drew/secret", "guild/closed"
def new(repo, title, content="text", message="", who=D, **k): return sent(who, W(repo, "?action=_new"), {"title": title, "content": content, "message": message}, k.get("meant"))
def edit(repo, name, title, content="text", message="", who=D, **k): return sent(who, W(repo, f"/{name}?action=_edit"), {"title": title, "content": content, "message": message}, k.get("meant"))
def drop(repo, name, who=D, **k): return sent(who, W(repo, f"/{name}?action=_delete"), {}, k.get("meant"))
def made(repo, title, content="text", message="", who=D, **k): return api(who, "POST", f"/repos/{repo}/wiki/new", {"title": title, "content_base64": b64(content), "message": message}, **k)
def patch(repo, name, title="", content="text", message="", who=D, **k): return api(who, "PATCH", f"/repos/{repo}/wiki/page/{name}", {"title": title, "content_base64": b64(content), "message": message}, **k)
def gone(repo, name, who=D, **k): return api(who, "DELETE", f"/repos/{repo}/wiki/page/{name}", **k)
def push(repo, files, who=D, ref="HEAD:main"):          # clones the wiki, adds files, pushes: what git says of that
    def step(base):
        with tempfile.TemporaryDirectory(dir=w.SCRATCH, prefix="wiki-") as d:
            at = base.replace("://", f"://{who}:{w.PASS}@") + f"/{repo}.wiki.git"; env = {**os.environ, "GIT_TERMINAL_PROMPT": "0", "GIT_CONFIG_GLOBAL": "/dev/null"}
            git = lambda *a: subprocess.run(["git", "-c", "user.name=Somebody", "-c", "user.email=some@example.test", *a], cwd=d, env=env, capture_output=True, text=True)
            if git("clone", "-q", at, ".").returncode: git("init", "-q", "-b", "main", "."); git("remote", "add", "origin", at)
            for n, t in files.items(): open(f"{d}/{n}", "w").write(t)
            git("add", "."); git("commit", "-q", "-m", "By git"); r = git("push", "-q", "origin", ref)
            return (r.returncode != 0, None, None, "")
    step.__doc__ = f"{who} pushes {list(files)} to {repo}.wiki {ref}"; return step
STEPS = [
  # by the pages
  new(E, "Home", "# First\n\n[[Next one]]"), new(E, "Next one", "Second", "With words"), new(E, "Next one"), new(E, "next-one"), new(E, "a-b c"), new(E, "a%2Fb/c"), new(E, "x.md"), new(E, " spaces "), new(E, "größe ☂", "ü"), new(E, "<b>&amp;"), new(E, "../../x"), new(E, ".."), new(E, "..", "again"),
  new(E, ""), new(E, "   "), new(E, "None", ""), new(E, "_new"), new(E, "_pages"), new(E, "raw"), new(E, "Raw"), new(E, "_edit"), new(E, "Long " * 60), new(E, "_Sidebar", "- [[Home]]"), new(E, "_Footer", "foot"), new(E, "crlf", "a\r\nb\r\n"),
  edit(E, "Home", "Home", "# First\n\nchanged", "Again"), edit(E, "Home", "Start"), edit(E, "Start", "Start", "text"), edit(E, "Start", "Home", "back & forth", "Two\n\nlines"), edit(E, "Nowhere", "Out of nothing"), edit(E, "Home", ""), edit(E, "Home", "raw", meant=(500, 200)),
  edit(E, "Home", "Next one", meant=(303, 200)), edit(E, "Home.md", "Home", "by its file", meant=None), drop(E, "spaces"), drop(E, "spaces", meant=(500, 404)), drop(E, "a-b-c.-", meant=(500, 404)), drop(E, "a-b+c.-"), drop(E, "Nowhere", meant=(500, 404)),
  # who may
  *[f(x) for x in (R, K, N) for f in (lambda x: new(T, "By " + str(x), who=x), lambda x: edit(S, "Home", "Home", who=x), lambda x: drop(S, "Home", who=x), lambda x: new(C, "By " + str(x), who=x), lambda x: new(G, "By " + str(x), who=x), lambda x: new(H, "By " + str(x), who=x), lambda x: edit(H, "Home", "Home", "changed by " + str(x), who=x))],
  *[get(x, W(r, q)) for x in (R, K, N) for r in (T, H, G) for q in ("", "?action=_new", "/Home?action=_edit")],
  # by the API
  made(T, "Home", "# API"), made(T, "Home"), made(T, "Second one", "2", "Words"), made(T, ""), made(T, "_new"), made(T, "a/b c-d"), made(T, "größe"), patch(T, "Home", "Home", "changed"), patch(T, "Home", "Start", "changed", "Renamed"), patch(T, "Nowhere", "Nowhere", meant=(200, 404)), patch(T, "Start", "", "kept", meant=(200, 200)),
  gone(T, "unnamed", meant=(204, 404)), gone(T, "Start", meant=(404, 204)), gone(T, "Nowhere"), gone(T, "Second-one"), api(D, "GET", f"/repos/{T}/wiki/pages"), api(D, "GET", f"/repos/{T}/wiki/page/a%2Fb-c-d"), api(D, "GET", f"/repos/{T}/wiki/revisions/gr%C3%B6%C3%9Fe"),
  *[f(x) for x in (R, K, N) for f in (lambda x: made(S, "By " + str(x), who=x), lambda x: patch(S, "Home", "Home", who=x), lambda x: gone(S, "with-dash.-", who=x), lambda x: made(H, "API by " + str(x), who=x), lambda x: made(C, "x", who=x), lambda x: made(G, "API by " + str(x), who=x))],
  # by git
  push(E, {"By-git.md": "# Pushed\n\n![p](p.png)", "p.png": "no picture"}), push(E, {"other.md": "x"}, ref="HEAD:other"), push(S, {"Bad.md": "x"}, who=R), push(S, {"Bad.md": "x"}, who=K), push(H, {"Kim.md": "x"}, who=K), push(G, {"Kim.md": "x"}, who=K),
  # settings: off, elsewhere, on again, archived
  api(D, "PATCH", f"/repos/{H}", {"has_wiki": False}), get(D, W(H)), get(K, W(H, "/Home")), new(H, "Off"), made(H, "Off"), push(H, {"Off.md": "x"}), api(D, "PATCH", f"/repos/{H}", {"has_wiki": True, "external_wiki": {"external_wiki_url": "https://wiki.example.test/x"}}), get(N, W(H)), get(N, W(H, "/Home?action=_pages")), api(N, "GET", f"/repos/{H}/wiki/pages"),
  api(D, "PATCH", f"/repos/{H}", {"has_wiki": True, "internal_wiki": {}, "globally_editable_wiki": False}), new(H, "Mine again"), new(H, "Not mine", who=K), api(D, "PATCH", f"/repos/{H}", {"archived": True}), new(H, "Archived"), made(H, "Archived"), get(D, W(H)), push(H, {"Off.md": "x"}), api(D, "PATCH", f"/repos/{H}", {"archived": False}),
  api(D, "POST", f"/repos/{S}/issues", {"title": "Words", "body": "[[Home]] and [[a|/b c]]"}),
]
TABLES = "repository repo_unit action branch".split()
PAGES = [W(r, q) for r in (E, T, S, H) for q in ("", "?action=_pages", "/Home", "/Home?action=_revision")] + [W(E, q) for q in ("/By-git", "/raw/p.png", "/search?q=text", "/unnamed", "/crlf?action=_edit", "/%3Cb%3E%26amp%3B", "/a%252Fb%2Fc")] + [W(H, "/Kim"), "/drew/sample/issues"]
# a page that isn't there can't be deleted
below = w.PAGE; w.PAGE = lambda path, lines, ours: [l.replace("below-b-bold-b-one", "below-bold-one") for l in below(path, lines, ours) if l != "</input>"]   # the id of a heading with HTML in it: of its words here, of its text in Forgejo
w.MEANT = lambda who, method, path, fields, ref, ours: "DELETE" in who and "Nowhere" in who and (ref[0], ours[0]) == (204, 404)
if __name__ == "__main__": sys.exit(w.main(STEPS, TABLES, PAGES))
