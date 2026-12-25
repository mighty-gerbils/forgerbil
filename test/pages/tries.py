"""tries.py: what the newer tests of refusals share: the port started anew (3018), asked by pages, API and git; its database and folders looked at."""
import atexit, base64, concurrent.futures, importlib.util, json, os, re, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
s = importlib.util.spec_from_file_location("writes", HERE + "/test/pages/writes.py"); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
B = w.OURS; TOKENS = json.load(open(f"{w.SCRATCH}/tokens.json")); ROOT = f"{w.SCRATCH}/{w.FOLDER[B]}"; openers = {}; found = [0, 0]
mode = next((a for a in sys.argv[1:] if a in ("modules", "image")), "modules"); b64 = lambda s: base64.b64encode(s if isinstance(s, bytes) else s.encode()).decode()
work = tempfile.TemporaryDirectory(dir=w.SCRATCH, prefix="tries-"); other_site = {"Origin": "https://evil.test"}
def is_(name, want, got):
    found[0] += 1
    if want != got: found[1] += 1; print(f"FAILED {name}: {str(got)[:400]}, not {str(want)[:300]}", flush=True)
def done(): print(f"{found[0]} tried, {found[1]} failed"); sys.exit(1 if found[1] else 0)
def db(sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{ROOT}/data/forgejo.db", sql], capture_output=True, text=True, errors="backslashreplace", check=True).stdout.strip()
def sh(script, where="git/repositories"): return subprocess.run(["podman", "unshare", "sh", "-c", f"cd {ROOT}/{where} && {script}"], capture_output=True, text=True).stdout
def start(ini=""):
    openers.clear(); openers[None] = urllib.request.build_opener(w.Stay())
    with tempfile.NamedTemporaryFile("w", dir=w.SCRATCH) as f:
        f.write("\n" + ini); f.flush(); subprocess.run(["tools/serve.sh", mode], cwd=HERE, env={**os.environ, **({"FORGERBIL_INI": f.name} if ini else {})}, check=True, capture_output=True)
    for _ in range(150):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); return
        except OSError: time.sleep(.2)
    raise SystemExit("FAILED: the port doesn't start")
def page(who, path, form=None, **h):        # => status, text, where it leads
    o = openers.get(who) or openers.setdefault(who, w.signed(B, who)); data = form if form is None or isinstance(form, bytes) else urllib.parse.urlencode(form).encode()
    try: r = o.open(urllib.request.Request(B + path, data, {**({} if form is None else {"Origin": B}), **{k.replace("_", "-"): v for k, v in h.items()}}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode("utf8", "replace"), r.headers.get("Location")
def api(who, method, path, fields=None, status=True):   # who: a name in tokens.json, a token, "name:password" or None
    auth = {"Authorization": ("Basic " + b64(who)) if ":" in who else "token " + TOKENS.get(who, who)} if who else {}
    try: r = urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/{path}", fields if isinstance(fields, bytes) or fields is None else json.dumps(fields).encode(), {"Content-Type": "application/json", **auth}, method=method), timeout=30)
    except urllib.error.HTTPError as e: r = e
    t = r.read().decode("utf8", "replace"); return r.status if status else (r.status, t)
def many(n, f):
    with concurrent.futures.ThreadPoolExecutor(n) as pool: return sorted(pool.map(f, range(n)))
def git(*a, env={}): r = subprocess.run(["git", "-c", "user.name=x", "-c", "user.email=x@example.test", *a], cwd=work.name, capture_output=True, text=True, env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0", **env)); return r.returncode == 0
url = lambda repo, user="robin", secret=None: f"http://{user + ':' + (secret or w.PASS) + '@' if user else ''}{B[7:]}/{repo}.git"
# not when somebody last came or a token was last used
COLUMNS = {"access_token": "id, uid, name, scope", "user": "id, name, full_name, email, passwd, type, is_admin, is_active, is_restricted, prohibit_login, must_change_password, visibility, num_followers, num_following, num_repos, num_members, num_teams"}
class State:                                 # tables and a listing of the repositories' folder, to be as they were
    def __init__(self, tables, listing="find . -maxdepth 2 | sort; cat */*.git/HEAD; for r in */*.git; do git -C $r for-each-ref; done"): self.tables, self.listing = tables.split(), listing; self.now()
    def look(self): return "\n".join(t + ": " + db(f"SELECT {COLUMNS.get(t, '*')} FROM {t} ORDER BY 1, 2") for t in self.tables) + "\n" + sh(self.listing)
    def now(self): self.was = self.look()
    def unchanged(self, what): is_("nothing changed: " + what, [], sorted(set(self.look().split("\n")) ^ set(self.was.split("\n")))[:3])
