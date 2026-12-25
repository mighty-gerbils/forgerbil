#!/usr/bin/env python3
"""project-writes.py [-v]: writes.py for projects: of a repository, a person and an organisation; columns, moving, issues put into them. After
tools/ref-copy.sh and a fresh port, with guild in the data (test/data/make-orgs.py) and no project yet."""
import importlib.util, json, os, re, sys
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
D, R, K, N = "drew", "robin", "kim", None; T, O, U = "/drew/talk/projects", "/guild/-/projects", "/drew/-/projects"
def new(title, at=T, who=D, **k): return w.post(who, at + "/new", {"title": title, "content": "", "template_type": "", "card_type": "images_and_text", **k}, "form")
def edit(n, title, at=T, who=D, **k): return w.post(who, f"{at}/{n}/edit", {"title": title, "content": "", "card_type": "text_only", **k}, "form")
def js(path, body=None, who=D, method="POST"): return w.post(who, path, body, "json", method)
def column(n, title, color="", at=T, who=D): return js(f"{at}/{n}", {"title": title, "color": color}, who)
def change(n, c, title, color="", at=T, who=D): return js(f"{at}/{n}/{c}", {"title": title, "color": color}, who, "PUT")
def drop(n, c, at=T, who=D): return js(f"{at}/{n}/{c}", None, who, "DELETE")
def order(n, *ids, at=T, who=D): return js(f"{at}/{n}/move", {"columns": [{"columnID": c, "sorting": i} for i, c in enumerate(ids)]}, who)
def cards(n, c, *ids, at=T, who=D): return js(f"{at}/{n}/{c}/move", {"issues": [{"issueID": x, "sorting": i} for i, x in enumerate(ids)]}, who)
def into(p, ids, at="/drew/talk/issues", who=D): return w.post(who, at + "/projects", {"id": p, "issue_ids": ids}, "form")
def issue(title, p, who=D, repo="/drew/talk", **k): return w.post(who, repo + "/issues/new", {"title": title, "content": "x", "project_id": p, **k}, "form")
# of talk: 1 none, 2 kanban (columns 1-4), 3 bugs (5-9); of guild 4 (10-13); of drew 5 (14-17)
STEPS = [
  new("Plain", content="With **words** and #1"), new("Board", template_type="basic_kanban"), new("Bugs <i>", template_type="bug_triage", card_type="text_only"), new("Guild's", O, template_type="basic_kanban"), new("Drew's", U, template_type="basic_kanban", content="*mine* #1"),
  new("x" * 100), new("no", U, R), new("no", O, N), new("Robin's own", "/robin/-/projects", R),
  edit(1, "Plain, changed", content="Other words"), edit(1, "Plain", content="Other words again", redirect="project"), edit(99, "no"), edit(4, "Of guild", O, content="## Aims"), edit(5, "no", U, R),
  column(1, "First"), column(1, "Second", "#c320f6"), column(1, "Third"), column(2, "Extra", "#000000"),
  change(2, 2, "To do now", "#ff0000"), change(2, 2, "To do", ""), change(2, 5, "not its own"), change(2, 999, "x"), js(f"{T}/2/3/default"), js(f"{T}/2/5/default"), js(f"{T}/2/1/default"),
  into(2, "1,2,3"), into(2, "4"), into(3, "3"), into(2, "2"), into(0, "4"), into(0, "4"), into(99, "4"), into(4, "4"), into(5, "5,6"), into(2, "30", "/drew/talk/pulls"),
  cards(2, 2, 1, 2), cards(2, 2, 30), cards(2, 3, 2, 1), cards(2, 1, 1), cards(2, 2, 2, 30, 1), cards(5, 15, 6, 5, at=U), cards(3, 6, 3), js(f"{T}/2/close"),
  js(f"{T}/2/close"), js(f"{T}/2/open"), js(f"{T}/2/dance"), js(f"{T}/99/close"), js(f"{O}/4/close"), js(f"{U}/4/close"), js(f"{O}/4/open"),
  order(5, 17, 16, 15, 14, at=U), order(4, 13, 10, 11, 12, at=O), drop(5, 15, U), drop(3, 6), drop(3, 999), drop(2, 5), drop(4, 11, O),
  issue("In a project", 2), issue("In drew's", 5), issue("And back", 2, redirect_after_creation="project"), issue("Drew's, back", 5, redirect_after_creation="project"), issue("nowhere", 99), issue("In guild's", 4, repo="/guild/works"), into(4, "1", "/guild/works/issues"),
  js(f"{T}/3/delete"), js(f"{T}/3/delete"), js(f"{U}/99/delete"), new("Last"), js(f"{T}/8/close"),
]
Q = ("", "?state=closed", "?q=board", "?q=PLAIN&sort=oldest", "?sort=recentupdate", "?sort=leastupdate&page=2", "/1", "/2", "/3", "/4", "/99", "/x", "/new", "/1/edit", "/2/edit?redirect=project", "/1/nothing")
PAGES = [a + q for a in (T, O, U, "/robin/-/projects") for q in Q] + ["/drew/talk", "/drew", "/guild", "/drew/talk/issues", "/drew/talk/issues?project=2", "/drew/talk/issues?project=5", "/drew/talk/issues?project=-1", "/drew/talk/issues/1", "/drew/talk/issues/3", "/drew/talk/issues/4", "/drew/talk/issues/5", "/drew/talk/pulls/30", "/drew/talk/issues/new", "/drew/talk/issues/new?project=2", "/drew/talk/issues/new?project=5", "/drew/talk/issues/new?project=99", "/guild/works/projects", "/guild/works/issues/1", "/issues", "/kim/-/projects", "/nobody/-/projects", "/drew/sample/projects", "/drew/secret/projects"]
# an owner's project is at its owner's (Forgejo leads to an address of the repository that isn't there)
w.MEANT = lambda who, method, path, fields, ref, ours: "redirect_after_creation" in str(fields) and ref[0] == ours[0] == 200 and ref[3].replace("/drew/talk/projects/5", "/drew/-/projects/5") == ours[3]
page_ = w.compare.fetch                      # a wrong way of asking is a 405 there, a 404 here; an unknown project for a new issue is passed over
w.compare.fetch = lambda o, b, path, *a, **k: (404, "text/plain", b"") if path.endswith("/nothing") or path.endswith("new?project=99") else page_(o, b, path, *a, **k)
less_ = w.PAGE; w.PAGE = lambda path, lines, ours: sorted(less_(path, lines, ours)) if path.split("?")[0] == "/drew/talk/projects" or os.environ.get("FORGERBIL_PG") else less_(path, lines, ours)   # those made in the same second come in any order; PostgreSQL gives Forgejo the choice of projects in any
if __name__ == "__main__":
    w.BY_ID = w.BY_ID + ["project", "project_board"]
    sys.exit(w.main([s for s in STEPS if s], ["project", "project_board", "project_issue", "issue", "comment", "repository"], PAGES))
