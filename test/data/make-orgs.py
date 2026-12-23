#!/usr/bin/env python3
"""make-orgs.py: organisations on the reference (localhost:3017), with teams of different rights, repositories and a third user, kim. Run once, on a
reference without them, then make-tokens.py. guild is public, hall for whoever is signed in, cellar for its members."""
import base64, json, sys, urllib.error, urllib.request
B = "http://localhost:3017/api/v1"; b64 = lambda s: base64.b64encode(s.encode()).decode()
def call(method, path, body=None, who="drew"):
    try:
        with urllib.request.urlopen(urllib.request.Request(B + path, None if body is None else json.dumps(body).encode(), {"Authorization": "Basic " + b64(who + ":reference-Pass1"), "Content-Type": "application/json"}, method=method), timeout=30) as r: t = r.read(); return json.loads(t) if t else None
    except urllib.error.HTTPError as e: sys.exit(f"{method} {path}: {e.code} {e.read()[:200]}")
call("POST", "/admin/users", {"username": "kim", "email": "kim@example.test", "password": "reference-Pass1", "must_change_password": False})
for name, seen, more in (("guild", "public", {"full_name": "The <Guild>", "description": "Makes *things*", "website": "https://example.test/guild", "location": "Here", "email": "guild@example.test"}), ("hall", "limited", {}), ("cellar", "private", {"repo_admin_change_team_access": True})):
    call("POST", "/orgs", {"username": name, "visibility": seen, **more})
def repo(org, name, private):
    call("POST", f"/orgs/{org}/repos", {"name": name, "private": private, "auto_init": True, "default_branch": "main", "readme": "Default", "description": f"{name} of {org}"}); r = f"/repos/{org}/{name}"
    call("POST", r + "/contents/side.txt", {"content": b64("side\n"), "new_branch": "side"}); call("POST", r + "/issues", {"title": f"An issue in {name}", "body": "For @robin and @kim"}); call("POST", r + "/labels", {"name": "here", "color": "#00aabb"})
    m = call("POST", r + "/milestones", {"title": "Soon"})["id"]; call("PATCH", r + "/issues/1", {"milestone": m}); call("POST", r + "/pulls", {"title": f"A change to {name}", "head": "side", "base": "main"}); call("PATCH", r + "/issues/2", {"milestone": m}); call("POST", r + "/releases", {"tag_name": "v1", "name": "First"})
for o, n, p in (("guild", "open", False), ("guild", "closed", True), ("hall", "table", False), ("cellar", "vault", False), ("cellar", "safe", True)): repo(o, n, p)
def team(org, name, members, repos, **k):
    t = call("POST", f"/orgs/{org}/teams", {"name": name, **k})["id"]
    for r in repos: call("PUT", f"/teams/{t}/repos/{org}/{r}")
    for m in members: call("PUT", f"/teams/{t}/members/{m}")
team("guild", "coders", ["robin"], ["closed"], description="Write code", units_map={"repo.code": "write", "repo.issues": "read", "repo.pulls": "write", "repo.releases": "none"})
team("guild", "triage", ["kim"], ["closed", "open"], units_map={"repo.issues": "write"})
team("guild", "readers", [], [], permission="read", units=["repo.code", "repo.issues", "repo.wiki"], includes_all_repositories=True)
team("guild", "chiefs", ["robin"], ["open"], permission="admin", can_create_org_repo=True)
team("cellar", "keepers", ["robin"], ["safe"], units_map={"repo.code": "read", "repo.releases": "read"})
call("POST", "/orgs/guild/labels", {"name": "of the guild", "color": "#112233"}); call("PUT", "/orgs/guild/public_members/robin", who="robin")
print("made")
