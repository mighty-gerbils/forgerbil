#!/usr/bin/env python3
"""signin-refusals.py [modules | image]: wrong passwords and codes count, however many come at once; names nobody has fill no memory; right ones at once aren't
taken for wrong ones; an address leads to no other site; a link to a new password sent to an address ends when another becomes the primary. It starts the port (3018) itself."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import http.client
def memory():                               # MB of the server's own process
    pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", "forgerbil-dev"], capture_output=True, text=True, check=True).stdout.strip(); most = 0; todo = [pid]
    while todo:
        p = todo.pop()
        try: most = max(most, int((re.search(r"VmRSS:\s+(\d+)", open(f"/proc/{p}/status").read()) or [0, 0])[1])); todo += open(f"/proc/{p}/task/{p}/children").read().split()
        except OSError: pass
    return most // 1024
def raw(path):                              # as it is written, with all its slashes
    c = http.client.HTTPConnection("localhost", int(B.rsplit(":", 1)[1]), timeout=30); c.putrequest("GET", path); c.putheader("Accept", "text/html"); c.endheaders(); r = c.getresponse(); t = r.read(); c.close(); return r.status, r.getheader("Location") or "", len(t)
login = lambda name, password, who=None: page(who, "/user/login", {"user_name": name, "password": password})
start("[mailer]\nENABLED = true\nPROTOCOL = dummy\nFROM = forge@example.test\n")

# addresses with several slashes
for path in ("//evil.example.wiki", "//evil.example.wiki/more", "///evil.example.wiki", "//evil.example/x.wiki", "/%2Fevil.example/x.wiki", "/%5Cevil.example/x.wiki"):
    s, to, _ = raw(path); is_(f"{path} leads to no other site", False, to.startswith(("//", "/\\", "http")))
is_("two slashes are one", raw("/drew/sample")[0::2][0], raw("//drew//sample")[0])

# many wrong ones at once are no more than ten
codes = many(40, lambda i: login("nobody-at-all", f"wrong-{i}")[0]); is_("of 40 at once ten are looked at", (10, 30), (codes.count(200), codes.count(429)))
codes = many(40, lambda i: api(f"kim:wrong-{i}", "GET", "user")); is_("by the API too", (10, 30), (codes.count(401), len(codes) - codes.count(401)))
is_("then the right one has to wait", True, api("kim:" + w.PASS, "GET", "user") != 200)
is_("right ones at once all count", [200] * 40, many(40, lambda i: api("robin:" + w.PASS, "GET", "user")))
for i in range(9): login("robin", "wrong")
is_("after nine wrong ones a right one", 200, api("robin:" + w.PASS, "GET", "user")); login("robin", "wrong"); is_("after ten none", 429, login("robin", w.PASS)[0])

# names nobody has, large ones
login("x", "y"); before = memory()
for i in range(60): is_("a name of 3 MB is refused", True, login(f"{i}" + "a" * 3_000_000, "x")[0] in (200, 413, 429))
for i in range(20): page(None, "/user/forgot_password", {"email": f"{i}" + "a" * 3_000_000 + "@example.test"})
for i in range(3): login("small", "y")
grown = memory() - before; is_(f"and isn't kept ({grown} MB more)", True, grown < 150)

# a link to a new password ends with the address it went to
one = db("SELECT id FROM user WHERE name = 'drew'")
db(f"INSERT INTO email_address (uid, email, lower_email, is_activated, is_primary) VALUES ({one}, 'other@example.test', 'other@example.test', TRUE, FALSE)", True)
page(None, "/user/forgot_password", {"email": db(f"SELECT email FROM user WHERE id = {one}")}); time.sleep(1); links = lambda: db(f"SELECT count(*) FROM forgejo_auth_token WHERE uid = {one} AND purpose = 'password_reset'")
is_("a link is on its way", "1", links()); page("drew", "/user/settings/account/email", {"_method": "PRIMARY", "id": db("SELECT id FROM email_address WHERE email = 'other@example.test'")})
is_("the other address is the first now", "other@example.test", db(f"SELECT email FROM user WHERE id = {one}")); is_("the link is worth nothing", "0", links())
done()
