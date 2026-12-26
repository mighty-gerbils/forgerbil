#!/usr/bin/env python3
"""proxy-refusals.py [modules | image]: other servers asked by way of a proxy ([proxy], [webhook] PROXY_URL, the environment): what the proxy is told, that
nothing inside can be reached through it, that TLS is spoken with the other server and not with the proxy, that nothing goes past a proxy that fails, and that its
password is told to nobody. Alone: it starts the port (3018) anew for each set of settings, with proxies.py and receiver.py in its network. A few minutes."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
import urllib.parse
PAGES = os.path.dirname(os.path.abspath(__file__)); D = work.name; SEEN, GOT = D + "/seen", D + "/got"; WORD = "prox-Secret 1"; ME = "porter:" + urllib.parse.quote(WORD) + "@"; helpers = []; IN = "3000" if mode == "image" else "3018"
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-batch", "-days", "2", "-subj", "/CN=pinned.test", "-addext", "subjectAltName=DNS:pinned.test,DNS:ok.named.test,DNS:code.named.test,DNS:code.pinned.test", "-keyout", D + "/key", "-out", D + "/crt"], check=True, capture_output=True)
open(D + "/pem", "w").write(open(D + "/key").read() + open(D + "/crt").read())
VARS = ("HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "ALL_PROXY"); clean = {k: v for k, v in os.environ.items() if k.upper() not in VARS}
def up(ini="", ca=True, **env):              # podman gives these variables to what it starts
    while helpers: h = helpers.pop(); h.stdin.close(); h.wait()
    os.environ.clear(); os.environ.update(clean); os.environ.update(env)
    if ca: os.environ["FORGERBIL_CA"] = D + "/crt"
    try: start(ini)
    finally: os.environ.clear(); os.environ.update(clean); openers[None] = urllib.request.build_opener(w.Stay())   # the test itself uses none of those proxies
    look = lambda f: subprocess.run(["podman", "inspect", "-f", f, "forgerbil-dev"], capture_output=True, text=True, check=True).stdout.strip(); pid, hosts = look("{{.State.Pid}}"), look("{{.HostsPath}}")
    subprocess.run(["podman", "unshare", "sh", "-c", 'printf "%s\\n" "203.0.113.7 pinned.test" "203.0.113.9 code.pinned.test" "10.1.2.3 inside.test" "169.254.169.254 meta.test" "203.0.113.8 half.test" "10.0.0.8 half.test" "10.1.2.3 blocked.named.test" >> "$1"', "sh", hosts], check=True)
    own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net"); inside = [] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]
    clear()
    for a in (["receiver.py", GOT], ["proxies.py", SEEN, D + "/pem", IN]): helpers.append(subprocess.Popen([*inside, sys.executable, "-I", PAGES + "/" + a[0], *a[1:]], stdin=subprocess.PIPE))
    for _ in range(50):
        if "ready" in open(SEEN).read(): break
        time.sleep(.1)
    else: raise SystemExit("FAILED: the proxies don't start")
    time.sleep(.5); clear()
def clear(): open(SEEN, "w").close(); open(GOT, "w").close()
def seen(): return [json.loads(l) for l in open(SEEN)]
def told(): return [f"{x['method']} {x['to']}" if "method" in x else x["to"] for x in seen() if x.get("right") and "to" in x]
def got(): return [json.loads(l) for l in open(GOT)]
def hook(url):                               # one is made and tried => what is written down of the answer, and all that was told and got meanwhile
    clear(); s, t = api("all", "POST", "repos/drew/talk/hooks", {"type": "forgejo", "config": {"url": url, "content_type": "json"}, "events": ["push"], "active": True}, status=False)
    if s != 201: return s, "", [], []
    id = json.loads(t)["id"]; api("all", "POST", f"repos/drew/talk/hooks/{id}/tests")
    for _ in range(150):
        a = db(f"SELECT response_content FROM hook_task WHERE hook_id = {id} ORDER BY id DESC LIMIT 1")
        if a: break
        time.sleep(.1)
    a = json.loads(a or "{}"); api("all", "DELETE", f"repos/drew/talk/hooks/{id}"); return a.get("status"), a.get("body"), told(), [x["path"] for x in got()]
def bring(url, name, **k): clear(); return api("all", "POST", "repos/migrate", {"clone_addr": url, "repo_name": name, **k}, status=False)
quiet_words = (WORD, urllib.parse.quote(WORD), b64("porter:" + WORD))
def quiet(where):
    r = subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True); t = r.stdout + r.stderr + db("SELECT coalesce(response_content, '') || coalesce(request_content, '') FROM hook_task") + "".join(page("drew", p)[1] for p in ("/admin/config", "/admin/config/settings", "/admin/notices"))
    is_("the password is told nowhere: " + where, [], [w_ for w_ in quiet_words if w_ in t])

# [proxy] for all hosts, and what may be asked as it is without settings, and one domain by its name
ALL = f"[proxy]\nPROXY_ENABLED = true\nPROXY_URL = http://{ME}127.0.0.1:18100\nPROXY_HOSTS = **\n"
up(ALL + "[webhook]\nALLOWED_HOST_LIST = external, *.named.test\nDELIVER_TIMEOUT = 10\n[migrations]\nALLOWED_DOMAINS = external, *.named.test\nALLOW_UNENCRYPTED = true\nMAX_ATTEMPTS = 1\n")
is_("a name that is allowed, in the open: the proxy looks it up", (200, ["POST http://ok.named.test/ok/1?a=b"], ["/ok/1?a=b"]), (lambda r: (r[0], r[2], r[3]))(hook("http://ok.named.test/ok/1?a=b")))
is_("the other server isn't told the password", False, any(k.lower() == "proxy-authorization" for x in got() for k, _ in x["headers"]))
is_("a name found here: a tunnel to the address that was looked at", (200, ["CONNECT 203.0.113.7:80"], ["/ok/2"]), (lambda r: (r[0], r[2], r[3]))(hook("http://pinned.test/ok/2")))
is_("nor in a tunnel", (False, ["pinned.test"]), (any(k.lower() == "proxy-authorization" for x in got() for k, _ in x["headers"]), [v for x in got() for k, v in x["headers"] if k.lower() == "host"]))
is_("an address", (200, ["POST http://203.0.113.7/ok/3"], ["/ok/3"]), (lambda r: (r[0], r[2], r[3]))(hook("http://203.0.113.7/ok/3")))
is_("TLS to a name found here", (200, ["CONNECT 203.0.113.7:443"], ["/ok/4"]), (lambda r: (r[0], r[2], r[3]))(hook("https://pinned.test/ok/4"))); is_("TLS is spoken with the other server, by its name", [("pinned.test", True)], [(x["tls"], x["fine"]) for x in seen() if "tls" in x])
is_("TLS to a name that is allowed", (200, ["CONNECT ok.named.test:443"], ["/ok/5"]), (lambda r: (r[0], r[2], r[3]))(hook("https://ok.named.test/ok/5")))
r = hook("https://other.named.test/ok/6"); is_("a certificate for others", (0, ["CONNECT other.named.test:443"], []), (r[0], r[2], r[3]))
r = hook("https://203.0.113.7/ok/6"); is_("or for no address", (0, []), (r[0], r[3]))
for u in ("http://unknown.test/x", "https://unknown.test/x", "http://named.test/x", "http://inside.test/x", "https://inside.test/x", "http://half.test/x", "http://meta.test/latest/meta-data", "http://10.1.2.3/x", "http://169.254.169.254/x", "http://192.168.0.1:3128/x", "http://127.0.0.1:18100/x", "http://127.0.0.1:18090/x", "http://localhost/x", "http://0.0.0.0/x", "http://2130706433/x", "http://[::1]/x", "http://[::ffff:10.0.0.1]/x", "http://ok.named.test@10.1.2.3/x"):
    r = hook(u); is_("never through the proxy: " + u, (True, [], []), (r[0] in (0, 422, 400), r[2], r[3]))
r = hook("http://ok.named.test/inside"); is_("nor by a redirect", (0, ["POST http://ok.named.test/inside"], ["/inside"]), (r[0], r[2], r[3])); r = hook("http://pinned.test/other"); is_("nor to this machine", (0, ["CONNECT 203.0.113.7:80"], ["/other"]), (r[0], r[2], r[3]))
for u in ("https://unknown.test/drew/sample.git", "https://inside.test/drew/sample.git", "https://half.test/x.git", "https://10.1.2.3/x.git", "http://169.254.169.254/x", "http://localhost:3000/drew/sample.git", "http://127.0.0.1:18100/x.git"):
    is_("nothing is brought from " + u, (422, []), (bring(u, "bad")[0], told()))
s, t = bring("https://code.named.test/drew/sample.git", "bad"); is_("git asks for a certificate that somebody vouches for", (False, ["CONNECT code.named.test:443"]), (s == 201, sorted(set(told())))); is_("and tells no password", [], [x for x in quiet_words if x in t])
s, t = bring("http://code.named.test/drew/sample.git", "came-1"); is_("git by a name", (201, ["CONNECT code.named.test:80"]), (s, sorted(set(told()))))
s, t = bring("http://code.pinned.test/drew/sample.git", "came-2"); is_("git by the address that was looked at", (201, ["CONNECT 203.0.113.9:80"]), (s, sorted(set(told())))); refs = lambda r: sh(f"git -C drew/{r}.git for-each-ref refs/heads refs/tags"); is_("all of it came", (True, refs("sample"), "0"), (refs("sample") != "", refs("came-2"), db("SELECT is_empty FROM repository WHERE lower_name = 'came-2'")))
s, t = bring("http://code.named.test/drew/secret.git", "came-3", auth_username="drew", auth_password=w.PASS, private=True); is_("with a password for the other server", 201, s)
s, t = bring(f"http://code.named.test/", "came-4", service="gitea"); is_("an address without a repository", True, s in (400, 422, 500))
s, t = bring("http://code.pinned.test/drew/talk", "came-5", service="forgejo", issues=True, labels=True, auth_token=TOKENS["all"]); is_("issues come along, asked by the proxy too", (201, True), (s, "CONNECT 203.0.113.9:80" in told()))
quiet("[proxy]")

# whom blocked addresses are named for, isn't given names
up(ALL + "[migrations]\nALLOWED_DOMAINS = *\nBLOCKED_DOMAINS = 10.0.0.0/8\nALLOW_UNENCRYPTED = true\n")
is_("a name nobody here knows", (422, []), (bring("http://code.named.test/drew/sample.git", "bad")[0], told())); is_("one that leads to them", (422, []), (bring("http://blocked.named.test/x.git", "bad")[0], told())); is_("one that doesn't, by its address", (201, ["CONNECT 203.0.113.9:80"]), (bring("http://code.pinned.test/drew/sample.git", "came")[0], sorted(set(told()))))

# what is allowed on this machine is this machine's, not the proxy's
up(ALL + "[webhook]\nALLOWED_HOST_LIST = loopback\n"); is_("this machine, directly", (200, [], ["/ok/1"]), (lambda r: (r[0], r[2], r[3]))(hook("http://127.0.0.1:18090/ok/1"))); is_("and no other", (0, [], []), (lambda r: (r[0], r[2], r[3]))(hook("http://pinned.test/ok/1")))

# SOCKS5
up(ALL.replace("http://", "socks5://").replace("18100", "18101") + "[webhook]\nALLOWED_HOST_LIST = external, *.named.test\n[migrations]\nALLOW_UNENCRYPTED = true\nSKIP_TLS_VERIFY = true\n")
for u, to in (("http://ok.named.test/ok/1", "ok.named.test:80"), ("https://ok.named.test/ok/1", "ok.named.test:443"), ("https://pinned.test/ok/1", "203.0.113.7:443"), ("http://pinned.test:8080/ok/1", "203.0.113.7:8080")): is_("SOCKS5: " + u, (200, [to], ["/ok/1"]), (lambda r: (r[0], r[2], r[3]))(hook(u)))
is_("git by SOCKS5, with TLS", (201, ["203.0.113.9:443"]), (bring("https://code.pinned.test/drew/sample.git", "came")[0], sorted(set(told())))); is_("inside, neither", (0, [], []), (lambda r: (r[0], r[2], r[3]))(hook("http://inside.test/x"))); quiet("SOCKS5")

# a proxy that lets nobody through, isn't there or can't be used: nothing goes past it
for what, url in (("a wrong password", "http://porter:wrong-Word@127.0.0.1:18100"), ("none", "http://127.0.0.1:18100"), ("a wrong password for SOCKS5", "socks5://porter:wrong-Word@127.0.0.1:18101"), ("none for SOCKS5", "socks5://127.0.0.1:18101"), ("nobody there", f"http://{ME}127.0.0.1:18199"), ("no such proxy", f"http://{ME}proxy.invalid:1"), ("TLS to the proxy", f"https://{ME}127.0.0.1:18100"), ("no address", f"{ME}127.0.0.1:18100")):
    up(f"[proxy]\nPROXY_ENABLED = true\nPROXY_URL = {url}\nPROXY_HOSTS = **\n[webhook]\nALLOWED_HOST_LIST = external\n[migrations]\nALLOW_UNENCRYPTED = true\n")
    r = hook("https://pinned.test/ok/1"); is_(what + ": a webhook doesn't arrive", (0, [], []), (r[0], r[2], r[3])); is_(what + ": it is said without the password", (True, False), ("proxy" in (r[1] or ""), "wrong-Word" in (r[1] or "")))
    s, t = bring("http://code.pinned.test/drew/sample.git", "bad"); is_(what + ": nor does git", (False, [], "0"), (s == 201, told(), db("SELECT count(*) FROM repository WHERE lower_name = 'bad'"))); is_("nor is it told", [], [x for x in (*quiet_words, "wrong-Word") if x in t]); quiet(what)
    if what in ("TLS to the proxy", "no address"): is_(what + ": the log says so at the start", True, (lambda p: "PROXY_URL can't be used" in p.stdout + p.stderr)(subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True)))

# webhooks with a proxy of their own; all else by the environment's
up("[webhook]\nPROXY_URL = http://127.0.0.1:18102\nPROXY_HOSTS = *.named.test\nALLOWED_HOST_LIST = external, *.named.test\n[migrations]\nALLOW_UNENCRYPTED = true\n[security]\nPASSWORD_CHECK_PWN = true\n[git.timeout]\nMIGRATE = 5\n", ca=False,
   HTTP_PROXY=f"http://{ME}127.0.0.1:18100", NO_PROXY="none.test,.pinned.test", FORGERBIL_PWNED="http://pwned.test/range/")
hook("http://ok.named.test/ok/1"); is_("their own", ["open"], [x["proxy"] for x in seen()]); hook("http://pinned.test/ok/1"); is_("the environment's for the rest", [("http", "CONNECT")], [(x["proxy"], x["method"]) for x in seen()])
clear(); page(None, "/user/sign_up", {"user_name": "ann", "email": "ann@example.test", "password": "ann-Pass-1x", "retype": "ann-Pass-1x"}); is_("whether a password is known is asked there too", ["GET"], [x["method"] for x in seen() if x.get("to", "").startswith("http://pwned.test/range/")])
is_("NO_PROXY counts for git", (False, []), (bring("http://code.pinned.test/drew/sample.git", "bad")[0] == 201, told())); quiet("the environment")
up("[migrations]\nALLOW_UNENCRYPTED = true\n[webhook]\nALLOWED_HOST_LIST = external\nDELIVER_TIMEOUT = 2\n", ca=False, http_proxy="127.0.0.1:18102")
is_("git looks at the environment without [proxy]", (201, ["CONNECT 203.0.113.9:80"]), (bring("http://code.pinned.test/drew/sample.git", "came")[0], sorted(set(told())))); r = hook("http://pinned.test/ok/1"); is_("webhooks don't", [], r[2])
while helpers: h = helpers.pop(); h.stdin.close(); h.wait()
done()
