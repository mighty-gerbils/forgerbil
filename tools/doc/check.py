#!/usr/bin/env python3
"""check.py: every command of ours and every setting of app.ini that the manual names is there in the sources, or it says which not and ends with 1.
Links between pages are checked by `make doc` itself, which has to have run; those of the server's own pages here. A setting counts as there when the sources name it: this finds slips of the pen, not wrong meanings."""
import pathlib, re, sys
ROOT = pathlib.Path(__file__).resolve().parents[2]
sources = "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / "src").rglob("*.ss"))
readme = (ROOT / "README.md").read_text(encoding="utf-8")
begin, end = readme.index("## Installing it"), readme.index("## Speed")
texts = {p.relative_to(ROOT).as_posix(): p.read_text(encoding="utf-8") for p in sorted((ROOT / "docs").glob("*.md"))} | {"README.md": readme[begin:end]}
faults = []
def wrong(where, what): faults.append(f"{where}: {what}")

# commands: `forgerbil a b c --option`
help_text = re.search(r'\(def command-words "(.*?)"\)', sources, re.S)[1]
known = set(re.findall(r"[a-z][a-z0-9-]+", help_text)) | {"web", "help"}
options = set(re.findall(r'"([a-z][a-z0-9-]*[a-z0-9])"', sources)) | set(re.findall(r"--([a-z][a-z0-9-]+)", help_text)) | {"help", "version"}
tried = 0
for where, s in texts.items():
    fenced = re.findall(r"^ *```\w*\n(.*?)^ *```", s, re.S | re.M)
    code = [l for b in fenced for l in b.replace("\\\n", " ").splitlines()] + re.findall(r"`([^`\n]+)`", re.sub(r"^ *```.*?^ *```", "", s, flags=re.S | re.M))
    for l in code:
        for m in re.finditer(r"(?<![\w/=.-])(?:bin/)?forgerbil((?: +[a-z][a-z0-9-]*)+)([^;|#)]*)", l):
            words = [w for w in m[1].split() if w not in ("forgerbil", "forgejo")]
            before = l[:m.start()].split()
            if not words or (before and before[-1] in ("--name", "enable", "--now", "-f", "stop", "restart", "rm", "logs", "-u", "start")) or before[:2] == ["rc-service", "forgerbil"] or before[:1] == ["rc-service"]: continue
            tried += 1
            if not all(w in known for w in words[:2]): wrong(where, f"no command {' '.join(words)}")
            for o in re.findall(r"(?<!\S)--([a-z][a-z0-9-]+)", m[2]):
                if o not in options: wrong(where, f"no option --{o} of {' '.join(words)}")

# settings: in blocks of ini by section and key, elsewhere in backquotes by key
KEY = re.compile(r"[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+")
named = set(KEY.findall(sources))
def there(key):                                               # some are put together: MINIO_… in storage-settings.ss, …_URI in settings.ss
    return key in named or f'"{key}"' in sources or (key.startswith("MINIO_") and f'(of "{key[6:]}"' in sources) or (key.endswith("_URI") and there(key[:-4]))
environment = {"FORGERBIL_LISTEN", "FORGERBIL_CONFIG", "FORGERBIL_STOP_SECONDS", "GITEA_WORK_DIR", "FORGEJO_WORK_DIR", "GITEA_APP_INI", "SSL_CERT_FILE", "CRON_TZ"}
sections = set(re.findall(r'"([a-z_][a-z0-9_.-]*)\.(?:[A-Z][A-Z0-9_]*)?"', sources)) | set(re.findall(r'"([a-z_][a-z0-9_-]*)"', sources))
for where, s in texts.items():
    if "migrate-git" in where: continue                       # its own variables
    for block in re.findall(r"```ini\n(.*?)```", s, re.S):
        section = ""
        for l in block.splitlines():
            if m := re.match(r"\s*\[([^]]+)\]", l):
                section = m[1]
                if section not in sections and not section.startswith(("cron.", "storage.")): wrong(where, f"no section [{section}]")
            elif m := re.match(r"\s*([A-Z][A-Z0-9_]*)\s*=", l):
                if f'"{section}.{m[1]}"' not in sources and not there(m[1]): wrong(where, f"no setting {section}.{m[1]}")
    for code in re.findall(r"`([^`\n]+)`", re.sub(r"```.*?```", "", s, flags=re.S)):
        for k in KEY.findall(re.sub(r"\$\{\{.*?\}\}|FORGEJO__\w+", "", code)):
            if k not in environment and not there(k): wrong(where, f"no setting {k}")
# where the server's own pages lead to in the manual: docs-link in helpers.ss, templates/, tools/names.sh
site = ROOT / "build/doc"
if not (site / "index.html").exists(): sys.exit("run make doc first")
places = re.findall(r'\("[^"]*" \. "([a-z0-9-]+(?:#[a-z0-9-]+)?)"\)', (ROOT / "src/server/helpers.ss").read_text(encoding="utf-8").split("docs-places")[1].split("(def (docs-link")[0])
if len(places) < 20: wrong("src/server/helpers.ss", "docs-places can't be read any more")
for f in [*(ROOT / "templates").rglob("*.tmpl"), ROOT / "tools/names.sh", *(ROOT / "src/server").glob("*.ss")]:
    places += [m[1] + (m[2] or "") if m[1] else "index" + (m[2] or "") for m in re.finditer(r'/-/help(?:/([a-z0-9-]+))?(#[a-z0-9-]+)?(?=["}{\\])', f.read_text(encoding="utf-8"))]
for p in places:
    name, _, part = p.partition("#")
    if not (site / f"{name}.html").exists() or (part and f'id="{part}"' not in (site / f"{name}.html").read_text(encoding="utf-8")): wrong("the server's pages", f"nothing in the manual at {p}")
print("\n".join(faults) if faults else f"{len(texts)} files, {tried} commands: every command and setting they name is there; {len(places)} links of the server's pages lead there")
sys.exit(1 if faults else 0)
