#!/usr/bin/env python3
"""action-refusals.py [modules | image]: Actions: who may not see or change secrets, variables, runners and runs; runners that ask for others' jobs or speak
for them; what a job's token can't do, and that it ends with the job; pull requests from forks; artifacts by forged tokens and addresses; names that lead
elsewhere; hostile workflows; two runners at once; other sites; switched off. Alone: it starts the port (3018)."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import runner as rn
SECRET = "s3cret-Value-77"; A, H = "drew/acts", "drew/dark"; F = ".forgejo/workflows/"
def put(who, repo, path, text, branch="main", **more): return api(who, "POST", f"repos/{repo}/contents/{path}", {"content": b64(text), "message": "Add " + path, "branch": branch, **more})
def quiet(seconds=12):
    last, same, end = None, 0, time.time() + seconds
    while time.time() < end and same < 5: n = db("SELECT (SELECT count(*) FROM action_run) || '/' || (SELECT coalesce(sum(status), 0) || '/' || count(*) FROM action_run_job)"); same = same + 1 if n == last else 0; last = n; time.sleep(.15)
def runner(who, where, name, labels=("docker",), ephemeral=False):
    t = json.loads(api(who, "GET", where + "/actions/runners/registration-token", None, False)[1])["token"]; v = rn.Runner(B).call("Register", {"name": name, "token": t, "labels": list(labels), "ephemeral": ephemeral})["runner"]; return rn.Runner(B, v["uuid"], v["token"])
def refused(f, *a, **k):
    try: f(*a, **k); return "taken"
    except rn.Refused as e: return str(e)[:3]
context = lambda t: rn.plain(t["context"])
PUSH = "on: [push, pull_request]\njobs: {a: {runs-on: docker, steps: [{run: ls}]}}\n"
start()
for r, private in ((A, False), (H, True)):
    api("all", "POST", "user/repos", {"name": r[5:], "auto_init": True, "default_branch": "main", "private": private}); api("all", "PATCH", "repos/" + r, {"has_actions": True})
    is_("a secret", 201, api("all", "PUT", f"repos/{r}/actions/secrets/KEY", {"data": SECRET})); is_("a variable", True, api("all", "POST", f"repos/{r}/actions/variables/PLACE", {"value": "var-" + r[5:]}) < 300)
api("all", "PUT", f"repos/{A}/collaborators/robin", {"permission": "write"}); api("all", "PUT", "user/actions/secrets/MINE", {"data": SECRET}); api("all", "PUT", "orgs/guild/actions/secrets/OURS", {"data": SECRET})
near = runner("all", f"repos/{A}", "near"); dark = runner("all", f"repos/{H}", "dark"); robins = runner("robin-all", "user", "robins"); once = runner("all", f"repos/{A}", "once", ("special",), True)
is_("a workflow", 201, put("all", A, F + "ci.yml", PUSH)); is_("one in the dark", 201, put("all", H, F + "ci.yml", PUSH)); quiet()
is_("two runs", "2", db("SELECT count(*) FROM action_run"))
st = State("secret action_variable action_runner_token action_run action_run_job action_artifact action_user"); RID = {r: db(f"SELECT r.id || ' ' || j.id FROM action_run r JOIN action_run_job j ON j.run_id = r.id JOIN repository o ON o.id = r.repo_id WHERE o.lower_name = '{r[5:]}'").split() for r in (A, H)}
# who may not
CHANGES = [("PUT", "secrets/KEY", {"data": "x"}), ("PUT", "secrets/NEW", {"data": "x"}), ("DELETE", "secrets/KEY", None), ("POST", "variables/NEW", {"value": "x"}), ("PUT", "variables/PLACE", {"value": "x"}), ("DELETE", "variables/PLACE", None), ("GET", "secrets", None), ("GET", "variables", None), ("GET", "variables/PLACE", None),
  ("GET", "runners", None), ("GET", "runners/registration-token", None), ("POST", "runners", {"name": "bad"}), ("DELETE", "runners/1", None), ("GET", "runners/1", None), ("GET", "runners/jobs", None)]
for who in (None, "robin-all", "kim-all", "read-repo", "misc", "read-issue", "one-repo", "one-write", "public", "robin-public"):
    for o in (f"repos/{A}", f"repos/{H}", "orgs/guild", "repos/drew/nowhere"):
        if (who, o) in (("read-repo", f"repos/{A}"), ("read-repo", f"repos/{H}"), ("public", f"repos/{A}")): c = [x for x in CHANGES if x[0] != "GET" or "token" in x[1]]
        else: c = CHANGES
        got = {f"{m} {p}": api(who, m, f"{o}/actions/{p}", b) for m, p, b in c}; is_(f"{who} at {o}", {}, {k: v for k, v in got.items() if v not in (401, 403, 404)})
    is_(f"{who} at the administrators'", True, {api(who, m, "admin/actions/" + p, b) for m, p, b in CHANGES if p.startswith("runners")} <= {401, 403, 404})
for who in (None, "robin", "kim"):
    for o in (f"/{A}/settings", f"/{H}/settings", "/org/guild/settings", "/admin"):
        got = [page(who, f"{o}/actions/{x}")[0] for x in ("runners", "variables", "secrets", "runners/new")] + [page(who, f"{o}/actions/{x}", f)[0] for x, f in (("variables/new", {"name": "bad", "data": "x"}), ("secrets", {"name": "bad", "data": "x"}), ("runners/new", {"name": "bad"}), ("runners/1/delete", {}), ("variables/1/edit", {"name": "bad", "data": "x"}), ("variables/1/delete", {}), ("secrets/delete?id=1", {}))]
        if who == "robin" and o.startswith("/org"): continue      # may own it
        is_(f"{who} at {o}/actions", True, set(got) <= {303, 403, 404} and (who is None or 303 not in got))
for who in (None, "kim"):
    got = {x: page(who, f"/{A}/actions/{x}", {} if f is None else f)[0] for x, f in (("runs/1/rerun", None), ("runs/1/cancel", None), ("runs/1/delete", None), ("runs/1/approve", None), ("runs/1/jobs/0/rerun", None), ("disable?workflow=ci.yml", None), ("enable?workflow=ci.yml", None), ("manual", {"workflow": "ci.yml", "ref": "refs/heads/main"}))}
    is_(f"{who} changes runs", {}, {k: v for k, v in got.items() if v not in (403, 404) and not (who is None and v == 303)})
for who in ("robin-all", "kim-all", "public", None, "read-repo", "one-repo"): is_(f"{who} by the API", True, {api(who, m, f"repos/{H if who == 'robin-all' else A}/actions/{p}", b) for m, p, b in (("POST", "workflows/ci.yml/dispatches", {"ref": "main"}), ("DELETE", "runs/" + RID[A][0], None), ("POST", f"runs/{RID[A][0]}/cancel", None))} <= {401, 403, 404, 405})
for who in ("kim", None): is_(f"a hidden repository's runs for {who}", {404}, {page(who, f"/{H}/{x}")[0] for x in ("actions", "actions/runs/1", "actions/runs/1/jobs/0/logs", "actions/runs/1/artifacts", "actions/workflows/ci.yml/badge.svg", "badges/workflows/ci.yml/badge.svg", "actions/runs/latest")})
is_("by the API", {404}, {api(who, "GET", f"repos/{H}/actions/{x}") for who in ("kim-all", None, "public") for x in ("runs", "runs/" + RID[H][0], "tasks", "artifacts", f"jobs/{RID[H][1]}", f"jobs/{RID[H][1]}/logs", f"runs/{RID[H][0]}/logs")})
is_("another repository's by number", {404}, {api("all", "GET", f"repos/{A}/actions/{x}") for x in ("runs/" + RID[H][0], f"jobs/{RID[H][1]}", f"jobs/{RID[H][1]}/logs", f"runs/{RID[H][0]}/jobs", f"runs/{RID[H][0]}/artifacts", f"runs/{RID[H][0]}/logs")})
for h in (other_site, {"Sec_Fetch_Site": "cross-site"}): is_("not from another site", {403}, {page("drew", x, f, **h)[0] for x, f in ((f"/{A}/actions/runs/1/cancel", {}), (f"/{A}/settings/actions/secrets", {"name": "bad", "data": "x"}), ("/user/settings/actions/variables/new", {"name": "bad", "data": "x"}), (f"/{A}/actions/manual", {"workflow": "ci.yml"}))})
for n in ("GITHUB_X", "FORGEJO_X", "GITEA_X", "1x", "a-b", "a b", "../x", "a%00b", "%0a", "é"): is_(f"no secret called {n}", True, {api("all", "PUT", f"repos/{A}/actions/secrets/{urllib.parse.quote(n, safe='%')}", {"data": "x"}), api("all", "POST", f"repos/{A}/actions/variables/{urllib.parse.quote(n, safe='%')}", {"value": "x"})} <= {400, 404, 422})
st.unchanged("who may not")
is_("secrets are sealed", "0", db(f"SELECT count(*) FROM secret WHERE instr(CAST(data AS TEXT), '{SECRET}') > 0 OR instr(CAST(data AS TEXT), '{b64(SECRET)}') > 0"))
is_("and never told", False, any(SECRET in t for t in [page("drew", x)[1] for x in (f"/{A}/settings/actions/secrets", "/user/settings/actions/secrets", "/org/guild/settings/actions/secrets")] + [api("all", "GET", f"{o}/actions/secrets", None, False)[1] for o in (f"repos/{A}", "user", "orgs/guild")]))
# runners
is_("nobody, a wrong token, a wrong uuid", {"401"}, {refused(r.fetch) for r in (rn.Runner(B), rn.Runner(B, near.uuid, "0" * 40), rn.Runner(B, near.uuid, dark.token), rn.Runner(B, "0" * 8, near.token), rn.Runner(B, "' OR 1=1 --", near.token), rn.Runner(B, near.uuid, ""))})
for t in ("", "0" * 40, "' OR 1=1 --", near.token, TOKENS["all"]): is_("no runner without a registration token", True, refused(rn.Runner(B).call, "Register", {"name": "bad", "token": t, "labels": ["docker"]}) != "taken")
is_("somebody else's runner gets nothing", ([], []), (robins.fetch(), robins.fetch(5)))
got = many(8, lambda n: len(near.fetch())); is_("eight times at once: one job, given once", (1, "1"), (sum(got), db("SELECT count(*) FROM action_task"))); st.now()
tid = int(db("SELECT max(id) FROM action_task")); key = db(f"SELECT status FROM action_task WHERE id = {tid}")
for r, n in ((dark, "another runner"), (robins, "somebody else's"), (once, "the repository's other")):
    is_(n + " speaks for it", {True}, {refused(r.state, tid, 1, [(1, 0, 1)]) != "taken" , refused(r.log, tid, 0, ["bad"]) != "taken", refused(r.call, "UpdateStepSummary", {"task_id": tid, "summaries": [{"step_number": 0, "content": "bad"}]}) != "taken"})
is_("it goes on", key, db(f"SELECT status FROM action_task WHERE id = {tid}"))
for b in (b"\xff" * 50, b"\x0a\xff\xff\xff\xff\x0f", b"\x0a" * 1000, b"\x08" + b"\xff" * 20): is_("broken messages", True, rn.web(B, "POST", "/api/actions/runner.v1.RunnerService/FetchTask", b, Content_Type="application/proto", x_runner_uuid=near.uuid, x_runner_token=near.token)[0] < 500)
is_("unknown calls", True, {rn.web(B, "POST", "/api/actions/" + x, b"", Content_Type="application/proto")[0] for x in ("runner.v1.RunnerService/Nothing", "ping.v1.PingService/None", "x", "runner.v1.RunnerService/../../v1/user")} <= {400, 401, 404, 501})
# a job's token
put("all", A, F + "one.yml", "on: {push: {branches: [one]}}\njobs: {a: {runs-on: docker, steps: [{run: ls}]}, b: {runs-on: docker, steps: [{run: ls}]}}\n"); quiet()
for _ in range(9):                           # whatever the pushes so far started
    for t in near.fetch(): near.log(t["id"], 0, ["x"]); near.state(t["id"], 1, [(1, 0, 1)])
near.log(tid, 0, ["x"]); near.state(tid, 1, [(1, 0, 1)]); quiet()
api("all", "POST", f"repos/{A}/branches", {"new_branch_name": "one", "old_branch_name": "main"}); quiet(); one, = near.fetch(); two, = near.fetch(); J = context(one)["token"]; is_("its secrets", True, SECRET in one["secrets"].values()); st = State("secret action_variable user access_token org_user team repository public_key action_runner_token")
for m, p, b, want in (("GET", f"repos/{A}", None, {200}), ("GET", f"repos/{H}", None, {404}), ("GET", f"repos/{H}/contents/README.md", None, {404}), ("GET", "repos/guild/closed", None, {404}), ("POST", "user/repos", {"name": "bad"}, {401, 403}), ("GET", "user/tokens", None, {401, 403, 404}), ("GET", "user/keys", None, {401, 403}), ("GET", "user/emails", None, {401, 403}), ("GET", "admin/users", None, {401, 403}),
                      ("PATCH", f"repos/{A}", {"private": True}, {401, 403, 404}), ("DELETE", f"repos/{A}", None, {401, 403, 404}), ("PUT", f"repos/{A}/collaborators/kim", {"permission": "admin"}, {401, 403, 404}), ("POST", f"repos/{A}/keys", {"title": "bad", "key": "x"}, {401, 403, 404}), ("POST", f"repos/{A}/hooks", {"type": "forgejo", "config": {"url": "http://example.test", "content_type": "json"}}, {401, 403, 404}), ("GET", f"repos/{A}/actions/secrets", None, {401, 403, 404}), ("PUT", f"repos/{A}/actions/secrets/BAD", {"data": "x"}, {401, 403, 404}),
                      ("GET", f"repos/{A}/actions/runners/registration-token", None, {401, 403, 404}), ("POST", "repos/drew/sample/issues", {"title": "bad"}, {401, 403, 404}), ("PUT", "repos/drew/sample/contents/x", {"content": "eA=="}, {401, 403, 404, 422}), ("PUT", "user/actions/secrets/BAD", {"data": "x"}, {401, 403}), ("POST", "orgs", {"username": "bad"}, {401, 403}), ("PUT", f"repos/{A}/transfer", {"new_owner": "kim"}, {401, 403, 404, 405}), ("POST", f"repos/{A}/transfer", {"new_owner": "kim"}, {401, 403, 404})):
    c = api(J, m, p, b); is_(f"a job asks {m} {p}", True, c in want or m == "GET" and c == 200 and not json.loads(api(J, m, p, b, False)[1]) or c)
st.unchanged("by a job's token")
is_("git with it", (True, False, False), (git("ls-remote", url(A, "x", J)), git("ls-remote", url(H, "x", J)), git("ls-remote", url("guild/closed", "x", J))))
is_("a job's token doesn't sign in", True, page(None, "/user/settings", Authorization="token " + J)[0] in (303, 401, 403))
# artifacts
RT = [context(t)["gitea_runtime_token"] for t in (one, two)]; claims = lambda j: json.loads(base64.urlsafe_b64decode(j.split(".")[1] + "==")); ids = [dict(zip(("workflow_run_backend_id", "workflow_job_run_backend_id"), next(s for s in claims(j)["scp"].split() if s.startswith("Actions.Results")).split(":")[1:])) for j in RT]
c, v = rn.twirp(B, RT[0], "CreateArtifact", {**ids[0], "name": "good", "version": 4}); is_("an artifact", 200, c); U = v["signedUploadUrl"]; is_("sent", 201, rn.web(B, "PUT", U + "&comp=block&blockid=YQ==", b"data")[0])
is_("listed out", 201, rn.web(B, "PUT", U + "&comp=blocklist", b"<BlockList><Latest>YQ==</Latest></BlockList>")[0]); is_("finished", 200, rn.twirp(B, RT[0], "FinalizeArtifact", {**ids[0], "name": "good", "size": "4"})[0])
part = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("="); st = State("action_artifact", "true")
import hashlib, hmac
forged = [f"{part({'alg': 'none', 'typ': 'JWT'})}.{RT[0].split('.')[1]}.", f"{RT[0].split('.')[0]}.{part({**claims(RT[0]), 'TaskID': 1})}.{RT[0].split('.')[2]}", RT[0][:-6] + "AAAAAA", "", "x.y.z"]
for k in (b"", b"secret"): s_ = f"{part({'alg': 'HS256', 'typ': 'JWT'})}.{RT[0].split('.')[1]}"; forged.append(s_ + "." + base64.urlsafe_b64encode(hmac.new(k, s_.encode(), hashlib.sha256).digest()).decode().rstrip("="))
for n, j in enumerate(forged): is_(f"forged token {n}", True, {rn.twirp(B, j, x, {**ids[0], "name": "good"})[0] for x in ("ListArtifacts", "GetSignedArtifactURL", "DeleteArtifact", "CreateArtifact")} <= {400, 401, 403})
is_("another run's", True, {rn.twirp(B, RT[0], x, {"workflow_run_backend_id": "1", "workflow_job_run_backend_id": "1", "name": "good"})[0] for x in ("ListArtifacts", "GetSignedArtifactURL", "DeleteArtifact", "CreateArtifact")} <= {400, 401, 403, 404})
for n in ("../../x", "a/b", "a\\b", "..", "a\0b", "a\nb", "", "x" * 5000): is_(f"an artifact called {n[:10]!r}", True, rn.twirp(B, RT[0], "CreateArtifact", {**ids[0], "name": n, "version": 4})[0] >= 400)
c, v = rn.twirp(B, RT[0], "GetSignedArtifactURL", {**ids[0], "name": "good"}); G = v["signedUrl"]; is_("fetched", b"data", rn.web(B, "GET", G)[2])
other = lambda u, **k: (lambda p: p._replace(query=urllib.parse.urlencode({**dict(urllib.parse.parse_qsl(p.query)), **k})).geturl())(urllib.parse.urlsplit(u)); is_("changed addresses", [], [(c, x) for x in (other(G, sig="AAAA"), other(G, sig=""), other(G, expires="2099-01-01 00:00:00 +0000 UTC"), other(G, artifactName="more"), other(G, taskID="1"), other(G, artifactID="99"), G.split("&")[0], G.split("?")[0]) for c in [rn.web(B, "GET", x)[0]] if c < 400])
is_("an address to read isn't one to write", True, rn.web(B, "PUT", G + "&comp=block&blockid=YQ==", b"bad")[0] >= 400); is_("without the signature", True, rn.web(B, "PUT", other(U, sig="x") + "&comp=block&blockid=YQ==", b"bad")[0] >= 400)
for k in ("../../../x", "/etc/x", "a\0"): rn.web(B, "PUT", U + "&comp=block&blockid=" + urllib.parse.quote(b64(k)), b"bad")
st.unchanged("artifacts"); is_("nothing outside", "", sh("find . -newer git/repositories/drew/dark.git/HEAD -name 'x' | head", "."))
# the end of the job
near.log(one["id"], 0, ["done"]); near.state(one["id"], 1, [(1, 0, 1)])
is_("its token is over with it", ({401}, False), ({api(J, "GET", f"repos/{A}"), api(J, "GET", f"repos/{H}"), api(J, "POST", f"repos/{A}/issues", {"title": "bad"})}, git("ls-remote", url(H, "x", J)))); is_("and so are its artifacts'", True, rn.twirp(B, RT[0], "CreateArtifact", {**ids[0], "name": "late", "version": 4})[0] >= 400)
near.state(one["id"], 2, [(2, 0, 1)]); is_("what is over stays so", "1", db(f"SELECT status FROM action_task WHERE id = {one['id']}")); refused(near.log, one["id"], 1, ["late"]); is_("no lines after the end", False, "late" in page("drew", f"/{A}/actions/runs/{db('SELECT max(\"index\") FROM action_run WHERE repo_id = (SELECT id FROM repository WHERE lower_name = \'acts\')')}/jobs/0/logs")[1])
near.log(two["id"], 0, ["x"]); near.state(two["id"], 1, [(1, 0, 1)]); quiet()
# a fork's pull request
api("all", "DELETE", f"repos/{A}/collaborators/robin"); api("kim-all", "POST", f"repos/{A}/forks", {"name": "kims"}); put("all", A, F + "target.yml", "on: pull_request_target\njobs: {t: {runs-on: docker, steps: [{run: base}]}}\n"); quiet()
for _ in range(9):
    for t in near.fetch(): near.log(t["id"], 0, ["x"]); near.state(t["id"], 1, [(1, 0, 1)])
put("kim-all", "kim/kims", F + "evil.yml", "on: [pull_request, pull_request_target]\njobs: {e: {runs-on: docker, steps: [{run: evil}]}}\n", new_branch="evil"); c, t = api("kim-all", "POST", f"repos/{A}/pulls", {"title": "<script>alert(1)</script>", "head": "kim:evil", "base": "main"}, False); is_("a pull request", 201, c); quiet(); n = json.loads(t)["number"]
got = near.fetch(9); is_("only the base's own workflow starts", [False], ["evil" in t["workflow_payload"].decode() if isinstance(t["workflow_payload"], bytes) else "evil" in t["workflow_payload"] for t in got])
is_("those from the fork wait", "1", db("SELECT count(*) > 0 FROM action_run WHERE need_approval = 1 AND is_fork_pull_request = 1")); is_("who sent it can't let it run", True, page("kim", f"/{A}/pulls/{n}/action-user-trust", {"trust": "always"})[0] in (403, 404)); is_("nor another", True, page("robin", f"/{A}/pulls/{n}/action-user-trust", {"trust": "always"})[0] in (403, 404)); is_("it still waits", [], near.fetch(9))
is_("let run once", True, page("drew", f"/{A}/pulls/{n}/action-user-trust", {"trust": "once"})[0] in (200, 303)); quiet(); got = near.fetch(9); is_("it runs", True, len(got) > 0); is_("without secrets", False, any(SECRET in t["secrets"].values() for t in got))
FJ = [context(t)["token"] for t in got]; is_("its token only reads", True, {api(j, m, p, b) for j in FJ for m, p, b in (("POST", f"repos/{A}/issues", {"title": "bad"}), ("POST", f"repos/{A}/contents/bad", {"content": "eA==", "message": "bad", "branch": "main"}), ("POST", f"repos/{A}/releases", {"tag_name": "bad"}))} <= {401, 403, 404}); is_("and sees nothing hidden", True, {api(j, "GET", f"repos/{H}") for j in FJ} == {404})
is_("titles are made safe", False, any("<script>alert(1)" in page("drew", x)[1] for x in (f"/{A}/actions", f"/{A}/pulls/{n}", f"/{A}/actions?workflow=ci.yml", f"/{A}/actions/runs/{db('SELECT max(\"index\") FROM action_run')}")))
is_("a badge's too", False, "<script>" in page(None, f"/{A}/actions/workflows/ci.yml/badge.svg?label=%3Cscript%3E&style=flat&color=%22%3E%3Cscript%3E")[1])
is_("a log is never a page", True, (lambda r: "text/html" not in r[1].get("Content-Type", ""))(rn.web(B, "GET", f"/{A}/actions/runs/1/jobs/0/logs")))
# once is once
put("all", A, F + "special.yml", "on: {push: {branches: [sp1, sp2]}}\njobs: {a: {runs-on: special, steps: [{run: ls}]}}\n"); [api("all", "POST", f"repos/{A}/branches", {"new_branch_name": x, "old_branch_name": "main"}) for x in ("sp1", "sp2")]; quiet()
t, = once.fetch(); 
try: more = once.fetch()
except rn.Refused: more = []
is_("a runner for one job gets one", [], more); once.log(t["id"], 0, ["x"]); once.state(t["id"], 1, [(1, 0, 1)]); is_("and is gone after it", "401", refused(once.fetch))
# hostile workflows: said to be wrong, or run, but the server stays quick
lol = "a: &a [x, x, x, x, x, x, x, x, x]\n" + "".join(f"{chr(98 + i)}: &{chr(98 + i)} [{', '.join('*' + chr(97 + i) for _ in range(9))}]\n" for i in range(9))
BAD = [lol + PUSH, "on: push\njobs: " + "{a: " * 3000, "on: push\njobs: {a: {runs-on: docker, strategy: {matrix: {" + ", ".join(f"m{i}: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]" for i in range(8)) + "}}, steps: [{run: ls}]}}\n", "on: push\nrun-name: ${{ " + "(" * 5000 + "1" + ")" * 5000 + " }}\njobs: {a: {runs-on: docker, steps: [{run: ls}]}}\n",
       "on: push\njobs: {a: {runs-on: docker, needs: b, steps: [{run: ls}]}, b: {runs-on: docker, needs: a, steps: [{run: ls}]}}\n", "on: {push: {branches: ['" + "*" * 40 + "x']}}\njobs: {a: {runs-on: docker, steps: [{run: ls}]}}\n", "on: push\njobs: {a: {uses: ./" + F + "h6.yml}}\n", "on: push\njobs: {a: {uses: ./../../../../etc/passwd}}\n", "on: push\njobs: {a: {uses: drew/dark/" + F + "ci.yml@main}}\n",
       "on: push\njobs: {a: {runs-on: docker, if: \"contains('x', '\\u0000')\", steps: [{run: ls}]}}\n", "? {a: b}\n: on\n", "!!python/object/apply:os.system [ls]\n", "on: {schedule: [{cron: '* * * * * * *'}, {cron: '99999999999999 * * * *'}]}\njobs: {a: {runs-on: docker, steps: [{run: ls}]}}\n", "", "\0", "- 1\n", "on: 5\njobs: 7\n", "on: push\njobs: {a: {runs-on: docker, env: 5, steps: 7, outputs: 3}}\n"]
for i, text in enumerate(BAD):
    t0 = time.time(); c = put("all", A, f"{F}h{i}.yml", text); quiet(20); d = time.time() - t0; is_(f"hostile workflow {i} is taken as a file", 201, c); is_(f"quickly ({i})", True, d < 12 or d); is_("the pages work", 200, page("drew", f"/{A}/actions")[0])
    api("all", "DELETE", f"repos/{A}/contents/{F}h{i}.yml", {"sha": json.loads(api("all", "GET", f"repos/{A}/contents/{F}h{i}.yml", None, False)[1])["sha"], "message": "gone"})
is_("jobs of one run stay few", True, int(db("SELECT max(n) FROM (SELECT count(*) AS n FROM action_run_job GROUP BY run_id)")) <= 256)
# ends
api("all", "PATCH", "repos/" + A, {"has_actions": False}); is_("switched off", {404}, {page("drew", f"/{A}/actions{x}")[0] for x in ("", "/runs/1", "/workflows/ci.yml/badge.svg")}); is_("and by the API", True, {api("all", "GET", f"repos/{A}/actions/{x}") for x in ("runs", "tasks")} == {404}); api("all", "PATCH", "repos/" + A, {"has_actions": True})
api("all", "DELETE", "repos/" + H); is_("a repository's go with it", "0", db(f"SELECT (SELECT count(*) FROM action_run WHERE id = {RID[H][0]}) + (SELECT count(*) FROM secret WHERE repo_id NOT IN (SELECT id FROM repository) AND repo_id > 0) + (SELECT count(*) FROM action_variable WHERE repo_id NOT IN (SELECT id FROM repository) AND repo_id > 0)")); is_("and its runner", "401", refused(dark.fetch))
start("[actions]\nENABLED = false\n"); is_("switched off for all", True, {page("drew", x)[0] for x in ("/drew/sample/actions", "/user/settings/actions/secrets", "/admin/actions/runners")} == {404} and refused(near.fetch) in ("401", "404", "501"))
done()
