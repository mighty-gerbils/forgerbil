#!/usr/bin/env python3
"""fresh.py [-v]: a server that is new, beside Forgejo's: the tables made in an empty database, the page that asks for the settings, app.ini as it is
written, accounts, tokens and runners made from the shell; and that Forgejo goes on with all of it. On the image (IMAGE), SQLite; with FORGERBIL_PG=1
PostgreSQL (tools/pg.sh make first)."""
import atexit, difflib, http.cookiejar, os, re, subprocess, sys, time, urllib.error, urllib.parse, urllib.request
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "pages")); sys.dont_write_bytecode = True; import named   # ours says Forgerbil: read as Forgejo
V = "-v" in sys.argv; PG = os.environ.get("FORGERBIL_PG"); IMAGE = os.environ.get("IMAGE") or "forgerbil"; S = os.path.expanduser("~/.cache/forgerbil-scratch/fresh-test"); found = [0, 0]
REAL = "codeberg.org/forgejo/forgejo:17.0.4-rootless"; HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def is_(name, want, got):
    found[0] += 1
    if want != got: found[1] += 1; print(f"FAILED {name}: {str(got)[:700]}\n   not {str(want)[:500]}", flush=True)
    elif V: print("ok     ", name)
def run(*a, **k): return subprocess.run(a, capture_output=True, text=True, **k)
class Server:
    made = []
    def __init__(self, name, image, port, **settings):
        self.name, self.image, self.port, self.base, self.settings, self.db = "fresh-" + name, image, port, f"http://localhost:{port}", dict(settings), "fresh_" + name.replace("-", "_"); self.dir = f"{S}/{name}"; Server.made.append(self)
        run("podman", "rm", "-f", "-t", "1", self.name); run("podman", "unshare", "rm", "-rf", self.dir); os.makedirs(self.dir); run("podman", "unshare", "chown", "1000:1000", self.dir)
        if PG: self.pg("postgres", f'DROP DATABASE IF EXISTS "{self.db}" WITH (FORCE)'); self.pg("postgres", f'CREATE DATABASE "{self.db}"')
    def pg(self, db, sql): return run("podman", "exec", "forgerbil-pg", "psql", "-U", "gitea", "-qAt", "-F", "|", db, "-c", sql)
    def start(self, wait=True):
        s = {"FORGEJO__server__ROOT_URL": self.base + "/", "FORGEJO__server__HTTP_PORT": "3000", **self.settings}
        r = run("podman", "run", "-d", "--log-driver", "k8s-file", "--name", self.name, "--network", "forgerbil-net", "-p", f"127.0.0.1:{self.port}:3000", "--security-opt", "label=disable", "-v", f"{self.dir}:/var/lib/gitea",
                *(x for k, v in s.items() if v is not None for x in ("-e", f"{k}={v}")), *([] if "forgejo" in self.image else ["--read-only", "--tmpfs", "/tmp", "--cap-drop", "all"]), self.image); assert r.returncode == 0, r.stderr
        for _ in range(100 if wait else 20):
            try:
                if urllib.request.urlopen(self.base + "/api/healthz", timeout=2).status == 200: return True
            except OSError: time.sleep(.3)
        if wait: print("FAILED: doesn't start:", self.log()[-1500:]); sys.exit(1)
    def stop(self): run("podman", "rm", "-f", "-t", "10", self.name)
    def log(self): r = run("podman", "logs", self.name); return r.stdout + r.stderr
    def sh(self, command, stdin=None): return run("podman", "exec", *(["-i"] if stdin else []), self.name, "sh", "-c", command, input=stdin)
    def cli(self, *a, stdin=None): r = run("podman", "exec", *(["-i"] if stdin else []), self.name, "forgejo", *a, input=stdin); return r.returncode, r.stdout, r.stderr
    def read(self, path): return run("podman", "unshare", "cat", f"{self.dir}/{path}").stdout
    def sql(self, q):
        if PG: return self.pg(self.db, q).stdout
        f = run("podman", "unshare", "sh", "-c", f"ls {self.dir}/data/*.db").stdout.strip().split("\n")[0]; r = run("podman", "unshare", "sqlite3", "-cmd", ".timeout 5000", f, q); return r.stdout + r.stderr
    def tables(self):                        # but for those of our own, for private reports, which Forgejo has none of
        if PG: return sorted(l for l in run("podman", "exec", "forgerbil-pg", "pg_dump", "-U", "gitea", "--schema-only", "--no-owner", "--exclude-table=forgerbil_*", self.db).stdout.split("\n") if not re.match(r"\\|--|$", l))
        return sorted(" ".join(l.split()) for l in self.sql("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL AND tbl_name NOT LIKE 'forgerbil%'").split("\n"))
    def ini(self):
        out, now = {}, ""
        for l in self.read("custom/conf/app.ini").split("\n"):
            if m := re.match(r"\[(.*)\]", l): now = m[1]
            elif m := re.match(r"\s*([A-Z_0-9]+)\s*=\s*(.*)", l): out[f"{now}.{m[1]}"] = m[2].strip("`")
        return out
    def ask(self, path, form=None, jar=None, **h):
        o = urllib.request.build_opener(Stay(), urllib.request.HTTPCookieProcessor(jar if jar is not None else http.cookiejar.CookieJar()))
        try: r = o.open(urllib.request.Request(self.base + path, None if form is None else urllib.parse.urlencode(form).encode(), {**({} if form is None else {"Origin": self.base}), **h}), timeout=60)
        except urllib.error.HTTPError as e: r = e
        return r.status, r.read().decode("utf8", "replace")
class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a): return None
atexit.register(lambda: [(s.stop(), s.pg("postgres", f'DROP DATABASE IF EXISTS "{s.db}" WITH (FORCE)') if PG else None) for s in Server.made])
DB = {"FORGEJO__database__DB_TYPE": "postgres", "FORGEJO__database__HOST": "forgerbil-pg:5432", "FORGEJO__database__USER": "gitea", "FORGEJO__database__PASSWD": "test-Pass1"} if PG else {}
def pair(name, port, **settings): # two of them alike
    a, b = Server(name + "-ref", REAL, port, **settings), Server(name, f"localhost/{IMAGE}:latest", port + 1, **settings)
    for s in (a, b): s.settings.update(DB, **({"FORGEJO__database__NAME": s.db} if PG else {}))
    return a, b
LOCK = {"FORGEJO__security__INSTALL_LOCK": "true"}

# 1. Without a question: tables, rows, secrets
a, b = pair("quiet", 3031, **LOCK); a.start(); b.start()
is_("tables", [], [l for l in difflib.unified_diff(a.tables(), b.tables(), lineterm="", n=0)][:12])
for q in ("SELECT version FROM version", "SELECT version FROM forgejo_version", "SELECT version FROM forgejo_sem_ver", "SELECT id FROM forgejo_migration ORDER BY id", "SELECT client_id, name, redirect_uris, confidential_client FROM oauth2_application ORDER BY client_id", 'SELECT count(*) FROM "user"'): is_(q, a.sql(q), b.sql(q))
i = b.ini(); is_("secrets are made", [True] * 3, [len(i.get(k, "")) >= n for k, n in (("security.SECRET_KEY", 43), ("security.INTERNAL_TOKEN", 60), ("oauth2.JWT_SECRET", 43))]); is_("the environment is in app.ini", "true", i.get("security.INSTALL_LOCK"))
is_("app.ini is its owner's alone", "600", run("podman", "unshare", "stat", "-c", "%a", b.dir + "/custom/conf/app.ini").stdout.strip())
is_("no page to install", b.ask("/")[1].count("install-config-container"), 0); is_("nothing to be installed", 0, b.ask("/", {"db_type": "sqlite3"})[1].count("post-install"))

# 2. The shell: what is said, and how it ends
def told(r, s): # as both would say it
    t = re.sub(r"\b[0-9a-f]{40}\b", "TOKEN", r[1]); t = re.sub(r"password is '.*'", "password is '…'", t); t = re.sub(r"\b[0-9A-Za-z]{40}\b", "TOKEN", t); t = re.sub(r"(?m)^\S+ \S+ \S+ \[I\] .*\n?", "", t); t = re.sub(r"^[\w-]{43}$", "TOKEN", t.strip("\n")); e = [l for l in r[2].split("\n") if l.startswith("Command error")]
    return r[0], t.replace("Internal Server Error (no message for end users)", "").rstrip("\n"), "error" if e or r[0] else ""
words = []
def both(*c, stdin=None):
    x, y = a.cli(*c, stdin=stdin), b.cli(*c, stdin=stdin); is_(" ".join(c), told(x, a), told(y, b))
    if x[2] != y[2] and (x[0] or y[0]): words.append((" ".join(c), re.sub(r"\S+ \S+ \S+ \[.\] ", "", x[2]).strip().split("\n")[-1][:200], y[2].strip()[:200]))
C = ("admin", "user", "create")
both(*C, "--username", "boss", "--email", "boss@example.test", "--password", "first-Pass1", "--admin")
both(*C, "--username", "ann", "--email", "ann@example.test", "--random-password", "--access-token"); both(*C, "--username=bo", "--email=bo@example.test", "--password=second-Pass1", "--must-change-password=false", "--fullname", "Bo Bo", "--restricted", "--access-token", "--access-token-name", "t", "--access-token-scopes", "read:issue,write:repository")
for x in (["--username", "ann", "--email", "x@example.test", "--password", "third-Pass1"], ["--username", "new", "--email", "ann@example.test", "--password", "third-Pass1"], ["--username", "a b", "--email", "x@example.test", "--password", "third-Pass1"], ["--username", "admin", "--email", "x@example.test", "--password", "third-Pass1"],
          ["--username", "c"], ["--email", "c@example.test", "--password", "x"], ["--username", "c", "--email", "c@example.test"], ["--username", "c", "--email", "c@example.test", "--password", "x", "--random-password"], ["--username", "c", "--email", "c", "--password", "fourth-Pass1"],
          ["--username", "c", "--email", "c@example.test", "--password", "fourth-Pass1", "--access-token", "--access-token-scopes", "public-only"], ["--username", "c", "--email", "c@example.test", "--password", "fourth-Pass1", "--access-token-name", "n"], ["--username", "c", "--wrong"], ["--username", "c", "more"]): both(*C, *x)
both("admin", "user", "list"); both("admin", "user", "list", "--admin")
U = ("admin", "user"); G = (*U, "generate-access-token")
both(*G, "--username", "ann"); both(*G, "-u", "ann", "-t", "second", "--raw", "--scopes", "read:user"); both(*G, "-u", "nobody"); both(*G, "-u", "ann", "-t", "third", "--scopes", "read:nothing"); both(*G)
both(*U, "change-password", "-u", "ann", "-p", "fifth-Pass1"); both(*U, "change-password", "--username", "boss", "--password", "sixth-Pass1", "--must-change-password=false"); both(*U, "change-password", "-u", "ann", "-p", "x"); both(*U, "change-password", "-u", "ann"); both(*U, "change-password", "-u", "nobody", "-p", "fifth-Pass1")
both(*U, "must-change-password", "bo", "boss"); both(*U, "must-change-password", "--all", "--unset", "--exclude", "bo"); both(*U, "must-change-password", "--all", "-e", "boss"); both(*U, "must-change-password"); both(*U, "must-change-password", "--unset", "bo")
both(*U, "reset-mfa", "-u", "ann"); both(*U, "reset-mfa")
SECRET = "7c31591e8b67225a116d4a4519ea8e507e08f71f"; RR = ("forgejo-cli", "actions", "register")
both("actions", "generate-runner-token"); both("actions", "grt", "-s", "ann"); both("actions", "grt", "-s", "ann/none"); both("forgejo-cli", "actions", "generate-secret"); both(*RR, "--secret", SECRET, "--name", "r1", "--labels", "docker,x"); both(*RR, "--secret", SECRET, "--name", "r2", "--scope", "ann", "--keep-labels", "--version", "v1"); both(*RR, "--secret-stdin", stdin=SECRET[:-4] + "0000")
both(*RR, "--secret", "short"); both(*RR, "--secret", "x" * 40); both(*RR); both(*RR, "--secret", SECRET, "--labels", "x", "--keep-labels")
for q in ("SELECT name, owner_id, repo_id, version, agent_labels, ephemeral, uuid FROM action_runner ORDER BY id", "SELECT uid, name, scope, resource_all_repos FROM access_token ORDER BY id", "SELECT count(*), sum(CASE WHEN is_active THEN 1 ELSE 0 END) FROM action_runner_token",
          'SELECT id, name, lower_name, full_name, email, type, is_active, is_admin, is_restricted, must_change_password, prohibit_login, visibility, passwd_hash_algo, max_repo_creation, allow_create_organization, keep_email_private, theme, language, email_notifications_preference, avatar_email, use_custom_avatar, login_type, login_source, allow_git_hook, allow_import_local, enable_repo_unit_hints FROM "user" ORDER BY id', "SELECT uid, email, lower_email, is_activated, is_primary FROM email_address ORDER BY id"): is_(q, a.sql(q), b.sql(q))
both(*U, "delete", "--username", "bo"); both(*U, "delete", "--id", "2", "-u", "boss"); both(*U, "delete", "-e", "ann@example.test", "--purge"); both(*U, "delete", "--id", "2"); both(*U, "delete"); both(*U, "delete", "-u", "boss"); both(*U, "list")
for k in ("SECRET_KEY", "JWT_SECRET", "LFS_JWT_SECRET", "INTERNAL_TOKEN"): is_("generate secret " + k, *([len(p) for p in s.cli("generate", "secret", k)[1].strip().split(".")] for s in (a, b)))
t = b.cli(*G, "-u", "boss", "--raw")[1].strip(); is_("the token opens the API", 200, b.ask("/api/v1/user", Authorization="token " + t)[0]); is_("so does the password", 200, b.ask("/api/v1/user", Authorization="Basic " + __import__("base64").b64encode(b"boss:sixth-Pass1").decode())[0]) if b.sql('SELECT count(*) FROM "user"').strip() != "0" else None
H = {"Authorization": "token " + t, "Content-Type": "application/json"}
def make(s, name): r = urllib.request.Request(s.base + "/api/v1/user/repos", f'{{"name":"{name}","auto_init":true}}'.encode(), H); return urllib.request.urlopen(r, timeout=60).status
is_("a repository on the new server", 201, make(b, "one")); before = b.read("custom/conf/app.ini")
b.stop(); b.start(); is_("started again: app.ini as it was", before, b.read("custom/conf/app.ini")); is_("started again: the same people", 200, b.ask("/boss/one", **H)[0] if False else b.ask("/api/v1/repos/boss/one", Authorization="token " + t)[0])
# Forgejo goes on with it, and we after it
b.stop(); b.image = REAL; b.start(); is_("Forgejo on it: the repository", 200, b.ask("/api/v1/repos/boss/one/contents/README.md", Authorization="token " + t)[0]); is_("Forgejo on it: another", 201, make(b, "two")); is_("Forgejo on it: no errors", [], [l for l in b.log().split("\n") if "[E]" in l or "[F]" in l][:3]); is_("Forgejo on it: tables", [], list(difflib.unified_diff(a.tables(), b.tables(), lineterm="", n=0))[:6])
b.stop(); b.image = f"localhost/{IMAGE}:latest"; b.start(); is_("back again", 200, b.ask("/api/v1/repos/boss/two/contents/README.md", Authorization="token " + t)[0])

# 3. The page
p, q = pair("page", 3035); [s.settings.pop("FORGEJO__database__PASSWD", 0) for s in (p, q)]; p.start(); q.start(); print("the page …", flush=True)
def look(s, r):
    t = r[1].replace(s.base, "BASE").replace(str(s.port), "PORT").replace(s.db, "DBNAME"); t = re.sub(r'<div class="item" data-value="mysql">.*?</div>', "", t, flags=re.S); t = re.sub(r"<title>[^<]*", "<title>", t); t = re.sub(r"(?s)pageData:\s*(null|\{.*?\})\s*, ?(?=\s*notificationSettings)", "", t); t = re.sub(r"\?v=[^\"']*|nonce-\S+|\b\d+ms\b|<strong>\d+</strong>ms", "", t); t = re.sub(r'(<div class="left-links".*?</div>)', "", t, flags=re.S)
    t = t.replace('value="localhost:3306"', 'value="127.0.0.1:5432"'); t = re.sub(r'(?s)<h4 class="ui dividing header">(?:(?!<h4).)*?FORGE[JO]+__.*?</div>\s*</div>', "", t)   # MySQL's port; Forgejo means to name the settings from the environment, and never finds one
    return [r[0]] + [" ".join(x.split()) for x in re.split(r"(?=<)", t) if x.strip()]
def same(name, form=None, path="/", words_too=True, **h):
    x, y = p.ask(path, form and {**form, **own(p)}, **h), q.ask(path, form and {**form, **own(q)}, **h); d = [l for l in difflib.unified_diff([*map(str, look(p, x))], [*map(str, look(q, y))], lineterm="", n=0) if not re.match(r"@@|---|\+\+\+", l)]
    if not words_too: d = [l for l in d if "<p>" not in l and "flash" not in l]
    is_("page: " + name, [], d[:10]); return x, y
def own(s): return {"db_name": s.db, "app_url": s.base} if PG else {"app_url": s.base}
W = "/var/lib/gitea"; F = {"db_type": "postgres" if PG else "sqlite3", "db_host": "forgerbil-pg:5432", "db_user": "gitea", "db_passwd": "test-Pass1", "db_name": "", "ssl_mode": "disable", "db_path": W + "/data/new.db", "app_name": "Our; forge #1", "app_slogan": "slowly", "repo_root_path": W + "/git/repos", "lfs_root_path": W + "/git/lfs2", "run_user": "git", "domain": "code.test", "ssh_port": "2222", "http_port": "3000", "log_root_path": W + "/log2",
    "smtp_addr": "", "smtp_port": "", "smtp_from": "", "smtp_user": "", "smtp_passwd": "", "offline_mode": "on", "disable_gravatar": "on", "disable_registration": "on", "default_allow_create_organization": "on", "default_enable_timetracking": "on", "no_reply_address": "noreply.code.test", "password_algorithm": "pbkdf2", "admin_name": "root1", "admin_passwd": "seventh-Pass1", "admin_confirm_passwd": "seventh-Pass1", "admin_email": "root1@example.test"}
no = lambda *n: {k: v for k, v in F.items() if k not in n}
same("first"); same("in German", **{"Accept-Language": "de-DE"}); same("elsewhere", path="/user/login"); same("healthz", path="/api/healthz") if False else is_("healthz", 200, q.ask("/api/healthz")[0])
for name, f in {"no name": {**F, "app_name": ""}, "no user": {**F, "run_user": ""}, "no administrator": no("admin_name"), "reserved": {**F, "admin_name": "api"}, "a pattern": {**F, "admin_name": "x.keys"}, "not a name": {**F, "admin_name": "a b"}, "long": {**F, "admin_name": "a" * 31}, "no address": {**F, "admin_email": ""}, "no password": {**F, "admin_passwd": "", "admin_confirm_passwd": ""}, "not the same": {**F, "admin_confirm_passwd": "x"}, "short": {**F, "admin_passwd": "x", "admin_confirm_passwd": "x"}, "from": {**F, "smtp_addr": "mail.test", "smtp_from": "nobody"}, **({} if PG else {"no path": {**F, "db_path": ""}})}.items():
    x, y = same(name, f, words_too=name not in ("no name", "no user", "not a name", "long")); is_(name + ": asked again", 1, y[1].count("install-config-container"))
if PG: x, y = q.ask("/", {**F, **own(q), "db_passwd": "wrong"}), None; is_("wrong password: asked again", 1, x[1].count("install-config-container")); is_("wrong password: not a word of it", 0, x[1].replace('value="wrong"', "").count("wrong"))
is_("another user: asked again", 1, q.ask("/", {**F, **own(q), "run_user": "nobody"})[1].count("install-config-container"))   # Forgejo doesn't look when it has its own SSH server
is_("from another site", 403, q.ask("/", {**F, **own(q)}, Origin="https://evil.test")[0]); is_("two lines in a value", (1, 0), (lambda t: (t.count("install-config-container"), t.count('class="page-content install post-install"')))(q.ask("/", {**F, **own(q), "app_name": "x\n[security]\nINSTALL_LOCK = false"})[1])); is_("nothing written yet", "false", q.ini()["security.INSTALL_LOCK"])
jars = [http.cookiejar.CookieJar(), http.cookiejar.CookieJar()]; r = [s.ask("/", {**F, **own(s)}, jar=j) for s, j in zip((p, q), jars)]; is_("done", [], list(difflib.unified_diff([*map(str, look(p, r[0]))], [*map(str, look(q, r[1]))], lineterm="", n=0))[:8]); time.sleep(6)
for s in (p, q):
    for _ in range(50):
        try:
            if s.ask("/user/login")[0] in (200, 303): break
        except OSError: pass
        time.sleep(.3)
hide = lambda s: {k: "…" if re.search("SECRET|TOKEN", k) else v.replace(str(s.port), "PORT").replace(s.db, "DBNAME") for k, v in s.ini().items()}; x, y = hide(p), hide(q); is_("app.ini", {}, {k: (x.get(k), y.get(k)) for k in sorted({*x, *y}) if x.get(k) != y.get(k) and k not in (".RUN_USER", "repository.local.LOCAL_COPY_PATH", "repository.upload.TEMP_PATH")}); is_("signed in", True, "root1" in q.ask("/", jar=jars[1])[1]); is_("its name", True, "Our; forge #1: slowly" in q.ask("/user/login")[1])
for k in ('SELECT name, email, is_admin, is_active, is_restricted, must_change_password, passwd_hash_algo FROM "user"', "SELECT setting_key, setting_value FROM system_setting WHERE setting_key <> 'revision' ORDER BY 1"): is_(k, p.sql(k), q.sql(k))
is_("not a second time", (0, "1"), (q.ask("/", {**F, **own(q), "admin_name": "evil", "admin_email": "e@example.test"})[1].count('class="page-content install post-install"'), q.sql('SELECT count(*) FROM "user"').strip()))
q.stop(); run("podman", "unshare", "sed", "-i", "s/^INSTALL_LOCK *= *true/INSTALL_LOCK = false/", q.dir + "/custom/conf/app.ini"); q.settings.pop("FORGEJO__security__INSTALL_LOCK", 0); q.start(); p.stop(); run("podman", "unshare", "sed", "-i", "s/^INSTALL_LOCK *= *true/INSTALL_LOCK = false/", p.dir + "/custom/conf/app.ini"); p.start()
y = q.ask("/", {**F, **own(q), "admin_name": "root2", "admin_email": "root2@example.test"}); is_("over an old one: asked again", (1, 1), (y[1].count("install-config-container"), min(1, y[1].count("reinstall_confirm_first"))))   # Forgejo asks from two people on
is_("over an old one: the same people", "1", q.sql('SELECT count(*) FROM "user"').strip()); y = q.ask("/", {**F, **own(q), "reinstall_confirm_first": "on", "reinstall_confirm_second": "on", "reinstall_confirm_third": "on"}); is_("an administrator who is there isn't signed in", (1, 0), (y[1].count("install-config-container"), y[1].count("post-install")))

# 4. What must not happen
c = Server("odd", f"localhost/{IMAGE}:latest", 3037, **LOCK); c.settings.update(DB, **({"FORGEJO__database__NAME": c.db} if PG else {}))
if not PG: run("podman", "unshare", "sh", "-c", f"mkdir -p {c.dir}/data && sqlite3 {c.dir}/data/gitea.db 'CREATE TABLE theirs (x INTEGER)' && chown -R 1000:1000 {c.dir}")
else: c.pg(c.db, "CREATE TABLE theirs (x INTEGER)")
c.start(wait=False); is_("a database of something else is left alone", "theirs", (c.pg(c.db, "SELECT tablename FROM pg_tables WHERE schemaname = 'public'").stdout if PG else c.sql(".tables")).strip()); is_("and stops the start", "false", run("podman", "inspect", "-f", "{{.State.Running}}", c.name).stdout.strip()); c.stop()
d = Server("manual", f"localhost/{IMAGE}:latest", 3038, **LOCK, FORGEJO__database__AUTO_MIGRATION="false"); d.settings.update(DB, **({"FORGEJO__database__NAME": d.db} if PG else {})); d.start(wait=False); is_("AUTO_MIGRATION = false: not made", "false", run("podman", "inspect", "-f", "{{.State.Running}}", d.name).stdout.strip()); d.stop()
if V:
    for w in words: print("words:", *w, sep="\n    ")
print(f"{found[0]} tried, {found[1]} failed"); sys.exit(1 if found[1] else 0)
