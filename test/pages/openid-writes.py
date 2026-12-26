#!/usr/bin/env python3
"""openid-writes.py [-v]: writes.py for OpenID 2: signing in with an address, a new account, linking one, the addresses in the settings and on the profile. After
tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/openid.ini; the provider is openids.py, in each server's own network."""
import importlib.util, os, re, subprocess, sys, urllib.parse
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
S, O = load("source-writes"), load("openids"); w, go, shown, step, page, do, myself, words = S.w, S.go, S.shown, S.step, S.page, S.do, S.myself, S.words; HERE = os.path.dirname(os.path.abspath(__file__)); running = []
def listen():
    for c in S.h.CONTAINER.values():
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
        p = subprocess.Popen([*([] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]), sys.executable, "-I", HERE + "/openids.py"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); p.stdout.readline(); running.append(p)
stateless = lambda s: S.host(re.sub(r"%3Fs%3D[^&]*", "", s or ""))   # the port says in every address that comes back whose it is, Forgejo in the settings only
def trip(v, address, claimed=None, at="/user/login/openid", field={}, **a):   # there and back; claimed: whom the provider names, if not the address asked for
    @step(f"{v} shows {address} {claimed or ''} {a}")
    def f(base):
        st, ct, loc, body = w.send(S.opener(base, v), base, "POST", at, {"openid": address, **field}, "form"); body = body.decode("utf8", "replace"); q = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(loc or "").query)); there = f"{st} {stateless(loc)}"
        if "openid.return_to" not in q: return (0, None, None, there + " " + words(body))
        back = urllib.parse.urlsplit(q["openid.return_to"]); who = claimed or q["openid.claimed_id"]
        r = shown(base, v, go(base, v, "GET", back.path + "?" + (back.query + "&" if back.query else "") + urllib.parse.urlencode(O.answer(q["openid.return_to"], who, None if claimed else q["openid.identity"], **a))))
        return (0, None, None, there + "\n" + r + " = " + myself(base, v))
    return f
def nobody(f):                               # the words differ: that nobody comes in is what counts
    def g(base): return (0, None, None, "nobody" if "= nobody" in f(base)[3] or "= " not in f(base)[3] else "somebody")
    g.__doc__ = f.__doc__; return g
A = O.AT; SEC = "/user/settings/security"; add = lambda who, address, claimed=None: trip(who, address, claimed, SEC + "/openid"); sql = lambda what: lambda base: S.h.hooked.sql(w, base, what).strip() or "0"
def own(who, what, address):                 # a form about one of the addresses
    @step(f"{who}: {what} {address}")
    def f(base): return (0, None, None, shown(base, who, go(base, who, "POST", f"{SEC}/openid/{what}", {"id": sql(f"SELECT id FROM user_open_id WHERE uri = '{address}'")(base)})))
    return f
STEPS = [
  page("out", "/user/login"), page("out", "/user/sign_up"), page("out", "/user/login/openid"), page("as robin", SEC), do("out", "/user/openid/connect", method="GET"), do("out", "/user/openid/register", method="GET"),
  trip("out", "=robin"), trip("out", "xri://robin"), trip("out", "http://"), nobody(trip("out", A + "/nothing")), nobody(trip("out", A + "/body/x")),
  # somebody new
  trip("by zoe", "127.0.0.1:18092/html/zoe", nick="zoe", email="zoe@service.test"), page("by zoe", "/user/openid/register"), page("by zoe", "/user/openid/connect"), do("by zoe", "/user/openid/register", {"user_name": "zoe", "email": "nonsense"}), do("by zoe", "/user/openid/register", {"user_name": "robin", "email": "zoe@service.test"}),
  do("by zoe", "/user/openid/register", {"user_name": "zoe", "email": "robin@example.test"}), do("by zoe", "/user/openid/register", {"user_name": "zoe", "email": "zoe@service.test"}), trip("zoe again", A + "/html/zoe"), trip("zoe, thirdly", A + "/moved/zoe"), trip("zoe, remembered", A + "/html/zoe", field={"remember": "on"}), page("zoe again", SEC),
  # somebody who is here
  trip("by kim", A + "/html/kim", nick="kim"), page("by kim", "/user/openid/connect"), do("by kim", "/user/openid/connect", {"user_name": "kim", "password": "wrong"}), do("by kim", "/user/openid/connect", {"user_name": "kim", "password": w.PASS}), trip("kim again", A + "/html/kim"),
  # what addresses say
  trip("by xrds", A + "/xrds/x1", A + "/xrds/x1"), trip("by head", A + "/head/x2", A + "/xrds/x2"), trip("by meta", A + "/meta/x3", A + "/xrds/x3"), trip("by the provider", A, A + "/html/zoe"), trip("by a page", A + "/own/zoe"), nobody(trip("a wrong seal", A + "/html/zoe", sig="x")), nobody(trip("another return", A + "/html/zoe", return_to="http://evil.test/")),
  nobody(trip("not signed", A + "/html/zoe", signed=O.SIGNED[:3])), nobody(trip("another provider", A + "/html/zoe", op_endpoint=A + "/yes")), nobody(trip("too old", A + "/html/zoe", before={"response_nonce": O.now(4000) + "x"})),
  # the settings
  add("as robin", A + "/html/robin"), add("as robin", A + "/html/robin"), add("as robin", A + "/html/kim"), add("as robin", "=x"), add("as robin", A + "/xrds/robin", A + "/xrds/robin"), page("as robin", SEC), page("out", "/robin"), own("as robin", "toggle_visibility", A + "/html/robin"), page("out", "/robin"), page("as robin", SEC),
  own("as robin", "toggle_visibility", A + "/html/robin"), page("out", "/robin"), trip("robin by it", A + "/html/robin"), own("as robin", "delete", A + "/html/robin"), nobody(trip("robin without it", A + "/html/robin")), page("as robin", SEC),
]
w.TABLES = "user email_address user_open_id external_login_user".split(); w.PAGES = []
if __name__ == "__main__":
    try: sys.exit(w.main(STEPS, w.TABLES, w.PAGES, listen))
    finally: [p.stdin.close() for p in running]
