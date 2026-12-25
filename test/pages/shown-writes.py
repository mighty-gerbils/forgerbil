#!/usr/bin/env python3
"""shown-writes.py [-v]: writes.py for what files bring to other places: the lines of a file below a link to them, for who may read them; the button
to give money (FUNDING.yml), for repositories, people and organisations; what is wrong with a file that Forgejo reads itself. After
tools/ref-copy.sh and a fresh port."""
import importlib.util, os, re, sys, urllib.parse
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("rest_writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "rest-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w, f, sent, ask, D, R, N, K, WHEN, b64 = m.w, m.f, m.sent, m.ask, m.D, m.R, m.N, m.K, m.WHEN, m.b64
def repo(name, owner=None, **more): return ask(D, "POST", f"orgs/{owner}/repos" if owner else "user/repos", {"name": name, "auto_init": False, "default_branch": "main", **more})
def write(full, path, text, **more): return ask(D, "POST", f"repos/{full}/contents/{urllib.parse.quote(path)}", {"content": b64(text), "message": "Add " + path, "branch": "main", **WHEN, **more})
def page(who, path, part=None):              # a page, or only what a pattern finds of it
    def step(base):
        o = w.compare.opener(base, (who, w.PASS) if who else None); st, kind, body = w.compare.fetch(o, base, path); t = body.decode("utf8", "replace")
        if part: body = "\n".join(re.findall(part, t, re.S)).encode()
        l = w.compare.pieces(kind, body); return (st, None, None, w.norm(re.sub(r"localhost[:-]\d+", "HOST", re.sub(r'(datetime|title)="[^"]*\d\d:\d\d[^"]*"|git: [\d.]+ KiB|^[\d.]+\n(?=<span[^>]*>\nKiB)', "", "\n".join(l))).encode()))
    step.__doc__ = f"{who} sees {path}"; return step
HEAD = r'<div class="repo-title-content.*?<div class="ui container (?:secondary|tw-)|<dialog id="funding-modal".*?</dialog>|<button[^>]*funding-modal.*?</button>'
ABOVE = r'<div[^>]*class="ui (?:error|warning) message[^>]*>.*?</div>\s*(?:</div>)?'
# ids of commits are the same on both sides: the content, times and names are
CODE = "".join(f"(def line-{n} \"{n}\") ; <b>&amp;\n" for n in range(1, 81)); ODD = "one\ncyrillic \u0430bc here\nzero\u200bwidth\nfour\n"
LINKS = lambda base, repo, id: f"{base}/{repo}/src/commit/{id}"
def head_of(full):
    import json, urllib.request
    def find(base): return json.load(urllib.request.urlopen(urllib.request.Request(f"{base}/api/v1/repos/{full}/commits?limit=1&stat=false", headers={"Authorization": "Basic " + b64("drew:" + w.PASS)}), timeout=30))[0]["sha"]
    return find
def comment(who, make):                      # make: (address of the commit) => a text
    def text(base): return make(lambda full: LINKS(base, full, head_of(full)(base)))
    def step(base): return sent(who, "/drew/seen/issues/1/comments", {"content": text(base)})(base)
    step.__doc__ = f"{who} writes: " + make(lambda full: "…/" + full).replace("\n", " ")[:200]; return step
S, H, O = "drew/seen", "drew/hidden", "robin/talk"
STEPS = [repo("seen"), repo("hidden", private=True), write(S, "code.ss", CODE), write(S, "a dir/odd & strange.txt", ODD), write(S, "page.md", "# Page\n\nWords\n"), write(S, "blob.bin", b"\x00\x01\n\x02\n"), write(S, "empty.txt", ""), write(H, "code.ss", CODE),
  ask(D, "POST", f"repos/{S}/issues", {"title": "Links", "body": "To look at"}),
  comment(D, lambda c: f"Look: {c(S)}/code.ss#L3-L5 and so on"), comment(D, lambda c: f"{c(S)}/code.ss#L80"), comment(D, lambda c: f"- in a list {c(S)}/code.ss#L2-4 with **more** words\n- {c(S)}/code.ss#L1"),
  comment(D, lambda c: f"Two: {c(S)}/code.ss#L1 and {c(S)}/code.ss#L2 end"), comment(D, lambda c: f"> quoted {c(S)}/code.ss#L7\n\n| a | b |\n|---|---|\n| {c(S)}/code.ss#L8 | x |"),
  comment(D, lambda c: f"Many: {c(S)}/code.ss#L1-L80"), comment(D, lambda c: f"Odd: {c(S)}/a%20dir/odd%20%26%20strange.txt#L1-L4"), comment(D, lambda c: f"A page: {c(S)}/page.md#L1-L3 and its source {c(S)}/page.md?display=source#L1"),
  comment(D, lambda c: f"Not there: {c(S)}/code.ss#L200, {c(S)}/none.ss#L1"), comment(D, lambda c: f"Backwards: {c(S)}/code.ss#L5-L3"), comment(D, lambda c: f"In code: `{c(S)}/code.ss#L1`"),
  comment(D, lambda c: f"A link: [words]({c(S)}/code.ss#L1)"), comment(D, lambda c: f"# Heading {c(S)}/code.ss#L1"), comment(D, lambda c: f"Another's: {c('drew/sample')}/README.md#L1-L2"), comment(D, lambda c: f"Hidden: {c(H)}/code.ss#L1-L2 end"),
  *[page(who, "/drew/seen/issues/1") for who in (D, R, N)],
  write(S, "README.md", "Look at #1 and\n\nhttp://localhost:3018/drew/seen\n"), page(N, "/drew/seen"),
  # money
  *[x for n, t in enumerate(["github: drew\nko_fi: [a, b]\n", "github: [one, one, a/b, 3]\ncustom: [\"example.test/give me\", 'javascript:alert(1)', \"ftp://x.test/\", https://B\u00fccher.example:8443/\u00e4?q=<b>]\nnobody: x\ntidelift: npm/x\nthanks_dev: u/gh/x\n",
      "github: a\ngithub: b\n", "- a\n", "just words\n", "github: {a: b}\n", "", "custom: [" + ", ".join(f"x{i}.test" for i in range(17)) + "]\n", "github: [\n", "custom: ['<script>alert(1)</script>', '\"onx=1']\nliberapay: <b>\n"]) for x in
      [repo(f"fund{n}"), write(f"drew/fund{n}", [".forgejo/FUNDING.yml", ".github/funding.YAML", "FUNDING.yml"][n % 3], t) if t else write(f"drew/fund{n}", "FUNDING.yml", "# none\n"), page(N, f"/drew/fund{n}", HEAD), page(N, f"/drew/fund{n}/src/branch/main/" + ([".forgejo/FUNDING.yml", ".github/funding.YAML", "FUNDING.yml"][n % 3] if t else "FUNDING.yml"), ABOVE)]],
  repo(".profile"), write("drew/.profile", "FUNDING.yml", "patreon: drew\n"), page(N, "/drew", HEAD), page(N, "/drew/.profile", HEAD), repo(".profile", "guild"), write("guild/.profile", "FUNDING.yml", "patreon: guild\n"), page(R, "/guild", HEAD),
  # files that aren't as they should be
  write(S, ".forgejo/workflows/bad.yml", "on: push\njobs: [\n"), write(S, ".forgejo/workflows/good.yml", "on: push\njobs:\n  a:\n    runs-on: docker\n    steps:\n      - run: ls\n"), write(S, ".gitmodules", "[submodule \"x\"]\n" + "# more\n" * 10000),
  write(S, ".forgejo/ISSUE_TEMPLATE/config.yaml", "blank_issues_enabled: true\ncontact_links:\n  - name: a\n    url: https://a.test\n"), *[page(D, "/drew/seen/src/branch/main/" + p, ABOVE) for p in (".forgejo/workflows/good.yml", ".gitmodules", ".forgejo/ISSUE_TEMPLATE/config.yaml")]]
if __name__ == "__main__": sys.exit(w.main(STEPS, [], []))
