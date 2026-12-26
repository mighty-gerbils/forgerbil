#!/usr/bin/env python3
"""lost-commit.py: the connection to PostgreSQL is lost while a change is committed: rows and folders have to agree afterwards, whether the COMMIT got through
or not. A small proxy between the server (the image, on 127.0.0.1:3797) and PostgreSQL cuts it, at the COMMIT of the transaction that has the statement looked for.
After tools/pg.sh make; not beside other tests that use port 3797 or 3431. IMAGE=… for another image. About five minutes: some of it is waiting on purpose."""
import json, os, re, socket, struct, subprocess, sys, threading, time, urllib.error, urllib.request, uuid
HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); S = os.path.expanduser("~/.cache/forgerbil-scratch"); NAME = "lostcommit"; D = f"{S}/{NAME}"; C = "forgerbil-lostcommit"; B = "http://127.0.0.1:3797"
IMAGE = "localhost/" + os.environ.get("IMAGE", "forgerbil") + ":latest"; TOKEN = json.load(open(S + "/tokens.json"))["all"]; found = [0, 0]
def is_(name, want, got):
    found[0] += 1
    if want != got: found[1] += 1; print(f"FAILED {name}: {str(got)[:400]}, not {str(want)[:300]}", flush=True)

# the proxy. plan: (what the transaction has to have in it, how it is cut):
#   after: PostgreSQL gets the COMMIT and does it, the answer is lost      before: it never gets it      silent: it does it, and nothing comes any more, not even an end
#   gone: as after, and for `away` seconds nobody gets to PostgreSQL
class Proxy:
    def __init__(self): self.plan = None; self.away = 0; self.cut = threading.Event(); self.l = socket.create_server(("127.0.0.1", 3431), backlog=50); threading.Thread(target=self.accept, daemon=True).start()
    def arm(self, pattern, how): self.cut.clear(); self.plan = (re.compile(pattern), how)
    def accept(self):
        while True:
            c, _ = self.l.accept()
            if time.time() < self.away: c.close(); continue
            try: s = socket.create_connection(("127.0.0.1", 3432))
            except OSError: c.close(); continue
            threading.Thread(target=self.serve, args=(c, s), daemon=True).start()
    def serve(self, c, s):
        hold = threading.Event(); answered = threading.Event()
        def back():
            tail = b""
            try:
                while b := s.recv(65536):
                    if hold.is_set():
                        tail += b
                        if b"COMMIT\0" in tail: answered.set()
                    else: c.sendall(b)
            except OSError: pass
            if not hold.is_set(): self.end(c, s)
        threading.Thread(target=back, daemon=True).start(); buffer = b""; begun = False; names = {}; hot = False
        try:
            while b := c.recv(65536):
                buffer += b
                while len(buffer) >= (5 if begun else 4):
                    size = struct.unpack("!I", buffer[1:5] if begun else buffer[:4])[0] + (1 if begun else 0)
                    if len(buffer) < size: break
                    m, buffer = buffer[:size], buffer[size:]
                    if begun and m[:1] == b"P": name, sql = m[5:].split(b"\0")[:2]; names[name] = sql.decode("utf8", "replace")
                    if begun and m[:1] == b"B":
                        sql = names.get(m[5:].split(b"\0")[1], "").strip()
                        if sql.startswith("BEGIN"): hot = False
                        if self.plan and self.plan[0].search(sql): hot = True
                        if sql == "COMMIT" and hot and self.plan:
                            how = self.plan[1]; self.plan = None
                            if how == "before": self.end(c, s); self.cut.set(); return
                            hold.set(); s.sendall(m); s.sendall(self.rest(c, buffer)); buffer = b""; answered.wait(20)
                            if how == "gone": self.away = time.time() + 75
                            self.cut.set()
                            if how == "silent": time.sleep(50)
                            self.end(c, s); return
                    begun = True; s.sendall(m)
        except OSError: pass
        self.end(c, s)
    def rest(self, c, have):                 # Execute and Sync, which come right after
        while b"S\0\0\0\4" not in have:
            b = c.recv(65536)
            if not b: break
            have += b
        return have
    def end(self, *sockets):
        for x in sockets:
            for f in (lambda: x.shutdown(socket.SHUT_RDWR), x.close):
                try: f()
                except OSError: pass

def run(*a, check=True): return subprocess.run(a, capture_output=True, text=True, errors="replace", check=check).stdout
def sql(q): return run("podman", "exec", "forgerbil-pg", "psql", "-U", "gitea", "-q", "-At", NAME, "-c", q).split()
def inside(script): return run("podman", "unshare", "sh", "-c", f"cd {D} && {script}", check=False).split()
def api(method, path, fields=None, data=None, kind="application/json", timeout=150):
    q = urllib.request.Request(f"{B}/api/v1/{path}", data if data is not None else None if fields is None else json.dumps(fields).encode(), {"Content-Type": kind, "Authorization": "token " + TOKEN}, method=method)
    try: r = urllib.request.urlopen(q, timeout=timeout)
    except urllib.error.HTTPError as e: r = e
    t = r.read(); return r.status, t
def folders(): return set(inside("cd git/repositories && ls -d */*.git | grep -v '\\.wiki\\.git$'"))
def rows(): return set(sql("SELECT lower(owner_name) || '/' || lower_name || '.git' FROM repository"))
def files(): return {f.rsplit("/", 1)[-1] for f in inside("find data/attachments -type f")}
def kept(): return set(sql("SELECT uuid FROM attachment WHERE coalesce(external_url, '') = ''"))
def apart(): return (rows() ^ folders(), kept() ^ files())   # what only the one or the other knows
def upload(name):
    b = uuid.uuid4().hex; return api("POST", f"repos/drew/kept/issues/1/assets?name={name}", data=f'--{b}\r\nContent-Disposition: form-data; name="attachment"; filename="{name}"\r\nContent-Type: text/plain\r\n\r\nwords\r\n--{b}--\r\n'.encode(), kind="multipart/form-data; boundary=" + b)

subprocess.run(["podman", "rm", "-f", "-t", "1", C], capture_output=True); run("podman", "unshare", "rm", "-rf", D); os.makedirs(D); run("podman", "unshare", "cp", "-a", f"{S}/ref/data/.", D); run(HERE + "/tools/pg.sh", "copy", D, "127.0.0.1:3431"); proxy = Proxy()
run("podman", "run", "-d", "--stop-timeout", "60", "--log-driver", "k8s-file", "--name", C, "--network", "host", "--userns", "keep-id:uid=1000,gid=1000", "--read-only", "--tmpfs", "/tmp", "--cap-drop", "all", "--security-opt", "label=disable",
    "-e", "FORGERBIL_LISTEN=inet4:127.0.0.1:3797", "-e", "FORGEJO__server__DISABLE_SSH=true", "-e", "FORGEJO__database__SSL_MODE=disable", "-v", f"{D}:/var/lib/gitea", IMAGE)
logs = lambda: (lambda r: r.stdout + r.stderr)(subprocess.run(["podman", "logs", C], capture_output=True, text=True, errors="replace"))
try:
    for _ in range(150):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); break
        except OSError: time.sleep(.3)
    else: print("FAILED: the server doesn't start\n" + logs()[-800:]); sys.exit(1)
    is_("a repository to write in", 201, api("POST", "user/repos", {"name": "kept"})[0]); is_("an issue", 201, api("POST", "repos/drew/kept/issues", {"title": "files"})[0]); was = apart()   # what the reference's own data lacks
    changes = {                              # what is done; what its transaction has in it; how it answers when it is in; what the server would say of it
        "create": (lambda n: api("POST", "user/repos", {"name": n}), r'^INSERT INTO "?repository"? ', 201, lambda n: f"drew/{n}.git" in rows()),
        "rename": (lambda n: api("PATCH", f"repos/drew/{n}-old", {"name": n}), r"^UPDATE repository SET name", 200, lambda n: f"drew/{n}.git" in rows()),
        "delete": (lambda n: api("DELETE", f"repos/drew/{n}-old"), r"^DELETE FROM repository WHERE id", 204, lambda n: f"drew/{n}-old.git" not in rows()),
        "upload": (lambda n: upload(n + ".txt"), r'^INSERT INTO "?attachment"? ', 201, lambda n: bool(sql(f"SELECT id FROM attachment WHERE name = '{n}.txt'"))),
    }
    for how in ("after", "before", "silent"):
        for name, (do, pattern, good, there) in changes.items():
            n = f"{name}-{how}"; what = f"{name}, cut {how}"
            if name in ("rename", "delete"): is_(what + ": made", 201, api("POST", "user/repos", {"name": n + "-old"})[0])
            proxy.arm(pattern, how); at = time.time(); s, t = do(n); is_(what + ": it was cut", True, proxy.cut.is_set()); proxy.plan = None
            is_(what + ": the answer", True, s >= 500 if how == "before" else s == good); is_(what + ": is it in", how != "before", there(n)); is_(what + ": rows and files agree", was, apart())
            is_(what + ": in time", True, time.time() - at < (60 if how == "silent" else 15)); is_(what + ": it goes on", 200, api("GET", "repos/drew/kept")[0]); is_(what + ": and writes", 201, api("POST", "repos/drew/kept/issues/1/comments", {"body": what})[0])
            is_(what + ": again", True, do(n)[0] == good if how == "before" else True)
    is_("each that was in was found out", 8, logs().count("lost at the end of a change; it is in"))
    # nobody can say: nothing is touched, and what to look at is told
    for name in ("rename", "create", "upload"):
        do, pattern, good, there = changes[name]; n = name + "-gone"
        if name == "rename": api("POST", "user/repos", {"name": n + "-old"})
        proxy.arm(pattern, "gone"); s, t = do(n); is_(f"{name}, cut and gone: the answer", True, s >= 500); is_(f"{name}: it was cut", True, proxy.cut.is_set())
        time.sleep(max(0, proxy.away - time.time()) + 1); is_(f"{name}: it goes on", 200, api("GET", "repos/drew/kept")[0]); is_(f"{name}: it is in", True, there(n)); is_(f"{name}: and nothing was taken back", was, apart())
    l = logs(); is_("said", 3, l.count("PostgreSQL can't say whether it is in")); is_("where to look", True, "rename-gone.git" in l and "create-gone.git" in l and "look whether" in l)
finally:
    subprocess.run(["podman", "rm", "-f", "-t", "5", C], capture_output=True); run("podman", "unshare", "rm", "-rf", D, check=False)
    subprocess.run(["podman", "exec", "forgerbil-pg", "psql", "-U", "gitea", "-q", "postgres", "-c", f'DROP DATABASE IF EXISTS "{NAME}" WITH (FORCE)'], capture_output=True)
print(f"{found[0]} tried, {found[1]} failed"); sys.exit(1 if found[1] else 0)
