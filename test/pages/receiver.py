#!/usr/bin/env python3
"""receiver.py log: a server for webhooks, run inside a container's network at 127.0.0.1:18090: writes down what it is asked, a line of JSON each."""
import http.server, json, os, sys, threading, time
class Hook(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def answer(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)); part = self.path.split("?")[0].split("/")[1]
        with lock: log.write(json.dumps({"method": self.command, "path": self.path, "headers": self.headers.items(), "body": body.decode("utf8", "replace")}) + "\n"); log.flush()
        if part == "slow": time.sleep(6)
        if part == "cut": self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 50\r\n\r\nshort"); self.close_connection = True; return
        if part == "drip":                   # an answer without an end, a byte at a time
            self.wfile.write(b"HTTP/1.1 200 OK\r\n\r\n")
            for _ in range(60): self.wfile.write(b"x"); self.wfile.flush(); time.sleep(.2)
            self.close_connection = True; return
        status, more, b = {"fail": (500, {}, b"it broke"), "empty": (204, {}, b""), "moved": (302, {"Location": "/ok/from-moved"}, b""), "kept": (307, {"Location": "http://127.0.0.1:18090/ok/from-kept"}, b""), "round": (302, {"Location": "/round"}, b""),
            "other": (302, {"Location": "http://localhost:18090/ok/other-host"}, b""), "inside": (302, {"Location": "http://10.0.0.1:18090/x"}, b""), "far": (302, {"Location": "file:///etc/passwd"}, b""), "big": (200, {}, b"y" * 3000000)}.get(part, (200, {"X-Two": "a", "x-odd-NAME": "b"}, "fine: <b>\u00fc</b>".encode()))
        self.send_response(status); [self.send_header(k, v) for k, v in more.items()]
        if status != 204: self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)
    do_GET = do_POST = do_PUT = answer
if __name__ == "__main__":
    lock = threading.Lock(); log = open(sys.argv[1], "a"); threading.Thread(target=lambda: (sys.stdin.read(), os._exit(0)), daemon=True).start()   # ends with the test
    class S(http.server.ThreadingHTTPServer):
        def handle_error(self, *a): pass
    S(("127.0.0.1", 18090), Hook).serve_forever()
