#!/usr/bin/env python3
"""measure.py: pages a second and memory, real Forgejo (3017) and the port (3018), the same way: 8 connections, 4 seconds a page."""
import http.client, multiprocessing as mp, subprocess, sys, time
PAGES = ["/user/login", "/drew/sample", "/assets/css/index.css"]
def one(a):
    port, path, seconds = a; c = http.client.HTTPConnection("127.0.0.1", port); end = time.perf_counter() + seconds; n = 0; times = []
    while (t := time.perf_counter()) < end:
        c.request("GET", path, headers={"Accept": "text/html"}); r = c.getresponse(); r.read()
        if r.status != 200: raise SystemExit(f"{port}{path}: {r.status}")
        times.append(time.perf_counter() - t); n += 1
    return n, times
def memory(name):
    pids = subprocess.run(["podman", "top", name, "hpid"], capture_output=True, text=True).stdout.split()[1:]; total = 0
    for p in pids:
        try: total += sum(int(l.split()[1]) for l in open(f"/proc/{p}/smaps_rollup") if l.startswith("Pss:"))
        except OSError: total += sum(int(l.split()[1]) for l in open(f"/proc/{p}/status") if l.startswith("VmRSS:"))
    return total / 1024
if __name__ == "__main__":
    ours = sys.argv[1] if len(sys.argv) > 1 else "forgerbil-dev"
    with mp.Pool(8) as pool:
        for name, port in (("forgerbil-ref", 3017), (ours, 3018)):
            print(f"{name}: {memory(name):.0f} MB before")
            for path in PAGES:
                pool.map(one, [(port, path, .5)] * 8); r = pool.map(one, [(port, path, 4)] * 8); t = sorted(x for _, l in r for x in l)
                print(f"  {path}: {sum(n for n, _ in r) / 4:.0f} a second, half within {t[len(t)//2]*1000:.1f} ms, 99% within {t[len(t)*99//100]*1000:.1f} ms")
            print(f"  {memory(name):.0f} MB after")
