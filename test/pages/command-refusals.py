#!/usr/bin/env python3
"""command-refusals.py [image]: what the commands must not do: the server's inner addresses answer nobody without INTERNAL_TOKEN; a stop or a new start
loses nothing that was begun; doctor deletes nothing unless told to, and never what belongs to somebody; no password is said. On the image. Alone: it
starts the port (3018). SQLite."""
import http.client, os, re, subprocess, sys, threading, time, urllib.error, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
C = "forgerbil-dev"; MAIL = "[mailer]\nENABLED = true\nPROTOCOL = sendmail\nSENDMAIL_PATH = /var/lib/gitea/sendmail\nFROM = forge@example.test\n"
def cli(*a, stdin="", env=()): r = subprocess.run(["podman", "exec", "-i", *(x for e in env for x in ("-e", e)), C, "forgejo", *a], input=stdin, capture_output=True, text=True, timeout=120); return r.returncode, r.stdout, r.stderr
def state(what="{{.State.Status}} {{.State.ExitCode}}"): return subprocess.run(["podman", "inspect", "-f", what, C], capture_output=True, text=True).stdout.strip()
def log(): r = subprocess.run(["podman", "logs", C], capture_output=True, text=True); return r.stdout + r.stderr
def raw(method, path, body=None, **h):
    try: r = urllib.request.urlopen(urllib.request.Request(B + path, body, {k.replace("_", "-"): v for k, v in h.items()}, method=method), timeout=60)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode("utf8", "replace")
def until(f, seconds=30):
    end = time.time() + seconds
    while time.time() < end:
        try:
            if f(): return True
        except (OSError, http.client.HTTPException): pass
        time.sleep(.1)
    return False
up = lambda: urllib.request.urlopen(B + "/api/healthz", timeout=2).status == 200

# 1. The inner addresses
start(MAIL); token = re.search(r"^INTERNAL_TOKEN\s*=\s*`?([^\s`]+)", sh("cat app.ini", "custom/conf"), re.M)[1]; M = "/api/internal/manager/"
for path in [M + x for x in ("shutdown", "restart", "reload-templates", "flush-queues", "processes", "release-and-reopen-logging", "wrong", "", "a/b")] + ["/api/internal/mail/send"]:
    for name, h in (("nothing", {}), ("another", {"Authorization": "Bearer wrong"}), ("an empty one", {"Authorization": "Bearer "}), ("one letter less", {"Authorization": "Bearer " + token[:-1]}), ("one more", {"Authorization": "Bearer " + token + "x"}), ("without Bearer", {"Authorization": token}), ("an administrator's token", {"Authorization": "Bearer " + TOKENS["all"]}), ("as a header of git's", {"X_Gitea_Internal_Auth": token})):
        for method in ("GET", "POST"): is_(f"{method} {path} with {name}", 403, raw(method, path, b"{}" if method == "POST" else None, **h)[0])
is_("an administrator's session", 403, page("drew", M + "shutdown", {})[0]); is_("the token as a parameter", 403, raw("POST", M + "shutdown?token=" + token, b"{}")[0])
OK = {"Authorization": "Bearer " + token}; is_("the right one", 200, raw("GET", M + "processes", **OK)[0])
for x in ("shutdown", "restart", "reload-templates", "flush-queues"): is_("GET " + x, 405, raw("GET", M + x, **OK)[0])
is_("POST processes", 405, raw("POST", M + "processes", b"", **OK)[0]); is_("something else", 404, raw("POST", M + "wrong", b"", **OK)[0]); is_("the server goes on", True, up())
for b in (b"", b"[", b"[1]", b'{"Timeout":"x"}', b'{"Timeout":-5}', b"\xff\xfe"): is_(f"flush-queues with {b}", 200, raw("POST", M + "flush-queues", b, **OK)[0])
is_("a mail without a subject", 400, raw("POST", "/api/internal/mail/send", b'{"message":"x"}', **OK)[0])
sent = lambda: int(sh("ls | wc -l", "mails").strip() or 0); db("UPDATE user SET prohibit_login = 1 WHERE lower_name = 'robin'", True); n = sent(); is_("not sent when it isn't confirmed", 0, cli("admin", "sendmail", "--title", "All", "--content", "words", stdin="n\n")[0]); time.sleep(1); is_("no mail", n, sent()); is_("neither yes nor no", 1, cli("admin", "sendmail", "--title", "All", "--content", "words", stdin="perhaps\n")[0])
people = db("SELECT count(*) FROM user WHERE type = 0 AND is_active = 1 AND prohibit_login = 0 AND email <> ''"); r = cli("admin", "sendmail", "--title", "All", "--content", "words", "--force"); is_("to those who can sign in", (0, True), (r[0], f"Sent {people} email" in r[1])); is_("they are sent", True, until(lambda: sent() == n + int(people))); is_("none to who is shut out", "", sh("grep -il 'to:.*robin' * || true", "mails").strip())

# 2. A new start: what was begun ends, sessions stay, what waits is done
start("[session]\nPROVIDER = file\n"); page("drew", "/drew/sample"); pid = state("{{.State.Pid}}"); began = db("SELECT count(*) FROM issue"); big = os.urandom(6_000_000); got = []
def upload():                                # a slow request, under way when the restart is asked for
    c = http.client.HTTPConnection(B[7:], timeout=60); body = json.dumps({"content": b64(big), "branch": "main", "message": "slow"}).encode(); c.putrequest("POST", "/api/v1/repos/drew/sample/contents/slow.bin")
    for k, v in {"Authorization": "token " + TOKENS["all"], "Content-Type": "application/json", "Content-Length": str(len(body))}.items(): c.putheader(k, v)
    c.endheaders()
    for i in range(0, len(body), 1_000_000): c.send(body[i:i + 1_000_000]); time.sleep(.3)
    got.append(c.getresponse().status)
t = threading.Thread(target=upload); t.start(); time.sleep(.6); is_("it is seen", True, "slow.bin" in cli("manager", "processes")[1]); is_("restart", (0, "Restarting"), (lambda r: (r[0], r[1].strip()))(cli("manager", "restart"))); time.sleep(.6)
is_("who comes meanwhile is told to wait", 503, raw("GET", "/drew/sample")[0]); t.join(); is_("what was begun ends well", [201], got); is_("it is there again", True, until(up)); is_("in the same container", pid, state("{{.State.Pid}}")); is_("the file is there", 200, api("all", "GET", "repos/drew/sample/contents/slow.bin")); is_("the session too", 200, page("drew", "/user/settings")[0])
is_("pushes work after it", 201, api("all", "POST", "repos/drew/sample/contents/after.txt", {"content": b64("x"), "branch": "main", "message": "after"})); is_("sshd is there again", True, until(lambda: subprocess.run(["podman", "exec", C, "sh", "-c", "nc -w 2 127.0.0.1 2222 </dev/null"], capture_output=True).stdout.startswith(b"SSH-"), 10)); is_("a second start as well", 0, cli("manager", "restart")[0]); time.sleep(1); is_("and back", True, until(up))
[api("all", "POST", "repos/drew/sample/issues", {"title": f"last {i}"}) for i in range(5)]; is_("shutdown", 0, cli("manager", "shutdown")[0]); is_("it ends, and well", True, until(lambda: state() == "exited 0")); is_("no error said", [], [l for l in log().split("\n") if "error" in l.lower()][:3]); is_("nothing lost", int(began) + 5, int(db("SELECT count(*) FROM issue"))); is_("the database is whole", "ok", db("PRAGMA integrity_check"))
r = subprocess.run(["podman", "run", "--rm", "--userns", "keep-id:uid=1000,gid=1000", "--security-opt", "label=disable", "-v", f"{ROOT}:/var/lib/gitea", state("{{.ImageName}}"), "manager", "flush-queues"], capture_output=True, text=True); is_("no server: said", (1, True), (r.returncode, "is the server running" in r.stderr)); is_("without its token", False, token in r.stderr + r.stdout)

# 3. doctor
start(); s = State("user repository issue comment label issue_label access collaboration team team_unit team_user org_user release attachment access_token login_source"); r = cli("doctor", "check", "--all"); s.unchanged("doctor check --all"); is_("a server without faults", 0, r[0])
r = cli("doctor", "check", "--all", "--fix"); is_("--fix on it", 0, r[0]); is_("--fix leaves everybody's things", (s.was.count("\n"), 200), (s.look().count("\n"), api("all", "GET", "repos/drew/sample")))
sh("mkdir -p attachments/a/b avatars && echo x > attachments/a/b/ab000000-0000-4000-8000-000000000001 && echo x > attachments/a/b/ab000000-0000-4000-8000-000000000002 && touch -d '3 days ago' attachments/a/b/*1", "data"); cli("doctor", "check", "--run", "storage-attachments"); is_("without --fix no file goes", "2", sh("ls attachments/a/b | wc -l", "data").strip()); cli("doctor", "check", "--run", "storage-attachments", "--fix"); is_("a file nobody knows goes, a new one stays", "ab000000-0000-4000-8000-000000000002", sh("ls attachments/a/b", "data").strip())
sh("echo 'ref: refs/heads/nowhere' > drew/sample.git/HEAD"); cli("doctor", "check", "--run", "synchronize-repo-heads", "--fix"); is_("HEAD is put right", "ref: refs/heads/main", sh("cat drew/sample.git/HEAD").strip())
sh("mv drew/sample.git ../aside"); r = cli("doctor", "check", "--run", "synchronize-repo-heads", "--fix"); is_("a repository without its folder: wrong still", (1, True), (r[0], "drew/sample" in r[1] + r[2])); is_("its row stays", "1", db("SELECT count(*) FROM repository WHERE lower_name = 'sample' AND owner_name = 'drew'")); sh("mv ../aside drew/sample.git")
for a in (["check", "--run", "no-such"], ["check", "--wrong"], ["check", "more"], ["recreate-table", "user"], ["convert"], ["wrong"], [], ["cleanup-commit-status", "--delete-chunk-size", "0"]): is_("doctor " + " ".join(a), 1, cli("doctor", *a)[0])

# 4. Login sources and options: nothing half done, no secret said
S = State("login_source"); D = ["--name", "d", "--security-protocol", "ldaps", "--host", "h.test", "--port", "636", "--user-search-base", "dc=x", "--user-filter", "(uid=%s)", "--email-attribute", "mail", "--bind-password", "never-Say1"]
swap = lambda k, v: [v if i and D[i - 1] == k else x for i, x in enumerate(D)]
for a in (["add-ldap", *swap("--port", "x")], ["add-ldap", *swap("--port", "-1")], ["add-ldap", *swap("--user-filter", "(uid=%s")], ["add-ldap", *swap("--name", "")], ["add-ldap", *D, "--wrong"], ["add-ldap", *D, "more"], ["add-pam", "--name", "p"], ["update-pam", "--id", "1"], ["add-oauth", "--name", "o", "--provider", "none", "--key", "k", "--secret", "never-Say1"], ["add-oauth", "--name", "", "--provider", "github", "--key", "k", "--secret", "never-Say1"],
          ["add-oauth", "--name", "o", "--provider", "openidConnect", "--key", "k", "--secret", "never-Say1", "--auto-discover-url", "http://127.0.0.1:1/x"], ["add-oauth", "--name", "o", "--provider", "github", "--key", "k", "--secret", "never-Say1", "--group-team-map", "{"], ["delete", "--id", "-1"], ["update-smtp", "--id", "1x"], ["wrong"], []):
    r = cli("admin", "auth", *a); is_("admin auth " + " ".join(a)[:80], (1, False), (r[0], "never-Say1" in r[1] + r[2])); S.unchanged("admin auth " + " ".join(a)[:60])
is_("a right one", 0, cli("admin", "auth", "add-ldap", *D)[0]); is_("its password is sealed", "0", db("SELECT count(*) FROM login_source WHERE cfg LIKE '%never-Say1%'")); is_("and not listed", False, "never-Say1" in cli("admin", "auth", "list")[1]); is_("nor in the log", False, "never-Say1" in log())
for a in (["manager"], ["manager", "wrong"], ["manager", "processes", "--cancel", "1"], ["manager", "logging", "pause"], ["manager", "shutdown", "now"], ["manager", "restart", "--wrong"], ["manager", "flush-queues", "--timeout", "soon"], ["migrate-storage"], ["dump-repo"], ["restore-repo"], ["cert"], ["docs"], ["embedded"], ["embedded", "extract"], ["embedded", "view", "../../etc/passwd"], ["embedded", "view", "/etc/passwd"]): r = cli(*a); is_("refused: " + " ".join(a), (1, ""), (r[0], r[1]))
is_("the server goes on after all that", True, up()); done()
