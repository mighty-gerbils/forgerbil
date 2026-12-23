#!/usr/bin/env python3
"""make-tokens.py: access tokens of different scopes on the reference (localhost:3017), for test/pages/api.py.
Kept in ~/.cache/forgerbil-scratch/tokens.json: test data only. What is there already isn't made again."""
import base64, json, os, urllib.request
REF = "http://localhost:3017/api/v1"; FILE = os.path.expanduser("~/.cache/forgerbil-scratch/tokens.json")
WANTED = {  # name: (user, scopes)
  "all": ("drew", ["all"]), "read-repo": ("drew", ["read:repository"]), "write-repo": ("drew", ["write:repository"]), "read-issue": ("drew", ["read:issue"]), "read-user": ("drew", ["read:user"]), "user-and-repo": ("drew", ["read:user", "read:repository"]),
  "public": ("drew", ["public-only", "read:repository", "read:issue", "read:user"]), "misc": ("drew", ["read:misc"]), "write-issue": ("drew", ["write:issue"]), "public-write": ("drew", ["public-only", "write:repository", "write:issue"]), "kim-all": ("kim", ["all"]), "read-org": ("drew", ["read:organization"]), "write-org": ("robin", ["write:organization"]), "notify": ("robin", ["read:notification"]), "robin-public": ("robin", ["public-only", "write:repository", "write:issue", "write:organization", "write:notification", "read:user"]), "robin-all": ("robin", ["all"]), "robin-public": ("robin", ["public-only", "read:repository", "read:issue", "read:user"])}
def ask(user, path, data=None):
    r = urllib.request.Request(REF + path, json.dumps(data).encode() if data else None, {"Authorization": "Basic " + base64.b64encode(f"{user}:reference-Pass1".encode()).decode(), "Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=30))
tokens = json.load(open(FILE)) if os.path.exists(FILE) else {}
for name, (user, scopes) in WANTED.items():
    if name not in tokens: tokens[name] = ask(user, f"/users/{user}/tokens", {"name": name, "scopes": scopes})["sha1"]
# one for a single repository: drew/secret (private), which "public only" would hide
if "one-repo" not in tokens:
    tokens["one-repo"] = ask("drew", "/users/drew/tokens", {"name": "one-repo", "scopes": ["read:repository", "read:issue"], "repositories": [{"owner": "drew", "name": "secret"}]})["sha1"]
if "one-write" not in tokens:
    tokens["one-write"] = ask("drew", "/users/drew/tokens", {"name": "one-write", "scopes": ["write:repository", "write:issue"], "repositories": [{"owner": "drew", "name": "secret"}]})["sha1"]
with open(os.open(FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f: json.dump(tokens, f, indent=1)
print(" ".join(tokens))
