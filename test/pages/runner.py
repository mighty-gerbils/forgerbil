"""runner.py: a runner of workflows for the tests: it speaks the runners' protocol (Connect with protobuf, runner/v1/messages.proto) and the
artifacts' two (v3 and v4), but runs nothing: a test says how each job goes."""
import json, struct, urllib.error, urllib.parse, urllib.request
# number: (name, type); type: int, str, bytes, bool, a message as a dict, [type]: many, {type}: a map of texts
TIME = {1: ("s", "int"), 2: ("n", "int")}
VALUE = {1: ("null", "int"), 2: ("number", "double"), 3: ("string", "str"), 4: ("bool", "bool")}
FIELDS = {1: ("fields", ["map", VALUE])}; VALUE[5] = ("struct", FIELDS); VALUE[6] = ("list", {1: ("values", [VALUE])})
RUNNER = {1: ("id", "int"), 2: ("uuid", "str"), 3: ("token", "str"), 4: ("name", "str"), 5: ("status", "int"), 8: ("version", "str"), 9: ("labels", ["str"]), 10: ("ephemeral", "bool")}
NEED = {1: ("outputs", ["map", "str"]), 2: ("result", "int")}
TASK = {1: ("id", "int"), 2: ("workflow_payload", "str"), 3: ("context", FIELDS), 4: ("secrets", ["map", "str"]), 6: ("needs", ["map", NEED]), 7: ("vars", ["map", "str"])}
STEP = {1: ("id", "int"), 2: ("result", "int"), 3: ("started_at", TIME), 4: ("stopped_at", TIME), 5: ("log_index", "int"), 6: ("log_length", "int")}
STATE = {1: ("id", "int"), 2: ("result", "int"), 3: ("started_at", TIME), 4: ("stopped_at", TIME), 5: ("steps", [STEP])}
CALLS = {
  "Register": ({1: ("name", "str"), 2: ("token", "str"), 5: ("version", "str"), 6: ("labels", ["str"]), 7: ("ephemeral", "bool")}, {1: ("runner", RUNNER)}),
  "Declare": ({1: ("version", "str"), 2: ("labels", ["str"])}, {1: ("runner", RUNNER)}),
  "FetchTask": ({1: ("tasks_version", "int"), 2: ("task_capacity", "int")}, {1: ("task", TASK), 2: ("tasks_version", "int"), 3: ("additional_tasks", [TASK])}),
  "FetchSingleTask": ({1: ("tasks_version", "int"), 2: ("handle", "str")}, {1: ("tasks_version", "int"), 2: ("task", TASK)}),
  "UpdateTask": ({1: ("state", STATE), 2: ("outputs", ["map", "str"])}, {1: ("state", STATE), 2: ("sent_outputs", ["str"])}),
  "UpdateLog": ({1: ("task_id", "int"), 2: ("index", "int"), 3: ("rows", [{1: ("time", TIME), 2: ("content", "str")}]), 4: ("no_more", "bool")}, {1: ("ack_index", "int")}),
  "UpdateStepSummary": ({1: ("task_id", "int"), 2: ("summaries", [{1: ("step_number", "int"), 2: ("content", "str")}])}, {})}
def varint(n):
    n &= (1 << 64) - 1; out = b""
    while n > 127: out += bytes([n & 127 | 128]); n >>= 7
    return out + bytes([n])
def one(k, t, v):
    if t in ("int", "bool"): return varint(k << 3) + varint(int(v))
    b = v.encode() if isinstance(v, str) else v if isinstance(v, bytes) else encode(t, v); return varint(k << 3 | 2) + varint(len(b)) + b
def encode(schema, v):
    out = b""
    for k, (name, t) in schema.items():
        x = v.get(name)
        if x is None: continue
        if isinstance(t, list) and t[0] == "map": out += b"".join(one(k, {1: ("k", "str"), 2: ("v", t[1])}, {"k": a, "v": b}) for a, b in x.items())
        elif isinstance(t, list): out += b"".join(one(k, t[0], y) for y in x)
        elif x or isinstance(t, dict): out += one(k, t, x)
    return out
def decode(schema, b):
    out = {name: {} if isinstance(t, list) and t[0] == "map" else [] for name, t in schema.values() if isinstance(t, list)}; i = 0
    def number():
        nonlocal i; n = s = 0
        while True:
            c = b[i]; i += 1; n |= (c & 127) << s; s += 7
            if c < 128: return n
    while i < len(b):
        key = number(); k, wire = key >> 3, key & 7
        if wire == 0: v = number()
        elif wire == 1: v = struct.unpack("<d", b[i:i + 8])[0]; i += 8
        elif wire == 2: n = number(); v = b[i:i + n]; i += n
        else: raise ValueError("wire type %d" % wire)
        if k not in schema: out[f"?{k}"] = v; continue
        name, t = schema[k]; many = isinstance(t, list); m = many and t[0] == "map"; t = t[-1] if many else t
        if m: e = decode({1: ("k", "str"), 2: ("v", t)}, v); out[name][e.get("k", "")] = e.get("v", {} if isinstance(t, dict) else ""); continue
        v = decode(t, v) if isinstance(t, dict) else v.decode("utf8", "replace") if t == "str" else bool(v) if t == "bool" else v - (1 << 64) if t == "int" and v >> 63 else v
        if many: out[name].append(v)
        else: out[name] = v
    return out
def plain(v):                                # google.protobuf.Struct as JSON
    if "fields" in v: return {k: plain(x) for k, x in v["fields"].items()}
    if "struct" in v: return plain(v["struct"])
    if "list" in v: return [plain(x) for x in v["list"].get("values", [])]
    return next((x for k, x in v.items() if k != "null"), None)
class Refused(Exception): pass
class Runner:
    def __init__(self, base, uuid="", token=""): self.base, self.uuid, self.token = base, uuid, token; self.version = 0
    def call(self, name, v, **headers):
        ask, answer = CALLS[name]; h = {"Content-Type": "application/proto", "Connect-Protocol-Version": "1", **headers}
        if self.uuid: h.update({"x-runner-uuid": self.uuid, "x-runner-token": self.token})
        try: r = urllib.request.urlopen(urllib.request.Request(f"{self.base}/api/actions/runner.v1.RunnerService/{name}", encode(ask, v), h), timeout=30)
        except urllib.error.HTTPError as e:
            t = e.read().decode("utf8", "replace")
            try: t = json.loads(t); t = f"{t.get('code')}: {t.get('message')}"
            except ValueError: pass
            raise Refused(f"{e.status} {t}")
        return decode(answer, r.read())
    def fetch(self, capacity=None):
        r = self.call("FetchTask", {"tasks_version": 0, **({"task_capacity": capacity} if capacity else {})}); return [x for x in [r.get("task"), *r["additional_tasks"]] if x]
    def log(self, task, index, lines, more=False, at=1700000000):   # lines: texts
        return self.call("UpdateLog", {"task_id": task, "index": index, "rows": [{"time": {"s": at + i, "n": 1000 * i}, "content": x} for i, x in enumerate(lines)], "no_more": not more})
    def state(self, task, result=0, steps=(), outputs=None, at=1700000000):   # steps: (result, first line, how many)
        return self.call("UpdateTask", {"state": {"id": task, "result": result, "started_at": {"s": at}, "stopped_at": {"s": at + 60} if result else None,
          "steps": [{"id": i, "result": r, "started_at": {"s": at + 5 * i}, "stopped_at": {"s": at + 5 * i + 4} if r else None, "log_index": a, "log_length": n} for i, (r, a, n) in enumerate(steps)]}, "outputs": outputs or {}})
def twirp(base, token, name, v):             # artifacts, v4
    try: r = urllib.request.urlopen(urllib.request.Request(f"{base}/twirp/github.actions.results.api.v1.ArtifactService/{name}", json.dumps(v).encode(), {"Content-Type": "application/json", "Authorization": "Bearer " + token}), timeout=30)
    except urllib.error.HTTPError as e: return e.status, e.read().decode("utf8", "replace")
    return r.status, json.loads(r.read())
def web(base, method, url, data=None, **headers):
    if not url.startswith("http"): url = base + url
    p = urllib.parse.urlsplit(url); url = base + p.path + ("?" + p.query if p.query else "")
    try: r = urllib.request.urlopen(urllib.request.Request(url, data, {k.replace("_", "-"): v for k, v in headers.items()}, method=method), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, dict(r.headers), r.read()
