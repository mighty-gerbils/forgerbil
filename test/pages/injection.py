#!/usr/bin/env python3
"""injection.py: the port's rendering of the hostile READMEs (drew/markdown, 08 to 23), looked over by another HTML parser."""
import re, sys, urllib.request
from html.parser import HTMLParser
bad = 0
BANNED = {"script", "style", "iframe", "object", "embed", "form", "base", "meta", "link", "noscript", "math", "template", "textarea", "title", "xmp", "foreignobject", "use", "font", "center"}
class Look(HTMLParser):
    def __init__(self, name): super().__init__(convert_charrefs=True); self.name = name; self.tags = 0
    def handle_starttag(self, tag, attrs):
        global bad; self.tags += 1
        for k, v in attrs:
            v = re.sub(r"[\x00-\x20]", "", v or "").lower()
            if k.startswith("on") or k in ("srcdoc", "formaction", "action", "xlink:href", "srcset") or (k in ("href", "src", "cite") and re.match(r"(javascript|vbscript|data):", v)) or (k == "style" and not re.fullmatch(r"(background-)?color:[#\w(),.%]+", v)) or (k == "id" and not re.match(r"(user-content-|fn(ref)?:)", v)):
                bad += 1; print(f"FAILED  {self.name}: <{tag} {k}={v!r}>")
        if tag in BANNED: bad += 1; print(f"FAILED  {self.name}: <{tag}>")
for n in "08-html 11-escape 20-xss-tags 21-xss-attrs 22-xss-svg 23-xss-parse 03-images 07-notes".split():
    s = urllib.request.urlopen(f"http://localhost:3018/drew/markdown/src/branch/main/{n}").read().decode(); i = s.index('<div class="file-view markup markdown">'); j = s.index("<footer", i)
    p = Look(n); p.feed(s[i:j]); p.close(); print(f"looked at {n}: {p.tags} tags")
print("ok" if not bad else f"{bad} FAILED"); sys.exit(bad > 0)
