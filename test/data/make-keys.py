#!/usr/bin/env python3
"""make-keys.py: SSH keys on the reference (localhost:3017), for test/git/ssh.sh and ssh-writes.py. Run once, after make-orgs.py. The private halves
stay in ~/.cache/forgerbil-scratch/keys: test data only. drew: rsa and ed25519; robin and kim: ed25519; deploy keys of drew/secret, one that only reads."""
import base64, json, os, subprocess, sys, urllib.error, urllib.request
B = "http://localhost:3017/api/v1"; K = os.path.expanduser("~/.cache/forgerbil-scratch/keys"); os.makedirs(K, 0o700, exist_ok=True)
def key(name, *kind):
    if not os.path.exists(f"{K}/{name}"): subprocess.run(["ssh-keygen", "-q", "-N", "", "-C", name + "@test", "-f", f"{K}/{name}", "-t", *(kind or ["ed25519"])], check=True)
    return open(f"{K}/{name}.pub").read().strip()
def add(who, path, **body):
    r = urllib.request.Request(B + path, json.dumps(body).encode(), {"Authorization": "Basic " + base64.b64encode(f"{who}:reference-Pass1".encode()).decode(), "Content-Type": "application/json"})
    try: print(path, body["title"], json.load(urllib.request.urlopen(r, timeout=60))["id"])
    except urllib.error.HTTPError as e: print(path, body["title"], e.code, e.read()[:150])
add("drew", "/user/keys", title="drew's old", key=key("drew-rsa", "rsa", "-b", "3072")); add("drew", "/user/keys", title="drew's", key=key("drew")); add("robin", "/user/keys", title="robin's", key=key("robin")); add("kim", "/user/keys", title="kim's", key=key("kim"))
add("drew", "/repos/drew/secret/keys", title="only reads", key=key("reader"), read_only=True); add("drew", "/repos/drew/secret/keys", title="writes", key=key("writer"), read_only=False); key("stranger")
