#!/usr/bin/env python3
"""proxy-writes.py [-v]: webhooks and repositories brought here by way of proxies, beside Forgejo: what each server's proxies are asked, what arrives at the other
end, and what the server says of it. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/proxy.ini; not on the dev server, whose
network is this machine's. Hosts end in .test and are known to the proxies only (proxies.py). Half a minute."""
import collections, importlib.util, json, os, re, subprocess, sys, tempfile, time, urllib.error, urllib.request
sys.dont_write_bytecode = True; HERE = os.path.dirname(os.path.abspath(__file__))
s = importlib.util.spec_from_file_location("writes", HERE + "/writes.py"); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
import base64
AUTH = "Basic " + base64.b64encode(f"drew:{w.PASS}".encode()).decode(); CONTAINER = {w.REF: "forgerbil-ref-copy", w.OURS: "forgerbil-dev"}; verbose = "-v" in sys.argv
work = tempfile.TemporaryDirectory(dir=w.SCRATCH, prefix="proxy-"); D = work.name; running = []; tried = bad = 0
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-batch", "-days", "2", "-subj", "/CN=x.test", "-keyout", D + "/key", "-out", D + "/crt"], check=True, capture_output=True); open(D + "/pem", "w").write(open(D + "/key").read() + open(D + "/crt").read())
for n, c in enumerate(CONTAINER.values()):
    pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
    if own: sys.exit("this needs the image: tools/serve.sh image")
    for a in (["receiver.py", f"{D}/got{n}"], ["proxies.py", f"{D}/seen{n}", D + "/pem", "3000"]): open(a[1], "w").close(); running.append(subprocess.Popen(["podman", "unshare", "nsenter", "-t", pid, "-n", sys.executable, "-I", HERE + "/" + a[0], *a[1:]], stdin=subprocess.PIPE))
time.sleep(1.5)
def api(base, method, path, fields=None):
    try: r = urllib.request.urlopen(urllib.request.Request(f"{base}/api/v1/{path}", None if fields is None else json.dumps(fields).encode(), {"Content-Type": "application/json", "Authorization": AUTH}, method=method), timeout=60)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.read().decode("utf8", "replace")
def lines(name, n): return [json.loads(l) for l in open(f"{D}/{name}{n}")]
def clear():
    for x in ("got0", "got1", "seen0", "seen1"): open(f"{D}/{x}", "w").close()
def asked(n): return collections.OrderedDict.fromkeys(f"{x['proxy']} {x.get('method', 'connect')} {x.get('to')} {x['right']}" for x in lines("seen", n) if "proxy" in x)
def compare(name, a, b):                     # Forgejo's first
    global tried, bad; tried += 1
    if a != b: bad += 1; print(f"DIFFERS {name}:\n   Forgejo {a}\n   port    {b}", flush=True)
    elif verbose: print(f"same    {name}: {a}")
def hook(url):
    clear(); out = []
    for n, base in enumerate(CONTAINER):
        s_, t = api(base, "POST", "repos/drew/talk/hooks", {"type": "forgejo", "config": {"url": url, "content_type": "json"}, "events": ["push"], "active": True}); id = json.loads(t).get("id"); api(base, "POST", f"repos/drew/talk/hooks/{id}/tests")
    end = time.time() + 6; time.sleep(1)
    while time.time() < end and not all(lines("got", n) for n in (0, 1)): time.sleep(.2)
    for n in (0, 1): out.append((list(asked(n)), [(x["method"], x["path"], [v for k, v in x["headers"] if k.lower() == "host"], sorted(k.lower() for k, _ in x["headers"] if k.lower().startswith("proxy"))) for x in lines("got", n)]))
    compare("webhook " + url, *out)
for u in ("http://a.socks.test/ok/1", "https://a.socks.test/ok/2", "http://a.socks.test:8080/ok/3", "http://127.0.0.1:18090/ok/4"): hook(u)
def bring(url, name, **k):
    clear(); out = []
    for n, base in enumerate(CONTAINER):
        s_, t = api(base, "POST", "repos/migrate", {"clone_addr": url, "repo_name": name, **k}); h = api(base, "GET", f"repos/drew/{name}/branches")
        if n == 0 and s_ == 422 and h[0] == 200 and json.loads(h[1]) == []: h = (404, "")   # Forgejo leaves an empty repository behind when it fails, the port nothing
        out.append((s_, sorted({re.sub(r"^http (?!CONNECT)\w+ .*", "http in the open", x) for x in asked(n)}), sorted((b["name"], b["commit"]["id"]) for b in json.loads(h[1])) if h[0] == 200 else h[0]))
    once = "http CONNECT code.all.test:443 False"   # Forgejo's git asks without the password first, the port's sends it at once
    if once in out[0][1] and once not in out[1][1]: out[0][1].remove(once)
    compare("bringing " + url, *out)
bring("https://code.all.test/drew/sample.git", "brought"); bring("https://code.all.test/drew/none.git", "bad")
bring("https://203.0.113.9/drew/sample.git", "bad")   # an address that isn't allowed
for p in running: p.stdin.close(); p.wait()
print(f"{tried} compared, {bad} differ"); sys.exit(bad > 0)
