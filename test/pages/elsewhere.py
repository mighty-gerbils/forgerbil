#!/usr/bin/env python3
"""elsewhere.py: other servers that know people, for tests, inside a container's network: a directory (LDAP) at 127.0.0.1:18389, and at 127.0.0.1:18091 a
service for signing in (OpenID Connect, and GitHub's and Gitea's way). It ends when its standard input does. Who comes with the code "<who>:<challenge>" is <who>."""
import base64, hashlib, http.server, json, os, socketserver, sys, threading, time, urllib.parse, zlib

# ---- The directory: BER by hand, as little of it as a search needs
KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGa5n0lm1xD1FVXWQ7N5sQ0tKkUvWc0o2rjdJ8bqP1Qw"
BASE = "dc=example,dc=test"
def person(uid, first, last, **more): return f"uid={uid},ou=people,{BASE}", {"objectClass": ["person"], "uid": [uid], "givenName": [first], "sn": [last], "mail": [uid + "@directory.test"], **{k: v if isinstance(v, list) else [v] for k, v in more.items()}}
ENTRIES = dict([
  (f"cn=asker,{BASE}", {"cn": ["asker"], "objectClass": ["role"]}),
  person("alice", "Alice", "Ångström", sshPublicKey=KEY + " alice@home"), person("boss", "The", "Boss", role="admin"), person("little", "Little", "One", role="few"), person("nomail", "No", "Mail", mail=[]), person("twice", "A", "B"),
  (f"cn=twice,ou=people,{BASE}", {"objectClass": ["person"], "uid": ["twice"], "mail": ["twice2@directory.test"]}), person("robin", "Robin", "Elsewhere", mail="robin@directory.test"),
  (f"cn=smiths,ou=groups,{BASE}", {"objectClass": ["group"], "cn": ["smiths"], "member": [f"uid=alice,ou=people,{BASE}", f"uid=boss,ou=people,{BASE}"]}), (f"cn=idle,ou=groups,{BASE}", {"objectClass": ["group"], "cn": ["idle"], "member": [f"uid=little,ou=people,{BASE}"]})])
PASSWORDS = {dn: "directory-Pass1" for dn in ENTRIES}
def ber(tag, *parts):
    b = b"".join(p if isinstance(p, bytes) else p.encode() for p in parts); n = len(b)
    return bytes([tag]) + (bytes([n]) if n < 128 else (lambda l: bytes([128 + len(l)]) + l)(n.to_bytes((n.bit_length() + 7) // 8, "big"))) + b
def tlv(b, i=0):                             # => tag, content, where the next begins
    tag, n, i = b[i], b[i + 1], i + 2
    if n > 127: k = n - 128; n = int.from_bytes(b[i:i + k], "big"); i += k
    return tag, b[i:i + n], i + n
def parts(b):
    i = 0; l = []
    while i < len(b): t, c, i = tlv(b, i); l.append((t, c))
    return l
def fits(tag, c, e):
    low = {k.lower(): [x.lower() for x in v] for k, v in e.items()}
    if tag == 0xA0: return all(fits(t, x, e) for t, x in parts(c))
    if tag == 0xA1: return any(fits(t, x, e) for t, x in parts(c))
    if tag == 0xA2: return not fits(*parts(c)[0], e)
    if tag == 0x87: return c.decode().lower() in low
    if tag == 0xA3: a, v = (x.decode().lower() for _, x in parts(c)); return v in low.get(a, [])
    if tag == 0xA4:
        (_, a), (_, l) = parts(c); pieces = [(t, x.decode().lower()) for t, x in parts(l)]
        def ok(v):
            for t, x in pieces:
                if t == 0x80 and not v.startswith(x): return False
                if t == 0x82 and not v.endswith(x): return False
                if t == 0x81:
                    if x not in v: return False
                    v = v[v.index(x) + len(x):]
            return True
        return any(ok(v) for v in low.get(a.decode().lower(), []))
    return False
class Directory(socketserver.BaseRequestHandler):
    def handle(self):
        s = self.request; b = b""; who = ""
        while True:
            while True:
                try: _, m, n = tlv(b); whole = n <= len(b)
                except IndexError: whole = False
                if whole: break
                more = s.recv(65536)
                if not more: return
                b += more
            b = b[n:]; (_, id), (op, c), *_ = parts(m); say = lambda *l: s.sendall(ber(0x30, ber(2, id), *l)); done = lambda tag, code, text="": say(ber(tag, ber(10, bytes([code])), ber(4, ""), ber(4, text)))
            if op == 0x42: return
            if op == 0x60:
                (_, _), (_, dn), (_, password) = parts(c); dn, password = dn.decode(), password.decode(); known = {k.lower(): v for k, v in PASSWORDS.items()}
                if password == "" or known.get(dn.lower()) == password: who = dn; done(0x61, 0)
                else: done(0x61, 49, "wrong")
            elif op == 0x63:
                p = parts(c); base, scope = p[0][1].decode().lower(), p[1][1][0]; wanted = [x.decode() for _, x in parts(p[7][1])]
                if who == "": done(0x65, 50, "sign in first"); continue
                if base != BASE and base not in [k.lower() for k in ENTRIES] and not base.startswith("ou="): done(0x65, 32, "no such thing"); continue
                for dn, e in ENTRIES.items():
                    if (dn.lower() == base if scope == 0 else dn.lower().endswith(base)) and fits(*p[6], e):
                        l = [(k, v) for k, v in e.items() if not wanted or k.lower() in [x.lower() for x in wanted]]
                        say(ber(0x64, ber(4, dn), ber(0x30, *[ber(0x30, ber(4, k), ber(0x31, *[ber(4, x) for x in v])) for k, v in l if v])))
                done(0x65, 0)
            else: done(0x78, 2, "not known")

# ---- The service
AT = "http://127.0.0.1:18091"; CLIENT, SECRET = "forge", "service secret/1+"
PEOPLE = {
  "zoe": {"nickname": "Zoë Å.", "preferred_username": "zoe@service.test", "name": "Zoë Example", "email": "zoe@service.test", "groups": ["smiths", "house:coders"]}, "max": {"nickname": "max", "name": "Max", "email": "max@service.test", "groups": ["bosses"]},
  "rob": {"nickname": "robin", "name": "Another Robin", "email": "rob@service.test"}, "silent": {"name": "No nickname"}, "ann": {"nickname": "ann", "name": "Ann <b>", "email": "ann@service.test", "groups": "few,idle", "keys": [KEY.replace("AAAAIGa5", "AAAAIHa5") + " ann"], "allowed": "yes"},
  "new": {"nickname": "new", "name": "New", "email": "new@service.test"}, "odd": {"nickname": "../odd", "name": "Odd", "email": "odd@service.test"}, "kimmy": {"nickname": "kimmy", "name": "Kimmy", "email": "kim@example.test", "email_verified": True},
  "claims": {"nickname": "claims", "name": "Claims", "email": "kim@example.test", "email_verified": False},
  "namesake": {"nickname": "robin", "name": "Namesake", "email": "namesake@service.test", "email_verified": True}, "unsaid": {"nickname": "unsaid", "name": "Unsaid", "email": "kim@example.test"},
  "shown": {"nickname": "shown", "name": "Shown", "email": "shown@service.test", "public": "kim@example.test"}}   # GitHub's profile shows an address that needn't be theirs
# whose pictures are where: at the service itself, at an address inside, where the service leads on to one, and what isn't one
for who, where in (("pic", AT + "/pic.png"), ("inside", "http://127.0.0.2:18091/pic.png"), ("name", "http://localhost:18091/pic.png"), ("away", AT + "/away"), ("file", "file:///etc/passwd"), ("text", AT + "/text"), ("big", AT + "/big")): PEOPLE["p-" + who] = {"nickname": "p-" + who, "name": who, "email": f"p-{who}@service.test", "picture": where}
def picture(): chunk = lambda k, d: len(d).to_bytes(4, "big") + k + d + zlib.crc32(k + d).to_bytes(4, "big"); return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", (8).to_bytes(4, "big") * 2 + b"\x08\x02\0\0\0") + chunk(b"IDAT", zlib.compress((b"\0" + b"\x20\x80\xc0" * 8) * 8)) + chunk(b"IEND", b"")
number = lambda who: str(1000 + list(PEOPLE).index(who))
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
class Service(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def say(self, status, x, kind="application/json"):
        b = x if isinstance(x, bytes) else x.encode() if isinstance(x, str) else json.dumps(x).encode(); self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        u = urllib.parse.urlsplit(self.path); q = dict(urllib.parse.parse_qsl(u.query)); who = q.get("access_token") or (self.headers.get("Authorization") or " ").split(" ", 1)[1].strip(); p = PEOPLE.get(who)
        if u.path == "/.well-known/openid-configuration": return self.say(200, {"issuer": AT, "authorization_endpoint": AT + "/authorize", "token_endpoint": AT + "/token", "userinfo_endpoint": AT + "/userinfo"})
        if u.path in ("/pic.png", "/text", "/big"): return self.say(200, {"/pic.png": picture(), "/text": "<svg onload=alert(1)>", "/big": picture() + bytes(3000000)}[u.path], "image/png")
        if u.path == "/away": self.send_response(302); self.send_header("Location", "http://127.0.0.2:18091/pic.png"); self.send_header("Content-Length", "0"); return self.end_headers()
        if u.path == "/broken": return self.say(200, "this is no JSON", "text/plain")
        if p is None: return self.say(401, {"error": "who?"})
        if u.path == "/userinfo": return self.say(200, {"sub": number(who), **p})
        if u.path in ("/api/v1/user", "/user"): return self.say(200, {"id": int(number(who)), "login": p.get("nickname", ""), "full_name": p["name"], "name": p["name"], "email": p.get("public") if u.path == "/user" else p.get("email", ""), "avatar_url": ""})
        if u.path == "/user/emails": return self.say(200, [{"email": "old@service.test", "primary": False, "verified": True}, {"email": p.get("email", ""), "primary": True, "verified": who != "rob"}])
        self.say(404, {"error": "nothing here"})
    def do_POST(self):
        f = dict(urllib.parse.parse_qsl(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode())); h = self.headers.get("Authorization") or ""
        client = [urllib.parse.unquote_plus(x) for x in base64.b64decode(h[6:]).decode().split(":", 1)] if h.startswith("Basic ") else [f.get("client_id"), f.get("client_secret")]
        if client != [CLIENT, SECRET]: return self.say(401, {"error": "invalid_client"})
        who, _, challenge = f.get("code", "").partition(":"); verifier = f.get("code_verifier")
        if f.get("grant_type") != "authorization_code" or who.split("!")[0] not in PEOPLE or (challenge and b64(hashlib.sha256((verifier or "").encode()).digest()) != challenge) or not (f.get("redirect_uri") or "").endswith("/callback"): return self.say(400, {"error": "invalid_grant"})
        who, _, wrong = who.partition("!"); claims = {"iss": AT if wrong != "issuer" else "http://other.test", "aud": CLIENT if wrong != "audience" else "somebody else", "sub": number(who) if wrong != "subject" else "7", "exp": int(time.time()) + (600 if wrong != "old" else -600), "iat": int(time.time())}
        self.say(200, {"access_token": who, "token_type": "Bearer", "expires_in": 600, "refresh_token": "again-" + who, "id_token": ".".join([b64(b'{"alg":"HS256","typ":"JWT"}'), b64(json.dumps(claims).encode()), b64(b"unsigned")])})
class Threads(socketserver.ThreadingMixIn, socketserver.TCPServer): allow_reuse_address = True; daemon_threads = True
class Web(http.server.ThreadingHTTPServer):
    def handle_error(self, *a): pass
if __name__ == "__main__":
    threading.Thread(target=Threads(("127.0.0.1", 18389), Directory).serve_forever, daemon=True).start(); [threading.Thread(target=Web((a, 18091), Service).serve_forever, daemon=True).start() for a in ("127.0.0.1", "127.0.0.2")]
    print("ready", flush=True); sys.stdin.read(); os._exit(0)
