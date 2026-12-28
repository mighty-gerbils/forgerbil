#!/usr/bin/env python3
"""dump.py [-v]: `forgejo dump` on the image (3018) while the server is written to, and all of it put back: the SQL loaded into an empty database, the
folders unpacked, and then this server and the real Forgejo (3041) started on that. Also what a dump must not do: be readable by others, stay half done,
say it is whole when it isn't. SQLite; with FORGERBIL_PG=1 (and tools/pg first in the PATH, after tools/pg.sh make) PostgreSQL. Alone: it starts the port."""
import hashlib, io, os, re, shutil, subprocess, sys, tarfile, threading, time, urllib.request
sys.argv = [sys.argv[0], "image", *sys.argv[1:]]; sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "pages")); from tries import *
V = "-v" in sys.argv; PG = os.environ.get("FORGERBIL_PG"); BACK = f"{w.SCRATCH}/dump-back"; REAL = "codeberg.org/forgejo/forgejo:17.0.4-rootless"; IMAGE = "localhost/forgerbil:latest"; HOME = "/var/lib/gitea"
LITE = shutil.which("sqlite3", path="/usr/bin:/bin:/usr/local/bin")   # the real one: tools/pg has another of that name first in the PATH
def run(*a, data=None): return subprocess.run(a, input=data, capture_output=True)
def inside(*c, env=()): r = run("podman", "exec", *(x for e in env for x in ("-e", e)), "forgerbil-dev", *c); return r.returncode, r.stdout, r.stderr.decode("utf8", "replace")
def dump(*a, env=()):
    r = inside("forgejo", "dump", *a, env=env)
    if V or r[0] and "LACKS" not in r[2]: print("dump", *a, "=>", r[0], "\n" + r[2][-600:])   # one that fails otherwise than by lacking something says why
    return r
def on_disk(script): return run("podman", "unshare", "sh", "-c", f"cd {ROOT} && {script}").stdout.decode("utf8", "replace").strip()
def psql(base, *a, data=None): return run("podman", "exec", "-i", "forgerbil-pg", "psql", "-U", "gitea", "-qAt", "-v", "ON_ERROR_STOP=1", *a, base, data=data)
def files(b): t = tarfile.open(fileobj=io.BytesIO(b)); return {m.name.rstrip("/"): m for m in t.getmembers()}, t

def new_base():
    psql("postgres", "-c", 'DROP DATABASE IF EXISTS "dump_back" WITH (FORCE)'); psql("postgres", "-c", 'CREATE DATABASE "dump_back"')
def load(sql, pg, name):                     # into an empty database: every line has to be taken
    if pg: new_base(); r = psql("dump_back", "-o", "/dev/null", data=sql)
    else: r = run("podman", "unshare", "sh", "-c", f'rm -f "{BACK}/{name}"; {LITE} -bail "{BACK}/{name}"', data=sql)
    is_(f"the SQL loads ({'PostgreSQL' if pg else 'SQLite'})", (0, ""), (r.returncode, r.stderr.decode("utf8", "replace")[:400]))
def tables(pg, where):                       # name => its rows' checksum, whatever their order
    if pg:
        out = {}
        for l in run("podman", "exec", "forgerbil-pg", "pg_dump", "-U", "gitea", "--data-only", "--inserts", "--no-owner", where).stdout.decode("utf8", "replace").split("INSERT INTO ")[1:]: out.setdefault(l.split(" ")[0], []).append(l.split("\n\n\n--")[0].split("\nSELECT pg_catalog.setval")[0].strip())
    else:
        out = {}
        for t in run("podman", "unshare", "sqlite3", "-readonly", where, "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY 1").stdout.decode().split(): out[t] = run("podman", "unshare", "sqlite3", "-readonly", "-cmd", ".mode quote", where, f'SELECT * FROM "{t}"').stdout.decode("utf8", "replace").split("\n")
    return {t: hashlib.sha256("\n".join(sorted(r)).encode()).hexdigest()[:12] for t, r in out.items()}
def schema(pg, where):
    if pg: return sorted(l for l in run("podman", "exec", "forgerbil-pg", "pg_dump", "-U", "gitea", "--schema-only", "--no-owner", where).stdout.decode().split("\n") if not re.match(r"\\|--|$", l))
    return sorted(run("podman", "unshare", "sqlite3", "-readonly", where, "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL").stdout.decode().split("\n"))
def counters(base): return psql(base, "-c", "SELECT sequencename, last_value FROM pg_sequences ORDER BY 1").stdout.decode()
source = "copy" if PG else f"{ROOT}/data/forgejo.db"; back = "dump_back" if PG else f"{BACK}/loaded.db"
run("podman", "unshare", "rm", "-rf", BACK); os.makedirs(BACK)

# 1. A server nobody uses: the same tables and rows afterwards. MOVING changes by itself: notices, sessions
MOVING = {"notice", "public.notice", "system_setting", "public.system_setting"}
start(); time.sleep(6); r = dump("--file", "-", "--type", "tar"); is_("dump to standard output", 0, r[0]); names, t = files(r[1]); sql = t.extractfile("forgejo-db.sql").read(); load(sql, PG, "loaded.db")
is_("the same schema", [], sorted(set(schema(PG, source)) ^ set(schema(PG, back)))[:4]); x, y = tables(PG, source), tables(PG, back); is_("the same tables have rows", [], sorted(set(x) ^ set(y))); is_("the same rows", [], sorted(k for k in x if x[k] != y.get(k) and k not in MOVING and k != "sqlite_sequence"))
if PG: is_("the same counters", counters(source), counters(back))
for n in ("forgejo-db.sql", "app.ini", "repos/drew/sample.git/HEAD", "custom/conf/app.ini"): is_("it holds " + n, True, n in names)
is_("nobody's sessions", [], [n for n in names if n.startswith("data/sessions/")][:3]); is_("no locks or halves of git's", [], [n for n in names if n.startswith("repos/") and re.search(r"\.lock$|/tmp_(obj|pack)|incoming-", n)][:3]); is_("no temporary folder stays", "", on_disk("find . -name '.forgejo-dump-*'")); is_("each name once", len(t.getmembers()), len(names))
is_("what is said isn't in the archive", b"forgejo-db.sql", r[1][:14]); token = re.search(r"INTERNAL_TOKEN\s*=\s*(\S+)", on_disk("cat custom/conf/app.ini")); is_("no secret is said", False, bool(token) and token[1] in r[2])
if not PG: is_("the database itself is whole", b"ok", (open(BACK + "/own.db", "wb").write(t.extractfile("data/forgejo.db").read()), run("sqlite3", BACK + "/own.db", "PRAGMA integrity_check").stdout.strip())[1])

# 2. For the other kind of database
r = dump("--file", "-", "--type", "tar", "--database", "sqlite3" if PG else "postgres", "-R", "-L", "--skip-custom-dir", "--skip-lfs-data", "--skip-attachment-data", "--skip-package-data", "--skip-index", "--skip-repo-archives"); is_("for the other database", 0, r[0]); names, t = files(r[1]); is_("without what is skipped", [], [n for n in names if re.match(r"(repos|log|custom|data/(lfs|attachments|packages|repo-archive)|data/indexers/.*)(/|$)", n)][:4])
if PG or run("podman", "exec", "forgerbil-pg", "true").returncode == 0:
    load(t.extractfile("forgejo-db.sql").read(), not PG, "other.db"); q = 'SELECT count(*), sum(id), max(name) FROM "user"'; a = db(q); b = (run("podman", "unshare", LITE, f"{BACK}/other.db", q).stdout if PG else psql("dump_back", "-c", q).stdout).decode().strip(); is_("the same people there", a, b)
    if not PG: is_("the next number there is free", "t", psql("dump_back", "-c", 'SELECT nextval(pg_get_serial_sequence(\'"user"\', \'id\')) > max(id) FROM "user"').stdout.decode().strip())
else: print("(forgerbil-pg isn't there: the SQL for PostgreSQL isn't loaded; tools/pg.sh make)")

# 3. While it is written to: pushes, issues, deletions
over, said, slow, gone = threading.Event(), [], [0.0], set()
def writer(n):
    i = 0
    while not over.is_set():
        i += 1; api("all", "POST", "repos/drew/sample/issues", {"title": f"while dumping {n}.{i}", "body": "x" * 2000}); s = api("all", "POST", f"repos/drew/sample/contents/while-{n}-{i}.txt", {"content": b64(os.urandom(3000)), "branch": "main", "message": "while dumping"}); said.append(s)
        if i % 5 == 0: api("all", "POST", "user/repos", {"name": f"while-{n}-{i}", "auto_init": True}); i > 5 and (gone.add(f"drew/while-{n}-{i - 5}"), api("all", "DELETE", f"repos/drew/while-{n}-{i - 5}"))
def looker():
    while not over.is_set():
        b = time.time(); urllib.request.urlopen(B + "/drew/sample", timeout=60).read(); slow[0] = max(slow[0], time.time() - b); time.sleep(.05)
def packer():
    while not over.is_set(): inside("git", "-C", f"{HOME}/git/repositories/drew/sample.git", "gc", "-q"); time.sleep(.5)   # not --prune=now: that takes from git itself what somebody is about to need, and the repository is broken, not the dump
T = [threading.Thread(target=f, args=a) for f, a in ((writer, (1,)), (writer, (2,)), (looker, ()), (packer, ()))]; [x.start() for x in T]; time.sleep(2)
inside("mkdir", "-p", HOME + "/out"); kinds = ["tar.gz", "zip", "tar.zst", "tar.xz", "tar"]; got = {k: dump("--file", f"{HOME}/out/live.{k}", "--type", k) for k in kinds}; over.set(); [x.join() for x in T]
is_("something was written meanwhile", True, said.count(201) > 5); is_("nobody waits long", True, slow[0] < 5)
if V: print("the slowest page took", round(slow[0], 2), "s;", said.count(201), "commits")
def lacked(said): return [l.strip()[2:] for l in said.partition("but it LACKS:\n")[2].split("\n") if l.startswith("  - ")]
for k in kinds:                              # what was deleted between the rows and the folders is said, with a 1: that and nothing else may be lacking
    l = lacked(got[k][2]); other = [x for x in l if not ((m := re.match(r"repos/(drew/while-\d+-\d+)\.git(, which was there|: it was deleted or moved while)", x)) and m[1] in gone)]
    is_(f"{k}: done", (1 if l else 0, "600", []), (got[k][0], on_disk(f"stat -c %a out/live.{k}"), other if l or not got[k][0] else got[k][2][-300:]))
is_("nothing half done stays", sorted("live." + k for k in kinds), sorted(on_disk("ls -A out").split()))
UN = {"tar.gz": "tar xzf", "zip": "unzip -q", "tar.zst": "tar --zstd -xf", "tar.xz": "tar xJf", "tar": "tar xf"}
for k in kinds:                              # each by the programs people have; branches lead to what is there, rows name repositories that are there
    d = f"{BACK}/{k}"; r = run("podman", "unshare", "sh", "-c", f"mkdir {d} && cd {d} && {UN[k]} {ROOT}/out/live.{k}"); is_(f"{k}: unpacks", (0, b""), (r.returncode, r.stderr[:300]))
    half = " ".join(f"-e {m[1]}" for x in lacked(got[k][2]) if (m := re.match(r"repos/(drew/while-\d+-\d+\.git): it was deleted or moved", x)))   # said to be in part only
    bad = run("podman", "unshare", "sh", "-c", f"cd {d}/repos && for r in $(ls -d */*.git | grep -vxF -e none {half}); do git -c safe.directory='*' -C $r fsck --connectivity-only --no-dangling 2>&1 | grep -E 'missing|broken|error|fatal|invalid' | head -2; done"); is_(f"{k}: the repositories are whole", b"", bad.stdout[:400])
if not PG:
    for k in kinds: f = f"{BACK}/{k}/data/forgejo.db"; o = lambda s: run("podman", "unshare", "sqlite3", f, s).stdout.decode().strip(); is_(f"{k}: one moment", ("ok", "0", o("SELECT max_index FROM issue_index WHERE group_id = (SELECT id FROM repository WHERE lower_name = 'sample' AND owner_name = 'drew')")), (o("PRAGMA integrity_check"), o("SELECT count(*) FROM issue WHERE repo_id NOT IN (SELECT id FROM repository)"), o("SELECT max(\"index\") FROM issue WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'sample' AND owner_name = 'drew')")))

# 4. Put back as docs/backup.md says, and used: by this server, then by Forgejo
D = f"{BACK}/server"; inner = f"mkdir -p {D}/git && cd {BACK}/tar.gz && cp -a data {D}/data && cp -a repos {D}/git/repositories && cp -a custom {D}/custom && cp app.ini {D}/custom/conf/app.ini"
is_("put back", 0, run("podman", "unshare", "sh", "-c", inner).returncode); run("podman", "unshare", "chown", "-R", "0:0", D)
if PG: load(run("podman", "unshare", "cat", f"{BACK}/tar.gz/forgejo-db.sql").stdout, True, ""); run("podman", "unshare", "sed", "-i", "s/^NAME = .*/NAME = dump_back/", D + "/custom/conf/app.ini")
else: run("podman", "unshare", "sh", "-c", f"rm {D}/data/forgejo.db && sqlite3 -bail {D}/data/forgejo.db < {BACK}/tar.gz/forgejo-db.sql && chown 0:0 {D}/data/forgejo.db")   # by the SQL, the harder way
for who, image in (("this server", IMAGE), ("Forgejo", REAL)):
    run("podman", "rm", "-f", "-t", "5", "dump-back"); r = run("podman", "run", "-d", "--log-driver", "k8s-file", "--name", "dump-back", *(["--network", "forgerbil-net"] if PG else []), "--userns", "keep-id:uid=1000,gid=1000", "--security-opt", "label=disable", "-p", "127.0.0.1:3041:3000", "-v", f"{D}:{HOME}", image); assert r.returncode == 0, r.stderr
    def ask(path, form=None): return urllib.request.urlopen(urllib.request.Request("http://localhost:3041" + path, form, {"Authorization": "token " + TOKENS["all"], "Content-Type": "application/json"}), timeout=30)
    for _ in range(100):
        try: ask("/api/healthz"); break
        except OSError: time.sleep(.3)
    try: is_(who + ": code", 200, ask("/api/v1/repos/drew/sample/contents/README.md").status); is_(who + ": a new issue gets a free number", 201, ask("/api/v1/repos/drew/sample/issues", b'{"title":"after it was put back"}').status); is_(who + ": a password's hash", 200, urllib.request.urlopen(urllib.request.Request("http://localhost:3041/api/v1/user", headers={"Authorization": "Basic " + b64("robin:" + w.PASS)}), timeout=30).status)
    except OSError as e: is_(who + ": answers", None, f"{e}: " + run("podman", "logs", "--tail", "5", "dump-back").stderr.decode()[-300:])
    if image == IMAGE:
        r = run("podman", "exec", "dump-back", "forgejo", "doctor", "check", "--run", "check-db-consistency", "--run", "synchronize-repo-heads", "--run", "check-db-version")
        faults = re.findall(r"- \[E\] (.*)", r.stdout.decode()); late = [l for l in faults if l.split(" ")[0] in gone and "has no folder" in l]; n = len(late)
        # the rows are read first, the folders after: what was deleted between the two has a row and no folder, and nothing else may be wrong
        is_("doctor finds nothing broken but what was deleted during the dump", (1 if n else 0, [re.sub(r"\d+", str(n), "HEADS are broken for 0 and default branches are broken for 0")] if n else []), (r.returncode, [l.split(" repos, ")[-1] for l in faults if l not in late]))
run("podman", "rm", "-f", "-t", "5", "dump-back")

# 5. What isn't whole is said
inside("sh", "-c", f"echo x > {HOME}/data/shut && chmod 000 {HOME}/data/shut"); r = dump("--file", f"{HOME}/out/lacks", "--type", "tar"); is_("what can't be read: fails", 1, r[0]); is_("and is named", True, "LACKS" in r[2] and "data/shut" in r[2]); is_("the archive stays", "600", on_disk("stat -c %a out/lacks.tar")); inside("rm", "-f", HOME + "/data/shut")
on_disk("mv git/repositories/drew/sample.git out/aside"); r = dump("--file", "-", "--type", "tar"); is_("a repository that isn't on the disk: only a warning", (0, True), (r[0], "repos/drew/sample.git" in r[2])); on_disk("mv out/aside git/repositories/drew/sample.git")
held = int(on_disk("find data/attachments -type f | wc -l")); on_disk(f"mv data/attachments out/aside && ln -s {HOME}/out/aside data/attachments"); r = dump("--file", "-", "--type", "tar", "-R"); is_("a folder that is a link to another disk: all of it", (0, False, True, held), (r[0], "LACKS" in r[2], held > 0, sum(m.isfile() and n.startswith("data/attachments/") for n, m in files(r[1])[0].items())))
on_disk("rm data/attachments"); r = dump("--file", "-", "--type", "tar", "-R"); is_("a folder that is gone: fails and is named", (1, True), (r[0], "data/attachments: the database names files there" in r[2].partition("LACKS")[2])); on_disk("mkdir data/attachments"); r = dump("--file", "-", "--type", "tar", "-R"); is_("an empty one too", 1, r[0]); on_disk("rmdir data/attachments && mv out/aside data/attachments")
r = dump("--file", "-", "--type", "tar", "-R", env=["FORGEJO__mailer__PASSWD=never-Say1"]); is_("the environment: named, never told", (True, False), ("FORGEJO__mailer__PASSWD" in r[2], "never-Say1" in r[2]))
r = dump("--file", HOME + "/data/forgejo-dump-1.zip", "-R"); r = dump("--file", "-", "--type", "tar", "-R"); is_("an earlier dump isn't dumped", ([], True), ([n for n in files(r[1])[0] if "forgejo-dump-" in n], "earlier dump" in r[2])); on_disk("rm -f data/forgejo-dump-1.zip")
# 6. Refusals: nothing written
was = on_disk("ls -A out data")
for a in (["--type", "rar"], ["--type", "tar.br"], ["--type", "tar.lz4"], ["--database", "mysql"], ["--quiet", "--verbose"], ["--file", HOME + "/none/x.zip"], ["--file", "/x.zip"], ["--tempdir", "/none"], ["--wrong"], ["more"]): r = dump(*a, *([] if "--file" in a else ["--file", HOME + "/out/no"])); is_("refused: " + " ".join(a), (1, b""), (r[0], r[1]))
is_("nothing was written", was, on_disk("ls -A out data")); is_("the server never noticed", 200, api("all", "GET", "repos/drew/sample"))
run("podman", "unshare", "rm", "-rf", BACK); PG and psql("postgres", "-c", 'DROP DATABASE IF EXISTS "dump_back" WITH (FORCE)'); done()
