#!/usr/bin/env python3
"""signup-writes.py [-v]: writes.py for a new account, the mail that confirms it, further addresses, a forgotten password and one that has to be
changed, with every mail both servers send. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/mail/confirm.ini."""
import email, email.header, importlib.util, json, os, re, subprocess, sys, time, urllib.parse, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("rw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "release-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w = m.w; D, R, K = m.D, m.R, "kim"; P = "ann-Pass-1"; U = "/user/settings"
for b in (w.REF, w.OURS):                    # sessions of nobody yet, each with its cookies
    for a in ("a", "b", "c", "d", "e", "f"): m.openers[b, a] = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(), w.Stay())
def words(body):                             # what a page is called and says, and what its forms hold
    body = re.sub(r'(<input id="password" name="password" type="password" value=")[^"]*(" autocomplete="current-password")', r"\1\2", w.compare.without_left_out(body.encode()).decode())   # a wrong password isn't sent back here
    title = re.search(r"(?s)<title>(.*?)</title>", body); part = re.search(r'(?s)<div role="main".*?(?=<footer|<div class="tw-hidden" id=")', body); t = part[0] if part else ""
    t = re.sub(r'(?s)<script.*?</script>|<svg.*?</svg>', "", t); fields = re.findall(r"<(?:input|button|form)[^>]*>", t); marks = re.findall(r'(?s)<div class="[^"]*\bfield error[^"]*"[^>]*>.*?name="([^"]*)"', t)
    return "\n".join(["(a page) " + (title[1].strip() if title else ""), *[x for l in re.sub(r"<[^>]*>", "\n", t).split("\n") if (x := re.sub(r"\s+", " ", l).strip())], *[re.sub(r"\s+", " ", f) for f in fields], "marked: " + " ".join(marks)])
m.words = words
label = w.LABEL; code = r"[0-9a-f]{40}(?:%3A|:)[0-9a-f]{64}|[0-9a-f]{64}(?:%3A|:)[0-9a-f]{64}"
w.LABEL = lambda folder, text: re.sub(r"&amp;(?=[^ ]* - Forgejo ::| Notifications)", "&", re.sub(code, "CODE", label(folder, text)))
def letters(base):                           # each mail: to whom, its headers and both its parts
    d = f"{w.SCRATCH}/{w.FOLDER[base]}/mails"; out = []
    for f in subprocess.run(["podman", "unshare", "ls", d], capture_output=True, text=True, check=True).stdout.split():
        if f.startswith("new-"): continue    # still being written
        raw = subprocess.run(["podman", "unshare", "cat", f"{d}/{f}"], capture_output=True, check=True).stdout.replace(b"Forgerbil", b"Forgejo"); first, rest = raw.split(b"\n", 1); e = email.message_from_bytes(rest)
        parts = [p.get_payload(decode=True).decode().replace("Forgerbil", "Forgejo") for p in e.walk() if not p.is_multipart()]; out.append((f, first.decode(), e, parts))
    return out
def link(kind, to):                          # the code in the newest mail of its kind
    def find(base):
        for _ in range(40):
            l = [(e, x[1]) for _, a, e, p in letters(base) if to in a for x in [re.search(rf"/user/{kind}\?code=({code})", p[-1])] if x]
            if len(l) >= (kept_count.get((base, kind, to), 0) + 1): break
            time.sleep(.1)
        kept_count[base, kind, to] = len(l); return urllib.parse.unquote(l[-1][1]) if l else "none"
    return find
kept_count = {}; codes = {}
def take(name, kind, to):                    # waits for a mail and keeps its code as {name}
    def step(base): c = link(kind, to)(base); m.kept[base, name] = c; m.kept[base, name + "_url"] = urllib.parse.quote(c, safe=""); return (0, None, None, f"{len(c)} characters")
    step.__doc__ = f"the mail for {to}: {kind}"; return step
def page(who, path):
    def step(base):
        try: r = m.who_asks(base, who).open(urllib.request.Request(base + m.filled(base, path)), timeout=30)
        except urllib.error.HTTPError as e: r = e
        return m.tell(r, r.read())
    step.__doc__ = f"{who} opens {path}"; return step
def mails(base):                             # all of them, in the end
    time.sleep(1); out = []
    for _, first, e, parts in letters(base):
        if "third@" in first: continue       # asked for in the three minutes after another: Forgejo sends it, though its page doesn't offer to
        parts = [re.sub(code, "CODE", re.sub(r"localhost:\d+", "HOST", p)) for p in parts]
        # the bold words of the text part have a space more in Forgejo's
        parts[0] = re.sub(r"\s+", " ", re.sub(r" ?\* ?", "*", parts[0])).strip(); parts[1:] = [w.re.sub(r"\d\d:\d\d:\d\d", "TIME", re.sub(r"\s+", " ", p)).strip() for p in parts[1:]]
        # whose web browser it was isn't said, times are times
        parts[0] = re.sub(r"\) (?=[,.:])", ")", parts[0]); head = sorted((k.lower(), "…" if k in ("Date", "Message-ID") else re.sub(r"boundary=\S+", "", str(email.header.make_header(email.header.decode_header(v))) if k == "Subject" else v)) for k, v in e.items()); out.append("\n".join([first, *map(str, head), *parts]))
    return (0, None, None, "\n".join(sorted(out)))
mails.__doc__ = "every mail"
def sql(*lines):                             # the same change to both databases
    def step(base): subprocess.run(["podman", "unshare", "sqlite3", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", "PRAGMA busy_timeout = 5000; " + ";".join(lines)], check=True, capture_output=True); return (0, None, None, "")
    step.__doc__ = str(lines); return step
def join(name, address, who="a", password=P, again=None, **k): meant = k.pop("meant", None); return m.sent(who, "/user/sign_up", {"user_name": name, "email": address, "password": password, "retype": password if again is None else again, **k}, meant)
login = lambda who, name, password=P: m.sent(who, "/user/login", {"user_name": name, "password": password})
STEPS = [
  page("a", "/user/sign_up"), page("a", "/user/login"), page("a", "/user/forgot_password"), page("a", "/user/activate"), page("a", "/user/recover_account"), page("a", "/user/recover_account?code=nothing"), page("a", "/user/activate?code=nothing"), page(D, "/user/sign_up"), page(D, "/user/activate"),
  # what is wrong with a form
  join("", "x@example.test"), join("Bea", ""), join("Bea", "x@example.test", password=""), join("x" * 41, "x@example.test"), join("Bea", "x" * 250 + "@example.test"), join("Bea", "x@example.test", password="x" * 256),
  *[join(n, "x@example.test") for n in ("a b", "a..b", "-a", "a-", "a_-b", "ä", "a/b", "<b>", ".", "drew", "DREW", "guild", "admin", "Api", "new", "x.keys", "x.git", "x.gpg", "assets", "user", "ghost", "forgejo-actions")],
  *[join("Bea", a) for a in ("x", "x@", "@x", "x@blocked.test", "x@BLOCKED.test", "x@a.spam.test", "robin@example.test", "ROBIN@example.test", "a b@example.test")],
  join("Bea", "x@example.test", password="short"), join("Bea", "x@example.test", again="other-Pass-1"), join("", "", password="", again=""),
  # an account, and what it may do before the mail is answered
  join("Bea", "Bea@example.test"), take("bea", "activate", "Bea@example.test"), join("bea", "other@example.test"), join("Bea2", "bea@EXAMPLE.test"),
  login("b", "Bea", "wrong-Pass-1"), login("b", "Bea"), page("b", "/"), page("b", "/user/settings"), page("b", "/drew/sample"), page("b", "/user/activate"), m.sent("b", "/user/activate", {"email": "robin@example.test"}, meant=(200, 200)), m.sent("b", "/user/activate", {"email": "x@blocked.test"}, meant=(200, 200)),
  m.sent("b", "/user/activate", {"email": "bea.new@example.test"}), page("b", "/user/activate"), take("bea2", "activate", "bea.new@example.test"), m.sent("b", "/user/activate", {"email": "bea.third@example.test"}), page("b", "/user/activate"),
  page("c", "/user/activate?code={bea2_url}"), m.sent("c", "/user/activate", {"code": "{bea2}", "password": "wrong-Pass-1"}), m.sent("c", "/user/activate", {"code": "{bea2}x", "password": P}, meant=(500, 200)), m.sent("c", "/user/activate", {"code": "{bea2}", "password": P}), page("c", "/"), page("c", "/user/activate"),
  m.sent("c", "/user/activate", {"code": "{bea2}", "password": P}), page("d", "/user/activate?code={bea2_url}"), login("d", "bea.new@example.test"),
  # one that an administrator has to let in, one that is shut out
  join("Cid", "cid@example.test", who="e"), sql("UPDATE user SET prohibit_login = 1 WHERE lower_name = 'cid'"), login("e", "Cid"), page("e", "/"), page("e", "/user/activate"),
  # further addresses
  m.sent(D, U + "/account/email", {"email": "second@example.test"}), take("mail", "activate_email", "second@example.test"), page(D, U + "/account"), m.sent(D, U + "/account/email", {"email": "third@example.test"}, meant=(303, 303)), sql("DELETE FROM email_address WHERE email = 'third@example.test'", "DELETE FROM forgejo_auth_token WHERE purpose LIKE '%third%'"), page(D, "/user/activate_email?code={mail_url}&email=second@example.test"), page(D, U + "/account"),
  page(D, "/user/activate_email?code={mail_url}&email=second@example.test"), page("a", "/user/activate_email?code=nothing&email=second@example.test"), page(D, U + "/account"),
  # a forgotten password
  m.sent("a", "/user/forgot_password", {"email": "nobody@example.test"}), m.sent("a", "/user/forgot_password", {"email": "robin@example.test"}), take("robin", "recover_account", "robin@example.test"), page("a", "/user/recover_account?code={robin_url}"),
  page(K, "/user/recover_account?code={robin_url}"), m.sent("a", "/user/recover_account", {"code": "{robin}x", "password": "robin-New-1"}, meant=(500, 200)), m.sent("a", "/user/recover_account", {"code": "{robin}", "password": "robin-New-1"}), page("a", "/user/recover_account?code={robin_url}"),
  m.sent("a", "/user/recover_account", {"code": "{robin}", "password": "robin-New-2"}), login("f", "robin", w.PASS), login("f", "robin", "robin-New-1"),
  # a password that has to be changed
  sql("UPDATE user SET must_change_password = 1 WHERE lower_name = 'kim'"), m.sent(K, "/user/login", {"user_name": "kim", "password": w.PASS}, meant=(303, 303)), page(K, "/"), page(K, U + "/account"), page(K, U + "/change_password"), m.sent(K, U + "/change_password", {"password": "short", "retype": "short"}), m.sent(K, U + "/change_password", {"password": "kim-New-Pass1", "retype": "x"}),
  m.sent(K, U + "/change_password", {"password": "kim-New-Pass1", "retype": "kim-New-Pass1"}), page(K, U + "/organization"),
  mails,
]
def kept(folder, table):
    l = []
    for r in map(json.loads, was(folder, table)):
        for k in ("passwd", "salt", "rands", "lookup_key", "hashed_validator"):
            if r.get(k): r[k] = f"{len(r[k])} characters"
        for k in ("last_repo_visibility", "avatar", "language", "expiry"): r.pop(k, None)   # pictures aren't made here, nor the browser's language kept
        if r.get("email") == "bea.new@example.test": r.pop("is_primary", None)   # after a change of address Forgejo has no first one left, and that address can't sign in
        l.append(json.dumps(r, sort_keys=True))
    return l
was, w.rows = w.rows, kept; w.BY_ID = w.BY_ID + ["user", "email_address"]
if __name__ == "__main__": sys.exit(w.main(STEPS, "user email_address forgejo_auth_token user_setting".split(), []))
