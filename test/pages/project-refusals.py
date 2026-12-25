#!/usr/bin/env python3
"""project-refusals.py [modules | image]: projects: who may not see or change one; issues of hidden repositories in one that others see; columns and issues that
aren't its own; forms of other sites; the unit switched off; an archived repository; what a deleted owner leaves. Alone: it starts the port (3018)."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); T, U, G, H, C = "/drew/talk/projects", "/drew/-/projects", "/guild/-/projects", "/hall/-/projects", "/cellar/-/projects"; X = "/drew/secret/projects"
def js(who, path, body=None, method="POST", **h):
    o = openers.get(who) or openers.setdefault(who, w.signed(B, who) if who else urllib.request.build_opener(w.Stay()))
    try: return o.open(urllib.request.Request(B + path, None if body is None and method != "POST" else json.dumps(body).encode(), {"Content-Type": "application/json", "Origin": B, **{k.replace("_", "-"): v for k, v in h.items()}}, method=method), timeout=30).status
    except urllib.error.HTTPError as e: return e.code
def new(who, at, title, repo_template="basic_kanban", **k): return page(who, at + "/new", {"title": title, "content": "", "template_type": repo_template, "card_type": "text_only", **k})[0]
last = lambda: int(db("SELECT max(id) FROM project")); columns = lambda p: [int(x) for x in db(f"SELECT id FROM project_board WHERE project_id = {p} ORDER BY id").split()]
def made(who, at, title): is_(f"{who} makes {title}", 303, new(who, at, title)); return last()
# the issue drew/secret#1 is made here: it has none
is_("an issue in a hidden place", True, page("drew", "/drew/secret/issues/new", {"title": "HIDDENTITLE", "content": "x"})[0] in (200, 303)); hidden = int(db("SELECT max(id) FROM issue"))
t, x, u, g, h, c = (made("drew", a, n) for a, n in ((T, "Of talk"), (X, "SECRETBOARD"), (U, "Of drew"), (G, "Of guild"), (H, "HALLBOARD"), (C, "CELLARBOARD")))
is_("issues put in", {200}, {page("drew", "/drew/talk/issues/projects", {"id": u, "issue_ids": "1,2"})[0], page("drew", "/drew/secret/issues/projects", {"id": u, "issue_ids": str(hidden)})[0], page("drew", "/drew/talk/issues/projects", {"id": t, "issue_ids": "4"})[0], page("drew", "/guild/closed/issues/projects", {"id": g, "issue_ids": "38"})[0], page("drew", "/guild/open/issues/projects", {"id": g, "issue_ids": "36"})[0]})
cu, ct, cg = columns(u), columns(t), columns(g); S = State("project project_board project_issue issue comment repository")

# who may not see one: like one that isn't there
for who in (None, "robin", "kim"):
    is_(f"{who} and a hidden repository's", {404}, {page(who, p)[0] for p in (X, f"{X}/{x}", f"{X}/{x}/edit", X + "/new")} - {303})
    is_(f"{who} and a hidden organisation's", page(who, "/nobody/-/projects")[0], page(who, C)[0]) if who != "robin" else None
    is_(f"{who} by another's address", {404}, {page(who, f"{at}/{n}")[0] for at, n in ((T, x), (T, u), (T, g), (U, t), (U, x), (U, g), (U, c), (U, h), (G, u), (G, t), (G, c), ("/robin/-/projects", u), ("/drew/sample/projects", t))})
    is_(f"{who} and no number", {404}, {page(who, f"{T}/{n}")[0] for n in ("0", "-1", "99999", "9" * 30, "x", "1%00", "1/2/3")} - {400})
    for at in (U, f"{U}/{u}", U + "?q=Of", "/drew/-/projects?state=all"): is_(f"{who} isn't told at {at}", (200, False), (lambda r: (r[0], "HIDDENTITLE" in r[1] or "SECRETBOARD" in r[1] or "drew/secret" in r[1]))(page(who, at)))
s, text, _ = page(None, f"{U}/{u}"); is_("the open ones are there", (200, 2), (s, len(set(re.findall(r'data-issue="(\d+)"', text)))))
is_("counted for drew, not for others", (True, False), tuple(re.search(r"\b3\b\s*(?:&nbsp;)?\s*Open", page(who, U)[1]) is not None for who in ("drew", None)))
is_("visitors and an organisation that isn't shown to them", 404, page(None, H)[0]); is_("nor its board", 404, page(None, f"{H}/{h}")[0])
is_("guild's hidden issue", [False, True], ["An issue in closed" in page(None, f"{G}/{g}")[1], "An issue in closed" in page("drew", f"{G}/{g}")[1]])
is_("an issue's page doesn't offer a hidden owner's", False, "SECRETBOARD" in page("robin", "/drew/talk/issues/1")[1])

# who may not change one
for who, places in ((None, (T, U, G)), ("kim", (T, U, G)), ("robin", (U,))):
    for at in places:
        n, cs = {T: (t, ct), U: (u, cu), G: (g, cg)}[at]
        is_(f"{who} makes none at {at}", True, page(who, at + "/new", {"title": "no", "card_type": "text_only"})[0] in ((303,) if who is None else (403, 404)))
        is_(f"{who} changes nothing at {at}", True, {js(who, f"{at}/{n}{p}", b, m) for p, b, m in (("", {"title": "no", "color": ""}, "POST"), ("/close", None, "POST"), ("/delete", None, "POST"), ("/move", {"columns": [{"columnID": i, "sorting": 9 - k} for k, i in enumerate(cs)]}, "POST"), (f"/{cs[1]}", {"title": "no"}, "PUT"), (f"/{cs[1]}", None, "DELETE"), (f"/{cs[1]}/default", None, "POST"), (f"/{cs[1]}/move", {"issues": [{"issueID": 1, "sorting": 0}]}, "POST"))} <= {303, 401, 403, 404})
        is_(f"{who} doesn't edit at {at}", True, page(who, f"{at}/{n}/edit", {"title": "no", "card_type": "text_only"})[0] in (303, 403, 404))
S.unchanged("by who may not")

# what isn't its own
is_("columns of another", {404}, {js("drew", f"{T}/{t}/{cu[1]}", {"title": "x"}, "PUT"), js("drew", f"{T}/{t}/{cu[1]}", None, "DELETE"), js("drew", f"{T}/{t}/{cu[1]}/default"), js("drew", f"{T}/{t}/{cu[1]}/move", {"issues": [{"issueID": 4, "sorting": 0}]})})
is_("orders that aren't", {400}, {js("drew", f"{T}/{t}/move", b) for b in ({"columns": [{"columnID": i, "sorting": 0} for i in cu]}, {"columns": [{"columnID": ct[0], "sorting": 0}]}, {"columns": [{"columnID": ct[0], "sorting": k} for k in range(4)]}, {"columns": "x"}, {}, [], None, {"columns": [1]}, {"columns": [{"columnID": "1", "sorting": "0"}]}, {"columns": [{"columnID": 1.5, "sorting": 0}]})})
is_("issues that aren't in it", {400}, {js("drew", f"{T}/{t}/{ct[1]}/move", {"issues": [{"issueID": i, "sorting": 0}]}) for i in (1, hidden, 99999, -1, 38)}); is_("one twice", True, js("drew", f"{T}/{t}/{ct[1]}/move", {"issues": [{"issueID": 4, "sorting": 0}, {"issueID": 4, "sorting": 1}]}) in (200, 400)); S.now()
is_("wrong words", {400}, {js("drew", f"{T}/{t}", b) for b in ({"title": ""}, {"title": " "}, {"title": "x" * 101}, {"title": "x", "color": "red"}, {"title": "x", "color": "#12345"}, {"title": "x", "color": "#ffffff;background:url(//x)"}, {"title": "x", "color": "#ffffff\n"})}); is_("the default column stays", 400, js("drew", f"{T}/{t}/{ct[0]}", None, "DELETE"))
is_("another's project for an issue", {404}, {page("drew", "/drew/talk/issues/projects", {"id": n, "issue_ids": "1"})[0] for n in (x, g, h, c, 99999)}); is_("robin and a hidden one", 404, page("robin", "/drew/talk/issues/projects", {"id": x, "issue_ids": "1"})[0])
is_("another repository's issue", True, page("drew", "/drew/talk/issues/projects", {"id": t, "issue_ids": f"{hidden},38"})[0] in (200, 404)); is_("it isn't in it", "0", db(f"SELECT count(*) FROM project_issue WHERE project_id = {t} AND issue_id IN ({hidden}, 38)")); is_("kim puts none in", True, page("kim", "/drew/talk/issues/projects", {"id": t, "issue_ids": "1"})[0] in (403, 404))
S.unchanged("by what isn't its own")
is_("other sites", True, {page("drew", T + "/new", {"title": "evil", "card_type": "text_only"}, **other_site)[0], js("drew", f"{T}/{t}/delete", None, **other_site), js("drew", f"{U}/{u}/{cu[1]}", None, "DELETE", **other_site)} <= {400, 403}); S.unchanged("by other sites")

# text that wants to be more
e = made("drew", T, "<script>alert(1)</script>"); is_("a column with marks", 200, js("drew", f"{T}/{e}", {"title": "<img src=x onerror=alert(2)>", "color": "#aabbcc"}))
is_("marks are text", False, any(b in page("drew", p)[1] for p in (T, f"{T}/{e}", f"{T}/{e}/edit", "/drew/talk/issues/1") for b in ("<script>alert(1)", "<img src=x onerror")))
is_("the text is cleaned", 303, page("drew", f"{T}/{e}/edit", {"title": "e", "content": '<script>alert(3)</script>[x](javascript:alert(4))<b onclick="x">b</b>', "card_type": "text_only"})[0]); is_("nothing runs", False, any(b in page("drew", f"{T}/{e}")[1].split('data-', 1)[0] or f'href="{b}' in page("drew", f"{T}/{e}")[1] for b in ("<script>alert(3)", "javascript:alert(4)")))
is_("leads nowhere else", True, (page("drew", f"{T}/{e}/edit", {"title": "e", "card_type": "text_only", "redirect": "//evil.test"})[2] or "").startswith("/drew/"))

# many at once
is_("columns at once", True, set(many(8, lambda _: js("drew", f"{T}/{e}", {"title": "c"}))) <= {200, 400}); many(30, lambda _: js("drew", f"{T}/{e}", {"title": "c"})) if len(columns(e)) < 20 else None
is_("no more than twenty", 20, len(columns(e))); is_("one default", "1", db(f'SELECT count(*) FROM project_board WHERE project_id = {e} AND "default" = 1')); many(6, lambda k: js("drew", f"{T}/{e}/{columns(e)[k]}/default")); is_("still one default", "1", db(f'SELECT count(*) FROM project_board WHERE project_id = {e} AND "default" = 1'))
is_("deleted once", True, 200 in many(4, lambda _: js("drew", f"{T}/{e}/delete"))); is_("nothing left of it", ("0", "0"), (db(f"SELECT count(*) FROM project_board WHERE project_id = {e}"), db(f"SELECT count(*) FROM project_issue WHERE project_id = {e}")))
is_("the count is right", db("SELECT count(*) FROM project WHERE repo_id = 5"), db("SELECT num_projects FROM repository WHERE id = 5"))

# switched off, archived, deleted
is_("archived", 200, api("all", "PATCH", "repos/drew/talk", {"archived": True})); S.now(); is_("nothing in an archived one", True, {page("drew", T + "/new", {"title": "no", "card_type": "text_only"})[0], js("drew", f"{T}/{t}/{ct[1]}", None, "DELETE"), js("drew", f"{T}/{t}/close"), page("drew", "/drew/talk/issues/projects", {"id": 0, "issue_ids": "4"})[0]} <= {403, 404}); S.unchanged("in an archived one"); is_("it can be seen", 200, page(None, f"{T}/{t}")[0])
api("all", "PATCH", "repos/drew/talk", {"archived": False}); is_("switched off", 200, api("all", "PATCH", "repos/drew/talk", {"has_projects": False})); is_("it's gone", {404}, {page("drew", T)[0], page("drew", f"{T}/{t}")[0], js("drew", f"{T}/{t}/close"), page("drew", "/drew/talk/issues/projects", {"id": t, "issue_ids": "1"})[0]})
is_("a repository deleted", 204, api("all", "DELETE", "repos/drew/secret")); is_("its projects too", ("0", "0", "0"), (db(f"SELECT count(*) FROM project WHERE id = {x}"), db(f"SELECT count(*) FROM project_board WHERE project_id = {x}"), db(f"SELECT count(*) FROM project_issue WHERE issue_id = {hidden}")))
[api("all", "DELETE", f"repos/cellar/{r}") for r in ("vault", "safe")]; is_("an organisation deleted", 204, api("all", "DELETE", "orgs/cellar")); is_("nothing left of its projects", ("0", "0"), (db(f"SELECT count(*) FROM project WHERE id = {c}"), db(f"SELECT count(*) FROM project_board WHERE project_id = {c}")))
is_("the server lives", 200, page(None, "/")[0]); done()
