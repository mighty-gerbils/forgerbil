#!/usr/bin/env python3
"""issuer.py: another server that signs tokens, for tests, inside a container's network: https://127.0.0.1:18443, with the certificate <folder>/issuer.pem. It
gives the files below <folder>/web as they are (<name>.leads holds where it leads instead) and notes each address asked in <folder>/asked. It ends when its
standard input does."""
import http.server, os, ssl, sys, threading, time
folder = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(folder + "/asked", "a") as f: f.write(self.path + "\n")
        p = folder + "/web" + self.path
        if ".." in p: return self.send_error(400)
        if os.path.exists(p + ".leads"): self.send_response(302); self.send_header("Location", open(p + ".leads").read()); self.send_header("Content-Length", "0"); return self.end_headers()
        if os.path.exists(p + ".slow"): time.sleep(8)
        if not os.path.isfile(p): return self.send_error(404)
        b = open(p, "rb").read(); self.send_response(200); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 18443), H); c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(folder + "/issuer.pem"); s.socket = c.wrap_socket(s.socket, server_side=True, do_handshake_on_connect=False)
threading.Thread(target=s.serve_forever, daemon=True).start(); print("ready", flush=True); sys.stdin.read()
