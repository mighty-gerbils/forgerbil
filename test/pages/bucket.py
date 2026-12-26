#!/usr/bin/env python3
"""bucket.py: an S3 for the tests, as much of it as Forgejo's client and ours ask for; it checks every signature and what was signed, and fails when told to.
`bucket.py serve <folder> [region]` listens at localhost:19000; objects lie in <folder>/<bucket>/, their keys escaped. Bucket(container, folder) starts one in
a container's own network, where the servers' app.ini (storage.ini) looks for it. /_seen, /_uploads, /_rules: for the tests, not signed."""
import base64, calendar, hashlib, hmac, http.server, json, os, re, shutil, socketserver, subprocess, sys, threading, time, urllib.parse
PORT = 19000; KEY, SECRET = "a-key-for-tests", "a-secret/for+tests"; q = lambda s: urllib.parse.quote(s, safe="-_.~"); sha = lambda b: hashlib.sha256(b).hexdigest()
def signature(day, region, at, asked):
    k = ("AWS4" + SECRET).encode()
    for x in (day, region, "s3", "aws4_request"): k = hmac.new(k, x.encode(), hashlib.sha256).digest()
    return hmac.new(k, f"AWS4-HMAC-SHA256\n{at}\n{day}/{region}/s3/aws4_request\n{sha(asked.encode())}".encode(), hashlib.sha256).hexdigest()
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"; seen = []; uploads = {}; rules = []; lock = threading.Lock(); folder = region = ""
    def log_message(self, *a): pass
    def answer(self, status, body=b"", most=None, **h):
        self.send_response(status)
        for k, v in {"Content-Length": len(body), **{k.replace("_", "-"): v for k, v in h.items()}}.items(): self.send_header(k, str(v))
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(body if most is None else body[:most])
        if most is not None: self.close_connection = True
    def wrong(self, status, code, more=""): self.answer(status, f"<?xml version=\"1.0\"?><Error><Code>{code}</Code><Message>{code} &amp; no more</Message>{more}</Error>".encode(), Content_Type="application/xml")
    def fine(self, xml): self.answer(200, ('<?xml version="1.0" encoding="UTF-8"?>' + xml).encode(), Content_Type="application/xml")
    def body(self):
        n = self.headers.get("Content-Length"); b = self.rfile.read(int(n)) if n else b""
        if len(b) < int(n or 0): raise ConnectionError("cut off")   # who sends stopped half way, as Forgejo does when the hash is wrong: nothing is kept
        if not self.headers.get("x-amz-content-sha256", "").startswith("STREAMING-"): return b
        out = b""; at = 0                    # as Go's client sends over HTTP: in signed pieces
        while b:                             # nothing at all: an empty file
            end = b.index(b"\r\n", at); size = int(b[at:end].split(b";")[0], 16); at = end + 2
            if not size: return out
            out += b[at:at + size]; at += size + 2
        return out
    def refused(self, path, query, body):    # => why, or None
        l = [tuple((x.split("=", 1) + [""])[:2]) for x in query.split("&") if x]; given = dict((k, urllib.parse.unquote(v)) for k, v in l)
        if "X-Amz-Signature" in given:
            who, day, region = given["X-Amz-Credential"].split("/")[:3]; names = given["X-Amz-SignedHeaders"]; at = given["X-Amz-Date"]; mine = given["X-Amz-Signature"]; payload = "UNSIGNED-PAYLOAD"
            l = [x for x in l if x[0] != "X-Amz-Signature"]; late = time.time() > calendar.timegm(time.strptime(at, "%Y%m%dT%H%M%SZ")) + int(given["X-Amz-Expires"])
        else:
            m = re.fullmatch(r"AWS4-HMAC-SHA256 Credential=([^/]+)/(\d{8})/([^/]+)/s3/aws4_request, ?SignedHeaders=([^,]+), ?Signature=([0-9a-f]{64})", self.headers.get("Authorization") or "")
            if not m: return "AccessDenied"
            who, day, region, names, mine = m.groups(); at = self.headers["x-amz-date"]; payload = self.headers["x-amz-content-sha256"]; late = abs(time.time() - calendar.timegm(time.strptime(at, "%Y%m%dT%H%M%SZ"))) > 900
            if re.fullmatch("[0-9a-f]{64}", payload) and payload != sha(body): return "XAmzContentSHA256Mismatch"
            if not {"host", "x-amz-date", "x-amz-content-sha256"} <= set(names.split(";")): return "AccessDenied"
        asked = "\n".join([self.command, path, "&".join(f"{k}={v}" for k, v in sorted(l)), *[f"{n}:{' '.join((self.headers.get(n) or '').split())}" for n in names.split(";")], "", names, payload])
        if who != KEY: return "InvalidAccessKeyId"
        if late: return "RequestTimeTooSkewed"
        if not hmac.compare_digest(mine, signature(day, region, at, asked)): return "SignatureDoesNotMatch"
        return "AuthorizationHeaderMalformed" if self.region and region != self.region else None
    def do(self):
        path, _, query = self.path.partition("?"); given = dict(urllib.parse.parse_qsl(query, keep_blank_values=True))
        try: body = self.body()
        except (OSError, ValueError): self.close_connection = True; return
        if path == "/_seen": return self.answer(200, json.dumps(H.seen).encode())
        if path == "/_uploads": return self.answer(200, json.dumps(sorted(H.uploads)).encode())
        if path == "/_rules": H.rules[:] = json.loads(body); H.seen.clear(); return self.answer(200)
        line = f"{self.command} {urllib.parse.unquote(self.path)}"; how = None
        with H.lock:
            H.seen.append(line)
            for r in H.rules:
                if r["times"] and re.search(r["match"], line): r["times"] -= 1; how = r["how"]; break
        if how == "cut": self.close_connection = True; return
        if isinstance(how, int): return self.wrong(how, "InternalError" if how >= 500 else "AccessDenied")
        if isinstance(how, str) and how.startswith("slow"): time.sleep(float(how[4:]))
        why = self.refused(path, query, body)
        if why: H.seen.append("refused: " + why); return self.wrong(400 if why == "AuthorizationHeaderMalformed" else 403, why, f"<Region>{self.region}</Region>" if self.region else "")
        if self.headers.get("Content-MD5") and self.headers["Content-MD5"] != base64.b64encode(hashlib.md5(body).digest()).decode(): return self.wrong(400, "BadDigest")
        bucket, _, key = urllib.parse.unquote(path[1:]).partition("/"); folder = f"{self.folder}/{q(bucket)}"; there = os.path.isdir(folder)
        self.on_object(folder, key, given, body, how) if key and there else self.on_bucket(folder, there, given, how) if not key else self.wrong(404, "NoSuchBucket")
    def on_bucket(self, folder, there, given, how):   # how: "short": there is more, and no word of how to get it
        if "location" in given: return self.fine(f'<LocationConstraint xmlns="http://s3.amazonaws.com/doc/2006-03-01/">{self.region}</LocationConstraint>')
        if self.command == "PUT": os.makedirs(folder, exist_ok=True); return self.answer(200)
        if not there: return self.wrong(404, "NoSuchBucket")
        if self.command == "HEAD": return self.answer(200)
        if "versioning" in given: return self.fine('<VersioningConfiguration xmlns="http://s3.amazonaws.com/doc/2006-03-01/"/>')
        if given.get("list-type") != "2": return self.wrong(501, "NotImplemented")
        l = [k for k in sorted(urllib.parse.unquote(n) for n in os.listdir(folder) if not n.endswith("~")) if k.startswith(given.get("prefix", "")) and k > given.get("continuation-token", "")]; most = 3   # small pages, so that who asks has to go on
        esc = q if given.get("encoding-type") == "url" else lambda s: s.replace("&", "&amp;").replace("<", "&lt;")
        self.fine("<ListBucketResult>" + ("<EncodingType>url</EncodingType>" if given.get("encoding-type") == "url" else "") + f"<IsTruncated>{str(len(l) > most or how == 'short').lower()}</IsTruncated><KeyCount>{len(l[:most])}</KeyCount>" + (f"<NextContinuationToken>{l[most - 1].replace('&', '&amp;').replace('<', '&lt;')}</NextContinuationToken>" if len(l) > most and how != "short" else "")
                  + "".join(f"<Contents><Key>{esc(k)}</Key><LastModified>2026-01-01T00:00:00.000Z</LastModified><ETag>&quot;x&quot;</ETag><Size>{os.path.getsize(folder + '/' + q(k))}</Size></Contents>" for k in l[:most]) + "</ListBucketResult>")
    def on_object(self, folder, key, given, body, how):
        file = f"{folder}/{q(key)}"; tag = lambda b: f'"{hashlib.md5(b).hexdigest()}"'
        def keep(b):
            aside = f"{file}.{threading.get_ident()}~"; open(aside, "wb").write(b); os.replace(aside, file)
        if self.command == "POST" and "uploads" in given:
            i = hashlib.md5(os.urandom(9)).hexdigest(); H.uploads[i] = {}; return self.fine(f"<InitiateMultipartUploadResult><Bucket>x</Bucket><Key>x</Key><UploadId>{i}</UploadId></InitiateMultipartUploadResult>")
        if "uploadId" in given:
            parts = H.uploads.get(given["uploadId"])
            if parts is None: return self.wrong(404, "NoSuchUpload")
            if self.command == "PUT": parts[int(given["partNumber"])] = body; return self.answer(200, ETag=tag(body))
            if self.command == "DELETE": del H.uploads[given["uploadId"]]; return self.answer(204)
            l = [(int(n), t.replace("&quot;", '"').replace("&#34;", '"')) for n, t in re.findall(r"<PartNumber>(\d+)</PartNumber>.*?<ETag>(.*?)</ETag>", body.decode(), re.S)] or [(int(n), t.replace("&#34;", '"').replace("&quot;", '"')) for t, n in re.findall(r"<ETag>(.*?)</ETag>.*?<PartNumber>(\d+)</PartNumber>", body.decode(), re.S)]
            if [n for n, _ in l] != sorted(parts) or any(t.strip('"') != tag(parts[n]).strip('"') for n, t in l): return self.wrong(400, "InvalidPart")
            if any(len(parts[n]) < 5 << 20 for n, _ in l[:-1]): return self.wrong(400, "EntityTooSmall")
            b = b"".join(parts[n] for n, _ in l); keep(b); del H.uploads[given["uploadId"]]; return self.fine(f"<CompleteMultipartUploadResult><Bucket>x</Bucket><Key>x</Key><ETag>{tag(b)}</ETag></CompleteMultipartUploadResult>")
        if self.command == "PUT": keep(body); return self.answer(200, ETag=tag(body))
        if self.command == "DELETE": os.path.exists(file) and os.remove(file); return self.answer(204)
        if not os.path.exists(file): return self.wrong(404, "NoSuchKey")
        b = open(file, "rb").read(); h = {"ETag": tag(b), "Last_Modified": self.date_time_string(int(os.path.getmtime(file))), "Accept_Ranges": "bytes", "Content_Type": given.get("response-content-type", "application/octet-stream")}
        if "response-content-disposition" in given: h["Content_Disposition"] = given["response-content-disposition"]
        m = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range") or ""); most = None
        if m:
            start, end = int(m[1]), min(int(m[2] or len(b)), len(b) - 1)
            if start >= len(b): return self.wrong(416, "InvalidRange")
            h["Content_Range"] = f"bytes {start}-{end}/{len(b)}"; b = b[start:end + 1]
        if how == "half": most = len(b) // 2
        self.answer(206 if m else 200, b, most, **h)
    do_GET = do_HEAD = do_PUT = do_POST = do_DELETE = do
class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True; allow_reuse_address = True; request_queue_size = 64
    def handle_error(self, request, address):   # who asked hung up: nothing to say
        if not isinstance(sys.exc_info()[1], ConnectionError): super().handle_error(request, address)
class Bucket:
    def __init__(self, container, folder, region="", fresh=True):
        self.folder = folder
        if fresh: shutil.rmtree(folder, ignore_errors=True)
        os.makedirs(folder, exist_ok=True)
        pid = subprocess.run(["podman", "inspect", "-f", "{{.State.Pid}}", container], capture_output=True, text=True, check=True).stdout.strip()
        own = subprocess.run(["podman", "unshare", "readlink", f"/proc/{pid}/ns/net"], capture_output=True, text=True).stdout.strip() == os.readlink("/proc/self/ns/net")
        self.inside = [] if own else ["podman", "unshare", "nsenter", "-t", pid, "-n"]
        self.p = subprocess.Popen([*self.inside, sys.executable, "-I", os.path.abspath(__file__), "serve", folder, region], stdout=subprocess.PIPE, stdin=subprocess.PIPE, text=True)
        if self.p.stdout.readline() != "ready\n": raise SystemExit("FAILED: no S3 in the network of " + container)
    def curl(self, *a, input=None): return subprocess.run([*self.inside, "curl", "-s", *a], capture_output=True, input=input).stdout
    def ask(self, name): return json.loads(self.curl(f"http://localhost:{PORT}/_{name}"))
    def rules(self, *l): self.curl("--data-binary", "@-", f"http://localhost:{PORT}/_rules", input=json.dumps([{"match": m, "how": h, "times": n} for m, h, n in l]).encode())   # what was seen is forgotten too
    def objects(self): return {urllib.parse.unquote(n): (os.path.getsize(f), sha(open(f, "rb").read())) for d, _, l in os.walk(self.folder) for n in l if not n.endswith("~") for f in [d + "/" + n]}
    def stop(self): self.p.stdin.close(); self.p.wait(10)
# rows without their objects, and objects without a row, among the kinds of which a row says what there has to be. db: asks the server's database, one column
MUST = {"attachments": "SELECT substr(CAST(uuid AS TEXT), 1, 1) || '/' || substr(CAST(uuid AS TEXT), 2, 1) || '/' || uuid FROM attachment WHERE coalesce(external_url, '') = ''", "lfs": "SELECT DISTINCT substr(oid, 1, 2) || '/' || substr(oid, 3, 2) || '/' || substr(oid, 5) FROM lfs_meta_object",
  "packages": "SELECT substr(hash_sha256, 1, 2) || '/' || substr(hash_sha256, 3, 2) || '/' || hash_sha256 FROM package_blob", "avatars": """SELECT DISTINCT avatar FROM "user" WHERE use_custom_avatar AND avatar <> ''""", "repo-avatars": "SELECT avatar FROM repository WHERE avatar <> ''"}
MAY = {**MUST, "avatars": """SELECT DISTINCT avatar FROM "user" WHERE avatar <> ''"""}   # a drawn one is made when somebody asks for it
def loose(db, keys):
    named = lambda l: {f"{a}/{x}" for a, s in l.items() for x in db(s).split()}
    return {"no object: " + x for x in named(MUST) - set(keys)} | {"no row: " + x for x in {x for x in keys if x.split("/")[0] in MUST} - named(MAY)}
AREAS = "attachments lfs avatars repo-avatars packages actions_log actions_artifacts".split()
def seed(data, folder):                     # what lay in a server's data folder, as objects: the names are the same. Its files belong to the container's users
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder + "/kept"); subprocess.run(["podman", "unshare", sys.executable, "-I", os.path.abspath(__file__), "seed", data, folder + "/kept"], check=True)
if __name__ == "__main__" and sys.argv[1:2] == ["serve"]:
    H.folder, H.region = sys.argv[2], (sys.argv[3:] or [""])[0]; s = S(("0.0.0.0", PORT), H); threading.Thread(target=s.serve_forever, daemon=True).start(); print("ready", flush=True); sys.stdin.read()   # ends with who started it
if __name__ == "__main__" and sys.argv[1:2] == ["seed"]:
    data, to = sys.argv[2:]
    for area in [*AREAS, "repo-archive"]:   # rows say of archives too that they are ready: without them Forgejo answers 500
        for d, _, l in os.walk(f"{data}/{area}"):
            for n in l: shutil.copyfile(f"{d}/{n}", f"{to}/{q(os.path.relpath(f'{d}/{n}', data))}")
