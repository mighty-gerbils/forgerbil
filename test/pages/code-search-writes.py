#!/usr/bin/env python3
"""code-search-writes.py [-v]: writes.py for searching the code of all repositories with an index: what is found by whom, in which files and languages,
the pages' frames, and that the index follows pushes, new names, visibility and deleting. After tools/ref-copy.sh and a fresh port, both with
FORGERBIL_INI=test/pages/code-search.ini. What is found comes in another order (Forgejo's by weight), so results are compared sorted by name."""
import html, importlib.util, os, re, sys, time, urllib.parse
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("rest_writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "rest-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w, sent, ask, D, R, N, K, WHEN, b64 = m.w, m.sent, m.ask, m.D, m.R, m.N, m.K, m.WHEN, m.b64
def repo(name, owner=None, **more): return ask(D, "POST", f"orgs/{owner}/repos" if owner else "user/repos", {"name": name, "auto_init": False, "default_branch": "main", **more})
def write(full, path, text, **more): return ask(D, "POST", f"repos/{full}/contents/{urllib.parse.quote(path)}", {"content": b64(text), "message": "Add " + path, "branch": "main", **WHEN, **more})
def fetch(base, who, path): return w.compare.fetch(w.compare.opener(base, (who, w.PASS) if who else None), base, path)
tags = lambda t: html.unescape(re.sub(r"\s+", " ", re.sub(r"<[^>]*>", " ", t))).strip()
FILE = r"<details class=\"[^\"]*repo-search-result.*?</details>"      # the page's frame has other <details>
def found(who, path):                        # files with the numbers of the lines shown, and the languages with how many
    def step(base):
        st, _, body = fetch(base, who, path); t = body.decode("utf8", "replace"); l = []
        for d in re.findall(FILE, t, re.S):
            head = re.search(r"<h4.*?</h4>", d, re.S)[0]; l.append(tags(head) + " " + " ".join(re.findall(r'<li value="(\d+)"', d)))
        return st, None, None, "\n".join(sorted(l) + sorted(tags(x) for x in re.findall(r'<a class="ui [^"]*basic label tw-m-0".*?</a>', t, re.S)))
    step.__doc__ = f"{who} finds {path}"; return step
def frame(who, path):                        # the whole page, without what is found
    def step(base):
        st, kind, body = fetch(base, who, path); t = re.sub(FILE, "", body.decode("utf8", "replace"), flags=re.S)
        if (who, path) == (R, "/explore/repos"): t = "".join(x for x in re.split(r'(?=<div class="flex-item">)', t) if not re.search(r'name" href="/cellar/(vault|walled)"', x))   # Forgejo leaves out public ones of a hidden organisation for its members, the port lists what they may see
        return st, None, None, w.norm(re.sub(r"localhost[:-]\d+", "HOST", re.sub(r'(datetime|title)="[^"]*\d\d:\d\d[^"]*"', "", "\n".join(w.compare.pieces(kind, t.encode())))).encode())
    step.__doc__ = f"{who} sees {path}"; return step
def until(word, there=True):                 # both do it in the background: a minute at most
    def step(base):
        for _ in range(60):
            if ("repo-search-result" in fetch(base, D, f"/explore/code?q={word}")[2].decode("utf8", "replace")) == there: return 0, None, None, "settled"
            time.sleep(1)
        return 0, None, None, "NOT settled"
    step.__doc__ = f"until {word} is {'there' if there else 'gone'}"; return step
E, S, H = "/explore/code", "drew/searched", "guild/searched"
ASKED = ["?q=quokkaCount", "?q=quokka+count", "?q=quokka", "?q=quokka+wombat&mode=union", "?q=quokka+wombat&mode=exact", "?q=quokka+wombat&mode=fuzzy", "?q=quokka&l=Python", "?q=quokka&l=Go", "?q=quokka&path=src", "?q=quokka&path=src/a.py", "?q=quokka&path=sr", "?q=nothingLikeThis", "?q=", "?q=quokka&page=9", "?q=wombat"]
STEPS = [
  repo("searched"), repo("covered", private=True), repo("searched", "guild"), repo("walled", "cellar"),
  write(S, "src/a.py", "import os\n\ndef quokkaCount(x):\n    return x\n"), write(S, "main.go", "package main\n\nfunc quokka() {}\n"), write(S, "vendor/v.go", "package v\n\nfunc quokka() {}\n"), write(S, "wombat.txt", "one\ntwo wombat\nthree\nfour\n"), write(S, "blob.bin", b"\0\1quokka\n"),
  write("drew/covered", "hidden.py", "quokka = 'covered'\n"), write(H, "b.py", "# quokka of the guild\n"), write("cellar/walled", "c.py", "# quokka of the cellar\nlastone = 1\n"), until("lastone"),
  *[found(who, E + q) for who in (D, R, K, N) for q in ASKED], *[found(who, f"/{o}/-/code{q}") for who in (D, R, K, N) for o in ("drew", "guild", "cellar", "robin") for q in ("?q=quokka", "?q=quokka&l=Python")],
  *[found(who, f"/{S}/search{q}") for who in (D, N) for q in ASKED], found(N, f"/{S}/search/branch/main?q=quokka"), found(R, "/drew/covered/search?q=quokka"),
  *[frame(who, p) for who in (D, R, N) for p in (E, E + "?q=quokka", "/explore/repos", "/explore/users", "/drew", "/guild", "/drew/-/code", "/drew/-/code?q=quokka", "/guild/-/code", "/cellar/-/code", "/nobody/-/code", f"/{S}", f"/{S}/src/branch/main/src", f"/{S}/search", f"/{S}/search?q=quokka")],
  # it follows
  write(S, "new.py", "freshNumbat = 1\n"), until("freshNumbat"), found(N, E + "?q=freshNumbat"), found(N, f"/{S}/search?q=freshNumbat"),
  ask(D, "PATCH", f"repos/{S}", {"private": True}), found(N, E + "?q=quokka"), found(R, E + "?q=quokka"), found(D, E + "?q=quokka"), ask(D, "PATCH", f"repos/{S}", {"private": False, "name": "renamed"}), found(N, E + "?q=freshNumbat"),
  ask(D, "PATCH", "repos/drew/renamed", {"has_issues": False}), sent(D, "/drew/renamed/settings", {"action": "admin_index", "request_reindex_type": "code"}), sent(N, "/drew/renamed/settings", {"action": "admin_index", "request_reindex_type": "code"}), until("freshNumbat"),
  ask(D, "DELETE", "repos/drew/renamed"), found(N, E + "?q=freshNumbat"), found(D, E + "?q=quokka")]
# on purpose: a hidden organisation's page of code is shown to an administrator who is in none of its teams
def meant(who, method, path, fields, ref, ours):
    a, b = ref[3].split("\n"), ours[3].split("\n"); size = lambda l: [x for x in l if "KiB" not in x and not re.fullmatch(r"[\d.]+", x)]   # what git makes of a repository on the disk
    a = [x.replace("main.go View file 2 3 4", "main.go View file 2 3") for x in a]   # Forgejo shows an empty line behind the last one of some languages
    if " finds " in who and "Python 3" in b and not any("main.go" in x for x in a + b): a = ["Python 3" if x == "Python 4" else x for x in a if x != "Go 1"]   # it counts what was deleted just now
    return ref[:3] == ours[:3] and (a == b or " sees " in who and (size(a) == size(b) or who.endswith(("/explore/repos", " /drew")) and sorted(words(a)) == sorted(words(b))))
words = lambda l: re.sub(r"[\d.]+ KiB|\n[\d.]+(?=\n)", "", "\n".join(l)).split("\n")   # repositories changed in the same second come in any order
w.MEANT = meant
if __name__ == "__main__": sys.exit(w.main(STEPS, [], []))
