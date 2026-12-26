#!/usr/bin/env python3
"""edges-writes.py [-v]: writes.py for what app.ini says of the edges: headers for other sites' scripts, pictures by way of a camo server, files shown
by other programs and what the sanitizer lets through besides. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/edges.ini."""
import base64, importlib.util, json, os, re, sys, urllib.error, urllib.request
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
m = load("settings-writes"); x = load("extras-writes"); w, D, R, N, api, get, KEPT = m.w, m.D, m.R, m.N, m.api, x.get, x.KEPT; T = "/drew/talk"
def hears(method, path, origin=None, asks=None, headers=None):
    def step(base):
        h = {k: v for k, v in (("Origin", origin), ("Access-Control-Request-Method", asks), ("Access-Control-Request-Headers", headers)) if v is not None}
        try: r = w.visitor().open(urllib.request.Request(base + path, headers=h, method=method, data=b"" if method == "POST" else None), timeout=30)
        except urllib.error.HTTPError as e: r = e
        return (r.status if asks or method != "OPTIONS" else None, None, None, "".join(sorted(f"{k}: {v}\n" for k, v in r.headers.items() if k.startswith("Access-Control"))) + ("Vary: Origin" if any("Origin" in v for k, v in r.headers.items() if k == "Vary") else ""))
    step.__doc__ = f"{method} {path} from {origin}: {asks} {headers}"; return step
def shown(path, body):                       # as HTML, not JSON
    def step(base):
        q = urllib.request.Request(base + "/api/v1" + path, json.dumps(body).encode(), {"Content-Type": "application/json", "Authorization": "Basic " + base64.b64encode(f"{D}:{w.PASS}".encode()).decode()})
        try: r = urllib.request.urlopen(q, timeout=30)
        except urllib.error.HTTPError as e: r = e
        return (r.status, None, None, "\n".join(w.compare.pieces("text/html", r.read().replace(base.encode(), b"BASE"))))
    step.__doc__ = f"POST {path} {str(body)[:60]}"; return step
V = "/api/v1/version"; G, M, E = "https://good.test", "https://a.b.many.test", "https://evil.test"
PICTURES = """![a](http://outside.test/a.png) ![b](https://outside.test/b.png) ![c](here.png) ![d](/drew/talk/raw/branch/main/x.png) ![e](//outside.test/e.png)

<img src="http://outside.test/f.png?a=1&amp;b=2"> <img src="HTTP://outside.test/g.png"> <img src="data:image/png;base64,iVBORw0KGgo="> [![h](http://outside.test/h.png)](http://outside.test/)

<blink data-on="yes">on</blink> <blink data-on="maybe">off</blink> <span data-shout="x">shout</span> :smile:
"""
PAGE = """<h1>QUIET one</h1><p id="p">by @robin, see #2 and drew/talk#30</p><a href="other.shout">other</a> <a href="javascript:alert(1)">bad</a> <img src="x.png"><img src="http://outside.test/x.png"><script>alert(1)</script>
<span data-shout="loud" onclick="x()">QUIET</span> <blink data-on="no">no</blink> <img src="data:image/png;base64,iVBORw0KGgo="> SRC <table><tr><td style="color: red">cell</td></tr></table>
"""
WORDS = """[a](git://x.test/y) [b](weird:thing) [c](mailto:a@b.test) [d](HTTPS://x.test) [e](javascript:alert(1)) [f](Magnet:?xt=urn:x) [g](tel:123) [h](here.note) <weird:other> <git://x.test>

Costs $x^2$ and `$y$`, but not 5$.

$$
\\sum x
$$
"""
names = ("a.shout", "deep/b.sh.out", "c.plain", "d.framed", "deep/er/e e.framed", "f.asitis", "g.fails", "h.off", "UP.SHOUT")
STEPS = [
  *[hears("GET", V, o) for o in (None, G, M, E, "https://many.test", "http://good.test", "HTTPS://GOOD.TEST", "null", "https://good.test.evil.test")], hears("GET", "/api/v1/user", G), hears("GET", "/api/v1/repos/drew/none", G),
  *[hears("OPTIONS", V, *a) for a in ((G, "GET"), (G, "POST"), (G, "DELETE"), (E, "GET"), (None, "GET"), (G, "GET", "authorization"), (G, "GET", "X-One, x-forgejo-otp"), (G, "GET", "x-two"), (G, "GET", "origin"), (M, "OPTIONS"))],
  hears("OPTIONS", "/api/v1/repos/drew/talk/issues", G, "POST", "content-type"), hears("GET", "/assets/css/index.css", G), hears("GET", "/", G), hears("GET", T, G), hears("GET", "/login/oauth/keys", G), hears("OPTIONS", "/login/oauth/access_token", G, "POST"), hears("OPTIONS", "/login/oauth/access_token", G, "POST", "Authorization"),
  hears("GET", "/login/oauth/userinfo", G), hears("GET", "/attachments/none", G), hears("GET", "/user/login", G), *[hears("GET", T + ".git/info/refs?service=git-upload-pack", o) for o in (None, G, "https://git.test")], hears("OPTIONS", T + ".git/git-upload-pack", "https://git.test", "POST", "content-type"),
  api(D, "POST", "/repos/drew/talk/contents/pictures.md", {"content": w.b64(PICTURES) if hasattr(w, "b64") else __import__("base64").b64encode(PICTURES.encode()).decode(), "message": "Pictures"}), get(N, T + "/src/branch/main/pictures.md"), api(D, "POST", "/repos/drew/talk/issues", {"title": "Pictures", "body": PICTURES}), get(N, T + "/issues/41"),
  shown("/markup", {"text": PAGE, "mode": "file", "filepath": "a.shout", "context": "/drew/talk", "branchpath": "branch/main"}),
  *[api(D, "POST", "/repos/drew/talk/contents/" + urllib.request.quote(n), {"content": __import__("base64").b64encode(PAGE.encode()).decode(), "message": "Add " + n}) for n in names],
  *[get(who, f"{T}/{k}/branch/main/{urllib.request.quote(n)}", KEPT) for who in (N,) for n in names for k in ("src", "render", "raw")], get(D, T + "/_new/main"), get(D, T + "/_edit/main/a.shout"),
  shown("/markdown", {"text": WORDS, "mode": "gfm", "context": "/drew/talk"}), *[x for n in ("a.note", "b.md") for x in (api(D, "POST", "/repos/drew/talk/contents/" + n, {"content": __import__("base64").b64encode(WORDS.encode()).decode(), "message": "Add " + n}), get(N, f"{T}/src/branch/main/{n}"))],
]
if __name__ == "__main__": sys.exit(w.main(STEPS, ["issue", "comment"], [T + "/issues"]))
