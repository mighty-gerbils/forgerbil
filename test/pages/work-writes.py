#!/usr/bin/env python3
"""work-writes.py [-v]: writes.py for the work on issues: dependencies, tracked time, stopwatches, by forms and API; notifications read and pinned; people
followed and blocked; statuses said of commits; timelines. After tools/ref-copy.sh and a fresh port."""
import importlib.util, os, sys
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
f = load("file-writes"); w, p, a, sent, get, rest, ask, D, R, N = f.w, f.p, f.a, f.sent, f.get, f.rest, f.ask, f.D, f.R, f.N
I = "/drew/talk/issues"; A = "repos/drew/talk/issues"; tid = lambda n, way="max": lambda base: f.r.ask(base, f"SELECT {way}(t.id) FROM tracked_time t JOIN issue i ON i.id = t.issue_id WHERE i.\"index\" = {n} AND i.repo_id = (SELECT id FROM repository WHERE lower_name = 'talk' AND owner_name = 'drew') AND t.deleted = 0") or "0"
def issue(n, repo="talk", owner="drew"): return lambda base: f.r.ask(base, f"SELECT i.id FROM issue i JOIN repository r ON r.id = i.repo_id WHERE r.lower_name = '{repo}' AND r.owner_name = '{owner}' AND i.\"index\" = {n}") or "0"
def dep(who, n, what, meant=None, **more): return sent(who, f"{I}/{n}/dependency/{what}", more, meant=meant)
def with_id(name, find):                     # {name} in what follows is what find says of each server
    def step(base): f.kept[base, name] = find(base); return (0, None, None, "")
    step.__doc__ = f"the number of {name}"; return step
who = lambda n, repo="talk", owner="drew": {"owner": owner, "repo": repo, "index": n}
def an_hour_ago(base):                       # a watch that has run for an hour, give or take what this test takes
    p.subprocess.run(["podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "UPDATE stopwatch SET created_unix = created_unix - 3600"], check=True); return (0, None, None, "")
tidy = a.tidy
def fine(v, reading=False):
    v = tidy(v, reading)
    if isinstance(v, dict) and "created" in v and "time" in v: v = {**v, "created": "now", "time": 3600 if 3600 <= v["time"] < 3620 else v["time"]}   # one of them to the nanosecond
    if isinstance(v, dict) and "body" in v and "type" in v: v = {**v, "body": f.r.re.sub(r"1 hour \d+ seconds?", "1 hour", v["body"] or "")}
    return v
a.tidy = fine; label = w.LABEL
w.LABEL = lambda folder, text: f.r.re.sub(r"1 hour \d+ seconds?", "1 hour", f.r.re.sub(r'"time": 36[01]\d\b', '"time": 3600', label(folder, text)))
def noted(base):                             # what is new to whom, without its number
    return (0, None, None, f.r.ask(base, "SELECT user_id, issue_id, status, source, count(*) FROM notification GROUP BY 1, 2, 3, 4 ORDER BY 1, 2, 3, 4"))
STEPS = [
  *[with_id(f"i{n}", issue(n)) for n in (1, 2, 3, 4, 5, 6)], with_id("other", issue(1, "sample")), with_id("far", issue(1, "open", "guild")),
  # what waits for what
  dep(D, 1, "add", newDependency="{i2}"), dep(D, 1, "add", newDependency="{i2}"), dep(D, 2, "add", newDependency="{i1}"), dep(D, 1, "add", newDependency="{i1}"), dep(D, 1, "add", newDependency="99999"), dep(D, 1, "add", newDependency="x"), dep(D, 1, "add"),
  dep(D, 1, "add", newDependency="{far}"), dep(R, 1, "add", newDependency="{i3}"), dep(N, 1, "add", newDependency="{i3}"), dep(D, 3, "add", newDependency="{i1}"), get(D, I + "/1"), get(N, I + "/2"),
  sent(D, I + "/1/comments", {"content": "", "status": "close"}), sent(D, I + "/2/comments", {"content": "Done first", "status": "close"}), sent(D, I + "/1/comments", {"content": "", "status": "close"}), sent(D, I + "/2/comments", {"content": "", "status": "reopen"}),
  dep(D, 1, "delete", removeDependencyID="{i2}", dependencyType="blockedBy"), dep(D, 1, "delete", removeDependencyID="{i2}", dependencyType="blockedBy", meant=(200, 303)), dep(D, 1, "delete", removeDependencyID="{i3}", dependencyType="blocking", meant=(200, 303)), dep(D, 1, "delete", removeDependencyID="{i3}", dependencyType="sideways"),
  ask(D, "POST", A + "/4/dependencies", who(5)), ask(D, "POST", A + "/4/dependencies", who(5), meant=(500, 409)), ask(D, "POST", A + "/5/dependencies", who(4), meant=(500, 409)), ask(D, "POST", A + "/4/blocks", who(6)), ask(R, "POST", A + "/4/dependencies", who(6), meant=(500, 409)), ask(D, "POST", A + "/4/dependencies", who(99999)),
  ask(N, "GET", A + "/4/dependencies"), ask(N, "GET", A + "/4/blocks"), ask(D, "GET", A + "/5/blocks"), ask(D, "DELETE", A + "/4/dependencies", who(5)), ask(D, "DELETE", A + "/4/blocks", who(6)),
  # time
  sent(D, I + "/1/times/add", {"hours": "1", "minutes": "30"}), sent(D, I + "/1/times/add", {"hours": "0", "minutes": "0"}), sent(D, I + "/1/times/add", {"hours": "", "minutes": "5"}), sent(R, I + "/1/times/add", {"hours": "2", "minutes": ""}), sent(N, I + "/1/times/add", {"hours": "2", "minutes": ""}),
  get(D, I + "/1"), get(N, I + "/1"), with_id("t", tid(1)), sent(D, I + "/1/times/{t}/delete"), sent(D, I + "/1/times/{t}/delete", meant=(500, 404)), sent(D, I + "/2/times/{t}/delete", meant=(500, 404)), sent(D, I + "/1/times/stopwatch/cancel"),
  ask(D, "POST", A + "/2/times", {"time": 61}), ask(D, "POST", A + "/2/times", {"time": 3600}), ask(D, "POST", A + "/2/times", {"time": 60, "user_name": "robin"}), ask(D, "POST", A + "/2/times", {"time": 60, "user_name": "nobody"}, meant=(500, 422)), ask(R, "POST", A + "/2/times", {"time": 60, "user_name": "drew"}),
  ask(D, "GET", A + "/2/times"), ask(D, "GET", A + "/2/times?user=robin"), ask(D, "GET", "repos/drew/talk/times"), ask(D, "GET", "user/times"), with_id("t2", tid(2, "min")), ask(R, "DELETE", A + "/2/times/{t2}"), ask(D, "DELETE", A + "/2/times/{t2}"), ask(D, "DELETE", A + "/2/times/{t2}"), ask(D, "DELETE", A + "/2/times"), ask(D, "GET", A + "/2/times"),
  # stopwatches
  ask(D, "POST", A + "/3/stopwatch/start"), ask(D, "POST", A + "/3/stopwatch/start"), ask(D, "GET", "user/stopwatches"), ask(D, "DELETE", A + "/3/stopwatch/delete"), ask(D, "DELETE", A + "/3/stopwatch/delete"), ask(D, "POST", A + "/3/stopwatch/stop"),
  sent(D, I + "/3/times/stopwatch/toggle"), an_hour_ago, sent(D, I + "/3/times/stopwatch/toggle"), sent(D, I + "/4/times/stopwatch/toggle"), get(D, I + "/4"), sent(D, I + "/4/times/stopwatch/cancel"), sent(N, I + "/4/times/stopwatch/toggle"),
  ask(N, "GET", A + "/1/timeline"), ask(D, "GET", A + "/3/timeline"),
  # people
  sent(R, "/drew?action=follow"), sent(R, "/drew?action=follow"), sent(R, "/drew?action=unfollow"), sent(D, "/robin?action=follow"), sent(D, "/drew?action=follow"), sent(D, "/robin?action=nonsense", meant=(200, 400)), sent(N, "/robin?action=follow"), sent(R, "/drew?action=block"), sent(D, "/robin?action=unfollow"), sent(D, "/robin?action=follow"), sent(R, "/drew?action=unblock"), sent(R, "/guild?action=follow"), get(D, "/robin?tab=followers"),
  # what is new
  sent(R, I + "/1/comments", {"content": "Look, @drew"}), rest, rest, noted, with_id("n", lambda base: f.r.ask(base, "SELECT max(id) FROM notification WHERE user_id = 1") or "0"),
  sent(D, "/notifications/status", {"notification_id": "{n}", "status": "pinned"}), sent(D, "/notifications/status", {"notification_id": "{n}", "status": "nonsense"}, meant=(500, 400)), sent(D, "/notifications/status", {"notification_id": "{n}", "status": "read"}), sent(R, "/notifications/status", {"notification_id": "{n}", "status": "unread"}, meant=(500, 404)),
  sent(D, "/notifications/status", {"notification_id": "{n}", "status": "unread"}), get(D, "/notifications"), sent(D, "/notifications/purge"), noted, sent(N, "/notifications/purge"),
  # said of commits
  *[x for s, c, u in (("pending", "build", ""), ("success", "build", "http://example.test/1"), ("failure", "test", ""), ("warning", "", "")) for x in (ask(D, "POST", "repos/drew/talk/statuses/{sha}", {"state": s, "context": c, "description": "It is " + s, "target_url": u}), rest)],
  ask(D, "POST", "repos/drew/talk/statuses/{sha}", {"state": "success", "context": "evil", "target_url": "javascript:alert(1)"}, meant=(500, 422)),
  ask(R, "POST", "repos/drew/talk/statuses/{sha}", {"state": "success"}), ask(N, "GET", "repos/drew/talk/commits/{sha}/status"), ask(N, "GET", "repos/drew/talk/commits/main/statuses"), ask(D, "POST", "repos/drew/talk/statuses/0000000000000000000000000000000000000000", {"state": "success"}), rest,
]
def head(base): return p.subprocess.run(["podman", "unshare", "git", "-c", "safe.directory=*", "-C", f"{w.SCRATCH}/{w.FOLDER[base]}/git/repositories/drew/talk.git", "rev-parse", "main"], capture_output=True, text=True).stdout.strip() or "0" * 40
STEPS.insert(0, with_id("sha", head))
PAGES = ["/drew/talk", "/drew/talk/issues", *[f"{I}/{n}" for n in (1, 2, 3, 4, 5, 6)], "/drew/talk/commits/branch/main", "/robin", "/drew", "/notifications", "/"]
if __name__ == "__main__": sys.exit(w.main(STEPS, p.TABLES + ["tracked_time", "stopwatch", "follow", "forgejo_blocked_user"], PAGES, p.before))
