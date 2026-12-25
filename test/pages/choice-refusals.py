#!/usr/bin/env python3
"""choice-refusals.py [modules | image]: the administrators' pages for queues, threads and choices, and folders without a repository: who may not, names that
lead elsewhere, links, and a folder whose settings and hooks would have git run something. Alone: it starts the port (3018)."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); st = State("repository system_setting"); GETS = ["config/settings", "monitor/queue", "monitor/queue/1", "monitor/stacktrace", "monitor/stacktrace?show=process", "monitor/diagnosis", "repos/unadopted?search=true"]
def names(): return sh("find . -maxdepth 2 | sort")
sh("cp -a drew/sample.git robin/lost.git; cp -a drew/sample.git drew/evil.git; ln -s ../drew/secret.git robin/linked.git; mkdir drew/empty-folder.git; cp -a drew/sample.git drew/hooked.git"); before = names()
sh("""printf '[core]\\n\\tbare = true\\n\\trepositoryformatversion = 0\\n\\tfsmonitor = touch /tmp/owned-by-config\\n\\thooksPath = /tmp/h\\n[uploadpack]\\n\\tpackObjectsHook = touch /tmp/owned-by-pack\\n[include]\\n\\tpath = /tmp/x\\n' > drew/hooked.git/config; mkdir -p drew/hooked.git/hooks; printf '#!/bin/sh\\ntouch /tmp/owned-by-hook\\n' > drew/hooked.git/hooks/post-update; chmod +x drew/hooked.git/hooks/post-update"""); st.now()
for who in (None, "robin", "kim"):
    for g in GETS: is_(f"{who} doesn't see {g}", True, page(who, "/admin/" + g)[0] in (303, 403))
    is_(f"{who} chooses nothing", True, page(who, "/admin/config", {"key": "picture.disable_gravatar", "value": "false"})[0] in (303, 401, 403)); is_(f"{who} adopts nothing", True, {page(who, "/admin/repos/unadopted", {"id": "robin/lost", "action": a})[0] for a in ("adopt", "delete")} <= {303, 401, 403})
for who in ("robin", "kim"): is_(f"nor by their own page, {who}", {303}, {page(who, "/user/settings/repos/unadopted", {"id": n, "action": a})[0] for n in ("lost", "linked", "../drew/evil") for a in ("adopt", "delete")})
for t in (None, "robin-all", "read-repo", "misc", "one-repo", "public-write"): is_(f"nor by the API, {t}", True, {api(t, m, p) for m, p in (("GET", "admin/unadopted"), ("POST", "admin/unadopted/robin/lost"), ("DELETE", "admin/unadopted/robin/lost"))} <= {401, 403})
is_("not from another site", {403}, {page("drew", p, f, **other_site)[0] for p, f in (("/admin/config", {"key": "picture.disable_gravatar", "value": "false"}), ("/admin/repos/unadopted", {"id": "robin/lost", "action": "delete"}), ("/user/settings/repos/unadopted", {"id": "evil", "action": "delete"}), ("/admin/monitor/queue/1/set", {"max-number": "1"}))})
is_("all is still there", before, names()); st.unchanged("who may not")
# an administrator, but names that lead elsewhere
for n in ("robin/../drew/secret", "drew/../../../../etc", "../x/y", "drew/.git", "drew/", "/", "drew/sample", "drew/a.wiki", "robin/linked", "drew/..", "drew/evil.git", "drew/EVIL/..", "drew/evil\n", "nobody/x", "x"):
    for a in ("adopt", "delete"): is_(f"{a} {n!r}", 303, page("drew", "/admin/repos/unadopted", {"id": n, "action": a})[0])
for n in ("..%2Fsecret", "%2e%2e", "sample", "linked", "evil.git"): is_(f"by the API {n!r}", True, {api("all", m, "admin/unadopted/robin/" + n) for m in ("POST", "DELETE")} <= {400, 404})
is_("a NUL", True, page("drew", "/admin/repos/unadopted", {"id": "drew/evil\0", "action": "delete"})[0] in (303, 400)); is_("all is still there after names", before, names()); st.unchanged("names that lead elsewhere")
is_("the link isn't listed", False, "robin/linked" in page("drew", "/admin/repos/unadopted?search=true")[1]); is_("the lost one is", True, "robin/lost" in page("drew", "/admin/repos/unadopted?search=true")[1])
is_("an empty folder can't become one", 422, api("all", "POST", "admin/unadopted/drew/empty-folder")); is_("and stays", True, "empty-folder.git" in names())
is_("the hooked one", 204, api("all", "POST", "admin/unadopted/drew/hooked")); git("clone", "-q", url("drew/hooked", "drew"), "hooked"); git("-C", "hooked", "commit", "-q", "--allow-empty", "-m", "x"); git("-C", "hooked", "push", "-q", "origin", "HEAD:refs/heads/new")
is_("its settings and hooks are gone", "", sh("grep -l 'fsmonitor\\|hooksPath\\|include\\|Hook' drew/hooked.git/config; ls drew/hooked.git/hooks 2>/dev/null | grep post-update; true")); is_("nothing was run", "", subprocess.run(["podman", "exec", "forgerbil-dev", "sh", "-c", "ls /tmp | grep owned"], capture_output=True, text=True).stdout)
is_("it is private", True, page("robin", "/drew/hooked")[0] == 404 and page(None, "/drew/hooked")[0] in (303, 404)); is_("nothing half done", "", sh("ls -d .forgerbil-* 2>/dev/null; true"))
from concurrent.futures import ThreadPoolExecutor
with ThreadPoolExecutor(6) as p: r = list(p.map(lambda i: api("all", "POST" if i % 2 else "DELETE", "admin/unadopted/drew/evil"), range(6)))
is_("many at once: one gets it", 1, r.count(204)); is_("and rows and folder agree", db("SELECT count(*) FROM repository WHERE lower_name = 'evil'"), str(int("evil.git" in sh("ls drew"))))
# what is chosen
for v in ("javascript = javascript:alert(1)", "x = data:text/html,x"): is_("an editor that is a script", 200, page("drew", "/admin/config?key=repository.open-with.editor-apps", {"value": v})[0]); is_("isn't offered", False, "javascript:alert" in page("drew", "/drew/sample")[1])
is_("one with a quote", 200, page("drew", "/admin/config?key=repository.open-with.editor-apps", {"value": "\"><script>alert(1)</script> = x\"><script>alert(2)</script>"})[0]); is_("stays text", False, "<script>alert(" in page("drew", "/drew/sample")[1] + page("drew", "/admin/config/settings")[1])
db("UPDATE system_setting SET setting_value = 'not json' WHERE setting_key LIKE 'repo%'", True); page("drew", "/admin/config", {"key": "picture.disable_gravatar", "value": "true"}); is_("the pages live", 200, page("drew", "/drew/sample")[0])
is_("a queue isn't emptied", 303, page("drew", "/admin/monitor/queue/1/remove-all-items", {})[0]); is_("an unknown one", {404}, {page("drew", f"/admin/monitor/queue/{n}")[0] for n in (0, 99, "x")}); is_("threads", 200, page("drew", "/admin/monitor/stacktrace?show=process")[0])
is_("switched off for others, on when app.ini says so", 303, page("robin", "/user/settings/repos/unadopted", {"id": "lost", "action": "adopt"})[0]); start("[repository]\nALLOW_ADOPTION_OF_UNADOPTED_REPOSITORIES = true\n"); sh("cp -a drew/sample.git robin/lost.git"); page("robin", "/user/settings/repos/unadopted", {"id": "lost", "action": "delete"}); is_("deleting is another right", True, "lost.git" in sh("ls robin"))
page("robin", "/user/settings/repos/unadopted", {"id": "lost", "action": "adopt"}); is_("robin adopts their own", "1", db("SELECT count(*) FROM repository WHERE lower_name = 'lost' AND owner_id = 2 AND is_private = 1")); done()
