#!/usr/bin/env python3
"""quota-writes.py [-v]: writes.py for quota: rules, groups and who is in them by the API, what is said to be used, and all that must stop when there is no
room: files, branches, tags, releases, uploads, merges, wiki, packages, new repositories, forks, giving away, git push. After tools/ref-copy.sh and a fresh
port, both with FORGERBIL_INI=test/pages/quota.ini."""
import base64, importlib.util, json, os, re, subprocess, sys, tempfile
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("package-writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "package-writes.py")); p = importlib.util.module_from_spec(s); s.loader.exec_module(p); w = p.w
D, R, K, N = "drew", "robin", "kim", None; T, B = "drew/talk", "aGk="
def api(who, method, path, body=None, meant=None): return p.ask(who, method, "/api/v1/" + path, body, meant, words=False, Content_Type="application/json")
rule = lambda name, limit, *subjects: api(D, "POST", "admin/quota/rules", {"name": name, "limit": limit, "subjects": list(subjects)})
group = lambda name, *rules: api(D, "POST", "admin/quota/groups", {"name": name, "rules": [{"name": r} for r in rules]})
get = lambda path, who=D: w.post(who, path, None, method="GET"); sent = lambda path, form, who=D: w.post(who, path, form, "form")
only = lambda *names: api(D, "POST", "admin/users/drew/quota/groups", {"groups": list(names)})
code = lambda step: wrap(step, lambda a: (a[0], None, None, ""))   # only whether it was let through
def wrap(step, f):
    if not callable(step): return step
    def g(base): return f(step(base))
    g.__doc__ = step.__doc__; return g
def push(name, *refs):
    def step(base):
        with tempfile.TemporaryDirectory() as d:
            run = lambda *a: subprocess.run(["git", "-C", d, "-c", "user.name=x", "-c", "user.email=x@example.org", *a], capture_output=True, text=True, env={**os.environ, "GIT_TERMINAL_PROMPT": "0", "GIT_COMMITTER_DATE": "2026-01-01T00:00:00Z", "GIT_AUTHOR_DATE": "2026-01-01T00:00:00Z"})
            u = base.replace("//", f"//drew:{w.PASS}@") + "/drew/sample.git"; run("init", "-q"); run("fetch", "-q", u, "main"); run("checkout", "-q", "FETCH_HEAD"); run("commit", "-q", "--allow-empty", "-m", "x")
            r = run("push", u, *refs); return (r.returncode, None, None, "Quota exceeded" if "Quota exceeded" in r.stderr else "")
    step.__doc__ = f"push {name} {refs}"; return step
def everything(n):                          # what takes room, with names of its own each time
    return [code(api(D, "POST", f"repos/{T}/contents/new{n}.txt", {"content": B, "message": "m"})), code(api(D, "POST", f"repos/{T}/branches", {"new_branch_name": f"b{n}"})), code(api(D, "POST", f"repos/{T}/tags", {"tag_name": f"t{n}"})), code(api(D, "POST", f"repos/{T}/releases", {"tag_name": f"r{n}", "name": "r"})),
      code(p.ask(D, "POST", f"/api/v1/repos/{T}/issues/1/assets?name=a{n}.txt", p.form([], [("attachment", f"a{n}.txt", b"text")]), Content_Type=p.FORM)), code(api(D, "POST", "user/repos", {"name": f"made{n}"})), code(api(D, "POST", "repos/robin/talk/forks", {"name": f"fork{n}"})), code(api(D, "POST", "orgs/guild/repos", {"name": f"guilds{n}"})), code(api(R, "POST", f"repos/{T}/contents/robin{n}.txt", {"content": B, "message": "m"})),
      code(p.G(D, "PUT", f"/q/{n}/f", b"%d" % n)), code(p.NP(D, "PUT", f"/q{n}", p.npm(f"q{n}", "1.0.0", data=b"q%d" % n))), code(p.V(D, "POST", "/drew/q/blobs/uploads", b"")), push(f"{n}", f"HEAD:refs/heads/p{n}"), push(f"{n}", f":refs/heads/p{n}"),
      code(sent(f"/{T}/branches/_new/branch/main", {"new_branch_name": f"by-page{n}"})), code(sent(f"/{T}/settings", {"action": "description"})), code(api(D, "PATCH", f"repos/{T}", {"description": f"d{n}"})), code(api(D, "POST", f"repos/{T}/issues", {"title": f"i{n}"}))]
STEPS = [api(N, "GET", "admin/quota/rules"), api(R, "GET", "admin/quota/rules"), api(D, "GET", "admin/quota/rules"), api(D, "GET", "user/quota"), api(R, "GET", "user/quota"), api(N, "GET", "user/quota"), api(D, "GET", "user/quota/check?subject=size:all"), api(D, "GET", "user/quota/check?subject=size:none"), api(D, "GET", "user/quota/check"),
  *[api(D, "GET", f"user/quota/{x}") for x in ("attachments", "attachments?limit=1&page=2", "packages", "artifacts")], *[api(who, "GET", "orgs/guild/quota" + x) for who in (D, R, K, N) for x in ("", "/check?subject=size:git:all", "/attachments", "/packages", "/artifacts")],
  rule("small", 10, "size:all"), rule("small", 10, "size:all"), rule("odd", 10, "size:nothing"), rule("none", 5), rule("", 5, "size:all"), api(D, "POST", "admin/quota/rules", {"name": "unlimited"}), rule("free", -1, "size:all"), rule("code", -1, "size:repos:all"), rule("shut", 0, "size:repos:all", "size:git:lfs"), rule("files", 0, "size:assets:all"), rule("packed", 1, "size:assets:packages:all"), rule("issues", 0, "size:assets:attachments:issues"),
  api(R, "POST", "admin/quota/rules", {"name": "x", "limit": 1}), api(D, "GET", "admin/quota/rules/small"), api(D, "GET", "admin/quota/rules/nothing"), api(D, "PATCH", "admin/quota/rules/small", {"limit": 20}), api(D, "PATCH", "admin/quota/rules/small", {"subjects": ["size:git:all", "size:assets:all"]}), api(D, "PATCH", "admin/quota/rules/small", {"subjects": ["x"]}), api(D, "PATCH", "admin/quota/rules/small", {}), api(D, "PATCH", "admin/quota/rules/small", {"limit": 0, "subjects": ["size:all"]}),
  group("poor", "small"), group("poor"), group("rich", "free"), group("mixed", "code", "files"), group("shut", "shut"), group("packed", "packed", "code"), group("twice", "free", "free"), api(D, "POST", "admin/quota/groups", {"name": "newrule", "rules": [{"name": "born", "limit": 7, "subjects": ["size:assets:wiki"]}]}), api(D, "POST", "admin/quota/groups", {"rules": []}), api(D, "GET", "admin/quota/groups"), api(D, "GET", "admin/quota/groups/mixed"), api(D, "GET", "admin/quota/groups/nothing"),
  api(D, "PUT", "admin/quota/groups/rich/rules/none"), api(D, "PUT", "admin/quota/groups/rich/rules/none"), api(D, "PUT", "admin/quota/groups/rich/rules/nothing"), api(D, "DELETE", "admin/quota/groups/rich/rules/none"), api(D, "DELETE", "admin/quota/groups/rich/rules/none"), api(D, "PUT", "admin/quota/groups/poor/users/kim"), api(D, "PUT", "admin/quota/groups/poor/users/kim"), api(D, "PUT", "admin/quota/groups/poor/users/nobody-there"), api(D, "GET", "admin/quota/groups/poor/users"), api(K, "GET", "user/quota"), api(D, "GET", "admin/users/kim/quota"), api(K, "GET", "admin/users/kim/quota"),
  code(api(K, "POST", "user/repos", {"name": "none"})), get("/user/settings/storage_overview", K), sent("/repo/create", {"uid": "7", "repo_name": "by-page"}, K), api(D, "DELETE", "admin/quota/groups/poor/users/kim"), api(D, "DELETE", "admin/quota/groups/poor/users/kim"), code(api(K, "POST", "user/repos", {"name": "some"})), only("nothing"), only("rich", "rich"), only(),
  *everything(1), only("poor"), api(D, "GET", "user/quota/check?subject=size:all"), *everything(2), only("poor", "rich"), *everything(3), only("mixed"), *everything(4), only("shut"), *everything(5), only("packed"), *everything(6), code(p.G(D, "PUT", "/q/again/f", b"x")), p.G(D, "DELETE", "/q/6"), only("shut"), *[api(D, "GET", f"user/quota/check?subject={x}") for x in ("size:all", "size:repos:public", "size:git:lfs", "size:git:all", "size:assets:wiki", "none")],
  code(api(R, "POST", "repos/robin/talk/transfer", {"new_owner": "drew"})), api(D, "GET", "admin/users/drew/quota"), api(D, "DELETE", "admin/quota/rules/shut"), api(D, "DELETE", "admin/quota/rules/shut"), api(D, "GET", "admin/quota/groups/shut"), api(D, "DELETE", "admin/quota/groups/shut"), api(D, "DELETE", "admin/quota/groups/shut"), only("mixed", "rich"), api(D, "PUT", "admin/quota/groups/packed/users/guild"), api(D, "GET", "orgs/guild/quota")]
PAGES = ["/user/settings/storage_overview", "/org/guild/settings/storage_overview", "/org/hall/settings/storage_overview", "/user/settings", "/org/guild/settings"]
def meant(doc, method, path, fields, ref, ours):
    # rules and groups are told by their names' order (Forgejo has none); what is there twice is a 409 or 422, not a 500
    def sorted_(x):
        if isinstance(x, list): return sorted((sorted_(v) for v in x), key=lambda v: json.dumps(v, sort_keys=True))
        return {k: sorted_(v) for k, v in x.items() if k != "repos"} if isinstance(x, dict) else x   # and what git takes on the disk is its own
    if ref[0] == 500 and ours[0] in (409, 422): return "quota/groups" in doc
    if "/forks" in doc and (ref[0], ours[0]) == (413, 409): return True   # one there already is said first
    try: return "quota" in doc and ref[:3] == ours[:3] and sorted_(json.loads(ref[3])) == sorted_(json.loads(ours[3]))
    except ValueError: return False
w.MEANT = meant
less = w.PAGE; w.PAGE = lambda path, lines, ours: [re.sub(r"[\d.]+ KiB|-[\d.e+]+%", "SIZE", l) for l in (sorted(less(path, lines, ours)) if "storage_overview" in path else less(path, lines, ours))]   # Forgejo lists the rules in any order
if __name__ == "__main__":
    p.was = w.rows; w.rows = p.rows; w.IGNORED = ("last_download_unix",)
    sys.exit(w.main(STEPS, ["quota_rule", "quota_group", "quota_group_mapping", "quota_group_rule_mapping"], PAGES))
