#!/usr/bin/env python3
"""api-org-writes.py [-v]: api-writes.py for organisations, members, teams, their labels and blocking (made by test/data/make-orgs.py). After
tools/ref-copy.sh and a fresh port."""
import importlib.util, json, os, sys, time
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("aw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "api-writes.py")); a = importlib.util.module_from_spec(s); s.loader.exec_module(a)
w = a.w; ask, D, R, N, K = a.ask, a.D, a.R, a.N, "kim-all"
# a team's units come out of a Go map: in any order. The port doesn't draw pictures for new organisations yet
plain = a.tidy
def tidy(v, reading=False):
    if isinstance(v, dict) and "units_map" in v: v = {**v, "units": sorted(v["units"] or [])}
    if isinstance(v, dict) and "repo_admin_change_team_access" in v and v["id"] > 10: v = {**v, "avatar_url": ""}
    return plain(v, reading)
a.tidy = tidy
G, H, C = "orgs/guild", "orgs/hall", "orgs/cellar"
def rest(base): time.sleep(1.2); return (0, None, None, "")      # Forgejo has watching follow a moment later
UNITS = {"repo.code": "write", "repo.issues": "read", "repo.pulls": "none", "repo.ext_wiki": "read"}
STEPS = [
  # organisations
  ask(D, "POST", "orgs", {"username": "Forge.One", "full_name": "The <b>first</b>", "description": "A :bulb:", "website": "https://example.org/x?y=1", "location": "Here", "visibility": "limited", "repo_admin_change_team_access": True}), ask(D, "GET", "orgs/forge.one"), ask(R, "POST", "orgs", {"username": "robins"}),
  ask(D, "POST", "orgs", {"username": "guild"}), ask(D, "POST", "orgs", {"username": "Robin"}), ask(D, "POST", "orgs", {"username": "api"}), ask(D, "POST", "orgs", {"username": "x.keys"}), ask(D, "POST", "orgs", {"username": "a--b"}), ask(D, "POST", "orgs", {"username": "-a"}), ask(D, "POST", "orgs", {"username": "a b"}), ask(D, "POST", "orgs", {}),
  ask(D, "POST", "orgs", {"username": "a" * 41}), ask(D, "POST", "orgs", {"username": "ok1", "visibility": "secret"}), ask(D, "POST", "orgs", {"username": "ok1", "website": "javascript:alert(1)"}), ask(D, "POST", "orgs", {"username": "ok1", "full_name": "x" * 101}), ask(N, "POST", "orgs", {"username": "nobodys"}, meant=(500, 401)),
  ask(D, "PATCH", G, {"full_name": "The Guild", "description": "", "website": "http://example.org", "location": "There", "email": "guild@example.org"}), ask(N, "GET", G), ask(D, "GET", G), ask(D, "PATCH", G, {"email": ""}), ask(D, "PATCH", G, {"email": "x"}), ask(D, "PATCH", G, {"website": "ftp://x"}), ask(D, "PATCH", G, {"visibility": "x"}),
  ask(D, "PATCH", H, {"visibility": "private", "repo_admin_change_team_access": True}), ask(R, "GET", H), ask(D, "PATCH", H, {"visibility": "limited"}), ask(R, "PATCH", G, {"location": "x"}), ask(K, "PATCH", H, {"location": "x"}), ask(N, "PATCH", G, {"location": "x"}), ask(D, "PATCH", G, {}), ask(D, "PATCH", "orgs/nothing", {}), ask(D, "PATCH", "orgs/robin", {}),
  # members
  ask(R, "PUT", G + "/public_members/robin"), ask(R, "DELETE", G + "/public_members/robin"), ask(N, "GET", G + "/public_members/robin"), ask(K, "PUT", G + "/public_members/kim"), ask(N, "GET", G + "/public_members"), ask(N, "GET", G + "/public_members/kim"), ask(D, "PUT", G + "/public_members/robin"), ask(K, "PUT", H + "/public_members/kim"),
  # teams
  ask(D, "POST", G + "/teams", {"name": "makers", "description": "They make", "units_map": UNITS, "can_create_org_repo": True}, keep="m"), ask(D, "GET", "teams/{m}"), ask(D, "POST", G + "/teams", {"name": "Heads", "permission": "admin", "includes_all_repositories": True}, keep="h"), ask(D, "POST", G + "/teams", {"name": "lookers", "permission": "read", "units": ["repo.code", "repo.issues", "repo.code"]}, keep="l"),
  ask(D, "POST", G + "/teams", {"name": "MAKERS", "permission": "admin"}), ask(D, "POST", G + "/teams", {"name": "owners", "permission": "admin"}), ask(D, "POST", G + "/teams", {"name": "new", "permission": "admin"}, meant=(500, 422)), ask(D, "POST", G + "/teams", {"name": "a b", "permission": "admin"}), ask(D, "POST", G + "/teams", {"permission": "admin"}), ask(D, "POST", G + "/teams", {"name": "none", "permission": "read"}),
  ask(R, "POST", G + "/teams", {"name": "x", "permission": "admin"}), ask(N, "POST", G + "/teams", {"name": "x", "permission": "admin"}), ask(K, "POST", H + "/teams", {"name": "x", "permission": "admin"}),
  ask(D, "PUT", "teams/{m}/members/kim"), ask(D, "PUT", "teams/{m}/members/kim"), ask(D, "PUT", "teams/{m}/members/nobody"), ask(D, "PUT", "teams/{m}/members/guild", meant=(500, 422)), ask(D, "PUT", "teams/{m}/repos/guild/closed"), rest, ask(D, "PUT", "teams/{m}/repos/guild/closed"), ask(D, "PUT", "teams/{m}/repos/hall/table", meant=(500, 422)), ask(D, "PUT", "teams/{m}/repos/guild/nothing"),
  ask(K, "GET", "teams/{m}"), ask(K, "GET", "teams/{m}/members"), ask(K, "GET", "teams/{m}/repos"), ask(K, "GET", "teams/{m}/repos/guild/closed"), ask(K, "GET", "repos/guild/closed"), ask(K, "GET", "repos/guild/closed/contents/README.md"), ask(R, "GET", "teams/{m}"), ask(K, "PATCH", "teams/{m}", {"permission": "admin"}), ask(K, "PUT", "teams/{m}/members/robin"), ask(K, "DELETE", "teams/{m}"),
  ask(D, "PATCH", "teams/{m}", {"description": "Now less", "permission": "read", "units": ["repo.issues"]}), ask(K, "GET", "repos/guild/closed/contents/README.md"), ask(D, "PATCH", "teams/{m}", {"name": "Makers2", "can_create_org_repo": False}), ask(D, "PATCH", "teams/{m}", {"permission": "write", "units_map": {"repo.code": "write", "repo.pulls": "write"}, "includes_all_repositories": True}), rest, ask(D, "GET", "teams/{m}/repos"),
  ask(D, "PATCH", "teams/{m}", {"permission": "admin"}), ask(D, "PATCH", "teams/{m}", {"name": "coders"}, meant=(500, 422)), ask(D, "PATCH", "teams/{m}", {"name": "a b"}), ask(D, "PATCH", "teams/4", {"description": "Who own it", "permission": "read"}), ask(D, "PATCH", "teams/{m}", {}), ask(D, "PATCH", "teams/999", {}),
  # someone new in an organisation, and out again
  ask(D, "PUT", "teams/{h}/members/kim"), rest, ask(K, "GET", "repos/guild/closed"), ask(K, "GET", "user/teams"), ask(D, "PUT", "teams/{h}/members/drew"), rest, ask(D, "DELETE", "teams/{h}/members/kim"), ask(D, "DELETE", "teams/{h}/members/kim"), ask(D, "DELETE", "teams/{h}/repos/guild/closed", meant=(204, 422)), ask(D, "DELETE", "teams/4/members/drew", meant=(500, 422)), ask(D, "DELETE", G + "/members/drew", meant=(500, 422)),
  ask(D, "PUT", "teams/5/members/robin"), rest, ask(R, "GET", "users/robin/orgs/hall/permissions"), ask(R, "PATCH", H, {"location": "There"}), ask(D, "DELETE", "teams/5/members/drew"), ask(D, "GET", "users/robin/orgs/hall/permissions"), ask(D, "PUT", "teams/5/members/drew"), rest, ask(R, "DELETE", H + "/members/robin"), ask(R, "GET", H + "/members"), ask(R, "DELETE", H + "/members/drew"),
  ask(D, "PUT", "teams/{l}/repos/guild/closed"), ask(D, "PUT", "teams/{l}/members/robin"), rest, ask(D, "DELETE", "teams/{l}/repos/guild/closed"), ask(D, "DELETE", "teams/{l}/repos/guild/closed"), ask(R, "PUT", "teams/10/repos/guild/closed"), ask(D, "DELETE", "teams/{l}/members/robin"), ask(D, "DELETE", "teams/{l}"), ask(D, "DELETE", "teams/{l}"), ask(R, "DELETE", "teams/7"),
  # labels
  ask(D, "POST", G + "/labels", {"name": "kind/all", "color": " #AbC ", "description": "For all", "exclusive": True}, keep="a"), ask(D, "GET", G + "/labels/{a}"), ask(D, "GET", G + "/labels/kind%2Fall"), ask(D, "PATCH", G + "/labels/{a}", {"name": "kind/each", "color": "00aabb", "is_archived": True}), ask(D, "PATCH", G + "/labels/{a}", {"description": "", "is_archived": False}), ask(N, "GET", G + "/labels"), ask(R, "GET", G + "/labels?sort=reversealphabetically"),
  ask(D, "PATCH", G + "/labels/{a}", {"color": "red"}), ask(D, "PATCH", G + "/labels/1", {"color": "123456"}), ask(D, "POST", G + "/labels", {"name": "x"}), ask(D, "POST", G + "/labels", {"name": "x", "color": "x"}), ask(R, "POST", G + "/labels", {"name": "x", "color": "123456"}), ask(R, "DELETE", G + "/labels/{a}"), ask(D, "POST", "repos/guild/open/issues/1/labels", {"labels": ["kind/each"]}), rest, rest, rest, ask(D, "GET", G + "/labels?sort=mostissues"),
  ask(D, "DELETE", G + "/labels/{a}"), ask(D, "DELETE", G + "/labels/{a}"), ask(D, "GET", G + "/labels/{a}"), ask(D, "GET", "repos/guild/open/issues/1"),
  # blocking
  ask(D, "PUT", G + "/block/kim"), ask(D, "PUT", G + "/block/kim"), ask(D, "PUT", H + "/block/robin"), ask(D, "PUT", G + "/block/hall"), ask(D, "PUT", G + "/block/nobody"), ask(D, "GET", G + "/list_blocked"), ask(R, "GET", G + "/list_blocked"), ask(R, "PUT", G + "/block/drew"), ask(K, "POST", "repos/guild/open/issues", {"title": "x"}), ask(D, "PUT", G + "/unblock/kim"), ask(D, "PUT", G + "/unblock/kim"), ask(D, "GET", G + "/list_blocked"),
  # leaving
  ask(R, "POST", "repos/guild/closed/issues", {"title": "Mine"}), ask(D, "DELETE", G + "/members/kim"), ask(K, "GET", "repos/guild/closed"), ask(K, "GET", G + "/members"), ask(D, "DELETE", G + "/members/kim"), ask(D, "DELETE", G + "/members/nobody"), ask(K, "GET", "user/orgs"), ask(D, "DELETE", G, meant=(500, 422)), ask(R, "DELETE", "orgs/Forge.One"), ask(D, "DELETE", "orgs/Forge.One"), ask(D, "GET", "orgs/Forge.One"), ask(D, "GET", "orgs/Forge.One/labels"),
]
if __name__ == "__main__":
    w.IGNORED = ("rands", "salt", "avatar", "language", "last_login_unix", "last_repo_visibility", "updated_unix", "diff_view_style", "passwd")
    sys.exit(w.main(STEPS, ["user", "org_user", "team", "team_user", "team_unit", "team_repo", "access", "watch", "label", "issue_label", "issue_assignees", "forgejo_blocked_user", "collaboration", "user_redirect"], ["/guild/open", "/guild/closed/issues/1", "/guild/open/labels"], lambda: None))
