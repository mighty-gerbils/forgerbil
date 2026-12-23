#!/usr/bin/env python3
"""make-empty.py: drew/empty and drew/hollow, repositories without a commit, on the reference (localhost:3017): one gets its first file by the
API, the other by a push."""
import base64, json, urllib.error, urllib.request
h = {"Authorization": "Basic " + base64.b64encode(b"drew:reference-Pass1").decode(), "Content-Type": "application/json"}
for name in ("empty", "hollow"):
  try: print(urllib.request.urlopen(urllib.request.Request("http://localhost:3017/api/v1/user/repos", json.dumps({"name": name, "description": "Nothing here yet"}).encode(), h), timeout=30).status)
  except urllib.error.HTTPError as e: print(e.code, "(409: it is there already)")
