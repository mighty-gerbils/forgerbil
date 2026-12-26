#!/usr/bin/env python3
"""incoming-writes.py [-v]: writes.py for mails that come in: answers to letters about issues, pull requests and remarks on lines, with files, quotes and
signatures, by the address or by References alone, and the address that ends the letters. Each server reads a mailbox of its own (test/mail/mailbox.py). After
tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/mail/incoming.ini."""
import atexit, email.message, email.policy, importlib.util, os, re, subprocess, sys, tempfile, time
sys.dont_write_bytecode = True
def load(name): s = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
h = load("hook-writes"); m = load("mail-writes"); w, sent, D, R, N, K, T, I, g = m.w, m.sent, m.D, m.R, m.N, m.K, m.T, m.I, m.g; boxes = {}; running = []; counts = {}
def listen(containers=None):
    for b in w.FOLDER: f = f"{m.p.work.name}/{w.FOLDER[b]}"; os.makedirs(f, exist_ok=True); subprocess.run(["git", "init", "-q", f])
    for b, c in (containers or h.CONTAINER).items():
        boxes[b] = d = tempfile.mkdtemp(dir=w.SCRATCH, prefix="mailbox-"); atexit.register(lambda d=d: subprocess.run(["rm", "-rf", d]))
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", c], capture_output=True, text=True, check=True).stdout.strip(); own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
        p = subprocess.Popen([*([] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]), sys.executable, "-I", os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/mail/mailbox.py", d], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); p.stdout.readline(); running.append(p)
atexit.register(lambda: [p.stdin.close() for p in running])
def log(base):
    try: return open(boxes[base] + "/log").read().split("\n")
    except OSError: return []
def put(base, raw):                          # a mail into the box => "gone", "read" or "never read"
    n = counts[base] = counts.get(base, 0) + 1; name = f"{n:03}.eml"
    if n == 1:
        for _ in range(300):
            if "IDLE" in log(base): break
            time.sleep(.1)
    open(f"{boxes[base]}/{name}.part", "wb").write(raw); os.rename(f"{boxes[base]}/{name}.part", f"{boxes[base]}/{name}")
    for _ in range(250):                      # finding what somebody wrote may take ten seconds (src/text/bounded.ss), more isn't allowed
        l = log(base)
        if "FETCH " + name in l and "IDLE" in l[l.index("FETCH " + name):]: return "gone" if "GONE " + name in l else "read"
        time.sleep(.1)
    return "never read"
def letter(base, to, about):                 # the last letter to somebody whose subject has these words
    l = [e for _, _, e, _ in g.letters(base) if to + "@" in (e["To"] or "") and about in str(email.header.make_header(email.header.decode_header(e["Subject"] or "")))]; return l[-1] if l else None
def answer(who, about, text="", html=None, files=(), to="Reply-To", raw=None, **headers):
    def step(base):
        e = letter(base, who, about)
        if e is None: return (0, None, None, "no letter")
        x = email.message.EmailMessage(policy=email.policy.SMTP); x["From"] = f"{who} <{who}@elsewhere.test>"; x["Subject"] = "Re: " + about; address = re.search(r"mailto:([^>]+)", e["List-Unsubscribe"])[1] if to == "no more" else e["Reply-To"]
        if to == "References": x["To"] = "somebody@example.test"; x["References"] = re.sub(r"\s+", " ", e["References"])
        elif to == "Delivered-To": x["To"] = "answers@example.test"; x["Delivered-To"] = address
        else: x["To"] = f'"The, forge" <{address}>'
        for k, v in headers.items(): x[k.replace("_", "-")] = v
        if html is not None and not text: x.set_content(html, subtype="html")
        else:
            x.set_content(text)
            if html is not None: x.add_alternative(html, subtype="html")
        for name, kind, b in files: a, c = kind.split("/"); x.add_attachment(b, maintype=a, subtype=c, filename=name)
        return (0, None, None, put(base, raw(x) if raw else x.as_bytes()))
    step.__doc__ = f"{who} answers {about!r}: {str(text)[:50]!r} {headers or ''} by {to}"; return step
def mails(base): r = m.mails(base); return (*r[:3], re.sub(r"\b[A-Z2-7]{80,}\b", "TOKEN", r[3]).replace(">, <", "> <"))   # Forgejo writes commas between references, which no program expects
mails.__doc__ = "the mails"
PNG = bytes.fromhex("89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c6360000002000001e221bc330000000049454e44ae426082")
QUOTE = "\n\nOn Fri, 25 Dec 2026 at 10:00, The Forge <forge@example.test> wrote:\n\n> A **remark**\n> more\n"
STEPS = [
  sent(K, T + "/action/watch"), sent(D, I + "/new", {"title": "To answer", "content": "What do you think, @robin and @kim?"}), mails,
  answer(R, "To answer", "I think **yes**." + QUOTE), mails, answer(R, "To answer", "Two\n\nparts\n\n-- \nRobin\nThe Forge Inc."), answer(R, "To answer", "Ünïcode and ☃, a long line " + "word " * 40 + "\n\nSent from my iPhone"), answer(K, "To answer", "", "<p>Only <b>HTML</b>, @drew</p><blockquote>old</blockquote>"),
  answer(K, "To answer", "Plain", "<p>And HTML</p>"), answer(R, "To answer", "By References", to="References"), answer(R, "To answer", "By Delivered-To", to="Delivered-To"),
  answer(R, "To answer", "With files", files=[("a.png", "image/png", PNG), ("notes.txt", "text/plain", b"notes\n"), ("bad.exe", "application/octet-stream", b"MZ\0\0")]), answer(R, "To answer", "", files=[("only.png", "image/png", PNG)]), answer(R, "To answer", ""), answer(R, "To answer", QUOTE),
  answer(R, "To answer", "I'm away", Auto_Submitted="auto-replied"), answer(R, "To answer", "No program", Auto_Submitted="no"), answer(R, "To answer", "Away", X_Autoreply="yes"), answer(R, "To answer", "Away", Precedence="auto_reply"), answer(R, "To answer", "Away", X_Autorespond="1"),
  answer(R, "To answer", "x" * 300000), mails,
  sent(D, I + "/41/lock", {"reason": "Spam"}), answer(K, "To answer", "Into a locked one"), answer(R, "To answer", "robin may"), sent(D, I + "/41/unlock"),
  answer(K, "To answer", to="no more"), sent(R, I + "/41/comments", {"content": "Kim doesn't hear this"}), mails, answer(K, "To answer", "But may still answer"), mails,
  m.remark(R, 30, 2, "On this line"), mails, answer(D, "(PR #30)", "An answer to the remark"), sent(R, T + "/pulls/30/files/reviews/submit", {"content": "All in all", "type": "comment", "commit_id": m.p.head_of("clean")}), mails, answer(D, "(PR #30)", "To the review"), mails,
]
if __name__ == "__main__": sys.exit(w.main(STEPS, ["issue", "comment", "attachment", "issue_watch", "notification", "review"], [I, I + "/41", T + "/pulls/30/files"], before=listen))
