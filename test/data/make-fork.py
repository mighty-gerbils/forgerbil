#!/usr/bin/env python3
"""make-fork.py: robin's fork of drew/talk on the reference, with a branch "from-fork" of two commits. Run once, after make-issues.py."""
import base64, json, os, subprocess, tempfile, urllib.request
BASE = "http://localhost:3017"; WHO = "robin:reference-Pass1"
r = urllib.request.Request(BASE + "/api/v1/repos/drew/talk/forks", data=b"{}", method="POST", headers={"Content-Type": "application/json", "Authorization": "Basic " + base64.b64encode(WHO.encode()).decode()})
print(json.load(urllib.request.urlopen(r))["full_name"])
with tempfile.TemporaryDirectory(dir=os.path.expanduser("~/.cache/forgerbil-scratch")) as d:
    env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_AUTHOR_NAME="Robin", GIT_AUTHOR_EMAIL="robin@example.com", GIT_COMMITTER_NAME="Robin", GIT_COMMITTER_EMAIL="robin@example.com", GIT_AUTHOR_DATE="2026-12-20T10:00:00+0100", GIT_COMMITTER_DATE="2026-12-20T10:00:00+0100")
    git = lambda *a: subprocess.run(["git", "-C", d, *a], check=True, env=env)
    git("clone", "-q", f"http://{WHO}@localhost:3017/robin/talk.git", "."); git("checkout", "-q", "-b", "from-fork")
    for n in (1, 2):
        open(f"{d}/fork-{n}.txt", "w").write(f"From the fork, {n}\n"); git("add", "."); git("commit", "-q", "-m", f"Fork, part {n}\n\nWith some words.")
    git("push", "-q", "origin", "from-fork")
