#!/usr/bin/env python3
"""outside.py [modules | image]: the servers that signing up asks: mail by SMTP (TLS or not, signing in there), captchas, known passwords. Fakes of
them run inside the port's own network, so nothing leaves this machine. Alone: it starts the port (3018) anew for each case. About a minute."""
import base64, hashlib, hmac, http.server, json, os, re, socketserver, ssl, subprocess, sys, tempfile, threading, time, urllib.error, urllib.parse, urllib.request
SCRATCH = os.path.expanduser("~/.cache/forgerbil-scratch"); HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE)); USER, WORD = "sender", "a-Secret 5"
known = lambda p: hashlib.sha1(p.encode()).hexdigest().upper()
class Smtp(socketserver.StreamRequestHandler):   # says what it saw, a line of JSON each
    timeout = 20
    def say(self, s): self.wfile.write(s.encode() + b"\r\n"); self.wfile.flush()
    def line(self): return self.rfile.readline().decode("utf8", "replace").rstrip("\r\n")
    def handle(self):
        way, ways, offers = self.server.way; note = lambda **k: self.server.note(server=self.server.name, tls=isinstance(self.connection, ssl.SSLSocket), **k)
        def wrap(): self.connection = self.server.context.wrap_socket(self.connection, server_side=True); self.rfile = self.connection.makefile("rb"); self.wfile = self.connection.makefile("wb")
        try:
            note(event="connected")
            if way == "smtps": wrap()
            self.say("220 fake")
            while True:
                l = self.line()
                if not l: break
                c = l.split()[0].upper()
                if c in ("EHLO", "HELO"):
                    x = ["fake"] + (["STARTTLS"] if offers and not isinstance(self.connection, ssl.SSLSocket) else []) + (["AUTH " + ways] if ways else []); note(event="hello", name=l.split()[1]); [self.say("250" + ("-" if i < len(x) - 1 else " ") + y) for i, y in enumerate(x)]
                elif c == "STARTTLS": self.say("220 go"); wrap()
                elif c == "AUTH":
                    how = l.split()[1].upper(); b = lambda s: base64.b64decode(s).decode("utf8", "replace")
                    if how == "PLAIN": ok = b(l.split()[2]) == f"\0{USER}\0{WORD}"
                    elif how == "LOGIN": self.say("334 VXNlcm5hbWU6"); u = b(self.line()); self.say("334 UGFzc3dvcmQ6"); ok = (u, b(self.line())) == (USER, WORD)
                    else: self.say("334 " + base64.b64encode(b"<1.2@fake>").decode()); ok = b(self.line()) == USER + " " + hmac.new(WORD.encode(), b"<1.2@fake>", "md5").hexdigest()
                    note(event="auth", how=how, right=ok); self.say("235 ok" if ok else "535 no")
                elif c == "DATA":
                    self.say("354 go"); t = b""
                    while (x := self.rfile.readline()) not in (b".\r\n", b""): t += x
                    note(event="mail", bare=b"\n" in t.replace(b"\r\n", b""), text=t.decode("utf8", "replace")); self.say("250 queued")
                elif c == "QUIT": self.say("221 bye"); break
                else: note(event="said", line=l); self.say("250 ok")
        except (OSError, ssl.SSLError) as e: note(event="broken", why=type(e).__name__)
class Web(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, body, kind="application/json", status=200): b = body.encode(); self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        self.server.note(event="get", path=self.path)
        l = [known("known-Pass-1")[5:] + ":12", known("padding-Pass-1")[5:] + ":0", "0" * 35 + ":3"]; self.answer("\r\n".join(l), "text/plain", 500 if self.path.endswith(known("broken-Pass-1")[:5]) else 200)
    def do_POST(self):
        t = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode(); self.server.note(event="post", path=self.path, body=t)
        q = json.loads(t) if self.path.startswith("/m/") else {k: v[0] for k, v in urllib.parse.parse_qs(t).items()}
        token = q.get("response") or q.get("token"); self.answer({"right": '{"success": true, "valid": true}', "text": '{"success": "true", "valid": "true"}', "odd": "[1]", "junk": "<p>"}.get(token, '{"success": false, "valid": false}'), status=500 if token == "right500" else 200)
def fake(log, pem):                          # in the port's network
    lock = threading.Lock(); f = open(log, "a"); threading.Thread(target=lambda: (sys.stdin.read(), os._exit(0)), daemon=True).start()   # ends with the test
    def note(**k):
        with lock: f.write(json.dumps(k) + "\n"); f.flush()
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(pem)
    class S(socketserver.ThreadingTCPServer): allow_reuse_address = True; daemon_threads = True
    for name, host, port, *way in [("smtps", "127.0.0.1", 18465, "smtps", "LOGIN PLAIN", False), ("starttls", "127.0.0.2", 18587, "smtp", "CRAM-MD5 LOGIN", True), ("open", "127.0.0.2", 18588, "smtp", "PLAIN LOGIN", False), ("near", "127.0.0.1", 18025, "smtp", "LOGIN", False), ("no-auth", "127.0.0.1", 18026, "smtp", "", False)]:
        s = S((host, port), Smtp); s.name, s.way, s.note, s.context = name, way, note, c; threading.Thread(target=s.serve_forever, daemon=True).start()
    h = http.server.ThreadingHTTPServer(("127.0.0.1", 18080), Web); h.note = note; note(event="ready"); h.serve_forever()
if sys.argv[1:2] == ["fake"]: fake(*sys.argv[2:])
bad = count = 0; mode = (sys.argv[1:] or ["modules"])[0]; B = "http://localhost:3018"; os.environ["FORGERBIL_PWNED"] = "http://127.0.0.1:18080/range/"
def is_(name, want, got):
    global bad, count; count += 1
    if want != got: bad += 1; print(f"FAILED {name}: {str(got)[:400]}, not {want}")
work = tempfile.TemporaryDirectory(dir=SCRATCH, prefix="outside-"); pem, log = work.name + "/pem", work.name + "/log"
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-batch", "-days", "2", "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1,IP:127.0.0.2,DNS:localhost", "-keyout", work.name + "/key", "-out", work.name + "/crt"], check=True, capture_output=True)
open(pem, "w").write(open(work.name + "/key").read() + open(work.name + "/crt").read())
class With:                                  # the port with these settings, and the fakes beside it
    def __init__(s, ini): s.ini = ini
    def __enter__(s):
        open(work.name + "/ini", "w").write("\n" + s.ini); open(log, "w").close(); subprocess.run(["tools/serve.sh", mode], cwd=ROOT, env={**os.environ, "FORGERBIL_INI": work.name + "/ini"}, check=True, capture_output=True)
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", "forgerbil-dev"], capture_output=True, text=True, check=True).stdout.strip()
        s.p = subprocess.Popen([*(["podman", "unshare", "nsenter", "-t", pid, "-n"] if mode == "image" else []), sys.executable, "-I", os.path.abspath(__file__), "fake", log, pem], stdin=subprocess.PIPE)
        for _ in range(100):
            try: urllib.request.urlopen(B + "/api/healthz", timeout=2); ok = any(x["event"] == "ready" for x in seen()); 
            except OSError: ok = False
            if ok: return s
            time.sleep(.2)
        raise SystemExit("FAILED: the port or the fakes don't start")
    def __exit__(s, *a): s.p.stdin.close(); s.p.wait()
def seen(event=None): return [x for x in map(json.loads, open(log)) if event in (None, x["event"])]
def said(): return (lambda r: r.stdout + r.stderr)(subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True))
def until(what, seconds=12):
    for _ in range(seconds * 10):
        if what(): return True
        time.sleep(.1)
    return False
def ask(path, form=None):
    try: r = urllib.request.urlopen(urllib.request.Request(B + path, None if form is None else urllib.parse.urlencode(form).encode(), {"Origin": B}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read()
def join(name, password="ann-Pass-1", **more): return ask("/user/sign_up", {"user_name": name, "email": name + "@example.test", "password": password, "retype": password, **more})[1].decode()
def exists(name): return ask("/api/v1/users/" + name)[0] == 200
mailer = lambda protocol, host, port, *more: "\n".join(["[mailer]", "ENABLED = true", "PROTOCOL = " + protocol, "SMTP_ADDR = " + host, f"SMTP_PORT = {port}", "FROM = forge@example.test", "USER = " + USER, f"PASSWD = `{WORD}`", *more, "[service]", "REGISTER_EMAIL_CONFIRM = true", ""])
TRUST = "FORCE_TRUST_SERVER_CERT = true"
def sent(name, ini, how, tls):
    with With(ini):
        join("Ann"); is_(name + ": it arrives", True, until(lambda: seen("mail"))); m = (seen("mail") or [{"text": "", "tls": None, "bare": None}])[0]
        is_(name + ": signed in", [(how, True, tls)] if how else [], [(x["how"], x["right"], x["tls"]) for x in seen("auth")]); is_(name + ": by TLS", tls, m["tls"]); is_(name + ": every line ends right", False, m["bare"])
        is_(name + ": whole", True, "Subject: Please activate your account\r\n" in m["text"] and m["text"].endswith("--\r\n") and "To: \"Ann\" <Ann@example.test>" in m["text"]); is_(name + ": to whom", ["MAIL FROM:<forge@example.test>", "RCPT TO:<Ann@example.test>"], [x["line"] for x in seen("said")])
        is_(name + ": the log keeps quiet", False, WORD in said() or "activate?code" in said())
def not_sent(name, ini):
    with With(ini):
        join("Ann"); is_(name + ": said in the log", True, until(lambda: "a mail wasn't sent" in said())); is_(name + ": nothing arrives", [], seen("auth") + seen("mail") + seen("said")); is_(name + ": the log keeps quiet", False, WORD in said() or base64.b64encode(WORD.encode()).decode() in said())
sent("smtps", mailer("smtps", "127.0.0.1", 18465, TRUST), "PLAIN", True)
not_sent("smtps, a certificate nobody vouches for", mailer("smtps", "127.0.0.1", 18465))
sent("starttls", mailer("smtp+starttls", "127.0.0.2", 18587, TRUST), "CRAM-MD5", True)
not_sent("starttls, a certificate nobody vouches for", mailer("smtp+starttls", "127.0.0.2", 18587))
not_sent("starttls that isn't offered", mailer("smtp+starttls", "127.0.0.2", 18588, TRUST))
not_sent("a password in the open", mailer("smtp", "127.0.0.2", 18588))
sent("in the open to this machine", mailer("smtp", "127.0.0.1", 18025), "LOGIN", False)
not_sent("no way to sign in", mailer("smtp", "127.0.0.1", 18026))
sent("without an account there", mailer("smtp", "127.0.0.1", 18026).replace("USER = " + USER, "USER ="), None, False)
# captchas
with With("[service]\nENABLE_CAPTCHA = true\nREQUIRE_CAPTCHA_FOR_LOGIN = true\n[security]\nPASSWORD_CHECK_PWN = true\n"):
    t = ask("/user/sign_up")[1].decode(); i = re.search(r'name="img-captcha-id"[^>]*value="(\w+)"|value="(\w+)"[^>]*name="img-captcha-id"', t); i = i and (i[1] or i[2]); is_("a picture to read", True, bool(i) and len(i) == 20)
    a, b = ask(f"/captcha/{i}.png"), ask(f"/captcha/{i}.png"); is_("a PNG, the same each time", (200, b"\x89PNG", True), (a[0], a[1][:4], a[1] == b[1])); is_("others on demand", False, ask(f"/captcha/{i}.png?reload=1")[1] == a[1]); open(SCRATCH + "/captcha.png", "wb").write(a[1])
    is_("no such picture", [404] * 3, [ask(p)[0] for p in ("/captcha/nothing.png", "/captcha/" + i, "/captcha/")])
    for n, more in {"none": {}, "wrong": {"img-captcha-id": i, "img-captcha-response": "12"}, "no such": {"img-captcha-id": "x" * 20, "img-captcha-response": "123456"}, "letters": {"img-captcha-id": i, "img-captcha-response": "a"}}.items():
        is_("captcha, " + n, (True, False), ("CAPTCHA code is incorrect" in join("Ann", **more), exists("Ann")))
    is_("a wrong answer uses it up", 404, ask(f"/captcha/{i}.png")[0]); is_("to sign in too", True, "CAPTCHA code is incorrect" in ask("/user/login", {"user_name": "drew", "password": "reference-Pass1"})[1].decode())
for kind, field, more, path in [("recaptcha", "g-recaptcha-response", "RECAPTCHA_URL = http://127.0.0.1:18080/r/\nRECAPTCHA_SECRET = s&x\nRECAPTCHA_SITEKEY = k\n", "/r/api/siteverify"), ("mcaptcha", "m-captcha-response", "MCAPTCHA_URL = http://127.0.0.1:18080/m\nMCAPTCHA_SECRET = s&x\nMCAPTCHA_SITEKEY = k\n", "/m/api/v1/pow/siteverify")]:
    with With("[service]\nENABLE_CAPTCHA = true\nCAPTCHA_TYPE = " + kind + "\n" + more + "[security]\nPASSWORD_CHECK_PWN = true\n"):
        for token in ("", "wrong", "text", "odd", "junk", "right500", "right&response=x"): is_(f"{kind}, {token!r}", (True, False), ("CAPTCHA code is incorrect" in join("Ann", **{field: token}), exists("Ann")))
        is_(kind + ": where it asks", {path}, {x["path"] for x in seen("post")}); is_(kind + ": with what", True, (json.loads(seen("post")[0]["body"]) == {"token": "wrong", "key": "k", "secret": "s&x"}) if kind == "mcaptcha" else seen("post")[0]["body"] == "secret=s%26x&response=wrong")
        # passwords somebody knows already
        is_("a known password", (True, False), ("haveibeenpwned.com" in join("Ann", "known-Pass-1", **{field: "right"}), exists("Ann"))); is_("only five letters are told", ["/range/" + known("known-Pass-1")[:5]], [x["path"] for x in seen("get")])
        is_("whether it is known can't be asked", (True, False), ("Could not complete request" in join("Bob", "broken-Pass-1", **{field: "right"}), exists("Bob")))
        join("Ann", "padding-Pass-1", **{field: "right"}); is_(kind + ", right; a password nobody knows", True, exists("Ann"))
print(f"{count} checks, {bad} failed"); sys.exit(bad > 0)
