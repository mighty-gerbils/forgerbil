#!/usr/bin/env python3
"""action-writes.py [-v]: writes.py for Actions: secrets, variables, runners, workflows started by pushes, issues, pull requests, by hand; a runner
(runner.py) takes the jobs, says how they go and sends logs, summaries and artifacts; pages, API and tables compared. After tools/ref-copy.sh and a fresh port."""
import base64, importlib.util, io, json, os, re, sys, time, urllib.parse, yaml, zipfile
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
f = load("file-writes"); rn = load("runner"); w, p, a, sent, get, ask, kept, D, R, N = f.w, f.p, f.a, f.sent, f.get, f.ask, f.kept, f.D, f.R, f.N
T = "/drew/acts"; A = "repos/drew/acts"; runners = {}; tasks = {}; numbers = {}
sql = lambda base, q: f.r.ask(base, q)
ID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
def clean(s):                                # what is made by chance, or by the clock, and what is wrong with a YAML text, in other words
    s = re.sub(r"yaml: line \d+: [^\"<\\]*", "yaml: wrong", s)
    s = re.sub(r"\b(in|after) -?(\d+h)?(\d+m)?\d+s", r"\1 T", s); s = re.sub(r'(<input type="text" value=|data-clipboard-text=)"[\w-]{40,43}"', r'\1"TOKEN"', s)
    s = re.sub(r"The workflow must contain at least one job without dependencies\.|No matching online runner with label: [\w-]+", "WHY", s)   # Forgejo looks at the jobs in an order of chance and stops at the first fault
    s = re.sub(r"(/actions/(?:variables|secrets)/)\d+(/(?:edit|delete))", r"\1N\2", s)   # PostgreSQL uses numbers up on what is refused
    s = re.sub(ID, "UUID", s); s = re.sub(r"\b[0-9a-f]{40}\b", "SHA", s); s = re.sub(r"localhost:301[789]", "HOST", s); s = re.sub(r"eyJ[\w.-]+", "JWT", s); s = re.sub(r"20[23]\d-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|\+00:00)", "TIME", s)
    return re.sub(r'(sig(?:nature)?=)[\w%=-]+', r"\1S", re.sub(r"expires=[^&\"]+", "expires=E", s))
def step(doc):                               # its answer is a text, or what is raised
    def deco(g):
        def go(base):
            try: v = g(base)
            except rn.Refused as e: return (int(str(e)[:3]), None, None, "refused " + str(e)[4:].split(":")[0])
            return (0, None, None, clean(v if isinstance(v, str) else json.dumps(v, indent=1, sort_keys=True)))
        go.__doc__ = doc; return go
    return deco
def until(base, q, want=lambda s: s not in ("", "0"), seconds=15):
    end = time.time() + seconds
    while time.time() < end:
        s = sql(base, q)
        if want(s): return s
        time.sleep(.15)
    return "never: " + sql(base, q)
WHERE = "repo_id = (SELECT id FROM repository WHERE lower_name = 'acts' AND owner_name = 'drew')"
def quiet(base):                             # nothing new for a while: events are worked on after the answer
    last = None; end = time.time() + 40
    while time.time() < end:
        n = sql(base, "SELECT (SELECT count(*) FROM action_run) || '/' || (SELECT coalesce(sum(status), 0) FROM action_run_job) || '/' || (SELECT count(*) FROM commit_status) || '/' || (SELECT count(*) FROM action_run_job)")
        if n != last: last = n; since = time.time()
        elif time.time() - since > 2.6: return
        time.sleep(.2)
def runs(doc="how all runs stand"):
    def g(base): quiet(base); return sql(base, f"SELECT r.\"index\", r.title, r.workflow_id, r.event, r.trigger_event, r.status, r.ref, r.need_approval, r.is_fork_pull_request, r.concurrency_group, r.pre_execution_error_code, j.name, j.job_id, j.status, j.attempt, j.needs, j.runs_on FROM action_run r LEFT JOIN action_run_job j ON j.run_id = r.id WHERE r.{WHERE} ORDER BY r.\"index\", j.id")
    return step(doc)(g)
def write(path, text, branch="main", new=True, message=None, who=D):
    def g(base):
        old = None
        v = {"content": base64.b64encode(text.encode()).decode(), "branch": branch, "message": message or ("Add " + path), "author": {"name": "drew", "email": "drew@example.test"}, "dates": {"author": "2026-01-02T03:04:05Z", "committer": "2026-01-02T03:04:05Z"}}
        if not new: old = json.loads(call(base, "GET", f"{A}/contents/{path}?ref={branch}")[1]); v["sha"] = old["sha"]
        st, b = call(base, "POST" if new else "PUT", f"{A}/contents/{path}", v, who); quiet(base); return f"{st}" + ("" if st < 300 else b[:200])
    return step(f"{'adds' if new else 'changes'} {path} on {branch}")(g)
def call(base, method, path, v=None, who=D):
    st, h, b = rn.web(base, method, "/api/v1/" + path, None if v is None else json.dumps(v).encode(), Content_Type="application/json", Authorization="token " + a.TOKENS[who]); return st, b.decode("utf8", "replace")
def register(name, where, labels, ephemeral=False):   # by a registration token, as forgejo-runner does
    def g(base):
        st, b = call(base, "GET", f"{where}/actions/runners/registration-token"); token = json.loads(b)["token"]; r = rn.Runner(base); v = r.call("Register", {"name": name, "token": token, "version": "v12", "labels": labels, "ephemeral": ephemeral})["runner"]
        runners[base, name] = rn.Runner(base, v["uuid"], v["token"]); return {k: x for k, x in v.items() if k not in ("uuid", "token")}
    return step(f"registers {name} for {where}")(g)
def declare(name, labels): return step(f"{name} declares {labels}")(lambda base: {k: v for k, v in runners[base, name].call("Declare", {"version": "v12.1", "labels": labels})["runner"].items() if k not in ("uuid", "token")})
def told(t):                                 # a task, as far as it is to be the same
    c = rn.plain(t.get("context", {})); v = c.get("event") if isinstance(c.get("event"), dict) else {}; v.pop("total_commits", None); v.pop("size", None); (v.get("repository") or {}).pop("size", None)   # Forgejo says 0 for what was written by the API
    c = {k: v for k, v in c.items() if k not in ("token", "gitea_runtime_token", "forgejo_runtime_token")}; s = {k: "TOKEN" if len(v) == 40 and k in ("GITHUB_TOKEN", "GITEA_TOKEN", "FORGEJO_TOKEN") else v for k, v in t["secrets"].items()}
    return {"payload": yaml.load(t.get("workflow_payload"), yaml.BaseLoader), "context": c, "secrets": s, "vars": t["vars"], "needs": t["needs"]}
def fetch(runner, name, capacity=None):      # name: what the task is called from now on
    def g(base):
        quiet(base); l = runners[base, runner].fetch(capacity)
        for i, t in enumerate(l): tasks[base, name + ("" if i == 0 else str(i))] = t
        return [told(t) for t in l]
    return step(f"{runner} fetches {name}")(g)
def go(runner, name, result=1, steps=((1, 0, 2),), lines=("one", "two"), outputs=None, end=True):   # a job from its beginning to its end
    def g(base):
        r = runners[base, runner]; t = tasks[base, name]["id"]; out = [r.state(t, 0, [(0, 0, 0) for _ in steps]).get("state", {}).get("result", 0)]
        out.append(r.log(t, 0, list(lines), more=not end)); out.append({**r.state(t, result, steps, outputs), "state": 0} if end else 0); out[-1] = {"sent": sorted(out[-1]["sent_outputs"])} if end else 0; quiet(base); return out
    return step(f"{name} ends with {result}")(g)
def runner_call(runner, name, what, make): return step(f"{runner} {what} for {name}")(lambda base: runners[base, runner].call(what, make(tasks[base, name]["id"] if name else 0)))
def token(base, name): return rn.plain(tasks[base, name]["context"])["token"]
def as_job(name, method, path, v=None, body=False):   # with the job's own token, by the API
    def g(base): st, h, b = rn.web(base, method, f.fill(base, path) if path.startswith("/") else "/api/v1/" + f.fill(base, path), None if v is None else json.dumps(v).encode(), Content_Type="application/json", Authorization="token " + token(base, name)); return f"{st} " + (b.decode()[:20000] if body and st < 300 else "")
    return step(f"the job {name} asks {method} {path}")(g)
def artifact(name, what, data, twice=False):  # v4: made, sent in blocks, finished, listed, fetched
    def g(base):
        c = rn.plain(tasks[base, name]["context"]); jwt = c["gitea_runtime_token"]; claims = json.loads(base64.urlsafe_b64decode(jwt.split(".")[1] + "==")); scope = next(s for s in claims["scp"].split() if s.startswith("Actions.Results")).split(":"); ids = {"workflow_run_backend_id": scope[1], "workflow_job_run_backend_id": scope[2]}; out = []
        st, v = rn.twirp(base, jwt, "CreateArtifact", {**ids, "name": what, "version": 4}); out.append(st); url = v["signedUploadUrl"]; half = len(data) // 2; blocks = []
        for i, b in enumerate((data[:half], data[half:])): k = base64.b64encode(b"block%d" % i).decode(); blocks.append(k); out.append(rn.web(base, "PUT", url + "&comp=block&blockid=" + urllib.parse.quote(k), b, Content_Type="application/octet-stream")[0])
        out.append(rn.web(base, "PUT", url + "&comp=blocklist", ('<?xml version="1.0" encoding="utf-8"?><BlockList>' + "".join(f"<Latest>{k}</Latest>" for k in blocks) + "</BlockList>").encode())[0])
        import hashlib; st, v = rn.twirp(base, jwt, "FinalizeArtifact", {**ids, "name": what, "size": str(len(data)), "hash": "sha256:" + hashlib.sha256(data).hexdigest()}); out += [st, {k: x for k, x in v.items() if k == "ok"} if isinstance(v, dict) else v]
        st, v = rn.twirp(base, jwt, "ListArtifacts", ids); out += [st, [(x["name"], x["size"]) for x in v["artifacts"]]]; st, v = rn.twirp(base, jwt, "GetSignedArtifactURL", {**ids, "name": what}); st2, h, b = rn.web(base, "GET", v["signedUrl"]); out += [st, st2, b == data]; return out
    return step(f"{name} keeps the artifact {what}")(g)
def packed(files):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z: [z.writestr(zipfile.ZipInfo(k), v) for k, v in files.items()]
    return b.getvalue()
def zipped(who, path):                       # a .zip as what is in it
    def g(base): st, h, b = rn.web(base, "GET", f.fill(base, path), Authorization="token " + a.TOKENS[who]); return [st, h.get("Content-Type"), {k: v for k, v in ((n, zipfile.ZipFile(io.BytesIO(b)).read(n).decode()) for n in zipfile.ZipFile(io.BytesIO(b)).namelist())} if st == 200 else ""]
    return step(f"{who} gets {path}")(g)
def view(n, job=0, attempt=0, who=D, cursors=()):     # what the page of a run asks for again and again
    def g(base):
        import urllib.request; q = urllib.request.Request(f"{base}{T}/actions/runs/{n}/jobs/{job}" + (f"/attempt/{attempt}" if attempt else ""), json.dumps({"logCursors": [{"step": s, "cursor": c, "expanded": True} for s, c in cursors]}).encode(), {"Content-Type": "application/json", "Origin": base})
        try: x = f.r.who_asks(base, who).open(q, timeout=30)
        except urllib.error.HTTPError as e: return str(e.status)
        t = x.read().decode(); t = re.sub(r'<relative-time[^>]*>[^<]*</relative-time>', "AGO", re.sub(r'\\u003c?relative-time.*?/relative-time\\u003e', "AGO", t)); t = re.sub(r"\b(in|after) -?(\d+h)?(\d+m)?\d+s", r"\1 T", t); v = json.loads(t); return json.dumps(quietly(v), indent=1, sort_keys=True)
    return step(f"{who} looks at run {n} job {job} {cursors}")(g)
def quietly(v):                              # how long something took depends on the clock
    if isinstance(v, dict): return {k: "T" if k in ("duration", "triggeredAt", "time_since_started_html") else round(x, 5) if k == "timestamp" else quietly(x) for k, x in v.items()}
    return [quietly(x) for x in v] if isinstance(v, list) else v
tidy0 = a.tidy
def tidy(v, reading=False):
    v = tidy0(v, reading)
    def go(v):
        if isinstance(v, dict): return {k: "SECRET" if k in ("token", "uuid", "handle") and x else 0 if k == "duration" else "PAYLOAD" if k == "event_payload" else go(x) for k, x in v.items()}
        if isinstance(v, list) and v and isinstance(v[0], dict) and "ephemeral" in v[0]: v = sorted(v, key=lambda x: x["id"])   # those seen in the same second come in any order
        return [go(x) for x in v] if isinstance(v, list) else clean(v) if isinstance(v, str) else v
    return go(v)
a.tidy = tidy; SHA = lambda base: call(base, "GET", f"{A}/branches/main")[1]
label = w.LABEL
def named(folder, text):
    if text.startswith("{"):
        try: v = json.loads(text)
        except ValueError: return clean(label(folder, text))    # {…} of something else
        # meant: revoking trust takes the approval away from the runs that had it (Forgejo leaves it, and they can be run again)
        if folder == "ref-copy" and "need_approval" in v and v.get("id") in (26, 28): v["approved_by"] = 0
        for k in ("token", "token_hash", "token_salt", "token_last_eight", "uuid", "handle", "data", "runner_request_key", "event_payload", "log_filename", "storage_path", "log_indexes", "previous_duration", "blob_data", "workflow_payload"):
            if v.get(k): v[k] = "X"
        for k in ("started", "stopped", "updated", "created", "last_online", "last_active", "last_access", "prev", "next", "expired_unix"):
            if isinstance(v.get(k), int) and v[k] > w.START - 10: v[k] = "now"
        if "trigger_event" in v: v.pop("version", None)    # how often it was written
        text = json.dumps(v, sort_keys=True)
    return clean(label(folder, text))
def meant(who, method, path, fields, ref, ours):
    d = f"{who} {method} {path} {fields}"; two = (ref[0], ours[0])
    if "secrets/a-b" in d: return two == (404, 400)                                  # no such name can be
    if "attempt/7/logs" in d or "none.yml" in d and "sends" in d: return two == (500, 404)
    if "GET" in d and "/actions/manual" in d: return two == (405, 404)
    if "workflows/hand.yml/dispatches" in d: return two == (400, 422)
    if "POST" in d and "/forks" in d: return ref[0] == ours[0] and re.sub(r"watchers_count: \d+", "", ref[3]) == re.sub(r"watchers_count: \d+", "", ours[3])
    if "looks at run" in d: return ref[3].replace("\\n\"]", "\"]") == ours[3].replace("\\n\"]", "\"]")   # a line's end after HTML
    if "job one asks POST user/repos" in d: return ours[3].startswith("403")
    if "tasks?status=success&limit=2" in d: return two == (200, 200)                  # Forgejo minds the limit only when there is a page
    return False
w.MEANT = meant
w.LABEL = named; w.BY_ID += ["action_run", "action_run_job"]
CI = """name: Build it
on: [push, pull_request]
env: {WHOLE: yes}
jobs:
  one:
    runs-on: docker
    outputs: {what: "${{ steps.a.outputs.x }}"}
    steps: [{id: a, run: echo hi}, {uses: actions/checkout@v4}, {name: Last, run: "true"}]
  two:
    name: Second ${{ matrix.os }}
    needs: one
    strategy: {matrix: {os: [linux, mac], n: [1]}}
    runs-on: docker
    steps: [{run: "echo ${{ needs.one.outputs.what }}"}]
  three:
    needs: [one, two]
    if: always()
    runs-on: [docker, big]
    steps: [{run: ls}]
  never:
    needs: one
    if: github.ref == 'refs/heads/other'
    runs-on: docker
    steps: [{run: ls}]
"""
HAND = """name: By hand
run-name: Asked by ${{ github.actor }} for ${{ inputs.what }}
on:
  workflow_dispatch:
    inputs:
      what: {description: "What <b>it</b> is", required: true, type: string}
      kind: {type: choice, options: [a, b], default: b}
      sure: {type: boolean, default: false}
enable-email-notifications: true
jobs:
  only: {runs-on: docker, steps: [{run: "echo ${{ inputs.what }}"}]}
"""
TALK = """on:
  issues: {types: [opened, labeled, closed]}
  issue_comment:
  release: {types: [published]}
  pull_request_target: {types: [opened, labeled]}
concurrency: {group: "talk-${{ github.event_name }}", cancel-in-progress: true}
jobs:
  heard: {runs-on: docker, steps: [{run: "echo ${{ github.event.action }}"}]}
"""
CRON = "on: {schedule: [{cron: '5 4 * * *'}, {cron: '@weekly'}]}\njobs: {night: {runs-on: docker, steps: [{run: ls}]}}\n"
CALLED = "on: {workflow_call: {inputs: {who: {type: string, default: you}}, outputs: {said: {value: '${{ jobs.in.outputs.x }}'}}}}\njobs: {in: {runs-on: docker, outputs: {x: '${{ steps.s.outputs.x }}'}, steps: [{id: s, run: 'echo ${{ inputs.who }}'}]}}\n"
CALLER = "on: {push: {branches: [calls]}}\njobs:\n  far: {uses: ./.forgejo/workflows/called.yml, with: {who: me}, secrets: inherit}\n  then: {needs: far, runs-on: docker, steps: [{run: 'echo ${{ needs.far.outputs.said }}'}]}\n"
F = ".forgejo/workflows/"
STEPS = [
  ask(D, "POST", "user/repos", {"name": "acts", "auto_init": True, "default_branch": "main", "readme": "Default"}), ask(D, "PATCH", A, {"has_actions": True}), ask(D, "PUT", A + "/collaborators/robin", {"permission": "read"}),
  # secrets and variables, by the API and by forms
  *[ask(D, "PUT", f"{x}/actions/secrets/{n}", {"data": d}) for x in (A, "user", "orgs/guild") for n, d in (("Mine", "s3cret-" + x[:4]), ("mine", "again\r\nand more"))], ask(D, "PUT", A + "/actions/secrets/GITHUB_X", {"data": "x"}), ask(D, "PUT", A + "/actions/secrets/1x", {"data": "x"}), ask(D, "PUT", A + "/actions/secrets/x", {}),
  ask(R, "PUT", A + "/actions/secrets/x", {"data": "x"}), ask(R, "GET", A + "/actions/secrets"), *[ask(D, "GET", f"{x}/actions/secrets") for x in (A, "user", "orgs/guild")], ask(D, "PUT", "user/actions/secrets/gone", {"data": "x"}), ask(D, "DELETE", "user/actions/secrets/gone"), ask(D, "DELETE", "user/actions/secrets/gone"), ask(D, "DELETE", "user/actions/secrets/a-b"),
  *[x for o in (A, "user", "orgs/guild") for x in (ask(D, "POST", f"{o}/actions/variables/place", {"value": "of " + o}), ask(D, "POST", f"{o}/actions/variables/PLACE", {"value": "twice"}), ask(D, "PUT", f"{o}/actions/variables/place", {"value": "now " + o}), ask(D, "PUT", f"{o}/actions/variables/none", {"value": "x"}), ask(D, "GET", f"{o}/actions/variables/place"))],
  ask(D, "POST", A + "/actions/variables/old", {"value": "x"}), ask(D, "PUT", A + "/actions/variables/old", {"name": "new", "value": "y"}), ask(D, "PUT", A + "/actions/variables/new", {"name": "place", "value": "y"}, meant=(500, 409)), ask(D, "GET", A + "/actions/variables"), ask(D, "DELETE", A + "/actions/variables/new"), ask(D, "DELETE", A + "/actions/variables/new"), ask(D, "POST", A + "/actions/variables/ci", {"value": "x"}),
  ask(D, "GET", A + "/actions/variables?limit=1&page=2"),
  *[x for o in (T + "/settings", "/user/settings", "/org/guild/settings", "/admin") for x in (sent(D, o + "/actions/variables/new", {"name": "from_form", "data": "a\r\nb"}), sent(D, o + "/actions/variables/new", {"name": "from_form", "data": "x"}), sent(D, o + "/actions/variables/new", {"name": "", "data": "x"}), sent(D, o + "/actions/variables/new", {"name": "github_x", "data": "x"}), sent(R, o + "/actions/variables/new", {"name": "robins", "data": "x"}))],
  *[x for o in (T + "/settings", "/user/settings", "/org/guild/settings") for x in (sent(D, o + "/actions/secrets", {"name": "from_form", "data": "a\r\nb"}), sent(D, o + "/actions/secrets", {"name": "from_form", "data": "x"}), sent(D, o + "/actions/secrets", {"name": "a b", "data": "x"}), sent(D, o + "/actions/secrets", {"name": "a", "data": ""}))],
  # runners
  register("near", A, ["docker:docker://node:20", "big"]), register("mine", "user", ["docker"]), register("guilds", "orgs/guild", ["docker"]), register("all", "admin", ["docker", "far"]), register("once", A, ["special"], True), declare("near", ["docker", "big"]), declare("mine", []),
  *[ask(D, "GET", f"{o}/actions/runners{q}") for o in (A, "user", "orgs/guild", "admin") for q in ("", "?visible=true")], ask(R, "GET", A + "/actions/runners"), ask(D, "POST", A + "/actions/runners", {"name": "By API", "description": "made <b>", "ephemeral": True}, keep="made"), ask(D, "GET", A + "/actions/runners/{made}"), ask(D, "DELETE", A + "/actions/runners/{made}"), ask(D, "DELETE", A + "/actions/runners/{made}"),
  step("a wrong registration token")(lambda base: rn.Runner(base).call("Register", {"name": "x", "token": "0" * 40, "labels": []})), step("a wrong runner's token")(lambda base: rn.Runner(base, runners[base, "near"].uuid, "0" * 40).fetch()), step("nobody")(lambda base: rn.Runner(base).fetch()),
  # a push
  write(F + "ci.yml", CI), runs(), ask(D, "GET", A + "/actions/runners/jobs?labels=docker"), ask(D, "GET", A + "/actions/runners/jobs"), ask(D, "GET", A + "/actions/runs"), view(1), view(1, 1), get(N, T + "/actions/runs/1"), view(1, who=N),
  fetch("near", "one"), as_job("one", "GET", A, body=False), as_job("one", "GET", "user"), as_job("one", "GET", "repos/drew/secret"), as_job("one", "GET", "actions/run"), as_job("one", "POST", A + "/issues", {"title": "From a job"}), as_job("one", "POST", "user/repos", {"name": "never"}), as_job("one", "GET", A + "/actions/secrets"), as_job("one", "DELETE", A),
  view(1), runner_call("near", "one", "UpdateLog", lambda t: {"task_id": t, "index": 0, "rows": [{"time": {"s": 1700000000, "n": 5}, "content": "early *** \x1b[31mred\x1b[0m <b>"}]}), view(1, 0, 0, D, [(0, 0), (1, 0)]), runner_call("near", "one", "UpdateLog", lambda t: {"task_id": t, "index": 5, "rows": [{"content": "a gap"}]}),
  runner_call("near", "one", "UpdateStepSummary", lambda t: {"task_id": t, "summaries": [{"step_number": 0, "content": "# Done\n\n<script>x</script> **well**"}]}), runner_call("near", "one", "UpdateStepSummary", lambda t: {"task_id": t, "summaries": [{"step_number": 77, "content": "x"}]}),
  runner_call("mine", "one", "UpdateTask", lambda t: {"state": {"id": t, "result": 1}}), artifact("one", "things", packed({"a.txt": "one", "b/c.txt": "two" * 50})), artifact("one", "more", packed({"z": "z"})),
  go("near", "one", 1, [(1, 0, 3), (1, 3, 1), (1, 4, 1)], ["early *** \x1b[31mred\x1b[0m <b>", "two", "three\nin two", "four", "five", "six"], {"what": "it's done", "none": ""}), runs(), view(1, 0, 0, D, [(n, 0) for n in range(5)]), view(1, 0, 1, N, [(1, 2)]),
  fetch("near", "two", 5), go("near", "two", 1), go("near", "two1", 2, [(2, 0, 2)]), runs(), fetch("near", "three"), go("near", "three", 1), runs(), view(1, 1), view(1, 3), view(1, 9), get(D, T + "/actions"), get(D, T + "/actions/runs/1/artifacts"), zipped(D, T + "/actions/runs/1/artifacts/things"), get(N, T + "/actions/runs/1/jobs/0/logs"), get(D, T + "/actions/runs/1/jobs/0/attempt/1/logs"), get(D, T + "/actions/runs/1/jobs/0/attempt/7/logs"),
  # again
  sent(R, T + "/actions/runs/1/rerun"), sent(D, T + "/actions/runs/1/jobs/2/rerun"), runs(), fetch("near", "again"), view(1, 2), sent(D, T + "/actions/runs/1/rerun"), sent(D, T + "/actions/runs/1/cancel"), runs(), go("near", "again", 1), sent(D, T + "/actions/runs/1/rerun"), runs(), sent(D, T + "/actions/runs/1/cancel"), sent(R, T + "/actions/runs/1/cancel"), runs(),
  # by the API
  ask(N, "GET", A + "/actions/runs"), ask(D, "GET", A + "/actions/runs?status=cancelled&event=push"), ask(D, "GET", A + "/actions/runs?status=nonsense"), ask(D, "GET", A + "/actions/runs?run_number=1&ref=refs/heads/main"), step("knows the run")(lambda base: (kept.__setitem__((base, "run"), sql(base, "SELECT max(id) FROM action_run")), kept.__setitem__((base, "job"), sql(base, "SELECT min(id) FROM action_run_job WHERE run_id = (SELECT max(id) FROM action_run)")), kept.__setitem__((base, "art"), sql(base, "SELECT min(id) FROM action_artifact")), "")[-1]),
  ask(N, "GET", A + "/actions/runs/{run}"), ask(N, "GET", A + "/actions/runs/{run}/jobs"), ask(N, "GET", A + "/actions/jobs/{job}"), ask(N, "GET", "repos/drew/sample/actions/jobs/{job}"), ask(N, "GET", A + "/actions/jobs/{job}/logs"), ask(N, "GET", A + "/actions/jobs/{job}/logs?attempt=1"), ask(N, "GET", A + "/actions/jobs/{job}/logs?attempt=1&step=1"), ask(N, "GET", A + "/actions/jobs/{job}/logs?attempt=1&step=99"), ask(N, "GET", A + "/actions/jobs/{job}/logs?attempt=1&q=T&qi=1"), ask(N, "GET", A + "/actions/jobs/{job}/logs?attempt=1&q=two&format=ndjson"), ask(N, "GET", A + "/actions/jobs/{job}/logs?attempt=1&format=ndjson"),
  zipped(D, "/api/v1/" + A + "/actions/runs/{run}/logs"), ask(N, "GET", A + "/actions/tasks"), ask(N, "GET", A + "/actions/tasks?status=success&limit=2"), ask(N, "GET", A + "/actions/artifacts"), ask(N, "GET", A + "/actions/artifacts?name=more"), ask(N, "GET", A + "/actions/runs/{run}/artifacts"), ask(N, "GET", A + "/actions/artifacts/{art}"), ask(N, "GET", A + "/actions/artifacts/999"), ask(R, "DELETE", A + "/actions/artifacts/{art}"), ask(R, "POST", A + "/actions/runs/{run}/rerun"), ask(D, "POST", A + "/actions/jobs/{job}/rerun"), ask(D, "POST", A + "/actions/jobs/{job}/rerun"), runs(), ask(D, "POST", A + "/actions/runs/{run}/cancel"), runs(),
  # by hand
  write(F + "hand.yml", HAND), get(D, T + "/actions?workflow=hand.yml"), get(R, T + "/actions?workflow=hand.yml"), get(D, T + "/actions/manual?workflow=hand.yml"), sent(D, T + "/actions/manual", {"workflow": "hand.yml", "ref": "refs/heads/main", "inputs[what]": "this", "inputs[sure]": "on"}), sent(D, T + "/actions/manual", {"workflow": "hand.yml", "ref": "refs/heads/main"}), sent(D, T + "/actions/manual", {"workflow": "none.yml", "ref": "refs/heads/main"}), sent(R, T + "/actions/manual", {"workflow": "hand.yml", "ref": "refs/heads/main", "inputs[what]": "this"}),
  ask(D, "POST", A + "/actions/workflows/hand.yml/dispatches", {"ref": "main", "inputs": {"what": "that", "kind": "a"}, "return_run_info": True}), ask(D, "POST", A + "/actions/workflows/hand.yml/dispatches", {"ref": "main", "inputs": {"what": "quiet"}}), ask(D, "POST", A + "/actions/workflows/hand.yml/dispatches", {"ref": "main"}), ask(D, "POST", A + "/actions/workflows/hand.yml/dispatches", {"ref": "nowhere", "inputs": {"what": "x"}}), ask(D, "POST", A + "/actions/workflows/x.yml/dispatches", {"ref": "main"}), ask(D, "POST", A + "/actions/workflows/hand.yml/dispatches", {}), ask(R, "POST", A + "/actions/workflows/hand.yml/dispatches", {"ref": "main", "inputs": {"what": "x"}}), runs(),
  sent(D, T + "/actions/disable?workflow=hand.yml"), get(D, T + "/actions?workflow=hand.yml"), sent(R, T + "/actions/enable?workflow=hand.yml"), sent(D, T + "/actions/enable?workflow=hand.yml"), sent(D, T + "/actions/runs/3/prioritize"), sent(D, T + "/actions/runs/3/deprioritize"),
  # issues, comments, labels, releases
  write(F + "talk.yml", TALK), ask(D, "POST", A + "/labels", {"name": "bug", "color": "#aabbcc"}, keep="bug"), ask(D, "POST", A + "/issues", {"title": "One", "body": "b"}), runs(), ask(R, "POST", A + "/issues/1/comments", {"body": "hello"}), runs(), step("labels it")(lambda base: str(call(base, "POST", f"{A}/issues/1/labels", {"labels": [kept[base, "bug"]]})[0])), runs(), ask(D, "PATCH", A + "/issues/1", {"state": "closed"}), ask(D, "POST", A + "/releases", {"tag_name": "v1", "name": "First", "target_commitish": "main"}), runs(),
  # called ones, broken ones, by the clock
  write(F + "called.yml", CALLED), ask(D, "POST", A + "/branches", {"new_branch_name": "calls", "old_branch_name": "main"}), write(F + "caller.yml", CALLER, "calls"), runs(), write(F + "bad.yml", "on: push\njobs: {a: {steps: [x\n"), write(F + "odd.yml", "on: push\njobs: {a: {runs-on: docker, needs: nothing, steps: [{run: ls}]}}\n"), runs(), get(D, T + "/actions?workflow=bad.yml"), write(F + "night.yml", CRON),
  # a fork's pull request: it waits for somebody's word
  ask(R, "POST", A + "/forks", {"name": "acts2"}), step("robin writes")(lambda base: str(rn.web(base, "POST", "/api/v1/repos/robin/acts2/contents/new.txt", json.dumps({"content": "eA==", "branch": "main", "new_branch": "mine", "message": "Mine"}).encode(), Content_Type="application/json", Authorization="token " + a.TOKENS[R])[0])),
  ask(R, "POST", A + "/pulls", {"title": "From afar", "head": "robin:mine", "base": "main"}, keep="pull"), runs(), get(D, T + "/pulls/3"), get(R, T + "/pulls/3"), sent(R, T + "/pulls/3/action-user-trust", {"trust": "once"}), sent(D, T + "/pulls/3/action-user-trust", {"trust": "once"}), runs(), sent(D, T + "/pulls/3/action-user-trust", {"trust": "always"}), sent(D, T + "/pulls/3/action-user-trust", {"trust": "revoke"}), runs(),
  # badges, settings, ends
  *[get(N, f"{T}/actions/workflows/{x}/badge.svg{q}") for x, q in (("ci.yml", ""), ("ci.yml", "?branch=calls"), ("ci.yml", "?event=pull_request&style=plastic&label=x%3C"), ("none.yml", ""))], get(N, f"{T}/badges/workflows/ci.yml/badge.svg"), get(N, T + "/actions/runs/latest"),
  sent(R, T + "/actions/runs/1/delete"), sent(D, T + "/actions/runs/1/delete"), ask(D, "GET", A + "/actions/runs/{run}"), ask(D, "PATCH", A, {"archived": True}), ask(D, "PATCH", A, {"archived": False}), runs(),
]
PAGES = [T + "/actions", T + "/actions?workflow=ci.yml", T + "/actions?workflow=hand.yml", T + "/actions?status=2", T + "/actions?actor=2", T + "/actions/runs/2", T, T + "/commits/branch/main", T + "/pulls/3", *[o + "/actions/" + x for o in (T + "/settings", "/user/settings", "/org/guild/settings", "/admin") for x in ("runners?sort=oldest", "variables")], T + "/settings/actions/secrets", "/user/settings/actions/secrets", "/org/guild/settings/actions/secrets", T + "/settings/actions/runners/new", T + "/settings/units"]
TABLES = "action_run action_run_job action_task action_task_step action_task_output action_task_step_summary action_runner action_runner_token action_variable secret action_schedule action_schedule_spec action_user commit_status issue comment release".split()
less = w.PAGE; w.PAGE = lambda path, lines, ours: [clean(l) for l in less(path, lines, ours) if "KiB" not in l and not re.fullmatch(r"[\d.]+", l)]   # what git makes of a repository on the disk
if __name__ == "__main__": sys.exit(w.main(STEPS, TABLES, PAGES, p.before))
