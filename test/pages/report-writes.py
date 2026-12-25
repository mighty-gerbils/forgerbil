#!/usr/bin/env python3
"""report-writes.py [-v]: writes.py for reporting content to the administrators, what these do about it, and for inviting people into teams: by
name, by address, taken, declined, with the mails. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/report.ini, and
test/data/make-orgs.py in the reference. The updated_at of the API's changes too."""
import importlib.util, json, os, re, subprocess, sys, time
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
m = load("mail-writes"); w, a = m.w, m.f; mails = m.mails; D, R, K, N = "drew", "robin", "kim", None; T = "/drew/talk"
api = load("api-writes"); api.w = w; ask = api.ask
def report(who, kind, id, category="2", remarks="This is spam, and nothing but spam."): return w.post(who, "/report_abuse", {"content_id": str(id), "content_type": str(kind), "abuse_category": category, "remarks": remarks}, "form")
def act(who, kind, id, report="", content=""): return w.post(who, "/admin/abuse_reports/act", {k: str(v) for k, v in (("content_type", kind), ("content_id", id), ("report_action", report), ("content_action", content)) if v != ""}, "form")
def db(base, sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", sql], capture_output=True, text=True).stdout.strip()
MA = "/admin/moderation/reports"
def seen(path, who=D):                       # a page in the middle of it, without what differs by server
    def step(base):
        st, ct, body = w.compare.fetch(o(base, who), base, path); body = body.decode("utf8", "replace"); body = body[body.find('role="main"'):body.find("page-footer")]
        body = re.sub(r"localhost:\d+", "HOST", re.sub(r"[0-9a-f]{32}\b|/org/invite/[\w-]+", "TOKEN", re.sub(r'datetime="[^"]*"[^>]*>[^<]*|date="[^"]*"[^>]*>[^<]*|20\d\d-\d\d-\d\d \d\d:\d\d:\d\d [+-]\d{4} [A-Z]+', "TIME", body)))
        if path == MA: p = re.split(r'(?=<div class="flex-item report")', re.sub(r"(\s*</div>)+\s*(<footer class=\")?$", "", body)); body = p[0] + "".join(sorted(re.sub(r"(\s*</div>)+\s*$", "", re.sub(r"\s+", " ", x)) + " " for x in p[1:]))   # several of one second come in any order
        return (st, None, None, "\n".join(x for x in (re.sub(r"\s+", " ", l).strip() for l in re.sub(r">\s*<", ">\n<", body).split("\n")) if x))
    step.__doc__ = f"{who} sees {path}"; return step
openers = {}
def o(base, who): return openers.get((base, who)) or openers.setdefault((base, who), w.signed(base, who))
C = lambda base: db(base, "SELECT max(id) FROM comment WHERE type = 0 AND poster_id = 2")   # robin's last remark
def token(base, where="1 = 1"): return db(base, f"SELECT token FROM team_invite WHERE {where} ORDER BY id DESC LIMIT 1")
def invited(who, method, rest="", form=None, where="1 = 1"):
    def step(base):
        t = token(base, where) or "nothing"; st, ct, loc, body = w.send(o(base, who), base, method, f"/org/invite/{t}{rest}", form, "form")
        return (st, None, re.sub(r"/org/invite/[\w-]+", "/org/invite/TOKEN", loc or ""), "") if st != 405 else (404, None, "", "")
    step.__doc__ = f"{who} {method} invitation{rest} {form} where {where}"; return step
def team(org, name, action, who=D, **f): return w.post(who, f"/org/{org}/teams/{name}/action/{action}", f, "form")
def invite_id(base): return db(base, "SELECT max(id) FROM team_invite")
I = "repos/drew/talk/issues"
def no_copy(base):                           # the port keeps a copy of a reported organisation that is deleted, as of all else; Forgejo forgets to
    if base == w.OURS: db(base, "DELETE FROM abuse_report_shadow_copy WHERE id IN (SELECT shadow_copy_id FROM abuse_report WHERE content_type = 1 AND content_id = 9); UPDATE abuse_report SET shadow_copy_id = NULL WHERE content_type = 1 AND content_id = 9")
    return (0, None, None, "")
def letters(base):
    x = mails(base)
    if not x[3]: time.sleep(2); x = mails(base)     # Forgejo's may take a moment
    return (*x[:3], re.sub(r"(%2F|/)org(%2F|/)invite(%2F|/)[\w-]+", "INVITE", x[3]))
STEPS = [
  # who reports what
  seen("/report_abuse?type=user&id=2"), seen("/report_abuse?type=comment&id=1"), seen("/report_abuse?type=dance&id=1"), seen("/report_abuse?type=repo&id=x"), w.post(N, "/report_abuse", {"content_id": "1"}, "form"),
  report(K, 1, 2), report(K, 1, 2), report(K, 1, 7), report(K, 1, 999), report(K, 1, 8, "3"), report(K, 2, 14), report(R, 2, 15), report(K, 3, 999), report(K, 4, 999), report(K, 5, 1), report(K, 0, 1),
  report(K, 3, 2, "", ""), report(K, 3, 2, "2", "short"), report(K, 3, 2, "2", "x" * 501), report(K, 3, 2, "", "Long enough to be taken as words."), seen("/report_abuse?type=user&id=2", K),
  w.post(R, f"{T}/issues/2/comments", {"content": "Buy **this** now"}), w.post(R, f"{T}/issues/2/comments", {"content": "And that"}), w.post(K, "/report_abuse", {"content_id": C, "content_type": "4", "abuse_category": "4", "remarks": "Selling things where it isn't allowed."}, "form"),
  report(K, 3, 5), report(R, 3, 5, "1", "Something else is wrong with it."), report(K, 3, 30), report(K, 3, 6), report(K, 2, 1), report(K, 1, 9), seen(MA), seen(MA, R), seen(MA + "/type/3/id/5"), seen(MA + "/type/1/id/2"), seen(MA + "/type/2/id/1"), seen(MA + "/type/1/id/99"), seen(MA + "/type/9/id/1"),
  # changing it keeps a copy
  w.post(D, f"{T}/issues/5/title", {"title": "Another title"}), w.post(D, f"{T}/issues/5/content", {"content": "Other words", "content_version": "0"}), lambda base: (w.send(o(base, R), base, "POST", f"{T}/comments/1", {"content": "x", "content_version": "0"}, "form")[0], None, None, ""),   # nothing to be changed: a 204
  lambda base: (0, None, None, str(w.send(o(base, R), base, "POST", f"{T}/comments/{C(base)}", {"content": "Something decent", "content_version": "0"}, "form")[0])),
  w.post(D, "/drew/sample/settings", {"action": "update", "repo_name": "sample", "description": "Other words", "website": ""}, "form"), w.post(R, "/user/settings", {"full_name": "Someone Else", "description": "", "website": "", "location": "", "pronouns": "", "visibility": "0"}, "form"),
  seen(MA + "/type/3/id/5"), seen(MA + "/type/1/id/2"), w.post(D, f"{T}/issues/6/delete", {}), seen(MA + "/type/3/id/6"), seen(MA),
  # and what administrators do
  act(R, 3, 5, 1), act(D, 3, 5), act(D, 9, 5, 1), act(D, 3, 0, 1), act(D, 3, 5, 7), act(D, 3, 5, 1, 9), act(D, 3, 5, 1), act(D, 3, 30, 2), act(D, 1, 1, "", 1), act(D, 1, 1, 1, 2), act(D, 1, 8, "", 1), act(D, 1, 2, "", 1), act(D, 1, 2, "", 1), seen(MA),
  lambda base: (0, None, None, w.send(o(base, D), base, "POST", "/admin/abuse_reports/act", {"content_type": "4", "content_id": C(base), "report_action": "1", "content_action": "5"}, "form")[3].decode().strip()),
  w.post(D, "/admin/users/2/edit", {"login_type": "0-0", "login_name": "", "source_id": "0", "user_name": "robin", "full_name": "Someone Else", "email": "robin@example.test", "active": "on", "allow_create_organization": "on", "max_repo_creation": "-1", "language": "en-US"}, "form"),
  act(D, 1, 9, 1, 2), no_copy, seen(MA), letters,
]
def again(base): openers.pop((base, R), None); return (0, None, None, "")
STEPS += [again,
  # inviting: kim is in guild already, robin not in cellar
  team("cellar", "keepers", "add", uname="robin"), letters, team("cellar", "keepers", "add", uname="robin"), team("cellar", "keepers", "add", uname="drew"), team("cellar", "keepers", "add", uname="Somebody@Example.test"), letters, team("cellar", "keepers", "add", uname="somebody@example.test"),
  team("cellar", "keepers", "add", uname="nobody at all"), team("cellar", "keepers", "add", who=R, uname="kim"), team("guild", "coders", "add", uname="kim"), seen("/org/cellar/teams/keepers"),
  invited(R, "GET", where="invited_id = 2"), invited(K, "GET", where="invited_id = 2"), invited(K, "POST", where="invited_id = 2", form={}), invited(R, "GET", "/decline", where="invited_id = 2"), invited(R, "POST", "/decline", form={}, where="invited_id = 2"),
  w.post(D, "/org/cellar/members/action/add", {"uid": "2", "uname": "robin"}, "form"), w.post(D, "/org/cellar/members/action/add", {"uid": "2", "uname": "robin", "team_11": "on", "team_6": "on"}, "form"), w.post(D, "/org/cellar/members/action/add", {"uid": "2", "uname": "robin", "team_11": "on"}, "form"), letters, seen("/org/cellar/members"),
  ask("all", "PUT", "teams/11/members/robin"), ask("all", "PUT", "teams/11/members/kim"), letters, ask("all", "GET", "teams/11/members"),
  invited(R, "POST", form={"hide_membership": "on"}, where="invited_id = 2 AND team_id = 6"), invited(R, "POST", form={}, where="invited_id = 2"), invited(K, "POST", form={}, where="email = 'somebody@example.test'"), invited(K, "GET", where="invited_id = 7"),
  lambda base: (0, None, None, str(w.send(o(base, D), base, "POST", "/org/cellar/teams/keepers/action/remove_invite", {"iid": invite_id(base)}, "form")[:3])), seen("/org/cellar/teams/keepers"), seen("/cellar", R),
  # a time of its own
  ask("all", "PATCH", I + "/8", {"title": "Then", "updated_at": "2026-12-23T10:00:00Z"}), ask("robin-all", "PATCH", I + "/8", {"body": "x", "updated_at": "2026-12-23T10:00:00Z"}), ask("all", "PATCH", I + "/8", {"body": "New", "updated_at": "2020-01-01T10:00:00Z"}), ask("all", "PATCH", I + "/8", {"body": "New", "updated_at": "2040-01-01T10:00:00Z"}),
]
def past(base):                              # whenever the data was made
    if base not in api.kept: api.kept[base] = 1; db(base, "UPDATE issue SET created_unix = 1700000000 WHERE \"index\" IN (8, 9) AND repo_id = (SELECT repo_id FROM issue WHERE id = 1)")
    return (0, None, None, "")
t = lambda s: {"updated_at": f"2024-05-06T07:08:0{s}Z"}
STEPS += [past, ask("all", "PATCH", I + "/8", {"title": "Long ago", "body": "In other words, #7", "state": "closed", "milestone": 1, **t(1)}), ask("all", "PUT", I + "/8/labels", {"labels": [1], **t(2)}), ask("all", "DELETE", I + "/8/labels/1", t(3)), ask("all", "POST", I + "/8/labels", {"labels": [3], **t(4)}), ask("all", "DELETE", I + "/8/labels", t(5)),
  ask("all", "POST", I + "/9/comments", {"body": "Said then, #7", **t(6)}, keep="c"), ask("all", "PATCH", I + "/comments/{c}", {"body": "Said a moment later", **t(7)}), ask("robin-all", "POST", I + "/9/comments", {"body": "no", **t(6)}), ask("all", "GET", I + "/9"), ask("all", "GET", I + "/8"),
]
STEPS = [s for s in STEPS if s]
def rows(folder, table, was=w.rows):          # tokens are chance; a copy's JSON has times in it
    l = [json.loads(r) for r in was(folder, table)]
    for r in l:
        if table == "user" and r["login_type"] == 1: r["login_type"] = 0    # a password of their own, either way
        if table == "team_invite": r["token"] = "x"; r["expiry_unix"] = 0
        if table == "abuse_report_shadow_copy": r["raw_value"] = {k: v if not k.endswith("Unix") else "x" for k, v in json.loads(r["raw_value"]).items()}
    return [json.dumps(r, sort_keys=True) for r in l]
w.rows = rows
PAGES = [f"{T}/issues/{n}" for n in (2, 5, 8, 9)] + ["/cellar", "/org/cellar/members", "/guild", "/drew/sample"]
if __name__ == "__main__":
    w.BY_ID = w.BY_ID + ["abuse_report", "abuse_report_shadow_copy"]
    sys.exit(w.main(STEPS, ["abuse_report", "abuse_report_shadow_copy", "team_invite", "team_user", "org_user", "issue", "comment", "user", "milestone", "label", "issue_content_history"], PAGES))
