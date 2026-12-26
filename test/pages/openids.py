"""openids.py [log]: a provider of OpenID 2 and addresses that name it, for tests, inside a container's network: 127.0.0.1:18092, and 127.0.0.2:18092 for one that
isn't to be asked. What it was asked goes into the log. It ends when its standard input does. The test plays the browser: answer() is what the provider would send along."""
import datetime, hashlib, http.server, itertools, os, sys, threading, urllib.parse
AT = "http://127.0.0.1:18092"; OP = AT + "/op"; OTHER = "http://127.0.0.2:18092"; V2 = "http://specs.openid.net/auth/2.0"; count = itertools.count(); LOG = None
SIGNED = "signed op_endpoint claimed_id identity return_to response_nonce assoc_handle ns.sreg sreg.nickname sreg.email".split()
def seal(f): return hashlib.sha256(("known to the provider only\n" + "\n".join(k + ":" + f.get("openid." + k, "") for k in f.get("openid.signed", "").split(","))).encode()).hexdigest()
def now(ago=0): return (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(seconds=ago)).strftime("%Y-%m-%dT%H:%M:%SZ")
def answer(return_to, claimed, /, identity=None, nick="", email="", signed=SIGNED, **changes):   # changes: after it was signed; a name without "openid."
    f = {"openid.ns": V2, "openid.mode": "id_res", "openid.op_endpoint": OP, "openid.claimed_id": claimed, "openid.identity": identity or claimed, "openid.return_to": return_to, "openid.response_nonce": f"{now()}n{os.getpid()}x{next(count)}", "openid.assoc_handle": "h",
         "openid.ns.sreg": "http://openid.net/extensions/sreg/1.1", "openid.sreg.nickname": nick, "openid.sreg.email": email, **{"openid." + k: v for k, v in changes.pop("before", {}).items()}, "openid.signed": ",".join(signed)}
    f["openid.sig"] = seal(f); return {**f, **{"openid." + k: v for k, v in changes.items()}}
def xrds(kind, uri, local=""): return f'<?xml version="1.0"?><xrds:XRDS xmlns:xrds="xri://$xrds" xmlns="xri://$xrd*($v*2.0)"><XRD><Service priority="0"><Type>{V2}/{kind}</Type><URI>{uri}</URI>{f"<LocalID>{local}</LocalID>" if local else ""}</Service></XRD></xrds:XRDS>'
page = lambda head, body="": ("text/html; charset=utf-8", f"<!DOCTYPE html><html><head><title>x</title>{head}</head><body>{body}</body></html>")
link = lambda rel, to: f'<link rel="{rel}" href="{to}">'
class Provider(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def noted(self):
        if LOG: open(LOG, "a").write(f"{self.command} {self.headers.get('Host')} {self.path}\n")
    def say(self, status, kind, s, **h):
        b = s.encode(); self.send_response(status); self.send_header("Content-Type", kind); [self.send_header(k.replace("_", "-"), v) for k, v in h.items()]; self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        self.noted(); _, kind, who, *_ = (self.path.split("?")[0] + "//").split("/"); X = "application/xrds+xml"
        if kind == "": return self.say(200, X, xrds("server", OP))                                       # the provider's own address
        if kind == "html": return self.say(200, *page(link("openid2.provider", OP)))
        if kind == "xrds": return self.say(200, X, xrds("signon", OP))
        if kind == "head": return self.say(200, *page(""), X_XRDS_Location=f"{AT}/xrds/{who}")
        if kind == "meta": return self.say(200, *page(f'<meta http-equiv="X-XRDS-Location" content="{AT}/xrds/{who}">'))
        if kind == "own": return self.say(200, *page(link("openid2.provider", OP) + link("openid2.local_id", f"{AT}/html/{who}")))   # somebody's own page, that names their account
        if kind == "moved": return self.say(302, "text/plain", "", Location=f"{AT}/html/{who}")
        if kind == "body": return self.say(200, *page("", link("openid2.provider", OP)))                  # written by a guest
        if kind == "away": return self.say(302, "text/plain", "", Location=f"{OTHER}/html/{who}")
        if kind == "awayxrds": return self.say(200, *page(""), X_XRDS_Location=f"{OTHER}/xrds/{who}")
        if kind == "loop": return self.say(302, "text/plain", "", Location=self.path)
        if kind == "script": return self.say(200, *page(link("openid2.provider", "javascript:alert(1)")))
        if kind == "bomb": return self.say(200, X, '<!DOCTYPE x [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;">]><XRDS>&b;</XRDS>')
        if kind == "deep": return self.say(200, "text/html", "<html><head>" + "<svg>" * 60000)
        if kind == "big": return self.say(200, "text/html", "<html><head>" + "<!-- x -->" * 500000 + link("openid2.provider", OP))
        if kind == "lead": return self.say(200, *page(link("openid2.provider", AT + "/yes307")))
        self.say(404, "text/plain", "nothing here")
    def do_POST(self):
        self.noted(); f = dict(urllib.parse.parse_qsl(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode(), keep_blank_values=True))
        if self.path == "/yes307": return self.say(307, "text/plain", "", Location=AT + "/yes")
        right = self.path == "/yes" or (self.path == "/op" and f.get("openid.mode") == "check_authentication" and f.get("openid.sig") == seal(f)); self.say(200, "text/plain", f"ns:{V2}\nis_valid:{'true' if right else 'false'}\n")
if __name__ == "__main__":
    LOG = sys.argv[1] if len(sys.argv) > 1 else None
    class Web(http.server.ThreadingHTTPServer):
        def handle_error(self, *a): pass
    for a in ("127.0.0.1", "127.0.0.2"): threading.Thread(target=Web((a, 18092), Provider).serve_forever, daemon=True).start()
    print("ready", flush=True); sys.stdin.read(); os._exit(0)
