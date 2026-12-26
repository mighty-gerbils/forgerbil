#!/usr/bin/env python3
"""incoming-refusals.py [modules | image]: mails that come in: forged, changed, borrowed and old tokens; people who may not read, write or sign in any more;
locked, archived and blocked; hostile mails; a new password ends all tokens; a mail server that isn't there or says nonsense; settings that can't work. Alone:
it starts the port (3018)."""
import base64, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), f"{HERE}/test/pages/{name}.py"); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
c = load("incoming-writes"); INI = open(HERE + "/test/mail/incoming.ini").read() + "ENABLED = true\n"; C = os.environ.get("PORT_CONTAINER", "forgerbil-dev"); I = "/drew/talk/issues"
start(INI); c.listen({B: C})
def letters(): return c.g.letters(B)
def last(to, about, tries=40):
    for _ in range(tries):
        e = c.letter(B, to, about)
        if e is not None: return e
        time.sleep(.2)
def token(e): return re.search(r"\+([A-Z2-7]+)@", e["Reply-To"])[1]
def mail(to, text="hello", **h): return ("".join(f"{k.replace('_', '-')}: {v}\r\n" for k, v in {"From": "x@elsewhere.test", "To": to, "Subject": "Re", **h}.items()) + "\r\n" + text).encode()
at = lambda t: f"answers+{t}@example.test"
def comments(): time.sleep(.3); return int(db("SELECT count(*) FROM comment WHERE type IN (0, 21, 22)"))
def nothing(name, raw, how=None): n = comments(); r = c.put(B, raw); is_(name, (n, True), (comments(), r in ((how,) if how else ("read", "gone"))))
def counts(name, raw): n = comments(); c.put(B, raw); is_(name, n + 1, comments())
api("all", "POST", "repos/drew/talk/issues", {"title": "Open one", "body": "@robin @kim"}); api("all", "POST", "user/repos", {"name": "hid", "private": True, "auto_init": True}); api("all", "PUT", "repos/drew/hid/collaborators/robin", {"permission": "read"}); api("all", "POST", "repos/drew/hid/issues", {"title": "Hidden one", "body": "@robin"})
e, k, hid = last("robin", "Open one"), last("kim", "Open one"), last("robin", "Hidden one"); T, KT, HT = token(e), token(k), token(hid); is_("each has their own", 3, len({T, KT, HT}))
counts("a good one", mail(at(T))); is_("by robin", "2", db("SELECT poster_id FROM comment ORDER BY id DESC LIMIT 1")); counts("in small letters, as some servers make them", mail(at(T).lower()))
raw = bytearray(base64.b32decode(T + "=" * (-len(T) % 8))); change = lambda i, x=1: base64.b32encode(bytes(raw[:i]) + bytes([raw[i] ^ x]) + bytes(raw[i + 1:])).decode().rstrip("=")
for i in range(len(raw)): 
    if c.boxes and i % 4 == 0 or i < 8: nothing(f"byte {i} changed", mail(at(change(i))), "read")
kraw = base64.b32decode(KT + "=" * (-len(KT) % 8)); nothing("kim's name with robin's signature", mail(at(base64.b32encode(kraw[:5] + bytes(raw[5:])).decode().rstrip("="))), "read")
for n, t in (("none", ""), ("short", T[:40]), ("longer", T + "AA"), ("twice", T + T), ("very long", "A" * 5000), ("not one", "../../etc"), ("zeros", "A" * len(T))): nothing("token " + n, mail(at(t)), "read")
nothing("another address", mail(f"other+{T}@example.test"), "read"); nothing("another host", mail(f"answers+{T}@example.test.evil.test"), "read"); nothing("only in the text", mail("x@example.test", at(T)), "read"); nothing("a reference to another host", mail("x@example.test", References=f"<reply-{T}@evil.test>"), "read")
# what they may not any more
nothing("too large", mail(at(T), "x\r\n" * 100000), "never read")
for on, off, name in (("UPDATE user SET prohibit_login = 1 WHERE id = 2", "UPDATE user SET prohibit_login = 0 WHERE id = 2", "shut out"), ("UPDATE user SET is_active = 0 WHERE id = 2", "UPDATE user SET is_active = 1 WHERE id = 2", "not active"),
                      ("UPDATE repository SET is_archived = 1 WHERE owner_name = 'drew' AND lower_name = 'talk'", "UPDATE repository SET is_archived = 0 WHERE lower_name = 'talk'", "archived"), ("INSERT INTO forgejo_blocked_user (block_id, user_id, created_unix) VALUES (2, 1, 1)", "DELETE FROM forgejo_blocked_user", "blocked")):
    db(on, True); nothing(name, mail(at(T))); db(off, True)
n = db("SELECT \"index\" FROM issue WHERE name = 'Open one'"); api("all", "PUT", f"repos/drew/talk/issues/{n}/lock", {"lock_reason": "spam"}); page("drew", f"{I}/{n}/lock", {"reason": "Spam"}); nothing("locked", mail(at(KT))); page("drew", f"{I}/{n}/unlock", {}); counts("open again", mail(at(KT)))
counts("a hidden one, as long as robin reads it", mail(at(HT))); api("all", "DELETE", "repos/drew/hid/collaborators/robin"); nothing("and no longer", mail(at(HT))); u = re.search(r"mailto:([^>]+)", hid["List-Unsubscribe"])[1]; w0 = db("SELECT count(*) FROM issue_watch"); c.put(B, mail(u)); is_("nor is anything written of it", w0, db("SELECT count(*) FROM issue_watch"))
page("drew", f"{I}/{n}/delete", {}); nothing("an issue that is gone", mail(at(T)))
api("all", "POST", "repos/drew/talk/issues", {"title": "Next one", "body": "@robin"}); T = token(last("robin", "Next one")); counts("the next", mail(at(T)))
# hostile mails
counts("HTML", mail(at(T), "<script>alert(1)</script><p>ok <img src=x onerror=alert(1)></p>", Content_Type="text/html")); is_("no script comes in", False, "alert(1)" in db("SELECT content FROM comment ORDER BY id DESC LIMIT 1"))
deep = "x"
for i in range(200): deep = f"Content-Type: multipart/mixed; boundary=b{i}\r\n\r\n--b{i}\r\n{deep}\r\n--b{i}--\r\n"
t0 = time.time(); b = "Content-Type: multipart/mixed; boundary=q\r\nTo: " + at(T) + "\r\n\r\n"
for name, raw in (("deep", f"To: {at(T)}\r\n{deep}"), ("many parts", b + "--q\r\n\r\nx\r\n" * 15000 + "--q--"), ("many lines", f"To: {at(T)}\r\n\r\n" + "On x\n" * 30000), ("many more", f"To: {at(T)}\r\n\r\n" + "At x\n" * 35000), ("short ones", f"To: {at(T)}\r\n\r\n" + ">\n" * 60000), ("a long line", f"To: {at(T)}\r\n\r\n" + "On " + "a " * 90000), ("brackets", f"To: {at(T)}\r\n\r\n" + "[" * 190000), ("no body", f"To: {at(T)}"), ("a header without end", f"To: {at(T)}, " + "a" * 190000),
                  ("nonsense", "\0\1\2" * 5000), ("empty", ""), ("a bad charset", f"To: {at(T)}\r\nContent-Type: text/plain; charset=x-none\r\n\r\n\xff\xfe"), ("a NUL", f"To: {at(T)}\r\n\r\na\0b"), ("a name that leads away", b + "--q\r\nContent-Disposition: attachment; filename=\"../../../x.png\"\r\nContent-Type: image/png\r\n\r\nx\r\n--q--")):
    r = c.put(B, raw.encode("latin1")); is_(f"{name} doesn't stop it", True, r in ("read", "gone"))
is_("all in a short time", True, time.time() - t0 < 60); is_("the server answers", 200, page(None, "/")[0]); is_("no name with a way in it", "0", db("SELECT count(*) FROM attachment WHERE name LIKE '%/%'")); is_("no NUL", "0", "0" if os.environ.get("FORGERBIL_PG") else db("SELECT count(*) FROM comment WHERE instr(content, char(0)) > 0")); counts("it still works", mail(at(T)))
is_("a new password", True, api("all", "PATCH", "admin/users/robin", {"password": "Another-Pass2", "login_name": "robin", "source_id": 0}) == 200); nothing("ends the tokens", mail(at(T)), "read"); log = subprocess.run(["podman", "logs", C], capture_output=True, text=True).stdout; is_("no token and no password in the log", [False, False], [T in log, 'word' in log.replace("password", "")])
# the mail server
for ini, words in (("PORT = 1\n", "incoming mails"), ('PASSWORD = wrong\n', "LOGIN failed")):
    start(INI.replace("PORT = 18143\n", ini) if "PORT" in ini else re.sub(r"PASSWORD = .*\n", ini, INI)); c.boxes.clear(); [p.stdin.close() for p in c.running]; c.running.clear(); c.listen({B: C}); time.sleep(11); is_(f"{ini.strip()}: the rest goes on", 200, page(None, "/")[0]); is_("and it is said", True, words in subprocess.run(["podman", "logs", C], capture_output=True, text=True).stdout)
for a in ("answers@example.test", "answers+%{token}", "%{token}%{token}@example.test", "answers@%{token}.test"):
    try: start(INI.replace("answers+%{token}@example.test", a)); is_(f"{a} doesn't start", True, False)
    except SystemExit: found[0] += 1
done()
