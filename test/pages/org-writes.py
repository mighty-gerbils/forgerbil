#!/usr/bin/env python3
"""org-writes.py [-v]: writes.py for the organisations' own pages: making one, its settings, members, teams, their repositories, labels,
blocking, following, deleting. After tools/ref-copy.sh and a fresh port, with guild, hall and cellar in the data (test/data/make-orgs.py)."""
import importlib.util, os, re, sys, urllib.parse
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("rw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "release-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w = m.w; D, R, K, N = m.D, m.R, "kim", None; sent, get = m.sent, m.get; G = "/org/guild"
def words(body):                             # what a page says went wrong, and which fields it marks
    flash = re.findall(r'(?s)<div[^>]*flash-message[^>]*>.*?</div>', body); marks = re.findall(r'(?s)<div class="[^"]*\bfield error[^"]*"[^>]*>.*?name="([^"]*)"', body)
    return "(a page) " + " | ".join(re.sub(r"\s+", " ", re.sub(r"<[^>]*>", "", x)).strip() for x in flash) + " marked: " + " ".join(sorted(set(marks)))
m.words = words
label = w.LABEL; w.LABEL = lambda folder, text: re.sub(r">\s+<", "><", re.sub(r"\s+", " ", label(folder, text.replace("+", " "))))
def id_of(table, where): return lambda base: m.ask(base, f"SELECT max(id) FROM {table} WHERE {where}") or "0"
team_id = lambda org, name: id_of("team", f"lower_name = '{name}' AND org_id = (SELECT id FROM {USER} WHERE lower_name = '{org}')"); USER = '"user"'
repo_id = lambda name: id_of("repository", f"lower_name = '{name}'"); label_id = lambda name: id_of("label", f"name = '{name}' AND org_id > 0")
def create(name, who=D, meant=None, **k): return sent(who, "/org/create", {"org_name": name, "visibility": "0", "repo_admin_change_team_access": "on", **k}, meant)
def options(org="guild", who=D, meant=None, **k): return sent(who, f"/org/{org}/settings", {"name": org, "full_name": "", "email": "", "description": "", "website": "", "location": "", "visibility": "0", "max_repo_creation": "-1", **k}, meant)
def member(action, uid=None, org="guild", who=D, meant=None, **k): return sent(who, f"/org/{org}/members/action/{action}", {**({"uid": uid} if uid else {}), **k}, meant)
def add(uname, *teams, org="guild", who=D, meant=None): return sent(who, f"/org/{org}/members/action/add", [("uid", "1"), ("uname", uname), *((f"team_{t}", "on") for t in teams)], meant)
def team(path, who=D, org="guild", meant=None, **k): return sent(who, f"/org/{org}/teams/{path}", k, meant)
def form(name, where="new", who=D, org="guild", meant=None, units={}, **k): return sent(who, f"/org/{org}/teams/{where}", [("team_name", name)] + list({"description": "", "permission": "read", "repo_access": "specified", **k}.items()) + [(f"unit_{a}", b) for a, b in units.items()], meant)
def labels(action, who=D, org="guild", meant=None, **k): return sent(who, f"/org/{org}/settings/labels/{action}", k, meant)
def block(uname, who=D, org="guild", meant=None): return sent(who, f"/org/{org}/settings/blocked_users/block", {"uname": uname}, meant)
ALL = {str(n): "2" for n in (1, 2, 3, 4, 5, 8, 9, 10)}
STEPS = [
  # making one
  create("newer"), create("Quiet", visibility="2"), create("Half", R, visibility="1", repo_admin_change_team_access=""), create("newer"), create("DREW"), create(""), create("x" * 41), create("a b"), create("a--b"), create("-a"), create("a."), create("<b>"), create("ü"), create("explore"), create("api"), create("a.keys"), create("a.png"), create("x.y_z"), create("x" * 40, K),
  sent(D, "/org/create", {"org_name": "bare"}), get(D, "/org/newer/dashboard"), get(R, "/Quiet"), get(N, "/Half"), get(R, "/org/Half/settings"), get(K, "/org/Half/settings"),
  # its settings
  options(full_name="The <i>Guild</i> &amp;", email="new@example.test", description="Makes *things* at https://example.test\n<script>x</script>", website="https://example.test/a?b=1&c=2#d", location="Größe ☂", max_repo_creation="5", repo_admin_change_team_access="on"), get(N, "/guild"),
  options(full_name="x" * 101), options(email="x"), options(email="a@b\r\nBcc: c@example.test"), options(description="x" * 256), options(website="javascript:alert(1)"), options(website="nothing"), options(website="https://e.test/" + "x" * 255), options(location="x" * 51), options(max_repo_creation="-7"), options(max_repo_creation=""),
  options(full_name="ü" * 100, description="ü" * 255, location="ü" * 50), options("Half", R, visibility="0", max_repo_creation="99", full_name="  Half  "), options("Half", K), options("Quiet", visibility="1"), options("hall", visibility="2"), options("hall", visibility="1"), options("cellar", visibility="2", location="Below"),
  options(name="", meant=(200, 200)), sent(D, G + "/settings", {"name": "a b", "visibility": "0"}), sent(D, G + "/settings", {"name": "x" * 41, "visibility": "0"}),
  # its members
  member("private", "2"), member("public", "2"), member("public", "2", who=R), member("private", "2", who=R), member("public", "7", who=R), member("private", "1", who=K), member("public", "1"), member("public", "999"), member("private", "x"), member("private"), member("nothing", "2", meant=(200, 404)), member("public", "2", who=N),
  add("robin", "7"), add("nobody", "7"), add("guild", "7"), add("", "7"), add("drew", "7"), add("robin", "11", org="newer"), add("robin", org="hall"), add("robin", "5", org="hall"), add("kim", "5", who=R, org="hall"), add("kim", "7", org="hall"), add("kim", "7", who=K), add("KIM", "6", "11", org="cellar"),
  member("remove", "2", org="hall"), member("remove", "1", org="newer"), member("remove", "999"), member("remove"), member("remove", "2", who=K), member("remove", "7", org="cellar"), member("leave", "2", who=K, org="cellar", meant=(404, 404)), get(R, "/org/hall/members"),
  # teams
  form("Makers", units={"1": "2", "2": "1", "6": "1", "9": "2"}), form("Leaders", permission="admin", repo_access="all", can_create_org_repo="true", description="They *lead*", units=ALL), form("All", repo_access="all", units={"1": "1"}), form("Nobody", meant=None), form("makers"), form("", units={"1": "1"}), form("x" * 256, units={"1": "1"}), form("a b", units={"1": "1"}), form("a/b", units={"1": "1"}), form("new", units={"1": "1"}, meant=(500, 200)),
  form("long", description="x" * 256, units={"1": "1"}), form("Odd", units={"1": "9", "2": "x", "99": "2"}), form("robin's", who=R, units={"1": "1"}), form("mine", org="Half", who=R, units={"1": "2"}), form("mine", org="Half", who=K, units={"1": "2"}),
  form("Makers", "makers/edit", units={"1": "1", "3": "2"}), form("Smiths", "makers/edit", description="Now smiths", units={"1": "2", "4": "2", "5": "1"}), form("coders", "smiths/edit", units={"1": "1"}), form("", "smiths/edit", units={"1": "1"}), form("Smiths", "smiths/edit"), form("Smiths", "smiths/edit", permission="admin", units=ALL), form("Smiths", "smiths/edit", repo_access="all", units={"1": "1"}), form("Smiths", "smiths/edit", units={"1": "1"}),
  form("Other", "owners/edit", description="The owners", units={"1": "1"}), form("coders", "nothing/edit", units={"1": "1"}), form("coders", "coders/edit", who=R, units={"1": "1"}), form("coders", "coders/edit", repo_access="all", units={"1": "2", "2": "2"}),
  team("smiths/action/add", uname="robin"), team("smiths/action/add", uname="robin"), team("smiths/action/add", uname="kim"), team("smiths/action/add", uname="nobody"), team("smiths/action/add", uname="hall"), team("smiths/action/add", uname=""), team("smiths/action/join"), team("smiths/action/join", page="team"), team("all/action/join", page="home"), team("leaders/action/join", who=K),
  team("smiths/action/leave"), team("smiths/action/remove", uid="7"), team("smiths/action/remove", uid="7"), team("smiths/action/remove", uid="x"), team("smiths/action/remove"), team("triage/action/leave", who=K), team("owners/action/leave"), team("owners/action/remove", uid="1"), team("owners/action/add", uname="robin"), team("owners/action/remove", uid="1"), team("owners/action/add", uname="drew", who=R), team("owners/action/leave", who=R),
  team("owners/action/add", uname="kim", org="cellar"), team("owners/action/leave", org="cellar", who=K), team("smiths/action/nothing", meant=(303, 404)), team("smiths/action/add", uname="kim", who=N), team("nothing/action/add", uname="kim"),
  team("smiths/action/repo/add", repo_name="open"), team("smiths/action/repo/add", repo_name="open"), team("smiths/action/repo/add", repo_name="guild/closed"), team("smiths/action/repo/add", repo_name="nothing"), team("smiths/action/repo/add", repo_name=""), team("smiths/action/repo/add", repo_name="table"), team("smiths/action/repo/add", repo_name="closed", who=R),
  team("smiths/action/repo/remove", repoid=repo_id("open")), team("smiths/action/repo/remove", repoid=repo_id("table"), meant=(303, 303)), team("smiths/action/repo/remove", repoid="999", meant=(303, 303)), team("smiths/action/repo/addall"), team("smiths/action/repo/addall"), team("smiths/action/repo/removeall"), team("triage/action/repo/removeall"), team("smiths/action/repo/nothing", meant=(303, 404)),
  get(R, G + "/teams/smiths"), get(K, G + "/teams/smiths"), get(D, G + "/teams/smiths/repositories"), team("all/delete"), team("all/delete"), team("coders/delete", who=R), team("coders/delete"), get(R, "/guild/closed"),
  # labels
  labels("new", title="kind/one", description="A :bulb:", color="#ABC", exclusive="on"), labels("new", title="", color="#ABC"), labels("new", title="x" * 51, color="#ABC"), labels("new", title="y", color="red", meant=(500, 303)), labels("new", title="y", color=""), labels("new", title="z", color="#aabbcc", description="d" * 201), labels("new", title="r", color="#aabbcc", who=R), labels("new", title="<b>", color="aabbcc"),
  labels("edit", id=label_id("<b>"), title="bold", color="#112233", is_archived="on"), labels("edit", id="1", title="drew's", color="#112233"), labels("edit", id="999", title="x", color="#112233"), labels("delete", id=label_id("bold")), labels("delete", id="1", meant=(200, 200)), labels("delete", id="999", meant=(200, 200)),
  labels("initialize", template_name="Default", org="hall"), labels("initialize", template_name="Advanced", org="cellar"), labels("initialize", template_name="../x"), labels("initialize", template_name="", meant=(303, 303)),
  # following, blocking
  *[sent(x, f"/{o}?action={a}") for x, o, a in ((R, "guild", "follow"), (R, "guild", "follow"), (K, "guild", "follow"), (K, "guild", "unfollow"), (K, "guild", "unfollow"), (N, "guild", "follow"), (R, "hall", "follow"))],
  sent(R, "/guild?action=nothing", meant=(200, 400)), block("kim"), block("kim"), block("drew"), block("nobody", meant=(500, 303)), block("robin", who=R), get(K, "/guild"), block("robin", org="Half", who=R), sent(D, G + "/settings/blocked_users/unblock", {"user_id": "7"}), sent(D, G + "/settings/blocked_users/unblock", {"user_id": "7"}), sent(R, G + "/settings/blocked_users/unblock", {"user_id": "7"}), block("kim"),
  # deleting
  sent(D, "/org/newer/settings/delete", {"org_name": "other"}), sent(D, "/org/newer/settings/delete", {}), sent(D, G + "/settings/delete", {"org_name": "guild"}), sent(R, "/org/newer/settings/delete", {"org_name": "newer"}), sent(D, "/org/newer/settings/delete", {"org_name": "newer"}), get(D, "/newer"), sent(R, "/org/Half/settings/delete", {"org_name": "Half"}), create("newer"),
]
TABLES = "user org_user team team_user team_unit team_repo team_invite access watch follow star label forgejo_blocked_user repository action issue_assignees collaboration notification user_redirect email_address".split()
PAGES = ["/", "/guild", "/cellar", "/Quiet", "/newer", "/bare", "/org/create", *(f"/org/{o}{p}" for o in ("guild", "hall", "cellar", "Quiet") for p in ("/members", "/teams", "/dashboard", "/settings", "/settings/labels", "/settings/blocked_users", "/settings/delete", "/teams/owners")), G + "/teams/smiths", G + "/teams/smiths/edit", G + "/teams/leaders/edit", G + "/teams/leaders/repositories", G + "/teams/odd/edit", "/guild/open/labels", "/user/settings/organization"]
fetched = w.compare.fetch; w.compare.fetch = lambda o, base, path: (lambda r: (*r[:2], w.compare.org_left_out(D, path, r[2])))(fetched(o, base, path))
w.BY_ID = w.BY_ID + ["user", "team"]; was = w.rows
def kept(folder, table):                     # chance; and hall was hidden and shown again, which for Forgejo is a change of its repositories
    if table == "repository": return [r.replace('"updated_unix": "now"', '"updated_unix": "a time"') if '"owner_name": "hall"' in r else re.sub(r'"num_watches": \d+, ', "", r) if '"id": 12,' in r else r for r in was(folder, table)]
    if table == "watch": return [r for r in was(folder, table) if (w.json.loads(r)["repo_id"], w.json.loads(r)["user_id"]) != (12, 2)]   # robin lost guild/closed with a team: Forgejo goes on watching it for them
    if table != "user": return was(folder, table)
    return [w.json.dumps({k: v for k, v in w.json.loads(r).items() if k not in ("salt", "rands", "passwd", "last_repo_visibility")}, sort_keys=True) for r in was(folder, table)]
w.rows = kept
if __name__ == "__main__": sys.exit(w.main(STEPS, TABLES, PAGES))
