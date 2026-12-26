#!/usr/bin/env python3
"""stopping.py [modules | image]: the server is stopped (SIGTERM) with work in its queues: a push to a pull request, webhooks, mails, a request half sent. What
has begun is finished, who comes meanwhile is told to come again, nothing is sent twice or forgotten. Alone: it starts the port (3018), three times. Two minutes."""
import http.server, os, sys, threading, time
if sys.argv[1:2] == ["--receive"]:           # a slow receiver of webhooks, in the server's own network: it writes down what it answered to
    class Slow(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_POST(self):
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0)); time.sleep(1); self.send_response(200); self.send_header("Content-Length", "0"); self.end_headers()
            with lock: log.write(self.headers.get("X-Forgejo-Delivery", "?") + "\n"); log.flush()
    lock = threading.Lock(); log = open(sys.argv[2], "a"); threading.Thread(target=lambda: (sys.stdin.read(), os._exit(0)), daemon=True).start(); http.server.ThreadingHTTPServer(("127.0.0.1", 18090), Slow).serve_forever()
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import socket
INI = """[mailer]
ENABLED = true
PROTOCOL = sendmail
SENDMAIL_PATH = /var/lib/gitea/sendmail
FROM = forge@example.test
[service]
ENABLE_NOTIFY_MAIL = true
[webhook]
ALLOWED_HOST_LIST = loopback
DELIVER_TIMEOUT = 5
"""
C = "forgerbil-dev"; T = "repos/drew/talk"; PORT = int(B.rsplit(":", 1)[1])
inspect = lambda what: subprocess.run(["podman", "inspect", "-f", "{{" + what + "}}", C], capture_output=True, text=True, check=True).stdout.strip()
logs = lambda: (lambda r: r.stdout + r.stderr)(subprocess.run(["podman", "logs", C], capture_output=True, text=True, errors="replace"))
def listen():
    pid = inspect(".State.Pid"); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
    p = subprocess.Popen([*([] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]), sys.executable, "-I", os.path.abspath(__file__), "--receive", LOG], stdin=subprocess.PIPE); time.sleep(.8); return p
def half(path, body, first):                 # a request of which only a part has come. => how to send the rest, and the answer's first line
    c = socket.create_connection(("127.0.0.1", PORT)); b = json.dumps(body).encode()
    c.sendall(f"POST {path} HTTP/1.1\r\nHost: localhost:{PORT}\r\nAuthorization: token {TOKENS['all']}\r\nContent-Type: application/json\r\nContent-Length: {len(b)}\r\n\r\n".encode() + b[:first])
    def rest():
        c.settimeout(30); c.sendall(b[first:])
        try: return c.recv(4096).split(b"\r\n")[0].decode()
        except OSError as e: return repr(e)
    return c, rest
def stop(seconds=60):                        # => a thread that ends with the container, and how long it took
    took = []; at = time.time(); t = threading.Thread(target=lambda: (subprocess.run(["podman", "stop", "-t", str(seconds), C], capture_output=True), took.append(time.time() - at))); t.start(); return t, took
def answer():
    try: r = urllib.request.urlopen(B + "/", timeout=5)
    except urllib.error.HTTPError as e: r = e
    except OSError: return None
    return r.status, r.headers.get("Retry-After")

# with work in every queue
LOG = work.name + "/received"; open(LOG, "w").close(); start(INI); receiver = listen()
sh("sed -i '2i sleep 0.5' sendmail; chmod 755 sendmail", ".")   # each mail takes half a second
for who in ("robin", "kim"): page(who, "/drew/talk/action/watch", {})
is_("a hook", 201, api("all", "POST", T + "/hooks", {"type": "forgejo", "active": True, "events": ["push", "issue_comment", "pull_request", "pull_request_sync"], "config": {"url": "http://127.0.0.1:18090/", "content_type": "json"}}))
is_("a clone", True, git("clone", "-q", url("drew/talk", "drew"), "talk")); g = lambda *a: git("-C", "talk", *a)
def commit(name): open(f"{work.name}/talk/{name}", "w").write(name + "\n"); return g("add", ".") and g("commit", "-qm", "stopping: " + name)
home = json.loads(api("all", "GET", T, status=False)[1])["default_branch"]
is_("a branch", True, g("checkout", "-qb", "going") and commit("one") and g("push", "-q", "origin", "going"))
s, t = api("all", "POST", T + "/pulls", {"title": "while it stops", "head": "going", "base": home}, status=False); is_("a pull request", 201, s); n = json.loads(t)["number"]
for _ in range(60):                          # what that made is done
    if db("SELECT count(*) FROM hook_task WHERE is_delivered = 0") == "0" and "mail sent" in logs(): break
    time.sleep(.5)
is_("a second commit", True, commit("two")); head = subprocess.run(["git", "-C", work.name + "/talk", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
conn, rest = half(f"/api/v1/{T}/issues/1/comments", {"body": "stopping-half"}, 9)
words = [f"stopping-{i}-" for i in range(6)]
for x in words: is_("a comment " + x, 201, api("all", "POST", T + "/issues/1/comments", {"body": x}))
is_("a push", True, g("push", "-q", "origin", "going"))
t, took = stop(); seen = set(); first = None
for i in range(8): time.sleep(.25); seen.add(answer())
is_("who comes meanwhile is told to come again", True, (503, "30") in seen); is_("and nothing else, once it is told", True, answer() in ((503, "30"), None))
is_("the page of a git client too", False, git("ls-remote", url("drew/talk", "drew")))
is_("what was half sent is taken", "HTTP/1.1 201", rest()[:12]); conn.close(); t.join()
is_("it ended by itself", "0", inspect(".State.ExitCode")); is_("in time", True, took[0] < 45); is_("and says so", True, "forgerbil: stopped after " in logs()); is_("no mail is lost", False, "mails are lost" in logs())
mails = sh("cat mails/*", ".")
for x in [*words, "stopping-half"]:
    is_("the comment is in: " + x, "1", db(f"SELECT count(*) FROM comment WHERE content = '{x}'")); is_("a mail about it", True, x in mails); is_("a webhook for it", "1", db(f"SELECT count(*) FROM hook_task WHERE event_type = 'issue_comment' AND payload_content LIKE '%{x}%'"))
is_("the pull request has the push", (head, "1"), (sh(f"git -C drew/talk.git rev-parse refs/pull/{n}/head").strip(), db(f"SELECT count(*) FROM comment WHERE type = 29 AND content LIKE '%{head}%'")))
is_("the feed too", "1", db(f"SELECT count(DISTINCT content) FROM action WHERE op_type = 5 AND content LIKE '%{head}%'"))
got = open(LOG).read().split(); sent = db("SELECT uuid FROM hook_task WHERE is_delivered = 1").split(); is_("no webhook was cut", [], [u for u in sent if u not in got]); is_("none twice", len(set(got)), len(got)); left = db("SELECT uuid FROM hook_task WHERE is_delivered = 0").split()
receiver.stdin.close(); receiver.wait()
# the rest is sent at the next start; the receiver comes a moment later in a network of its own, so only that they were tried is asked
subprocess.run(["podman", "start", C], check=True, capture_output=True)
for _ in range(100):
    if (answer() or [0])[0] == 200 and db("SELECT count(*) FROM hook_task WHERE is_delivered = 0") == "0": break
    time.sleep(.3)
is_("webhooks that waited were tried", "0", db("SELECT count(*) FROM hook_task WHERE is_delivered = 0")); is_("it serves again", 200, answer()[0]); is_("no mail twice", mails, sh("cat mails/*", "."))

# nothing to do: it ends at once
t, took = stop(); t.join(); is_("an idle server ends soon", True, took[0] < 5); is_("well", "0", inspect(".State.ExitCode"))

# a second signal ends it whatever is going on
start(); conn, rest = half(f"/api/v1/{T}/issues/1/comments", {"body": "never whole"}, 9); time.sleep(.5); at = time.time()
kill = lambda: subprocess.run(["podman", "kill", "-s", "TERM", C], capture_output=True)
kill(); time.sleep(2); is_("it waits", "true", inspect(".State.Running")); kill()
while inspect(".State.Running") == "true" and time.time() - at < 20: time.sleep(.2)
is_("a second signal ends it", True, time.time() - at < 10); is_("which isn't well", "1", inspect(".State.ExitCode")); conn.close()

# a request that never ends doesn't keep it for ever, and it ends by itself before podman kills it
start(); conn, rest = half(f"/api/v1/{T}/issues/1/comments", {"body": "never whole"}, 9); time.sleep(.5); t, took = stop(); t.join()
is_("it ends before the 60 seconds are over", True, 40 < took[0] < 58); is_("by itself", "0", inspect(".State.ExitCode")); is_("and says that something was left", True, "stopped before all was done" in logs()); conn.close(); is_("which isn't in", "0", db("SELECT count(*) FROM comment WHERE content = 'never whole'"))
done()
