#!/usr/bin/env python3
"""action-refusals.py [modules | image]: Actions: who may not see or change secrets, variables, runners and runs; runners that ask for others' jobs or speak
for them; what a job's token can't do, and that it ends with the job; pull requests from forks; artifacts by forged tokens and addresses; names that lead
elsewhere; hostile workflows; two runners at once; other sites; switched off; what is packed small and unpacks to much; expressions, jobs and labels that
would take all there is; a job nobody can put together; groups, secrets and trust when a fork is there. Alone: it starts the port (3018)."""
import gzip, os, sys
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
for who in ("kim", None): is_(f"a hidden repository's runs for {who}", {404}, {page(who, f"/{H}/{x}")[0] for x in ("actions", "actions/runs/1", "actions/runs/1/jobs/0/logs", "actions/runs/1/jobs/0/attempt/1/logs", "actions/runs/1/artifacts", "actions/workflows/ci.yml/badge.svg", "badges/workflows/ci.yml/badge.svg", "actions/runs/latest")})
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
import time; soon = int(time.time()) + 3600; ends = lambda n, at: (rn.twirp(B, RT[0], "CreateArtifact", {**ids[0], "name": n, "version": 4, "expiresAt": at})[0], db(f"SELECT expired_unix FROM action_artifact WHERE artifact_name = '{n}'"))
is_("one for an hour goes after an hour", (200, str(soon)), ends("brief", time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(soon)))); is_("one that is over is over", (200, "1577836800"), ends("past", "2020-01-01T00:00:00Z")); db("DELETE FROM action_artifact WHERE artifact_name IN ('brief', 'past')", True)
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
# stopped and begun again it has still not been let run (GHSA-pvjf), whole or by one job
W, WI = db("SELECT id || ' ' || \"index\" FROM action_run WHERE need_approval = 1 AND workflow_id = 'evil.yml' ORDER BY id DESC LIMIT 1").split(); how = lambda: db(f"SELECT status || '|' || CASE WHEN need_approval = 1 THEN '1' ELSE '0' END || '|' || (SELECT CASE WHEN min(status) = max(status) THEN CAST(min(status) AS TEXT) ELSE 'several' END FROM action_run_job WHERE run_id = {W}) FROM action_run WHERE id = {W}")
for x in ("rerun", "jobs/0/rerun"): page("drew", f"/{A}/actions/runs/{WI}/cancel", {}); is_("stopped", "3|0|3", how()); page("drew", f"/{A}/actions/runs/{WI}/{x}", {}); quiet(); is_(f"{x}: it waits to be let run again", "7|1|7", how()); is_("nobody gets it", [], near.fetch(9)); page("drew", f"/{A}/actions/runs/{WI}/jobs/0/rerun", {}); is_("nor by one job of it", ("7|1|7", []), (how(), near.fetch(9)))
once_more = lambda: page("drew", f"/{A}/pulls/{n}/action-user-trust", {"trust": "once"})[0] in (200, 303); once_more(); quiet(); is_("not by somebody who hasn't seen it", [], near.fetch(9))
page("drew", f"/{A}/pulls/{n}"); put("kim-all", "kim/kims", F + "worse.yml", "on: pull_request\njobs: {w: {runs-on: docker, steps: [{run: worse}]}}\n", branch="evil"); quiet(); once_more(); quiet(); is_("nor what came after the page was shown", [], [t for t in near.fetch(9) if b"base" not in (t["workflow_payload"] if isinstance(t["workflow_payload"], bytes) else t["workflow_payload"].encode())])
page("drew", f"/{A}/pulls/{n}"); is_("let run once", True, once_more()); quiet(); got = near.fetch(9); is_("it runs", True, len(got) > 0); is_("without secrets", False, any(SECRET in t["secrets"].values() for t in got))
FJ = [context(t)["token"] for t in got]; is_("its token only reads", True, {api(j, m, p, b) for j in FJ for m, p, b in (("POST", f"repos/{A}/issues", {"title": "bad"}), ("POST", f"repos/{A}/contents/bad", {"content": "eA==", "message": "bad", "branch": "main"}), ("POST", f"repos/{A}/releases", {"tag_name": "bad"}))} <= {401, 403, 404}); is_("and sees nothing hidden", True, {api(j, "GET", f"repos/{H}") for j in FJ} == {404})
v_ = lambda n, job: db(f"UPDATE user SET visibility = {n} WHERE lower_name = 'drew'", True) or {api(j, "GET", "packages/drew") for j in job}; is_("packages of somebody hidden aren't for a fork's job", (True, True), (v_(0, FJ) == {200}, v_(2, FJ) <= {401, 403, 404})); v_(0, [])
is_("titles are made safe", False, any("<script>alert(1)" in page("drew", x)[1] for x in (f"/{A}/actions", f"/{A}/pulls/{n}", f"/{A}/actions?workflow=ci.yml", f"/{A}/actions/runs/{db('SELECT max(\"index\") FROM action_run')}")))
is_("a badge's too", False, "<script>" in page(None, f"/{A}/actions/workflows/ci.yml/badge.svg?label=%3Cscript%3E&style=flat&color=%22%3E%3Cscript%3E")[1])
is_("a log is never a page", (200, False), (lambda r: (r[0], "text/html" in r[1].get("Content-Type", "")))(rn.web(B, "GET", f"/{A}/actions/runs/1/jobs/0/attempt/1/logs")))
RI, RJ, RA = db("SELECT r.\"index\" || ' ' || j.id || ' ' || t.attempt FROM action_run_job j JOIN action_run r ON r.id = j.run_id JOIN action_task t ON t.id = j.task_id WHERE t.log_length > 0 AND EXISTS (SELECT 1 FROM action_task_step s WHERE s.task_id = t.id) AND r.repo_id = (SELECT id FROM repository WHERE lower_name = 'acts') ORDER BY j.id LIMIT 1").split(); J_ = db(f"SELECT count(*) FROM action_run_job WHERE run_id = (SELECT run_id FROM action_run_job WHERE id = {RJ}) AND id < {RJ}")
s_, t, _ = page("drew", f"/{A}/actions/runs/{RI}/jobs/{J_}/attempt/{RA}", json.dumps({"logCursors": [{"step": 0, "cursor": 0, "expanded": True}] * 500}).encode(), Content_Type="application/json"); is_("a step asked for 500 times is read once", (200, 1), (s_, len(json.loads(t)["logs"]["stepsLog"])))
# a maintainer puts a label on it: the base's workflow runs what is in the fork, so without secrets; for pull_request_target it runs the base's, with them
for _ in range(9):
    for t in near.fetch(): near.log(t["id"], 0, ["x"]); near.state(t["id"], 1, [(1, 0, 1)])
text_of = lambda t: t["workflow_payload"].decode() if isinstance(t["workflow_payload"], bytes) else t["workflow_payload"]
last_run = lambda where: (lambda l: l[0] if l else None)(db(f"SELECT r.\"index\" || '|' || r.status || '|' || coalesce(r.pre_execution_error_code, 0) || '|' || coalesce(r.pre_execution_error_details, '') FROM action_run r JOIN repository o ON o.id = r.repo_id WHERE o.lower_name = 'acts' AND {where} ORDER BY r.id DESC LIMIT 1").split("\n"))
shown = lambda index: page("drew", f"/{A}/actions/runs/{index}/jobs/0/attempt/1")[1]
for what, name in (("pull_request", "marked"), ("pull_request_target", "aimed")): put("all", A, f"{F}{name}.yml", f"on: {{{what}: {{types: [labeled]}}}}\njobs: {{{name}: {{runs-on: docker, steps: [{{run: '{name} ${{{{ secrets.KEY }}}}'}}]}}}}\n")
quiet()
for _ in range(9):
    for t in near.fetch(): near.log(t["id"], 0, ["x"]); near.state(t["id"], 1, [(1, 0, 1)])
lid = json.loads(api("all", "POST", f"repos/{A}/labels", {"name": "go", "color": "#00ff00"}, False)[1])["id"]; is_("a label", 200, api("all", "POST", f"repos/{A}/issues/{n}/labels", {"labels": [lid]})); quiet()
got = {k: t for t in near.fetch(9) for k in ("marked", "aimed") if k in text_of(t)}; is_("both run", {"marked", "aimed"}, set(got))
is_("the fork's code gets no secret, the target's does", (False, True), tuple(k in got and SECRET in got[k]["secrets"].values() for k in ("marked", "aimed")))
if "marked" in got: MJ = context(got["marked"])["token"]; is_("and its token only reads", True, api(MJ, "GET", f"repos/{A}") == 200 and api(MJ, "POST", f"repos/{A}/issues", {"title": "bad"}) in (401, 403, 404))
is_("the run says so, and why", (True, False), tuple("Secrets were withheld from this run: KEY" in shown(last_run(f"r.workflow_id = '{x}.yml'").split("|")[0]) for x in ("marked", "aimed")))
for t in got.values(): near.log(t["id"], 0, ["x"]); near.state(t["id"], 1, [(1, 0, 1)])
# trust taken back: what was let through before asks anew when it begins again, whole or by one job (forkejo#78)
def finish(): [(near.log(t["id"], 0, ["x"]), near.state(t["id"], 1, [(1, 0, 1)])) for _ in range(9) for t in near.fetch(9)]
trusting = lambda how_: page("drew", f"/{A}/pulls/{n}/action-user-trust", {"trust": how_})[0] in (200, 303)
fork_run = lambda where: db(f"SELECT id || ' ' || \"index\" FROM action_run WHERE is_fork_pull_request = 1 AND {where} ORDER BY id DESC LIMIT 1").split()
once_let = fork_run("workflow_id = 'evil.yml' AND approved_by <> 0"); is_("always", True, trusting("always")); put("kim-all", "kim/kims", "trusted.txt", "x", branch="evil"); quiet(); trusted = fork_run("workflow_id = 'evil.yml' AND approved_by = 0 AND need_approval = 0"); is_("trusted, it begins at once", True, bool(trusted) and trusted != once_let); finish(); quiet()
is_("revoked", True, trusting("revoke")); quiet(); finish()
for (W, WI), name in ((once_let, "let once"), (trusted, "begun while trusted")):
    for x in ("rerun", "jobs/0/rerun"):
        page("drew", f"/{A}/actions/runs/{WI}/cancel", {}); page("drew", f"/{A}/actions/runs/{WI}/{x}", {}); quiet(); is_(f"{name}, {x} after revoke: it waits", "7|1|7", how()); is_(f"{name}, {x}: nobody gets it", [], near.fetch(9))
    page("drew", f"/{A}/actions/runs/{WI}/cancel", {})
# stopped before anybody let it run, the author trusted later, one job begun again: what needs it goes on too (forkejo#86)
put("kim-all", "kim/kims", F + "two.yml", "on: pull_request\njobs: {build: {runs-on: docker, steps: [{run: build-two}]}, test: {runs-on: docker, needs: build, steps: [{run: test-two}]}}\n", new_branch="two"); c, t = api("kim-all", "POST", f"repos/{A}/pulls", {"title": "two", "head": "kim:two", "base": "main"}, False); is_("another pull request", 201, c); quiet(); two_n = json.loads(t)["number"]
W, WI = fork_run("workflow_id = 'two.yml'"); page("drew", f"/{A}/actions/runs/{WI}/cancel", {}); quiet(); is_("stopped before anybody let it run", "3|0|3", how()); is_("trusted from the other one", True, trusting("always")); quiet(); finish(); quiet()
steps = lambda got: sorted(x for t in got for x in ("build-two", "test-two") if x in text_of(t))
text_of = lambda t: t["workflow_payload"].decode() if isinstance(t["workflow_payload"], bytes) else t["workflow_payload"]
page("drew", f"/{A}/actions/runs/{WI}/jobs/0/rerun", {}); quiet(); got = near.fetch(9); is_("the first job begins", ["build-two"], steps(got)); [(near.log(t["id"], 0, ["x"]), near.state(t["id"], 1, [(1, 0, 1)])) for t in got]; quiet()
got = near.fetch(9); is_("and then what needs it", ["test-two"], steps(got)); [(near.log(t["id"], 0, ["x"]), near.state(t["id"], 1, [(1, 0, 1)])) for t in got]; quiet()
trusting("revoke"); api("all", "PATCH", f"repos/{A}/pulls/{two_n}", {"state": "closed"}); quiet(); finish(); quiet()
# switched off is switched off for pull requests of others too
page("drew", f"/{A}/actions/disable?workflow=aimed.yml", {}); before = db("SELECT count(*) FROM action_run WHERE workflow_id = 'aimed.yml'"); api("all", "DELETE", f"repos/{A}/issues/{n}/labels/{lid}"); api("all", "POST", f"repos/{A}/issues/{n}/labels", {"labels": [lid]}); quiet(); is_("a disabled workflow for pull_request_target stays off", before, db("SELECT count(*) FROM action_run WHERE workflow_id = 'aimed.yml'"))
# a stranger's run names a group of the repository's: it neither stops nor holds up what is in it
api("all", "DELETE", f"repos/{A}/contents/{F}marked.yml", {"sha": json.loads(api("all", "GET", f"repos/{A}/contents/{F}marked.yml", None, False)[1])["sha"], "message": "gone"}); quiet(); [near.state(t["id"], 1, [(1, 0, 1)]) for _ in range(9) for t in near.fetch(9)]
GROUP = "on: {%s}\nconcurrency: {group: deploy, cancel-in-progress: %s}\njobs: {%s: {runs-on: docker, steps: [{run: %s}]}}\n"
put("kim-all", "kim/kims", F + "stop.yml", GROUP % ("pull_request: ", "true", "stop", "stop"), branch="evil"); quiet(); put("all", A, F + "deploy.yml", GROUP % ("push: {branches: [deploy]}", "false", "deploy", "deploy")); quiet(); api("all", "POST", f"repos/{A}/branches", {"new_branch_name": "deploy", "old_branch_name": "main"}); quiet()
put("kim-all", "kim/kims", "again.txt", "x", branch="evil"); quiet(); is_("a stranger's group is its own", "0", db("SELECT count(*) FROM action_run WHERE concurrency_group = 'deploy' AND is_fork_pull_request = 1")); is_("the deployment goes on", True, any("deploy" in text_of(t) for t in near.fetch(9)))
for t in db("SELECT id FROM action_task WHERE status = 6").split(): refused(near.state, int(t), 1, [(1, 0, 1)])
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
is_("jobs of one run stay few", True, int(db("SELECT max(n) FROM (SELECT count(*) AS n FROM action_run_job GROUP BY run_id) AS x")) <= 256)
# what is packed small
zeros = lambda size: gzip.compress(b"\0" * size); connect = lambda path, body, **h: rn.web(B, "POST", "/api/actions/" + path, body, Content_Type="application/proto", Content_Encoding="gzip", **h); me = {"x_runner_uuid": near.uuid, "x_runner_token": near.token}
is_("nobody unpacks much here", {429}, {connect(x, zeros(1 << 20))[0] for x in ("ping.v1.PingService/Ping", "runner.v1.RunnerService/Register")}); is_("a runner no more than there is room for", 429, connect("runner.v1.RunnerService/UpdateLog", zeros(100 << 20), **me)[0]); is_("without gzip neither", 429, rn.web(B, "POST", "/api/actions/ping.v1.PingService/Ping", b"x" * 100000, Content_Type="application/proto")[0])
is_("what isn't gzip or cut off", {400}, {connect("ping.v1.PingService/Ping", x)[0] for x in (b"nothing", zeros(5000)[:-12])}); is_("gzip itself is fine", 200, connect("ping.v1.PingService/Ping", gzip.compress(b"\x0a\x02me"))[0])
# too much is said in the run
def nested(n): return "'0123456789'" if n == 0 else "format('" + "{0}" * 8 + "', " + nested(n - 1) + ")"
one = lambda more, job="runs-on: docker, steps: [{run: ls}]": f"on: {{push: {{branches: [big]}}}}\n{more}jobs: {{a: {{{job}}}}}\n"
api("all", "POST", f"repos/{A}/branches", {"new_branch_name": "big", "old_branch_name": "main"}); quiet()
for name, text, words in (("title", one(f'run-name: "${{{{ {nested(12)} }}}}"\n'), "makes too much"), ("job", one("", f'name: "${{{{ {nested(12)} }}}}", runs-on: docker, steps: [{{run: ls}}]'), "makes too much"), ("group", one(f'concurrency: "${{{{ {nested(12)} }}}}"\n'), "makes too much"),
                          ("jobs", one("env: {A: " + "x" * 60000 + "}\n", "runs-on: docker, strategy: {matrix: {" + ", ".join(k + ": [0,1,2,3,4,5,6,7,8,9]" for k in "abc") + "}}, steps: [{run: ls}]"), "too big"), ("none", "on: {push: {branches: [big]}}\njobs: {}\n", "no jobs"), ("huge", one("# " + "x" * 1100000 + "\n"), "too large")):
    t0 = time.time(); is_(f"{name}: taken as a file", 201, put("all", A, f"{F}big-{name}.yml", text, branch="big")); quiet(20); d = time.time() - t0; r = (last_run(f"r.workflow_id = 'big-{name}.yml'") or "0|0|0|").split("|", 3)
    is_(f"{name}: the run failed and says why", True, r[1] == "2" and r[2] in ("1", "2") and words in r[3] or r); is_(f"{name}: on its page too", True, words in shown(r[0])); is_(f"{name}: quickly", True, d < 25 or d)
    api("all", "DELETE", f"repos/{A}/contents/{F}big-{name}.yml", {"sha": json.loads(api("all", "GET", f"repos/{A}/contents/{F}big-{name}.yml?ref=big", None, False)[1])["sha"], "message": "gone", "branch": "big"}); quiet()
# a file can't say which job called it
put("all", A, F + "forged.yml", one("__metadata: {workflow_call_parent: abc, workflow_call_id: abc, namespace: abc}\n"), branch="big"); quiet(); is_("nobody called it", "0", db("SELECT count(*) FROM action_run_job j JOIN action_run r ON r.id = j.run_id WHERE r.workflow_id = 'forged.yml' AND instr(CAST(j.workflow_payload AS TEXT), 'workflow_call_parent') > 0")); is_("and it runs", True, last_run("r.workflow_id = 'forged.yml'").split("|")[1] in ("5", "6"))
# many jobs for labels nobody has are in nobody's way
for _ in range(9):
    for t in near.fetch(9): near.state(t["id"], 1, [(1, 0, 1)])
put("all", A, F + "queue.yml", "on: {push: {branches: [queue]}}\njobs: {q: {runs-on: docker, steps: [{run: queue}]}}\n"); quiet()
for _ in range(9):
    for t in near.fetch(9): near.state(t["id"], 1, [(1, 0, 1)])
J0 = db("SELECT max(id) FROM action_run_job"); db(f"WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM c WHERE n < 1500) INSERT INTO action_run_job (run_id, repo_id, owner_id, commit_sha, is_fork_pull_request, name, attempt, handle, workflow_payload, job_id, needs, runs_on, task_id, status, started, stopped, created, updated) SELECT run_id, repo_id, owner_id, commit_sha, FALSE, 'w', 1, 'waits-' || n, workflow_payload, 'w', 'null', '[\"nobody-' || (n % 700) || '\"]', 0, 5, 0, 0, 1, 1 FROM action_run_job, c WHERE id = {J0}", True)
api("all", "POST", f"repos/{A}/branches", {"new_branch_name": "queue", "old_branch_name": "main"}); quiet(); is_("a job behind 1,500 others is found", True, any("queue" in text_of(t) for t in near.fetch(9))); db("DELETE FROM action_run_job WHERE handle LIKE 'waits-%'", True)
# a job that can't be put together: others go on, and its run says so
both = runner("all", "user", "both", ("odd",)); ODD = "on: {push: {branches: [odd]}}\njobs: {o: {runs-on: odd, steps: [{run: odd}]}}\n"
for r in (A, H): put("all", r, F + "odd.yml", ODD)
quiet(); kept = db("SELECT hex(data) FROM secret WHERE name = 'KEY' AND repo_id = (SELECT id FROM repository WHERE lower_name = 'acts')"); db("UPDATE secret SET data = x'00' WHERE name = 'KEY' AND repo_id = (SELECT id FROM repository WHERE lower_name = 'acts')", True)
for r in (A, H): api("all", "POST", f"repos/{r}/branches", {"new_branch_name": "odd", "old_branch_name": "main"}); quiet()
got = both.fetch(9); is_("the other repository's job is given out", [H], [context(t)["repository"] for t in got]); [both.fetch(9) for _ in range(3)]; r = last_run("r.workflow_id = 'odd.yml'").split("|", 3); is_("the odd one failed", True, r[1] == "2" and "couldn't be given to a runner" in r[3] or r)
db(f"UPDATE secret SET data = x'{kept}' WHERE name = 'KEY' AND repo_id = (SELECT id FROM repository WHERE lower_name = 'acts')", True); [both.state(t["id"], 1, [(1, 0, 1)]) for t in got]
# again, eight times at once
rid, idx = db("SELECT r.id || ' ' || r.\"index\" FROM action_run r WHERE r.workflow_id = 'ci.yml' AND r.status = 1 AND r.pre_execution_error_code = 0 AND r.repo_id = (SELECT id FROM repository WHERE lower_name = 'acts') ORDER BY r.id LIMIT 1").split(); was = int(db(f"SELECT max(attempt) FROM action_run_job WHERE run_id = {rid}")); page("drew", f"/{A}/actions"); many(8, lambda _: page("drew", f"/{A}/actions/runs/{idx}/rerun", {})[0]); is_("run again once", was + 1, int(db(f"SELECT max(attempt) FROM action_run_job WHERE run_id = {rid}")))
# given away: its runners and the token for new ones stay behind
api("all", "POST", "user/repos", {"name": "leaves", "auto_init": True, "default_branch": "main"}); L = "drew/leaves"; api("all", "PATCH", "repos/" + L, {"has_actions": True}); old = runner("all", f"repos/{L}", "old"); tok = json.loads(api("all", "GET", f"repos/{L}/actions/runners/registration-token", None, False)[1])["token"]; is_("its runner may ask", [], old.fetch())
is_("given to an organisation", True, api("all", "POST", f"repos/{L}/transfer", {"new_owner": "guild"}) in (201, 202)); is_("it is there", 200, api("all", "GET", "repos/guild/leaves")); is_("the old runner is out", "401", refused(old.fetch)); is_("the old token lets nobody in", True, refused(rn.Runner(B).call, "Register", {"name": "bad", "token": tok, "labels": ["docker"]}) != "taken")
# ends
api("all", "PATCH", "repos/" + A, {"has_actions": False}); is_("switched off", {404}, {page("drew", f"/{A}/actions{x}")[0] for x in ("", "/runs/1", "/workflows/ci.yml/badge.svg")}); is_("and by the API", True, {api("all", "GET", f"repos/{A}/actions/{x}") for x in ("runs", "tasks")} == {404}); api("all", "PATCH", "repos/" + A, {"has_actions": True})
api("all", "DELETE", "repos/" + H); is_("a repository's go with it", "0", db(f"SELECT (SELECT count(*) FROM action_run WHERE id = {RID[H][0]}) + (SELECT count(*) FROM secret WHERE repo_id NOT IN (SELECT id FROM repository) AND repo_id > 0) + (SELECT count(*) FROM action_variable WHERE repo_id NOT IN (SELECT id FROM repository) AND repo_id > 0)")); is_("and its runner", "401", refused(dark.fetch))
start("[actions]\nENABLED = false\n"); is_("switched off for all", True, {page("drew", x)[0] for x in ("/drew/sample/actions", "/user/settings/actions/secrets", "/admin/actions/runners")} == {404} and refused(near.fetch) in ("401", "404", "501"))
done()
