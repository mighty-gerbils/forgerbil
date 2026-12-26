#!/usr/bin/env python3
"""session-refusals.py [modules | image]: sessions last when the server starts anew, and end when they have to: signing out, a new password (also one set
while the server was off), an account shut out or gone; what lies in the file is no key to anything. Alone: it starts the port (3018), several times."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
FILE = "sessions/forgerbil"
def again(change=None):
    time.sleep(17); subprocess.run(["podman", "stop", "-t", "3", "forgerbil-dev"], check=True, capture_output=True)
    if change: change()
    subprocess.run(["podman", "start", "forgerbil-dev"], check=True, capture_output=True)
    for _ in range(150):
        try: urllib.request.urlopen(B + "/api/healthz", timeout=2); return
        except OSError: time.sleep(.2)
    raise SystemExit("FAILED: the port doesn't start again")
inside = lambda who: (lambda r: r[0] == 200 and 'name="full_name"' in r[1])(page(who, "/user/settings")) # who is shut out gets a 200 that says so
def token(who): return next(c.value for h in openers[who].handlers if isinstance(h, urllib.request.HTTPCookieProcessor) for c in h.cookiejar if c.name not in ("lang", "persistent", "redirect_to") and re.fullmatch("[0-9a-f]{32}", c.value or ""))
def bearer(value, name):
    try: return urllib.request.build_opener(w.Stay()).open(urllib.request.Request(B + "/user/settings", headers={"Cookie": f"{name}={value}"}), timeout=10).status
    except urllib.error.HTTPError as e: return e.code
def cookie(who): return next(c.name for h in openers[who].handlers if isinstance(h, urllib.request.HTTPCookieProcessor) for c in h.cookiejar if c.value == token(who))
start("[session]\nPROVIDER = file\n")
for who in ("drew", "robin", "kim"): is_(f"{who} is signed in", True, inside(who))
again()
for who in ("drew", "robin", "kim"): is_(f"{who} still is after a restart", True, inside(who))
kept = sh(f"cat {FILE}", "data"); name = cookie("robin")
is_("a session as such works", 200, bearer(token("robin"), name)); is_("three are kept", 3, len(kept.splitlines())); is_("only its owner reads the file", "600", sh(f"stat -c %a {FILE}", "data").strip())
for who in ("drew", "robin", "kim"): is_(f"{who}'s cookie isn't in it", False, token(who) in kept)
for word in {x for l in kept.splitlines() for x in l.split()}: is_("nothing in it opens a session", 303, bearer(word, name))
# signing out lasts, at once: no quarter of a minute later
old = token("kim"); page("kim", "/user/logout", {}); is_("signed out", 303, bearer(old, name)); is_("two are kept", 2, len(sh(f"cat {FILE}", "data").splitlines()))
again(); is_("kim's session doesn't come back", 303, bearer(old, name)); is_("robin's does", True, inside("robin"))
# a password that became another one meanwhile, by whatever hand
again(lambda: db("UPDATE user SET passwd = (SELECT passwd FROM user WHERE name = 'kim'), salt = (SELECT salt FROM user WHERE name = 'kim') WHERE name = 'robin'", True))
is_("robin's session ends with the password", False, inside("robin")); is_("drew's doesn't", True, inside("drew"))
openers.pop("robin"); is_("robin signs in again", True, inside("robin")); db("UPDATE user SET prohibit_login = TRUE WHERE name = 'robin'", True); is_("shut out", False, inside("robin"))
again(); is_("shut out after a restart too", False, inside("robin"))
# one's own new password keeps this session, ends the others
mine, other = w.signed(B, "drew"), openers["drew"]; openers["drew"] = mine
page("drew", "/user/settings/account", {"old_password": w.PASS, "password": "another-Pass2", "retype": "another-Pass2"}); is_("drew goes on", True, inside("drew")); openers["other"] = other; is_("drew's other session is over", False, inside("other"))
again(); is_("so after a restart", [True, False], [inside("drew"), inside("other")])
# a file full of nonsense, or somebody else's number in a line, is no way in and no reason to stay off
good = sh(f"cat {FILE}", "data").splitlines()[0].split()
again(lambda: sh(f"printf 'x\\n\\n1 2 3\\n%s x y z\\n%s 2 %s %s\\n\\377\\376\\n' {good[0]} {good[0]} {good[2]} {good[3]} > {FILE}", "data"))
is_("another's number with this password's mark", False, inside("drew"))
again(lambda: sh(f"rm {FILE}; mkdir {FILE}", "data")); is_("no file to be had: the server runs all the same", 200, page(None, "/")[0])
done()
