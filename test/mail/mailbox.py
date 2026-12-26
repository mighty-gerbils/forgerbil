#!/usr/bin/env python3
"""mailbox.py <folder>: a mail server with one mailbox, by IMAP, for tests, inside a container's network at 127.0.0.1:18143: the mails are the files
<folder>/*.eml by name, <folder>/log says what was asked. User answers, password: pass "word" \\. It ends when its standard input does."""
import glob, os, re, socketserver, sys, threading, time
F = sys.argv[1]; box, seen, lock = [], set(), threading.Lock()   # box: names, in the order they came
def look():
    with lock:
        for n in sorted(glob.glob(F + "/*.eml")):
            if n not in box and n not in seen: box.append(n)
        return len(box)
def log(s): open(F + "/log", "a").write(s + "\n")
class H(socketserver.StreamRequestHandler):
    def say(self, s): self.wfile.write((s if isinstance(s, bytes) else s.encode()) + b"\r\n"); self.wfile.flush()
    def line(self):
        out = b""
        while True:
            l = self.rfile.readline()
            if not l: raise EOFError
            l = l.rstrip(b"\r\n"); m = re.search(rb"\{(\d+)(\+?)\}$", l)
            if not m: return (out + l).decode("utf8", "replace")
            if not m[2]: self.say("+ go on")
            out += l[:m.start()] + b'"' + self.rfile.read(int(m[1])).replace(b"\\", b"\\\\").replace(b'"', b'\\"') + b'"'
    def handle(self):
        gone = set(); within = False; self.say("* OK ready")
        try:
            while True:
                tag, _, rest = self.line().partition(" "); word, _, more = rest.partition(" "); word = word.upper(); ok = lambda: self.say(f"{tag} OK done")
                if word == "CAPABILITY": self.say("* CAPABILITY IMAP4rev1 IDLE"); ok()
                elif word == "LOGIN":
                    a = [re.sub(r"\\(.)", r"\1", x or y) for x, y in re.findall(r'"((?:[^"\\]|\\.)*)"|(\S+)', more)]; within = a == ["answers", 'pass "word" \\']; log("LOGIN " + ("ok" if within else "refused")); ok() if within else self.say(f"{tag} NO no")
                elif word == "LOGOUT": self.say("* BYE"); ok(); return
                elif not within: self.say(f"{tag} NO sign in first")
                elif word == "SELECT": n = look(); self.say(f"* {n} EXISTS"); self.say("* 0 RECENT"); self.say(f"* OK [UIDVALIDITY 1] ok"); self.say(r"* FLAGS (\Seen \Deleted)"); self.say(f"{tag} OK [READ-WRITE] done")
                elif word == "SEARCH":
                    look(); most = int((re.search(r"SMALLER (\d+)", more) or [0, 10**9])[1]); self.say("* SEARCH" + "".join(f" {i + 1}" for i, n in enumerate(box) if n not in seen and os.path.getsize(n) < most)); ok()
                elif word == "FETCH":
                    nums, _, what = more.partition(" "); l = [i for r in nums.split(",") for a, _, b in [r.partition(":")] for i in range(int(a), int(b or a) + 1)]
                    for i in l:
                        b = open(box[i - 1], "rb").read(); seen.add(box[i - 1]); log("FETCH " + os.path.basename(box[i - 1])); self.wfile.write(b"* %d FETCH (BODY[] {%d}\r\n" % (i, len(b)) + b + b")\r\n")
                    ok()
                elif word == "STORE":
                    nums = more.split(" ")[0]; gone |= {box[i - 1] for r in nums.split(",") for a, _, b in [r.partition(":")] for i in range(int(a), int(b or a) + 1)}; ok()
                elif word == "EXPUNGE":
                    for n in sorted(gone): i = box.index(n); box.remove(n); os.rename(n, n + ".gone"); log("GONE " + os.path.basename(n)); self.say(f"* {i + 1} EXPUNGE")
                    gone = set(); ok()
                elif word == "IDLE":
                    self.say("+ idling"); log("IDLE"); n = len(box); done = threading.Event()
                    def tell():
                        k = n
                        while not done.is_set():
                            m = look()
                            if m != k: k = m; self.say(f"* {k} EXISTS")
                            time.sleep(.1)
                    t = threading.Thread(target=tell, daemon=True); t.start(); self.line(); done.set(); t.join(); ok()
                else: ok()
        except (EOFError, OSError): pass
class S(socketserver.ThreadingTCPServer): allow_reuse_address = daemon_threads = True
s = S(("127.0.0.1", 18143), H); threading.Thread(target=s.serve_forever, daemon=True).start(); print("ready", flush=True); sys.stdin.read()
