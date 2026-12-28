#!/usr/bin/env python3
"""lfs-away-writes.py [-v]: writes.py for files in LFS that come along when a repository is brought here or mirrored, and go along to where one is pushed:
each server takes from and gives to itself (a file is always loaded from the address the other server names, so ROOT_URL, http://localhost:3017/, leads to itself within the container too: relay). Rows, and what lies in the store. After tools/ref-copy.sh and a fresh port, both with
FORGERBIL_INI=test/pages/lfs-away.ini."""
import importlib.util, os, subprocess, sys
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
m = load("mirror-writes"); l = load("lfs-writes"); w = m.w; D, R, N, IN, ask, sent, get, rest, take, form = m.D, m.R, m.N, m.IN, m.ask, m.sent, m.get, m.rest, m.take, m.form
A, B, C = b"first file\n" * 9, b"\0\1second" * 40, b"a third one, later" * 7; LOST = b"nobody has this"
def rows():                            # which files each of them has
    def step(base): m.quiet(base); return (0, None, None, m.db(base, "SELECT lower_name, m.oid, m.size, r.lfs_size FROM lfs_meta_object m JOIN repository r ON r.id = m.repository_id ORDER BY 1, 2"))
    step.__doc__ = "which files each repository has"; return step
have = rows()
# on purpose: an address for LFS that can't be one is said (500 in Forgejo); and then nothing of the form is taken (Forgejo has changed the interval by then, so it is the old one here)
w.MEANT = lambda who, method, path, fields, ref, ours: ref[0] == 500 and ours[0] == 422 and "lfs_endpoint" in str(who)
STEPS = [
  l.put(D, A), l.put(D, B), l.make(D, l.S, "a.bin", l.pointer(A)), l.make(D, l.S, "b.bin", l.pointer(B)), l.make(D, l.S, "plain.txt", b"no pointer"), have,
  get(D, "/repo/migrate?service_type=1"), take(D, "bare"), take(D, "along", lfs=True), take(D, "named", lfs=True, lfs_endpoint=IN + "/drew/sample.git/info/lfs"), rest, have, l.store, l.load(N, A, r="drew/along"), l.load(N, B, r="drew/bare"),
  take(D, "wrong1", lfs=True, lfs_endpoint="ftp://localhost/x"), take(D, "wrong2", lfs=True, lfs_endpoint="/etc"), rest,
  form(D, "byform", lfs="on"), form(D, "badform", lfs="on", lfs_endpoint="ftp://localhost/x"), rest, have,
  # a hidden one, by its password
  l.put(D, C, r=l.C), l.make(D, l.C, "c.bin", l.pointer(C)), take(D, "closed", clone_addr=IN + "/drew/secret.git", auth_username="drew", auth_password=w.PASS, lfs=True, private=True), rest, have,
  # a mirror, that gets what comes later too
  take(D, "mir", mirror=True, mirror_interval="1h", lfs=True), take(D, "mirbare", mirror=True, mirror_interval="1h"), form(D, "mirform", mirror="on", lfs="on"), rest, have, get(D, "/drew/mir/settings"), get(D, "/drew/mirbare/settings"),
  l.put(D, b"later still"), l.make(D, l.S, "d.bin", l.pointer(b"later still")), ask(D, "POST", "repos/drew/mir/mirror-sync"), ask(D, "POST", "repos/drew/mirbare/mirror-sync"), rest, have,
  sent(D, "/drew/mirbare/settings", {"action": "mirror", "interval": "3h0m0s", "enable_prune": "on", "mirror_address": IN + "/drew/sample.git", "mirror_username": "", "mirror_password": "", "mirror_lfs": "on", "mirror_lfs_endpoint": ""}), rest, get(D, "/drew/mirbare/settings"), ask(D, "POST", "repos/drew/mirbare/mirror-sync"), rest, have,
  sent(D, "/drew/mir/settings", {"action": "mirror", "interval": "1h0m0s", "enable_prune": "on", "mirror_address": IN + "/drew/sample.git", "mirror_username": "", "mirror_password": "", "mirror_lfs": "on", "mirror_lfs_endpoint": "nonsense"}),
  # to elsewhere
  ask(D, "POST", "user/repos", {"name": "target"}), ask(D, "POST", "repos/drew/along/push_mirrors", {"remote_address": IN + "/drew/target.git", "remote_username": "drew", "remote_password": w.PASS, "interval": "8h", "sync_on_commit": True}), rest, ask(D, "POST", "repos/drew/along/push_mirrors-sync"), rest, m.refs("drew/target"), have,
  l.store,
]
PAGES = ["/drew/along", "/drew/along/src/branch/main/a.bin", "/drew/mir/src/branch/main/d.bin", "/drew/mir/settings", "/drew/target"]
RELAY = """
import socket, sys, threading
l = socket.create_server(("127.0.0.1", int(sys.argv[1]))); print("ready", flush=True)
def pipe(a, b):
    try:
        while d := a.recv(65536): b.sendall(d)
        b.shutdown(socket.SHUT_WR)
    except OSError: pass
threading.Thread(target=lambda: (sys.stdin.read(), __import__("os")._exit(0)), daemon=True).start()
while True:
    a, _ = l.accept(); b = socket.create_connection(("127.0.0.1", 3000))
    for x in ((a, b), (b, a)): threading.Thread(target=pipe, args=x, daemon=True).start()
"""
running = []
def relay():
    m.f.p.before()
    for c in load("hook-writes").CONTAINER.values():
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip()
        if subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net"): continue
        p = subprocess.Popen(["podman", "unshare", "nsenter", "-t", pid, "-n", sys.executable, "-I", "-c", RELAY, "3017"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); p.stdout.readline(); running.append(p)
if __name__ == "__main__": sys.exit(w.main(STEPS, ["lfs_meta_object", "mirror", "push_mirror"], PAGES, relay))
