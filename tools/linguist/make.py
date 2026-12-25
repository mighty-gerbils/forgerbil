#!/usr/bin/env python3
"""make.py <go-enry's folder> > data/linguist.ss: which file is in which language (github/linguist's tables, by way of go-enry), as one datum."""
import re, sys
D = sys.argv[1] + "/data/"
def text(n): return open(D + n + ".go", encoding="utf-8").read()
def q(s): return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t") + '"'
STR = r'"((?:[^"\\]|\\.)*)"'
def go(s): return s.replace('\\"', '"').replace("\\\\", "\\")
def lists(n): return [(go(k), [go(x) for x in re.findall(STR, v)]) for k, v in re.findall(r'^\t' + STR + r':\s*\{(.*)\},$', text(n), re.M)]
def pairs(n): return [(go(a), go(b)) for a, b in re.findall(r'^\t' + STR + r':\s*' + STR + ',$', text(n), re.M)]
out = ["; Made by tools/linguist/make.py out of go-enry 2.9.6 (Apache-2.0; its tables come from github/linguist, MIT). Not written by hand."]
def table(name, rows): out.append("(%s" % name); out.extend(rows); out.append(")")
out.append("(")
for name in ("extension", "filename", "interpreter"):
    l = lists(name); assert len(l) > 100, name
    table(name, ["(%s %s)" % (q(k), " ".join(map(q, v))) for k, v in l])
for name in ("alias", "groups"):
    l = pairs(name); assert len(l) > 50, name
    table(name, ["(%s . %s)" % (q(a), q(b)) for a, b in l])
kinds = {"1": "data", "2": "programming", "3": "markup", "4": "prose"}
l = re.findall(r'^\t' + STR + r':\s*(\d),$', text("type"), re.M); assert len(l) > 500
table("type", ["(%s . %s)" % (q(go(a)), kinds[b]) for a, b in l])
def patterns(n, stop=None):
    t = text(n); t = t[:t.index(stop)] if stop else t
    return re.findall(r'regex\.MustCompile\(`([^`]*)`\)', t)
table("vendor", [q(p) for p in patterns("vendor", "// FastVendorMatcher")])
table("documentation", [q(p) for p in patterns("documentation")])
# the rules by content: rule.And(rule.MatchingLanguages("X"), …)
t = text("content"); at = t.index("{", t.index("ContentHeuristics = map")) + 1
TOK = re.compile(r'\s*(rule\.(And|Or|Not|Always|MatchingLanguages)\(|regex\.(MustCompileMultiline|MustCompileRuby|MustCompile)\(|`([^`]*)`|' + STR + r'|&Heuristics\{|[:,(){}+])')
def token():
    global at
    m = TOK.match(t, at); assert m, t[at:at + 80]; at = m.end(); return m
def peek(): return TOK.match(t, at).group(1)
def value():
    global at
    m = token(); w = m.group(1)
    if m.group(2) == "MatchingLanguages":
        l = []
        while True:
            m = token()
            if m.group(1) == ")": return "(" + " ".join(l) + ")"
            if m.group(1) != ",": l.append(q(go(m.group(5))))
    if m.group(2):
        l = []
        while True:
            if peek() == ")": token(); return "(%s %s)" % (m.group(2).lower(), " ".join(l))
            if peek() == ",": token(); continue
            l.append(value())
    if m.group(3):
        p = ""
        while True:
            x = token()
            if x.group(1) == ")": break
            if x.group(4) is not None: p += x.group(4)
            elif x.group(5) is not None: p += go(x.group(5))
        return "#f" if m.group(3) == "MustCompileRuby" else q(("(?m)" if m.group(3).endswith("Multiline") else "") + p)
    raise SystemExit("what is " + w)
rows = []
while True:
    m = token()
    if m.group(1) == "}": break
    if m.group(1) == ",": continue
    ext = go(m.group(5)); assert token().group(1) == ":"; assert token().group(1) == "&Heuristics{"
    l = []
    while True:
        if peek() == "}": token(); break
        if peek() == ",": token(); continue
        l.append(value())
    rows.append("(%s %s)" % (q(ext), " ".join(l)))
assert len(rows) > 80
table("content", rows)
out.append(")")
print("\n".join(out))
