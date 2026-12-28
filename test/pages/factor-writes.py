#!/usr/bin/env python3
"""factor-writes.py [-v]: writes.py for second factors: one-time codes, scratch codes and security keys, enrolling, signing in with them, a password
reset by mail, the API, every mail. Half way the two databases change what they know of second factors, so each server signs people in with what the
other wrote. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/mail/confirm.ini. Some minutes: a code counts once, here by the API too."""
import base64, importlib.util, json, os, re, subprocess, sys, tempfile, threading, urllib.error, urllib.parse, urllib.request
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
q = load("signup-writes"); auth = load("authenticator"); m, w = q.m, q.w; D, R, K = m.D, m.R, "kim"; S = "/user/settings/security"; T = S + "/two_factor"; X = S + "/webauthn"; page = q.page; PG = os.environ.get("FORGERBIL_PG")
SITE = "http://localhost:3017".replace("3017", "30" + "17")   # ROOT_URL of both copies; lanes.sh changes the ports it finds written
words = m.words; m.words = lambda body: words(body).replace("form.Passcode", "Passcode")   # Forgejo has no word for it
label = w.LABEL; w.LABEL = lambda folder, text: re.sub(r"\b[A-Z2-7]{64}\b", "SECRET", re.sub(r"\b18[0-9a-f]{14}\b", "NANOSECONDS", re.sub(r"(?<=\()[A-Z2-9]{10}(?=\))|(?<=now )[A-Z2-9]{10}(?=\.)", "SCRATCH", label(folder, text))))
phones, scratch, keys = {}, {}, {}
def step(f):                                 # a function of the address and more => what makes steps of it
    def make(*a, **k):
        def go(base): return f(base, *a, **k)
        go.__doc__ = f"{f.__name__} {str(a)[:120]}"; return go
    return make
def answer(r): return m.tell(r, r.read())
def ask(base, who, path, data=None, type="application/x-www-form-urlencoded"):
    if data is not None and not isinstance(data, bytes): data = (json.dumps(data) if type.endswith("json") else urllib.parse.urlencode(data)).encode()
    try: return m.who_asks(base, who).open(urllib.request.Request(base + path, data, {"Origin": base, "Content-Type": type} if data is not None else {}), timeout=60)
    except urllib.error.HTTPError as e: return e
def note(r): return " ".join(urllib.parse.unquote_plus(urllib.parse.unquote_plus(c)) for c in r.headers.get_all("Set-Cookie") or [] if c.startswith("flash="))
def keep_scratch(base, who, r):              # shown once, in the note
    x = re.search(r"\b[A-Z2-9]{10}\b", note(r)); scratch[base, who] = x[0] if x else scratch.get((base, who), "none")
@step
def enroll_page(base, who, again=False):     # the secret in it, and the same in its picture
    r = ask(base, who, T + ("/reenroll" if again else "/enroll")); t = r.read().decode(); secret = re.search(r"\b[A-Z2-7]{64}\b", t); png = re.search(r'src="data:image/png;base64,([^"]+)"', t)
    if not (secret and png): return m.tell(r, t.encode())
    phones[base, who] = auth.Phone(secret[0]); b = base64.b64decode(png[1].replace("&#43;", "+"))
    with tempfile.NamedTemporaryFile(suffix=".png") as f: f.write(b); f.flush(); said = subprocess.run(["zbarimg", "-q", "--raw", f.name], capture_output=True, text=True).stdout.strip()
    s = m.tell(r, t.encode()); return (*s[:3], s[3] + f"\n{int.from_bytes(b[16:20])}x{int.from_bytes(b[20:24])} {said}")
@step
def enroll(base, who, code=None, again=False):
    r = ask(base, who, T + ("/reenroll" if again else "/enroll"), {"passcode": phones[base, who].first() if code is None else code}); keep_scratch(base, who, r); return answer(r)
@step
def new_scratch(base, who): r = ask(base, who, T + "/regenerate_scratch", b"--x--\r\n", "multipart/form-data; boundary=x"); keep_scratch(base, who, r); return answer(r)
def give(path, field, value): return step(lambda base, who, of=None, more=(), **k: answer(ask(base, who, path, {field: value(base, of or who), **dict(more)})))
used = {}
def fresh(base, who): used[base, who] = phones[base, who].code(); return used[base, who]
code = give("/user/two_factor", "passcode", fresh); old_code = give("/user/two_factor", "passcode", lambda base, who: used[base, who]); no_code = give("/user/two_factor", "passcode", lambda *_: "000000"); empty_code = give("/user/two_factor", "passcode", lambda *_: "")
use_scratch = give("/user/two_factor/scratch", "token", lambda base, who: scratch[base, who]); no_scratch = give("/user/two_factor/scratch", "token", lambda *_: "AAAAAAAAAA")
@step
def reset(base, who, of, password, field, value, **more): return answer(ask(base, who, "/user/recover_account", {"code": m.kept[base, "reset-" + of], "password": password, field: value(base, of), **more}))
MEANT = {"attestation": "none"}              # Forgejo asks for "direct" and then trusts everybody
def options(base, r):
    t = r.read()
    if r.status != 200: return r, t, None
    return r, t, json.loads(t)
def plain(o):                                # without what is random
    o = json.loads(json.dumps(o)); p = o["publicKey"]; p["challenge"] = len(auth.unb64(p["challenge"])); p.pop("attestation", None)
    if "pubKeyCredParams" in p: p["pubKeyCredParams"].sort(key=str)
    for i, c in enumerate(p.get("allowCredentials", [])): c["id"] = next((n for (b, n), k in keys.items() if auth.b64(k.id) == c["id"]), "?")
    return json.dumps(o, sort_keys=True)
@step
def key(base, who, name, kind="p256", again=False, meant=None, **k):       # a new security key: asked for, and its answer
    r, t, o = options(base, ask(base, who, X + "/request_register", {"name": name}))
    if not o: return r.status, None, None, ""
    made = keys[base, name] = auth.Key(kind, **k); r = ask(base, who, X + "/register", made.register(o, SITE), "application/json"); return r.status, None, None, plain(o)
def question(base, who): r, t, o = options(base, ask(base, who, "/user/webauthn/assertion")); return r, o
@step
def with_key(base, who, name, meant=None, back=0, **wrong):
    r, o = question(base, who)
    if not o: return r.status, None, None, ""
    k = keys[base, name]; k.count = max(0, k.count - back); r = ask(base, who, "/user/webauthn/assertion", k.answer(o, SITE, **wrong), "application/json"); t = r.read().decode(); return r.status, None, None, plain(o) + (t.strip() if r.status == 200 else "")
@step
def drop_key(base, who, name): return answer(ask(base, who, X + "/delete", {"id": m.ask(base, f"SELECT id FROM webauthn_credential WHERE name = '{name}'") or "999"}))
@step
def api(base, who, otp=None, header="X-Forgejo-OTP", path="/api/v1/user", password=w.PASS):
    h = {"Authorization": "Basic " + base64.b64encode(f"{who}:{password}".encode()).decode()}
    if otp: h[header] = otp(base, who)
    try: r = urllib.request.build_opener(w.Stay()).open(urllib.request.Request(base + path, headers=h), timeout=60)
    except urllib.error.HTTPError as e: r = e
    return r.status, None, None, ""
now = lambda base, who: auth.code(phones[base, who].secret, int(auth.time.time()) // 30); wrong = lambda *_: "000000"
both = threading.Barrier(2); hexed = lambda c: f"encode({c}, 'hex')" if PG else f"hex({c})"; bytes_ = lambda h: f"'\\x{h}'" if PG else f"X'{h}'"
def db(base, sql): return subprocess.run(["podman", "unshare", "sqlite3", "-json", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", sql], capture_output=True, text=True, check=True).stdout
BLOBS = {"two_factor": ["secret"], "webauthn_credential": ["credential_id", "public_key", "aaguid"]}; PLAIN = {"two_factor": ["id", "uid", "scratch_salt", "scratch_hash", "last_used_passcode", "created_unix", "updated_unix"], "webauthn_credential": ["id", "name", "lower_name", "user_id", "attestation_type", "sign_count", "clone_warning", "backup_eligible", "backup_state", "legacy", "created_unix", "updated_unix"]}
def factor_rows(base, t): return json.loads(db(base, f"SELECT {', '.join(PLAIN[t])}, {', '.join(f'{hexed(c)} AS {c}' for c in BLOBS[t])} FROM {t} ORDER BY id") or "[]")
def change(base):                            # both wait here; one of them changes the rows, and what we know goes along
    both.wait(120)
    if base == w.REF:
        l = {(b, t): factor_rows(b, t) for b in (w.REF, w.OURS) for t in BLOBS}
        for b, other in ((w.REF, w.OURS), (w.OURS, w.REF)):
            for t in BLOBS: db(b, f"DELETE FROM {t};" + "".join(f"INSERT INTO {t} ({', '.join(r)}) VALUES ({', '.join('NULL' if v is None else bytes_(v) if c in BLOBS[t] else str(v) if isinstance(v, int) and c not in ('clone_warning', 'backup_eligible', 'backup_state', 'legacy') else ('FALSE', 'TRUE')[v] if isinstance(v, int) else repr(v) for c, v in r.items())});" for r in l[other, t]))
        for k in (phones, scratch, keys, used): old = dict(k); k.clear(); k.update({({w.REF: w.OURS, w.OURS: w.REF}[b], n): v for (b, n), v in old.items()})
    both.wait(120); return (0, None, None, "")
def mails(base):                             # Forgejo tells kim, who changes telephones, that the codes were switched off, though they weren't
    if base == w.REF: subprocess.run(["podman", "unshare", "sh", "-c", 'for f in "$1"/*; do if head -1 "$f" | grep -q kim@ && grep -q "^Subject: TOTP has been disabled" "$f"; then rm "$f"; fi; done', "sh", f"{w.SCRATCH}/{w.FOLDER[base]}/mails"], check=True)
    return q.mails(base)
mails.__doc__ = "every mail"
login = lambda who, name, password=w.PASS: m.sent(who, "/user/login", {"user_name": name, "password": password}); bye = lambda who: m.sent(who, "/user/logout", {})
STEPS = [
  # nothing yet
  page(D, S), page("a", S), m.get("a", "/user/logout"), page(D, "/user/two_factor"), m.sent(D, T + "/disable", {}), m.sent(D, T + "/regenerate_scratch", {}), page(D, T + "/reenroll"), m.sent(D, T + "/enroll", {"passcode": "123456"}),
  # one-time codes
  enroll_page(D), enroll(D, "000000"), enroll_page(D), enroll(D, ""), enroll(D, "x"), enroll(D), page(D, S), enroll_page(D), page(D, S), enroll(D, "000000"), page(D, S), enroll_page(R), enroll(R), enroll_page(K), enroll(K), page(K, S), new_scratch(R), page(R, S),
  # signing in with them
  login("a", D), page("a", "/user/two_factor"), page("a", "/user/two_factor/scratch"), page("a", S), page("a", "/drew/secret"), page("a", "/user/login"), no_code("a"), empty_code("a"), page("a", "/user/settings"), code("a", D), page("a", S), page("a", "/user/two_factor"),
  login("b", D), old_code("b", D), no_scratch("b"), use_scratch("b", D), page("b", S), login("c", D), use_scratch("c", D), code("c", D), m.sent("d", "/user/login?redirect_to=x", {"user_name": "drew", "password": "wrong"}),
  api(D), api(D, fresh), api(D, fresh, "X-Gitea-OTP"), api(D, wrong), api(D, now, path="/drew/secret.git/info/refs?service=git-upload-pack"), api(D, path="/drew/secret.git/info/refs?service=git-upload-pack"),
  # security keys
  key(D, "One <b>"), key(D, "one <B>"), key(D, "Two", "ed25519", counts=False), key(D, "Three", "rsa", flags=0x0d), key(R, "Robins <i>", flags=0x1d), key(K, ""), page(D, S), page(R, S),
  bye("e"), login("e", R), page("e", "/user/webauthn"), page("e", S), with_key("e", "Robins <i>"), page("e", "/user/webauthn"), page("e", S), api(R, fresh), api(R), api(R, now, path="/drew/secret.git/info/refs?service=git-upload-pack"), login("f", R), code("f", R), bye("f"),
  change,
  # each with the other's rows
  login("f", D), with_key("f", "Two"), page("f", S), bye("f"), login("f", D), with_key("f", "Three"), bye("f"), login("f", D), with_key("f", "One <b>"), bye("f"), login("f", R), with_key("f", "Robins <i>"), bye("f"), login("f", K), code("f", K), bye("f"), login("f", R), use_scratch("f", R), new_scratch("f"), page("f", S), bye("f"),
  # answers that aren't right
  login("f", D), with_key("f", "One <b>", back=5), with_key("f", "One <b>", site="example.test"), with_key("f", "One <b>", kind="webauthn.create"), with_key("f", "One <b>", client={"origin": "http://localhost"}), with_key("f", "One <b>", client={"challenge": "AAAA"}), with_key("f", "One <b>", spoil=lambda s: s[:-1] + bytes([s[-1] ^ 1])), with_key("f", "One <b>", handle=b"\4" + bytes(7)),
  with_key("f", "One <b>", flags=8), with_key("f", "One <b>", handle=b"\2" + bytes(7)), page("f", S),
  # less of them
  drop_key(R, "Two"), drop_key(D, "Two"), drop_key(D, "nothing"), drop_key(D, "Three"), drop_key(D, "One <b>"), page(D, S), m.sent(D, T + "/disable", {}), m.sent(D, T + "/disable", {}), page(D, S), bye("b"), login("b", D), page("b", S),
  # another telephone
  enroll_page(K, again=True), enroll(K, again=True), page(K, S), bye("c"), login("c", K), code("c", K), page("c", S),
  # a forgotten password
  m.sent("a", "/user/logout", {}), m.sent("a", "/user/forgot_password", {"email": "robin@example.test"}), q.take("reset-robin", "recover_account", "robin@example.test"), page("a", "/user/recover_account?code={reset-robin}"), page("a", "/user/recover_account?code={reset-robin}&scratch_code=true"),
  reset("a", R, "robin-New-1", "passcode", wrong), m.sent("a", "/user/forgot_password", {"email": "kim@example.test"}), q.take("reset-kim", "recover_account", "kim@example.test"), reset("a", K, "kim-New-Pass1", "token", lambda base, who: scratch[base, who], scratch_code="true"), page("a", S), bye("d"), login("d", K, "kim-New-Pass1"), use_scratch("d", K), code("d", K),
  mails,
]
filled = m.filled; m.filled = lambda base, s: re.sub(r"\{(reset-\w+)\}", lambda x: urllib.parse.quote(str(m.kept.get((base, x[1]))), safe=""), filled(base, s)) if isinstance(s, str) else s
was = w.rows
def kept(folder, table):
    if table not in BLOBS: return was(folder, table)
    l = []
    for r in factor_rows({v: k for k, v in w.FOLDER.items()}[folder], table):
        r["last_used_passcode"] = ""         # the port keeps those that enrolled or came by the API too
        for k in ("secret", "scratch_salt", "scratch_hash", "credential_id", "public_key", "last_used_passcode"):
            if r.get(k): r[k] = f"{len(r[k])} characters" if k != "scratch_salt" else "some"
        if re.fullmatch("[0-9a-f]{10,}", r.get("name", "")): r["name"] = r["lower_name"] = "a time"
        l.append(json.dumps({k: "a time" if k.endswith("_unix") else v for k, v in r.items()}, sort_keys=True))
    return l
w.rows = kept
if __name__ == "__main__": sys.exit(w.main(STEPS, "two_factor webauthn_credential user".split(), []))
