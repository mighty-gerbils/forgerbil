#!/usr/bin/env python3
"""proxies.py log pem forge-port: proxies for proxy-writes.py and proxy-refusals.py, run inside a container's network beside receiver.py: each writes down
what it is asked, a line of JSON each. 18100: HTTP, for porter only; 18101: SOCKS5, for porter only; 18102: HTTP, for everybody. Whatever they are asked for
is on this machine: port 443 leads to 18443, which speaks TLS with the certificate in pem, all else to receiver.py (18090); "code." and 203.0.113.9 to the
forge there. So a name or address that nobody has is as good as any."""
import base64, json, os, socket, socketserver, ssl, struct, sys, threading
NAME, WORD = "porter", "prox-Secret 1"
FORGE = {"203.0.113.9"}
def pour(a, b):
    try:
        while (d := a.recv(65536)): b.sendall(d)
    except (OSError, ValueError): pass
    for s in (a, b):
        try: s.shutdown(socket.SHUT_RDWR)
        except OSError: pass
def both(a, b): t = threading.Thread(target=pour, args=(a, b), daemon=True); t.start(); pour(b, a); t.join(); a.close(); b.close()
def target(host, port): return socket.create_connection(("127.0.0.1", 18443 if port == 443 else forge if host in FORGE or host.startswith("code.") else 18090), 10)
def exactly(s, n):
    d = b""
    while len(d) < n:
        if not (x := s.recv(n - len(d))): raise OSError("short")
        d += x
    return d
class Http(socketserver.BaseRequestHandler):
    def handle(self):
        s = self.request; s.settimeout(60); head = b""
        while not head.endswith(b"\r\n\r\n"):
            if len(head) > 65536 or not (x := s.recv(1)): return
            head += x
        first, *rest = head.decode("latin1").split("\r\n"); method, to, _ = first.split(" "); says = [l[21:] for l in rest if l.lower().startswith("proxy-authorization: ")]
        right = not self.server.closed or says == ["Basic " + base64.b64encode(f"{NAME}:{WORD}".encode()).decode()]
        note(proxy=self.server.name, method=method, to=to, right=right, host=next((l[6:] for l in rest if l.lower().startswith("host: ")), None))
        if not right: s.sendall(b"HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"x\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"); return
        if method == "CONNECT":
            host, port = to.rsplit(":", 1); t = target(host, int(port)); s.sendall(b"HTTP/1.1 200 Connection established\r\nX-More: y\r\n\r\n")
        else:
            host, _, path = to.split("://", 1)[1].partition("/"); h, _, p = host.partition(":"); t = target(h, int(p or 80))
            t.sendall("\r\n".join([f"{method} /{path} HTTP/1.1", *[l for l in rest if not l.lower().startswith("proxy-")]]).encode("latin1"))
        both(s, t)
class Socks(socketserver.BaseRequestHandler):
    def handle(self):
        s = self.request; s.settimeout(60)
        try:
            _, n = exactly(s, 2); ways = exactly(s, n)
            if 2 not in ways: note(proxy="socks", right=False); s.sendall(b"\5\xff"); return
            s.sendall(b"\5\2"); exactly(s, 1); u = exactly(s, exactly(s, 1)[0]); p = exactly(s, exactly(s, 1)[0]); right = (u, p) == (NAME.encode(), WORD.encode()); s.sendall(b"\1" + (b"\0" if right else b"\1"))
            if not right: note(proxy="socks", right=False); return
            _, _, _, kind = exactly(s, 4); host = {1: lambda: socket.inet_ntoa(exactly(s, 4)), 3: lambda: exactly(s, exactly(s, 1)[0]).decode(), 4: lambda: socket.inet_ntop(socket.AF_INET6, exactly(s, 16))}[kind](); port, = struct.unpack(">H", exactly(s, 2))
            note(proxy="socks", right=True, kind=kind, to=f"{host}:{port}"); t = target(host, port); s.sendall(b"\5\0\0\3\4name\0\1"); both(s, t)   # bound to a name: odd, but allowed
        except OSError: pass
class Tls(socketserver.BaseRequestHandler):  # TLS taken off, then to the forge or to receiver.py
    def handle(self):
        asked = []; c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(pem); c.sni_callback = lambda sock, name, ctx: asked.append(name)
        try: s = c.wrap_socket(self.request, server_side=True)
        except (OSError, ssl.SSLError) as e: note(tls=(asked or [None])[0], fine=False); return
        name = (asked or [None])[0]; note(tls=name, fine=True); t = socket.create_connection(("127.0.0.1", forge if (name or "").startswith("code.") else 18090), 10)
        up = threading.Thread(target=pour_up, args=(s, t), daemon=True); up.start()
        try:
            while (d := t.recv(65536)): s.sendall(d)
            s.unwrap()
        except (OSError, ssl.SSLError, ValueError): pass
        for x in (s, t): x.close()
def pour_up(a, b):
    try:
        while (d := a.recv(65536)): b.sendall(d)
    except (OSError, ssl.SSLError, ValueError): pass
if __name__ == "__main__":
    log = open(sys.argv[1], "a"); pem = sys.argv[2]; forge = int(sys.argv[3]); lock = threading.Lock(); threading.Thread(target=lambda: (sys.stdin.read(), os._exit(0)), daemon=True).start()   # ends with the test
    def note(**k):
        with lock: log.write(json.dumps(k) + "\n"); log.flush()
    class S(socketserver.ThreadingTCPServer):
        allow_reuse_address = True; daemon_threads = True
        def handle_error(self, *a): pass
    for port, kind, name, closed in ((18100, Http, "http", True), (18101, Socks, "socks", True), (18102, Http, "open", False), (18443, Tls, "tls", False)):
        s = S(("127.0.0.1", port), kind); s.name, s.closed = name, closed; threading.Thread(target=s.serve_forever, daemon=True).start()
    note(ready=True); threading.Event().wait()
