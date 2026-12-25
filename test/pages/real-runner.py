#!/usr/bin/env python3
"""real-runner.py [URL]: Forgejo's own runner (code.forgejo.org/forgejo/runner:12, steps run in its container, no Docker) takes jobs from a server:
needs, outputs, a matrix, secrets that have to be masked, variables, git with the job's token, a job that fails, one that is cancelled. On the image,
on a fresh port (3018); with another address, such as a copy of the reference's, the same there. Alone."""
import base64, json, re, subprocess, sys, tempfile, time, urllib.error, urllib.request
B = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:3018"; failed = tried = 0; NAME = "forgerbil-runner"; I = "code.forgejo.org/forgejo/runner:12"
def is_(what, want, got):
    global failed, tried; tried += 1
    if want != got: failed += 1; print(f"FAILED {what}: {got!r}, not {want!r}")
def ask(method, path, v=None):
    r = urllib.request.Request(f"{B}/api/v1/{path}", None if v is None else json.dumps(v).encode(), {"Content-Type": "application/json", "Authorization": "Basic " + base64.b64encode(b"drew:reference-Pass1").decode()}, method=method)
    try: x = urllib.request.urlopen(r, timeout=30)
    except urllib.error.HTTPError as e: x = e
    t = x.read().decode("utf8", "replace")
    try: return x.status, json.loads(t)
    except ValueError: return x.status, t
R = "repos/drew/runs"
WORK = """name: Work
on: {push: {branches: [main]}, workflow_dispatch: {}}
env: {HELLO: "from the workflow"}
jobs:
  first:
    runs-on: here
    outputs: {said: "${{ steps.say.outputs.word }}"}
    steps:
      - id: say
        run: |
          echo "word=blue" >> "$GITHUB_OUTPUT"
          echo "$HELLO, ${{ vars.PLACE }}, ${{ github.repository }}, ${{ github.event_name }}"
          echo "secret: ${{ secrets.QUIET }}"
          echo "# Summary" >> "$GITHUB_STEP_SUMMARY"
      - name: Clone
        env: {TOKEN: "${{ github.token }}"}
        run: |
          git clone -q "$(echo "$GITHUB_SERVER_URL" | sed "s#://#://x:$TOKEN@#")/$GITHUB_REPOSITORY.git" got
          test "$(git -C got rev-parse HEAD)" = "$GITHUB_SHA" && echo "cloned the commit"
  many:
    needs: first
    runs-on: here
    strategy: {matrix: {n: [1, 2]}}
    steps: [{run: 'echo "n=${{ matrix.n }} word=${{ needs.first.outputs.said }}"'}]
  breaks:
    runs-on: here
    steps: [{run: "echo before; exit 3"}, {run: "echo never"}, {if: failure(), run: "echo cleaned"}]
  after:
    needs: breaks
    runs-on: here
    steps: [{run: "echo never"}]
  always:
    needs: [breaks, many]
    if: always()
    runs-on: here
    steps: [{run: 'echo "breaks was ${{ needs.breaks.result }}"'}]
"""
LONG = "on: {push: {branches: [long]}}\njobs: {long: {runs-on: here, steps: [{run: 'echo begun; sleep 120; echo ended'}]}}\n"
def until(f, seconds=90):
    end = time.time() + seconds; v = f()
    while not v and time.time() < end: time.sleep(.5); v = f()
    return v
def put(path, text, branch="main", **k): return ask("POST", f"{R}/contents/{path}", {"content": base64.b64encode(text.encode()).decode(), "branch": branch, "message": "Add " + path, **k})[0]
ask("DELETE", R); is_("a repository", 201, ask("POST", "user/repos", {"name": "runs", "auto_init": True, "default_branch": "main"})[0]); ask("PATCH", R, {"has_actions": True})
is_("a secret", 201, ask("PUT", R + "/actions/secrets/QUIET", {"data": "hush-hush"})[0]); is_("a variable", True, ask("POST", R + "/actions/variables/PLACE", {"value": "in Vancouver"})[0] in (201, 204))
token = ask("GET", R + "/actions/runners/registration-token")[1]["token"]
subprocess.run(["podman", "rm", "-f", "-t", "1", NAME], capture_output=True)
# the server names itself by its address outside, so the runner is on the host's network
subprocess.run(["podman", "run", "-d", "--name", NAME, "--network", "host", "--entrypoint", "sh", I, "-c", f"cd /tmp && export HOME=/tmp && forgejo-runner register --no-interactive --instance {B} --token {token} --name real --labels here:host && exec forgejo-runner daemon"], check=True, capture_output=True)
try:
    is_("the runner has come", True, bool(until(lambda: [r for r in (ask("GET", R + "/actions/runners")[1] or []) if r["name"] == "real" and r["status"] != "offline"], 30)))
    is_("a workflow", 201, put(".forgejo/workflows/work.yml", WORK))
    run = until(lambda: next((r for r in (ask("GET", R + "/actions/runs")[1].get("workflow_runs") or []) if r["status"] in ("success", "failure", "cancelled")), None)) or {}
    is_("how it ended", "failure", run.get("status")); jobs = ask("GET", f"{R}/actions/runs/{run.get('id')}/jobs")[1]; jobs = jobs if isinstance(jobs, list) else jobs.get("jobs", [])
    is_("its jobs", {"first": "success", "many (1)": "success", "many (2)": "success", "breaks": "failure", "after": "skipped", "always": "success"}, {j["name"]: j["status"] for j in jobs})
    logs = {j["name"]: str(ask("GET", f"{R}/actions/jobs/{j['id']}/logs")[1]) for j in jobs if j["status"] != "skipped"}
    for job, words in {"first": ["from the workflow, in Vancouver, drew/runs, push", "secret: ***", "cloned the commit"], "many (1)": ["n=1 word=blue"], "many (2)": ["n=2 word=blue"], "breaks": ["before", "cleaned"], "always": ["breaks was failure"]}.items():
        for x in words: is_(f"{job} says {x}", True, x in logs.get(job, ""))
    is_("the secret isn't in the logs", False, any("hush-hush" in l for l in logs.values())); is_("what comes after a fault isn't run", False, bool(re.search(r"Z never", logs.get("breaks", ""))))
    is_("the commit's state", "failure", ask("GET", f"{R}/commits/main/status")[1].get("state"))
    # one that is cancelled while it runs
    is_("a branch", 201, ask("POST", R + "/branches", {"new_branch_name": "long", "old_branch_name": "main"})[0]); is_("a long one", 201, put(".forgejo/workflows/long.yml", LONG, "long"))
    long = until(lambda: next((r for r in ask("GET", R + "/actions/runs")[1]["workflow_runs"] if r["workflow_id"] == "long.yml" and r["status"] == "running"), None), 30) or {}
    is_("it runs", "running", long.get("status")); is_("cancelled", True, ask("POST", f"{R}/actions/runs/{long.get('id')}/cancel")[0] < 300)
    is_("it is over", "cancelled", ask("GET", f"{R}/actions/runs/{long.get('id')}")[1].get("status"))
    is_("by hand", 204, ask("POST", R + "/actions/workflows/work.yml/dispatches", {"ref": "main"})[0])   # the runner goes on after that
    is_("the runner is free again", True, bool(until(lambda: next((r for r in ask("GET", R + "/actions/runs")[1]["workflow_runs"] if r["trigger_event"] == "workflow_dispatch" and r["status"] == "failure"), None))) or [(r["event"], r["trigger_event"], r["status"]) for r in ask("GET", R + "/actions/runs")[1]["workflow_runs"]])
finally:
    if failed: print(subprocess.run(["podman", "logs", "--tail", "15", NAME], capture_output=True, text=True).stderr[-2500:])
    subprocess.run(["podman", "rm", "-f", "-t", "1", NAME], capture_output=True)
print(f"{tried} tried, {failed} failed"); sys.exit(1 if failed else 0)
