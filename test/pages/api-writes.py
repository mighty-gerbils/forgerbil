#!/usr/bin/env python3
"""api-writes.py [-v]: writes.py for the API: the same changes to issues, comments, labels and milestones asked of a copy of the reference (3019,
tools/ref-copy.sh) and of the port (3018), both fresh; then the rows of the databases and some pages. Where the port differs on purpose, both
statuses are written down (meant), with why."""
import importlib.util, json, os, re, sys, urllib.error, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "writes.py")); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
TOKENS = json.load(open(w.SCRATCH + "/tokens.json")); D, R, N = "all", "robin-all", None; kept = {}
def tidy(v, reading=False):                                 # times made here; addresses
    if isinstance(v, dict) and "pull_request_review_id" in v: v = {**v, "id": "N"}   # numbers of remarks depend on when what follows a push is done
    if isinstance(v, dict) and v.get("requested_reviewers_teams"): l = [{**x, "organization": None} for x in v["requested_reviewers_teams"]]; v = {**v, "requested_reviewers_teams": [x for i, x in enumerate(l) if x not in l[:i]]}   # Forgejo says one team several times, now and then, and its organisation or not
    if isinstance(v, dict) and "units_map" in v and v["units"]: v = {**v, "units": sorted(v["units"])}   # an owner's team: Go goes through a map
    if isinstance(v, dict) and "open_pr_counter" in v: v = {**v, "updated_at": ""}   # after a push, later
    if isinstance(v, dict) and v.get("parent"): v = {**v, "parent": {**v["parent"], "permissions": 0}}   # Forgejo gives the rights in the fork
    if isinstance(v, dict) and "mergeable" in v: v = {**v, "mergeable": "" if v["merged"] or v["state"] == "closed" or not reading else v["mergeable"]}   # the last look at it may still be going on
    if isinstance(v, dict) and "open_issues" in v and "due_on" in v: v = {**v, "open_issues": 0, "closed_issues": 0, "updated_at": ""} # Forgejo counts them a moment later; the tables show it
    if isinstance(v, dict): return {k: tidy(x, reading) for k, x in v.items() if k not in ("language", "size", "git_size")}   # signing in to Forgejo's pages, for this test, sets it
    if isinstance(v, list) and v and isinstance(v[0], dict) and "diff_hunk" in v[0]: v = sorted(v, key=lambda x: x["body"])   # Go goes through a map: their order is chance
    if isinstance(v, list): return [tidy(x, reading) for x in v]
    if isinstance(v, str): return re.sub(r"http://localhost:301[789]", "HOST", re.sub(r"^20[23]\d-\d\d-\d\dT\d\d:\d\d:\d\d(Z|\+00:00)$", lambda m: "now" if abs(when(m[0]) - w.START) < 900 else m[0], v))
    return v
def flat(v, at=""):                          # a line for each field
    if isinstance(v, (dict, list)) and v: return "\n".join(flat(x, f"{at}.{k}") for k, x in (v.items() if isinstance(v, dict) else enumerate(v)))
    return f"{at}: {json.dumps(v, ensure_ascii=False)}"
def when(s): import datetime; return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
def ask(who, method, path, fields=None, keep=None, meant=None, raw=None, why=""):
    """keep: the answer's id is known as {keep} later. meant: (Forgejo's status, the port's), when they are to differ"""
    def step(base):
        p = re.sub(r"\{(\w+)\}", lambda m: str(kept.get((base, m[1]), 0)), path); data = raw.encode() if raw is not None else json.dumps(fields).encode() if fields is not None else None
        h = {"Content-Type": "application/json"} if data is not None else {}
        if who: h["Authorization"] = "token " + TOKENS[who]
        try: a = urllib.request.urlopen(urllib.request.Request(f"{base}/api/v1/{p}", data=data, method=method, headers=h), timeout=30)
        except urllib.error.HTTPError as e: a = e
        body = a.read().decode("utf8", "replace"); st = a.status
        try: v = json.loads(body) if body else ""
        except ValueError: v = body
        if keep and isinstance(v, dict): kept[base, keep] = v.get("id", 0)
        if meant: return (0, None, None, "as meant") if st == meant[base == w.OURS] else (st, None, None, f"not as meant {meant}: {body[:300]}")
        if st >= 400: return (st, None, None, "") if "-w" not in sys.argv else (st, None, None, body[:200])   # the words are the port's own
        return (st, None, None, flat(tidy(v, method == 'GET')))
    step.__doc__ = f"{who} {method} {path} {json.dumps(fields)[:110] if raw is None else raw[:60]}"; return step
T = "repos/drew/talk/"; I = T + "issues"
STEPS = [
  # issues
  ask(D, "POST", I, {"title": "By *API* `x`", "body": "See #1, @robin and drew/sample#1.", "labels": [1, 3, 99], "assignees": ["drew", "robin", "drew"], "assignee": "robin", "milestone": 1, "due_date": "2027-03-04T05:06:07+02:00", "ref": "refs/heads/main"}, keep="i"),
  ask(D, "POST", I, {"title": "Closed at once", "closed": True}), ask(D, "POST", I, {"Title": "Another case of letters", "BODY": None}), ask(R, "POST", I, {"title": "Robin's", "body": "Closes #1"}, keep="r"),
  ask(N, "POST", I, {"title": "nobody"}), ask(D, "POST", I, {}), ask(D, "POST", I, {"title": ""}), ask(D, "POST", I, {"title": 5}), ask(D, "POST", I, raw="{"), ask(D, "POST", I, raw="[]"), ask(D, "POST", I, {"title": "x", "assignees": ["nobody"]}), ask(D, "POST", I, {"title": "x", "due_date": "tomorrow"}), ask(D, "POST", I, {"title": "x", "labels": ["bug"]}),
  ask(D, "POST", "repos/drew/nothing/issues", {"title": "x"}), ask(D, "POST", I, {"title": "é" * 300}),
  ask(D, "PATCH", I + "/36", {"title": "Better", "body": "New #3 @drew", "state": "closed"}), ask(D, "PATCH", I + "/36", {"state": "open", "assignees": ["robin"], "milestone": 1, "due_date": "2027-05-06T23:00:00Z", "ref": "refs/heads/side"}),
  ask(D, "PATCH", I + "/36", {"assignees": [], "unset_due_date": True, "milestone": 0}), ask(D, "PATCH", I + "/36", {"title": "Better"}), ask(D, "PATCH", I + "/36", {}), ask(D, "PATCH", I + "/36", {"body": ""}), ask(D, "PATCH", I + "/36", {"assignee": "drew"}),
  ask(D, "PATCH", I + "/36", {"assignees": ["nobody"]}, meant=(500, 422)), ask(D, "PATCH", I + "/36", {"milestone": 99}, meant=(500, 422)), ask(D, "PATCH", I + "/36", {"state": "dancing"}, meant=(201, 422)), ask(D, "PATCH", I + "/999", {"title": "x"}), ask(N, "PATCH", I + "/36", {"title": "x"}), ask(D, "PATCH", I + "/36", {"title": ["x"]}),
  ask(D, "PATCH", I + "/32", {"state": "open"}), ask(D, "PATCH", I + "/1", {"state": "closed"}), ask(D, "PATCH", I + "/30", {"title": "Even better lines", "assignees": ["drew"]}),
  ask(D, "POST", I + "/5/deadline", {"due_date": "2027-07-08T01:00:00+05:00"}), ask(D, "POST", I + "/5/deadline", {"due_date": "2027-07-09T01:00:00Z"}), ask(D, "POST", I + "/5/deadline", {"due_date": None}), ask(D, "POST", I + "/5/deadline", {"due_date": "x"}), ask(N, "POST", I + "/5/deadline", {}),
  # comments
  ask(R, "POST", I + "/2/comments", {"body": "A remark, @drew: `code` #1"}, keep="c"), ask(D, "POST", I + "/30/comments", {"body": "On a pull request"}, keep="p"), ask(D, "POST", I + "/2/comments", {"body": ""}), ask(D, "POST", I + "/2/comments", {}), ask(N, "POST", I + "/2/comments", {"body": "x"}), ask(D, "POST", I + "/999/comments", {"body": "x"}), ask(D, "POST", I + "/4/comments", {"body": "locked"}),
  ask(R, "PATCH", I + "/comments/{c}", {"body": "Edited #5"}), ask(D, "PATCH", I + "/comments/{c}", {"body": "By its owner"}), ask(D, "PATCH", I + "/2/comments/{p}", {"body": "older address, another issue"}, meant=(200, 404)), ask(D, "PATCH", I + "/30/comments/{p}", {"body": "older address"}), ask(D, "PATCH", I + "/comments/99999", {"body": "x"}), ask(D, "PATCH", I + "/comments/{c}", {}), ask(N, "PATCH", I + "/comments/{c}", {"body": "x"}),
  ask(D, "GET", I + "/comments/{c}"), ask(D, "POST", I + "/comments/{c}/reactions", {"content": "heart"}), ask(D, "POST", I + "/comments/{c}/reactions", {"content": "heart"}, meant=(500, 200)), ask(R, "POST", I + "/comments/{c}/reactions", {"content": "+1"}), ask(N, "GET", I + "/comments/{c}/reactions"), ask(D, "DELETE", I + "/comments/{c}/reactions", {"content": "heart"}), ask(D, "POST", I + "/comments/{c}/reactions", {"content": "poop"}), ask(D, "GET", I + "/comments/{p}/reactions"),
  ask(D, "DELETE", I + "/comments/{c}"), ask(D, "DELETE", I + "/comments/{c}"), ask(D, "DELETE", I + "/30/comments/{p}"), ask(N, "DELETE", I + "/comments/1"),
  # reactions, pins, locks, following
  ask(D, "POST", I + "/6/reactions", {"content": "eyes"}), ask(R, "POST", I + "/6/reactions", {"content": "eyes"}), ask(D, "GET", I + "/6/reactions"), ask(D, "GET", I + "/6/reactions?page=2&limit=1"), ask(D, "GET", I + "/7/reactions"), ask(D, "DELETE", I + "/6/reactions", {"content": "eyes"}), ask(D, "DELETE", I + "/6/reactions", {"content": "eyes"}), ask(D, "POST", I + "/6/reactions", {}), ask(N, "POST", I + "/6/reactions", {"content": "eyes"}), ask(D, "POST", I + "/4/reactions", {"content": "eyes"}),
  ask(D, "POST", I + "/5/pin"), ask(D, "POST", I + "/6/pin"), ask(D, "POST", I + "/5/pin"), ask(D, "POST", I + "/7/pin", meant=(500, 409)), ask(D, "POST", I + "/8/pin", meant=(500, 409)), ask(D, "PATCH", I + "/6/pin/1"), ask(D, "PATCH", I + "/6/pin/9"), ask(D, "PATCH", I + "/6/pin/0", meant=(500, 422)), ask(D, "PATCH", I + "/8/pin/1"), ask(D, "DELETE", I + "/6/pin"), ask(D, "DELETE", I + "/8/pin"), ask(N, "POST", I + "/8/pin"),
  ask(D, "PUT", I + "/5/lock", {"reason": "Spam"}), ask(D, "PUT", I + "/5/lock", {"reason": "Spam"}), ask(D, "PUT", I + "/6/lock", {}), ask(D, "DELETE", I + "/5/lock"), ask(D, "DELETE", I + "/5/lock"), ask(N, "PUT", I + "/5/lock", {"reason": "Spam"}, meant=(403, 401)),
  ask(R, "PUT", I + "/8/subscriptions/robin"), ask(R, "PUT", I + "/8/subscriptions/robin"), ask(R, "GET", I + "/8/subscriptions/check"), ask(D, "GET", I + "/8/subscriptions"), ask(R, "PUT", I + "/8/subscriptions/drew"), ask(D, "DELETE", I + "/8/subscriptions/robin"), ask(R, "GET", I + "/8/subscriptions/check"), ask(D, "PUT", I + "/8/subscriptions/nobody"), ask(N, "GET", I + "/8/subscriptions/check"),
  # labels of an issue
  ask(D, "POST", I + "/9/labels", {"labels": [3, 1]}), ask(D, "POST", I + "/9/labels", {"labels": ["kind/large", "nothing"]}), ask(D, "PUT", I + "/9/labels", {"labels": [1, 5, 3]}), ask(D, "PUT", I + "/9/labels", {"labels": ["bug", "kind/small"]}), ask(D, "POST", I + "/9/labels", {"labels": [1, "bug"]}), ask(D, "POST", I + "/9/labels", {"labels": [True]}), ask(D, "POST", I + "/9/labels", {"labels": []}), ask(D, "DELETE", I + "/9/labels/bug"), ask(D, "DELETE", I + "/9/labels/3"), ask(D, "DELETE", I + "/9/labels/nothing"),
  ask(D, "POST", I + "/9/labels", {"labels": [1, 5]}), ask(D, "DELETE", I + "/9/labels"), ask(N, "POST", I + "/9/labels", {"labels": [1]}), ask(D, "PUT", I + "/9/labels", {}), ask(D, "PUT", I + "/9/labels", {"labels": "bug"}),
  # the labels and milestones there are
  ask(D, "POST", T + "labels", {"name": "New <b>", "color": "#ABC", "description": "A :bulb:", "exclusive": True}, keep="l"), ask(D, "POST", T + "labels", {"name": "old", "color": "aabbcc", "is_archived": True}), ask(D, "POST", T + "labels", {"name": "x", "color": "red"}), ask(D, "POST", T + "labels", {"name": "x"}), ask(D, "POST", T + "labels", {"color": "#abc"}),
  ask(D, "PATCH", T + "labels/{l}", {"name": "Newer", "color": "123456", "exclusive": False, "is_archived": True}), ask(D, "PATCH", T + "labels/{l}", {"description": "", "is_archived": False}), ask(D, "PATCH", T + "labels/{l}", {"color": "red"}), ask(D, "PATCH", T + "labels/99", {"name": "x"}), ask(D, "DELETE", T + "labels/4"), ask(D, "DELETE", T + "labels/4"), ask(N, "DELETE", T + "labels/1"), ask(N, "POST", T + "labels", {"name": "x", "color": "#abc"}),
  ask(D, "POST", T + "milestones", {"title": " Third ", "description": "For #1", "due_on": "2027-08-09T10:11:12Z"}, keep="m"), ask(D, "POST", T + "milestones", {"title": "No date"}, keep="n"), ask(D, "POST", T + "milestones", {"title": "Shut", "state": "closed"}, keep="s"), ask(D, "POST", T + "milestones", {"title": "x", "due_on": "x"}),
  ask(D, "PATCH", T + "milestones/{m}", {"title": "Third!", "description": "", "due_on": "2027-08-10T00:00:00Z"}), ask(D, "PATCH", T + "milestones/{m}", {"state": "closed"}), ask(D, "PATCH", T + "milestones/{m}", {"state": "closed"}), ask(D, "PATCH", T + "milestones/{m}", {"state": "open"}), ask(D, "PATCH", T + "milestones/No%20date", {"title": "By name"}), ask(D, "PATCH", T + "milestones/99", {"title": "x"}), ask(D, "DELETE", T + "milestones/2"), ask(D, "DELETE", T + "milestones/2"), ask(N, "DELETE", T + "milestones/1"),
  ask(D, "DELETE", I + "/12"), ask(D, "DELETE", I + "/12"), ask(N, "DELETE", I + "/13"), ask(D, "DELETE", I + "/999"),
]
def even(base):                              # what the port does otherwise on purpose: how many milestones are closed is counted
    import subprocess
    subprocess.run(["podman", "unshare", "sqlite3", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "PRAGMA busy_timeout = 5000; UPDATE repository SET num_milestones = (SELECT count(*) FROM milestone WHERE repo_id = repository.id), num_closed_milestones = (SELECT count(*) FROM milestone WHERE repo_id = repository.id AND is_closed = 1)"], check=True, capture_output=True); return (0, None, None, "")
STEPS.append(even)
PAGES = [f"/drew/talk/issues/{n}" for n in (1, 2, 5, 6, 7, 8, 9, 35, 36, 37, 38, 39)] + ["/drew/talk/pulls/30", "/drew/talk/issues", "/drew/talk/labels", "/drew/talk/milestones", "/drew/talk/milestones?state=closed", "/"]
if __name__ == "__main__": sys.exit(w.main(STEPS, w.TABLES, PAGES))
