"""authenticator.py: a security key and a telephone with one-time codes, in software, for factor-writes.py and factor-refusals.py. Keys are openssl's."""
import base64, hashlib, hmac, json, os, struct, subprocess, tempfile, time
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode(); unb64 = lambda s: base64.urlsafe_b64decode(s + "=" * (-len(s) % 4)); sha = lambda b: hashlib.sha256(b).digest()
def cbor(x):
    def head(kind, n): return bytes([kind << 5 | n]) if n < 24 else bytes([kind << 5 | 24, n]) if n < 256 else bytes([kind << 5 | 25]) + struct.pack(">H", n)
    if isinstance(x, bool): return b"\xf5" if x else b"\xf4"
    if isinstance(x, int): return head(0, x) if x >= 0 else head(1, -1 - x)
    if isinstance(x, bytes): return head(2, len(x)) + x
    if isinstance(x, str): return head(3, len(x.encode())) + x.encode()
    if isinstance(x, dict): return head(5, len(x)) + b"".join(cbor(k) + cbor(v) for k, v in x.items())
    raise TypeError(x)
def openssl(*a, data=None): return subprocess.run(["openssl", *a], input=data, capture_output=True, check=True).stdout
def code(secret, step):
    h = hmac.new(base64.b32decode(secret), struct.pack(">Q", step), "sha1").digest(); o = h[19] & 15; return f"{(struct.unpack('>I', h[o:o + 4])[0] & 0x7fffffff) % 1000000:06}"
class Phone:                                 # gives each code once, as a careful person would
    def __init__(s, secret): s.secret, s.last = secret, 0
    def first(s): s.last = int(time.time()) // 30; return code(s.secret, s.last)   # to enroll with: Forgejo takes this one only; it is used up then
    def code(s):
        n = int(time.time()) // 30; step = max(s.last + 1, n - 1)
        while step > int(time.time()) // 30 + 1: time.sleep(.5)
        s.last = step; return code(s.secret, step)
class Key:                                   # kind: p256, ed25519 or rsa
    def __init__(s, kind="p256", flags=0x01, counts=True):
        s.kind, s.flags, s.counts, s.count, s.id, s.aaguid = kind, flags, counts, 0, os.urandom(32), bytes(range(16)); f, s.pem = tempfile.mkstemp(prefix="security-key-"); os.close(f)
        openssl("genpkey", "-out", s.pem, *{"p256": ["-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256"], "ed25519": ["-algorithm", "ed25519"], "rsa": ["-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048"]}[kind])
        der = openssl("pkey", "-in", s.pem, "-pubout", "-outform", "DER")
        s.cose = {"p256": lambda: {1: 2, 3: -7, -1: 1, -2: der[-64:-32], -3: der[-32:]}, "ed25519": lambda: {1: 1, 3: -8, -1: 6, -2: der[-32:]}, "rsa": lambda: {1: 3, 3: -257, -1: der[-261:-5], -2: b"\1\0\1"}}[kind]()
    def __del__(s): os.path.exists(s.pem) and os.unlink(s.pem)
    def data(s, site, more=b"", flags=0): s.count += s.counts; return sha(site.encode()) + bytes([s.flags | flags]) + struct.pack(">I", s.count if s.counts else 0) + more
    def client(s, kind, challenge, origin, more={}): return json.dumps({"type": kind, "challenge": challenge, "origin": origin, "crossOrigin": False, **more}).encode()
    # what a browser makes of the server's options; any part can be made wrong
    def register(s, options, origin, site="localhost", kind="webauthn.create", fmt="none", client={}, end=b"", **wrong):
        c = s.client(kind, options["publicKey"]["challenge"], origin, client); a = s.data(site, s.aaguid + struct.pack(">H", len(s.id)) + s.id + cbor(s.cose) + end, 0x40)
        return {"id": b64(s.id), "rawId": b64(s.id), "type": "public-key", "response": {"attestationObject": b64(cbor({"fmt": fmt, "attStmt": {}, "authData": a})), "clientDataJSON": b64(c)}, **wrong}
    def answer(s, options, origin, site="localhost", kind="webauthn.get", handle=b"", client={}, spoil=lambda sig: sig, end=b"", flags=0, **wrong):
        c = s.client(kind, options["publicKey"]["challenge"], origin, client); a = s.data(site, end, flags); text = a + sha(c)
        with tempfile.NamedTemporaryFile() as f:
            f.write(text); f.flush(); sig = openssl("pkeyutl", "-sign", "-inkey", s.pem, "-rawin", "-in", f.name) if s.kind == "ed25519" else openssl("dgst", "-sha256", "-sign", s.pem, f.name)
        return {"id": b64(s.id), "rawId": b64(s.id), "type": "public-key", "clientExtensionResults": {}, "response": {"authenticatorData": b64(a), "clientDataJSON": b64(c), "signature": b64(spoil(sig)), "userHandle": b64(handle)}, **wrong}
