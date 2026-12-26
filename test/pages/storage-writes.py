#!/usr/bin/env python3
"""storage-writes.py [image | modules] [-v] [files releases lfs packages pictures actions]: the tests of what keeps files, done with both servers keeping them in S3
(a made-up one for each, bucket.py, in its own network): beside what those tests compare, the objects have to have the same names and hold the same, every row its
object and every object its row, and nothing may lie in the data folders. Then the port is started on Forgejo's data and bucket and has to give out all that is there.
Alone: it starts both servers (3018, 3019), for each kind anew."""
import base64, collections, hashlib, json, os, re, shutil, subprocess, sys, time, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); sys.dont_write_bytecode = True; from bucket import AREAS, Bucket, loose, seed
import importlib.util; HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); s = importlib.util.spec_from_file_location("writes", HERE + "/test/pages/writes.py"); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
TESTS = {"files": "file-writes.py", "releases": "release-writes.py", "lfs": "lfs-writes.py", "packages": "package-writes.py", "pictures": "rest-writes.py", "actions": "action-writes.py"}
mode = "modules" if "modules" in sys.argv else "image"; chosen = [a for a in sys.argv[1:] if a in TESTS] or list(TESTS); more = ["-v"] if "-v" in sys.argv else []; bad = 0
SERVERS = {w.REF: ("forgerbil-ref-copy", ["tools/ref-copy.sh"]), w.OURS: ("forgerbil-dev", ["tools/serve.sh", mode])}; env = {**os.environ, "FORGERBIL_INI": "test/pages/storage.ini", "HOOKS": ""}
place = lambda base: f"{w.SCRATCH}/{w.FOLDER[base]}"; bucket = lambda base: place(base) + "-bucket"
def wrong(what, l):
    global bad
    if l: bad += 1; print(f"DIFF {what}: {len(l)}"); [print("   ", str(x)[:240]) for x in list(l)[:12]]
def healthy(base, container):
    for _ in range(200):
        try: urllib.request.urlopen(base + "/api/healthz", timeout=2); return
        except OSError: time.sleep(.2)
    print(subprocess.run(["podman", "logs", "--tail", "15", container], capture_output=True, text=True)); raise SystemExit(f"FAILED: {container} doesn't start")
def db(base): return lambda sql: subprocess.run(["podman", "unshare", "sqlite3", "-readonly", place(base) + "/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout
def on_disk(base): return subprocess.run(["podman", "unshare", "sh", "-c", f"cd {place(base)}/data && find {' '.join(AREAS)} tmp/forgerbil-s3 -type f 2>/dev/null | sort"], capture_output=True, text=True).stdout.split()
UUID = r"[0-9a-f]/[0-9a-f]/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f-]{22}"
def shape(objects): return collections.Counter((re.sub(r"^(actions_artifacts/\d+/\d+/)\d+", r"\1WHEN", re.sub(UUID, "UUID", k)), *(("packed",) if k.endswith((".zst", ".gz")) or re.fullmatch("avatars/[0-9a-f]{32}", k) else v)) for k, v in objects.items())   # no two programs pack alike, nor write a drawn picture's PNG (test/pictures compares its points)
for kind in chosen:
    print("==", kind, flush=True); running = {}; before = {}; disk = {}
    for base in SERVERS: seed(f"{w.SCRATCH}/ref/data/data", bucket(base))
    for base, (container, start) in SERVERS.items():      # the S3 comes right after the network it is in: both servers ask more than once
        subprocess.run(start, cwd=HERE, env=env, check=True, capture_output=True); running[base] = Bucket(container, bucket(base), fresh=False)
    for base, (container, _) in SERVERS.items(): healthy(base, container); before[base] = loose(db(base), running[base].objects()); disk[base] = on_disk(base)
    r = subprocess.run([sys.executable, "-I", "test/pages/" + TESTS[kind], *more], cwd=HERE, env=env); bad += r.returncode != 0; time.sleep(3)
    ref, ours = (running[b].objects() for b in (w.REF, w.OURS)); waits = lambda k: k.startswith("actions_artifacts/") and k.split("/", 1)[1] not in there
    # the port makes archives each time, on purpose; a deleted artifact's file goes at once here, in Forgejo with a task of the night
    there = set(db(w.REF)("SELECT storage_path FROM action_artifact WHERE status = 2").split()); x, y = (shape({k: v for k, v in o.items() if not k.startswith("repo-archive/") and not (o is ref and waits(k))}) for o in (ref, ours))
    wrong("objects only Forgejo has", sorted((x - y).elements())); wrong("objects only the port has", sorted((y - x).elements()))
    for base in SERVERS: wrong(f"rows and objects, {w.FOLDER[base]}", sorted(loose(db(base), running[base].objects()) - before[base]))
    wrong("files in the port's data folder", sorted(set(on_disk(w.OURS)) - set(disk[w.OURS]))); wrong("uploads never ended", running[w.OURS].ask("uploads")); wrong("refused by S3", [l for l in running[w.OURS].ask("seen") if l.startswith("refused")])
    log = subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True); wrong("in the log", [l for l in (log.stdout + log.stderr).split("\n") if "within a transaction" in l or "is missing" in l])
    # the port goes on where Forgejo was; not on PostgreSQL, whose rows aren't in the folder
    if os.environ.get("FORGERBIL_PG"): [b.stop() for b in running.values()]; continue
    for c, _ in SERVERS.values(): subprocess.run(["podman", "stop", "-t", "5", c], check=True, capture_output=True)
    [b.stop() for b in running.values()]
    subprocess.run(["podman", "unshare", "sh", "-c", 'rm -rf "$2"/* && cp -a "$1/." "$2/" && chown -R 0:0 "$2"', "sh", place(w.REF), place(w.OURS)], check=True)
    subprocess.run(["podman", "start", "forgerbil-dev"], check=True, capture_output=True); b = Bucket("forgerbil-dev", bucket(w.REF), fresh=False); healthy(w.OURS, "forgerbil-dev"); o = w.signed(w.OURS, "drew"); lost = []; asked = 0
    def give(path, key):                                  # what the port gives for it has to be the object
        global asked
        if key not in ref: return
        asked += 1
        h = {"Authorization": "Basic " + base64.b64encode(f"drew:{w.PASS}".encode()).decode()} if "/info/lfs/" in path or "/api/" in path else {}
        try: got = o.open(urllib.request.Request(w.OURS + path, headers=h), timeout=30).read()
        except OSError as e: lost.append((path, str(e))); return
        if hashlib.sha256(got).hexdigest() != ref[key][1]: lost.append((path, len(got), ref[key]))
    ask = lambda sql: [l.split("|") for l in db(w.OURS)(sql).split("\n") if l]
    for u, in ask("SELECT uuid FROM attachment WHERE coalesce(external_url, '') = '' AND (issue_id > 0 OR release_id > 0)"): give("/attachments/" + u, f"attachments/{u[0]}/{u[1]}/{u}")
    for repo, oid in ask("SELECT r.owner_name || '/' || r.lower_name, m.oid FROM lfs_meta_object m JOIN repository r ON r.id = m.repository_id WHERE r.owner_name = 'drew'"): give(f"/{repo}.git/info/lfs/objects/{oid}", f"lfs/{oid[:2]}/{oid[2:4]}/{oid[4:]}")
    for a, in ask("SELECT avatar FROM user WHERE use_custom_avatar = 1 AND avatar <> ''"): give("/avatars/" + a, "avatars/" + a)
    for a, in ask("SELECT avatar FROM repository WHERE avatar <> ''"): give("/repo-avatars/" + a, "repo-avatars/" + a)
    for owner, name, version, file, h in ask("SELECT u.name, p.name, v.version, f.name, b.hash_sha256 FROM package_file f JOIN package_version v ON v.id = f.version_id JOIN package p ON p.id = v.package_id JOIN user u ON u.id = p.owner_id JOIN package_blob b ON b.id = f.blob_id WHERE p.type = 'generic' AND v.is_internal = 0"):
        give("/api/packages/" + "/".join(urllib.request.quote(x, safe="") for x in (owner, "generic", name, version, file)), f"packages/{h[:2]}/{h[2:4]}/{h}")
    wrong("of Forgejo's own objects the port doesn't give", lost); print(f"{kind}: {len(ref)} objects of Forgejo's, {len(ours)} of the port's; {asked} loaded by the port from Forgejo's bucket", flush=True); b.stop()
[shutil.rmtree(bucket(base), ignore_errors=True) for base in SERVERS]; print(f"{len(chosen)} kinds: {bad} differ"); sys.exit(bad > 0)
