#!/usr/bin/env python3
"""api-notify-writes.py [-v]: api-writes.py for notifications. After tools/ref-copy.sh and a fresh port."""
import importlib.util, os, sys, time
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("aw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "api-writes.py")); a = importlib.util.module_from_spec(s); s.loader.exec_module(a)
w = a.w; ask, D, R, N = a.ask, a.D, a.R, a.N; I = "repos/drew/talk/issues"; P = "repos/drew/talk/notifications"; Q = "notifications"
def rest(base): time.sleep(3.2); return (0, None, None, "")      # they come a moment later, and lists go by the second
STEPS = [
  ask(R, "GET", Q + "/new"), ask(R, "GET", Q), ask(R, "GET", Q + "?all=true&limit=50"), ask(R, "GET", Q + "?all=true&limit=2&page=2"), ask(R, "GET", Q + "?subject-type=pull&all=1"), ask(R, "GET", Q + "?subject-type=issue&subject-type=Pull"), ask(R, "GET", Q + "?subject-type=x"), ask(R, "GET", Q + "?status-types=read"),
  ask(R, "GET", Q + "?status-types=x"), ask(R, "GET", Q + "?since=2099-01-01T00:00:00Z"), ask(R, "GET", Q + "?before=2099-01-01T00:00:00Z&limit=3"), ask(R, "GET", Q + "?before=x"), ask(R, "GET", P + "?limit=1"), ask(D, "GET", P), ask(N, "GET", Q), ask(N, "GET", P), ask(N, "GET", Q + "/new"), ask(N, "PUT", Q),
  ask(R, "GET", "repos/drew/secret/notifications"), ask(R, "GET", "repos/drew/nothing/notifications"), ask(R, "GET", Q + "/threads/1"), ask(D, "GET", Q + "/threads/1"), ask(R, "GET", Q + "/threads/999"), ask(R, "GET", Q + "/threads/x"), ask(N, "GET", Q + "/threads/1"),
  ask(D, "PATCH", Q + "/threads/1", meant=(500, 403)), ask(R, "PATCH", Q + "/threads/1?to-status=pinned"), rest, ask(R, "PATCH", Q + "/threads/2"), rest, ask(R, "GET", Q + "?status-types=pinned"), ask(R, "GET", Q + "?status-types=pinned&status-types=read"), ask(R, "PATCH", Q + "/threads/2?to-status=x"), ask(R, "PATCH", Q + "/threads/2?to-status=unread"),
  ask(R, "PUT", Q + "?last_read_at=x"), ask(R, "PUT", Q + "?last_read_at=2020-01-01T00:00:00Z"), ask(R, "PUT", P + "?last_read_at=2020-01-01T00:00:00Z&all=true"), ask(D, "PUT", Q),
  # new ones
  ask(D, "POST", I + "/2/comments", {"body": "For @robin"}), rest, ask(D, "POST", I, {"title": "Another for @robin", "body": "@robin", "assignees": ["robin"]}), rest, ask(R, "POST", I + "/3/comments", {"body": "For the owner"}), rest, ask(D, "GET", Q), ask(D, "GET", Q + "/new"), ask(R, "GET", Q), ask(R, "GET", P),
  ask(D, "PATCH", "repos/drew/talk/pulls/30", {"state": "closed"}), rest, ask(D, "GET", Q + "?all=true"), ask(R, "GET", Q + "?subject-type=pull"),
  ask(R, "PUT", P + "?status-types=pinned&to-status=read"), rest, ask(R, "PUT", P + "?to-status=pinned&status-types=unread"), ask(R, "GET", Q + "/new"), ask(R, "PUT", Q + "?all=true&to-status=unread"), ask(R, "PUT", Q), ask(R, "PUT", Q), ask(D, "PUT", P), ask(D, "GET", Q + "/new"),
]
if __name__ == "__main__": sys.exit(w.main(STEPS, ["notification", "issue", "comment", "action"], ["/"], lambda: None))
