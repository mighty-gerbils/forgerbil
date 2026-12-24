#!/usr/bin/env python3
"""compare.py [path…]: asks the reference Forgejo (3017) and the port (3018) for the same pages and shows each difference.
As a visitor, and signed in as the test user. Tags and text are compared one by one: only white space between them doesn't count."""
import concurrent.futures, difflib, html, http.cookiejar, json, os, re, sys, urllib.error, urllib.parse, urllib.request
from html.parser import HTMLParser
REF, OURS = os.environ.get("REF", "http://localhost:3017"), "http://localhost:3018"
PAGES = ["/drew/talk", "/drew/talk/commits/branch/main", "/", "/user/login", "/drew/sample", "/drew/sample/src/branch/main", "/drew/sample/src/branch/feature", "/drew/sample/src/tag/v1.0", "/drew/secret", "/nobody", "/drew/nothing", "/drew/markdown/src/branch/main/many"]
MARKDOWN = [f"/drew/markdown/src/branch/main/{n}" for n in "01-basic 02-links 03-images 04-tasks 05-table 06-code 07-notes 08-html 09-math 10-alerts 11-escape 12-colour 13-unicode 14-front 20-xss-tags 21-xss-attrs 22-xss-svg 23-xss-parse 30-plain 31-txt".split()]
# the commits of drew/diffs (test/data/make-diffs.sh), by their subjects: their ids differ each time it is made
DIFFS = ["/drew/sample/commits/branch/main", "/drew/diffs/commits/branch/main", "/drew/diffs/commits/branch/main?page=2", "/drew/diffs/commits/branch/side", "/drew/diffs/commits/tag/v1", "/drew/diffs/commits/branch/main?page=2&limit=10",
  "/drew/diffs/commits/branch/main/search?q=words", "/drew/diffs/commits/branch/main/search?q=the&all=true", "/drew/diffs/commits/branch/main/search?q=author:drew+change", "/drew/diffs/commits/branch/main/search?q=nothingatall"]
def commits():
    o = opener(REF); ids = {}
    for page in (1, 2):
        ids.update((" ".join(re.sub("<[^>]*>", "", t).split()), i) for i, t in re.findall(r'<span class="commit-summary[^>]*title="[^"]*"><a href="/drew/diffs/commit/([0-9a-f]{40})"[^>]*>(.*?)</a>', fetch(o, REF, f"/drew/diffs/commits/branch/main?page={page}&limit=50")[2].decode(), re.S))
    return ids
def diff_pages():
    ids = commits(); one = lambda start: next(i for t, i in ids.items() if t.startswith(start)); link = "/drew/diffs/commit/"
    pages = [link + i for t, i in ids.items() if not t.startswith("Log entry")]
    many, words, numbers = one("Forty-five"), one("Words changed"), one("Change numbers")
    # more lines around a change, by each button of some pages, and what one gives has buttons again
    o = opener(REF); find = lambda path: [html.unescape(u) for u in re.findall(r'hx-get="([^"]*)"', fetch(o, REF, path)[2].decode())]
    more = [u for i in (numbers, one("Many changes")) for st in ("", "?style=split") for u in find(link + i + st)][:24]; more += [u for m in more[:4] for u in find(m)]
    files = ["numbers.txt", "words.txt", "docs/deep", "twenty/01.txt", "gr%C3%B6%C3%9Fe%20%E2%98%83.txt", "nosuch.txt", "a%20name%20with%20spaces.txt"]
    return DIFFS + pages + more + ["/drew/diffs/commits/branch/main/" + f for f in files] + [link + many + "?files=twenty/03.txt", link + many + "?files=twenty/03.txt&file-only=true", link + "0123456789", link + "main", link + words + ".zip"] + [link + words + "?style=split", link + numbers + "?style=split&whitespace=ignore-all", link + words + "?style=unified&whitespace=show-all"] + [link + numbers + "?whitespace=" + w for w in ("ignore-change", "ignore-eol", "show-all")] + [
      link + many + "?diff-page=2&file-only=true", link + many + "?diff-page=3", link + words[:10], link + words + "/load-branches-and-tags"] + [link + i + e for i in (words, numbers, one("Merge the side"), one("Start with")) for e in (".diff", ".patch")]

class Pieces(HTMLParser):
    def __init__(self): super().__init__(convert_charrefs=True); self.out = []
    def handle_starttag(self, tag, attrs):
        self.out.append("<" + tag + "".join(f' {k}="{" ".join((v or "").split())}"' for k, v in sorted(attrs)) + ">")
    def handle_endtag(self, tag): self.out.append(f"</{tag}>")
    def handle_data(self, data):
        data = " ".join(data.split())
        if data: self.out.append(data)

def opener(base, user=None):
    o = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
    if user: o.open(base + "/user/login", urllib.parse.urlencode({"user_name": user[0], "password": user[1]}).encode(), timeout=30).read()
    return o
def fetch(o, base, path):
    try: r = o.open(urllib.request.Request(base + path, headers={"Accept": "text/html"}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.headers.get("Content-Type"), r.read()
def pieces(kind, body):
    if "+xml" in (kind or ""):               # feeds: white space in the Markdown in them doesn't count
        return re.sub(r"\s+", "", re.sub(r"localhost:301[789]", "HOST", html.unescape(re.sub("<(pubDate|updated)>.*?</", "<", body.decode("utf8", "replace"), count=1)))).replace("><", ">\n<").split("\n")
    if "html" not in (kind or ""): return body.decode("utf8", "replace").splitlines()
    p = Pieces(); p.feed(body.decode("utf8", "replace").replace("%!s(<nil>)", "").replace("%!s(&lt;nil&gt;)", "")); p.close()
    return [re.sub(r"\b\d+ms\b", "Nms", re.sub(r"localhost:301[789]", "HOST", x)) for x in p.out]

def issue_pages():
    lists = [k + q for k in ("/drew/talk/issues", "/drew/talk/pulls") for q in ("", "?state=closed", "?state=all", "?state=all&sort=oldest", "?type=created_by", "?type=assigned", "?poster=1&state=all")]
    more = ["/drew/talk/issues" + q for q in ("?page=2", "?page=9", "?labels=1", "?labels=1,-3", "?labels=0", "?labels=x", "?milestone=1", "?milestone=-1", "?assignee=1", "?assignee=-1", "?sort=recentupdate", "?sort=leastupdate", "?sort=mostcomment", "?sort=leastcomment", "?sort=nearduedate", "?sort=farduedate",
        "?state=all&q=is%3Aclosed", "?q=author%3Arobin", "?archived=true")] + ["/drew/talk/pulls?type=review_requested", "/drew/talk/pulls?type=reviewed_by&state=all", "/drew/sample/issues", "/drew/sample/pulls", "/drew/talk/issues/999", "/drew/talk/issues/30", "/drew/talk/pulls/1"]
    return lists + more + [f"/drew/talk/issues/{n}" for n in (1, 2, 3, 4, 5)] + [f"/drew/talk/pulls/{n}" for n in range(30, 35)] + [f"/drew/talk/pulls/{n}/{t}" for n in range(30, 35) for t in ("commits", "files")] + ["/drew/talk/pulls/30.diff", "/drew/talk/pulls/30.patch"]

def release_pages():   # drew/shelf, made by test/data/make-releases.py
    s = "/drew/shelf"; refs = ("v1.0", "main", "deep/er/tag", "with-words", "side", "v0.1")
    return [s + p for p in ("/releases", "/releases?page=2", "/releases?page=9", "/releases?limit=3&page=2", "/releases?q=SMALL", "/releases?q=100%25", "/releases/", "/releases/latest", "/releases/new", "/releases/new?tag=with-words", "/releases/new?tag=v1.0", "/releases/new?tag=nowhere", "/releases/edit/v1.0", "/releases/edit/v2.0",
      "/releases/edit/plain", "/releases/edit/nowhere", "/tags", "/tags?page=2", "/tags?q=deep", "/tags?limit=2", "/tags/list", "/releases.rss", "/releases.atom", "/tags.rss", "/tags.atom", "/releases/tag/nowhere", "/releases/nothing", "/tags/nothing", "/releases/download/v1.0/setup.exe", "/releases/download/v2.0/draft.txt")] \
      + [f"{s}/releases/tag/{t}" for t in ("v1.0", "v1.1-rc", "v2.0", "side/v1", "deep/er/tag", "with-words", "only-a-tag", "plain", "quiet", "V1.0")] + ["/drew/sample/releases", "/drew/sample/tags", "/drew/sample/releases/tag/v1.0", "/drew/talk/releases", "/drew/talk/releases.atom", "/drew/empty/releases", "/drew/empty/tags", "/drew/secret/releases"] \
      + [f"{s}/archive/{r}{k}" for r in refs for k in (".zip", ".bundle")] + [s + "/archive/" + p for p in ("nowhere.zip", "main", "main.rar", "main~1.zip", ".zip", "--all.zip")] + [s, "/drew/empty/archive/main.zip", "/drew/secret/archive/main.zip"]

def org_pages():       # guild, hall and cellar, made by test/data/make-orgs.py: what each person may see of their repositories
    return ["/"] + [f"/{r}{p}" for r in ("guild/open", "guild/closed", "hall/table", "cellar/vault", "cellar/safe") for p in ("", "/src/branch/main/README.md", "/raw/branch/main/README.md", "/commits/branch/main", "/issues", "/issues/1", "/pulls", "/pulls/2", "/pulls/2/files", "/labels", "/milestones", "/releases", "/tags", "/tags/list", "/archive/main.zip", "/issues/new", "/releases/new", "/compare/main...side", "/fork", "/forks")] \
      + ["/repo/create", "/repo/create?org=1", "/repo/create?org=8", "/repo/create?org=9", "/repo/create?org=10", "/repo/create?template_id=5", "/repo/create?template_id=2", "/drew/sample/fork", "/drew/sample/forks", "/drew/talk/fork", "/drew/talk/forks", "/robin/talk", "/robin/talk/fork", "/robin/talk/pulls", "/robin/talk/issues", "/drew/secret/fork", "/repo/fork/1", "/repo/fork/2",
         "/repo/search?q=a&sort=alpha", "/repo/search?uid=2&sort=alpha&order=desc&limit=3", "/repo/search?uid=8&exclusive=1&sort=id", "/repo/search?uid=1&count_only=1"]

def own_org_pages():   # the organisations' own pages (-g)
    at = ["", "/members", "/dashboard", "/teams", "/teams/new", "/teams/-/search", "/teams/-/search?q=c", "/settings", "/settings/labels", "/settings/repos", "/settings/blocked_users", "/settings/delete", "/settings/repos?sort=gitsize", "/settings/repos?sort=reversealphabetically&page=1", "/nothing"]
    teams = {"guild": ["owners", "coders", "triage", "readers", "chiefs", "nobody"], "hall": ["owners"], "cellar": ["owners", "keepers"]}
    return ["/org/create", "/org/nobody", "/org/robin/members", "/GUILD", "/org/GUILD/members", "/org/guild/members?page=2", "/org/guild/members?page=9", "/org/guild/teams/owners?page=2", "/org/guild/teams/chiefs?page=2", "/org/guild/teams/readers/repositories?page=2", "/org/guild/teams/triage/repositories?page=2", "/org/guild/settings/repos?page=2&sort=alphabetically", "/org/guild/teams/-/search?limit=1&page=2", "/org/guild/dashboard/coders", "/org/guild/dashboard/nobody"] + [f"/{o}" for o in teams] + [f"/org/{o}{p}" for o in teams for p in at] + [f"/org/{o}/teams/{t}{p}" for o in teams for t in teams[o] for p in ("", "/repositories", "/edit")] \
      + [f"/guild?{q}" for q in ("q=open", "q=nothing", "q=OPEN&sort=alphabetically", "sort=reversealphabetically", "sort=oldest", "sort=newest", "sort=leastupdate", "sort=recentupdate", "sort=moststars", "sort=feweststars", "sort=mostforks", "sort=fewestforks", "sort=size", "sort=reversesize", "sort=nonsense", "archived=true", "archived=false", "fork=true", "fork=false", "mirror=true", "mirror=false", "template=true", "private=true", "private=false", "language=Go", "page=2", "page=9", "q=o&page=2&sort=newest", "q=o&tab=x&archived=0")]

def settings_pages():  # one's own account; keys come from make-keys.py, tokens from make-tokens.py
    s = "/user/settings"; new = s + "/applications/tokens/new"
    return [s + p for p in ("", "/account", "/appearance", "/applications", "/keys", "/organization", "/organization?page=2", "/repos", "/repos?page=2", "/blocked_users", "/security", "/security/two_factor/enroll", "/nothing")] + [new + q for q in ("", "?name=a&resource=all&scope=read:issue&scope=write:user", "?set_page=2&scope=&resource=public-only", "?set_page=1&repo_search=a", "?repo_search=drew/s&scope=read:misc", "?repo_search=%25", "?resource=repo-specific&add_selected_repo=drew/sample&scope=read:issue",
      "?selected_repo=drew/talk&selected_repo=drew/sample&remove_selected_repo=drew/talk&page=1", "?selected_repo=nobody/nothing", "?selected_repo=x", "?selected_repo=drew/secret")]
# what the port leaves out on purpose there: GPG keys, OAuth2 applications, deleting an account
LEFT_OUT = [r'<h4 class="ui top attached header">\s*Manage GPG keys.*?(?=(?:</div>\s*){5}<footer)', r'<h4 class="ui top attached header">\s*Authorized OAuth2 applications.*?(?=</div>\s*<div class="ui g-modal-confirm delete modal" id="regenerate-token")', r'<h4 class="ui top attached error header">\s*Delete your account.*?(?=</div>\s*<div class="ui g-modal-confirm delete modal" id="delete-email")']
def without_left_out(b):
    t = b.decode("utf8", "replace")
    for x in LEFT_OUT: t = re.sub("(?s)" + x, "", t)
    t = re.sub(r'<img src="data:image/png;base64,[^"]*" alt="[A-Z2-7]{64}"', '<img alt="SECRET"', re.sub(r'(Or enter the secret: )[A-Z2-7]{64}', r'\1SECRET', t))  # each enrolment its own; the picture is read in factor-writes.py
    return re.sub(r'value="[0-9a-f]{64}"', 'value="TEXT TO SIGN"', t).encode()

def org_left_out(who, path, b):   # applications, packages and Actions aren't there yet; who doesn't own an organisation isn't told its teams in the hidden dialog
    t = b.decode("utf8", "replace")
    if "/-/search" in path and t.startswith("{"):
        d = json.loads(t); [x["units"].sort() for x in d["data"]]; return json.dumps(d).encode()   # Go's maps have no order
    t = re.sub(r'(?s)<a class="(?:active )?item" href="/org/\w+/settings/(?:applications|packages)">.*?</a>', "", re.sub(r'(?s)<details class="item toggleable-item"[^>]*>\s*<summary>Actions</summary>.*?</details>', "", t))
    return (t if who == "drew" else re.sub(r'(?s)(<div class="team-list">).*?(?=<div class="inline">)', r"\1", t)).encode()

def repo_settings_pages():   # the settings of repositories (-e), who stars and watches them, the box for collaborators
    repos = ["drew/sample", "drew/talk", "robin/talk", "drew/secret", "drew/empty", "drew/shelf", "guild/open", "guild/closed", "hall/table", "cellar/vault"]
    return [f"/{r}{p}" for r in repos for p in ("", "/settings", "/settings/units", "/settings/collaboration", "/settings/keys", "/settings/branches", "/settings/tags", "/settings/nothing", "/stars", "/watchers")] + ["/drew/talk/watchers?page=2", "/drew/talk/stars?page=x", "/drew/talk/stars/x",
      "/drew/nowhere/settings", "/user/search_candidates?q=r", "/user/search_candidates?q=", "/user/search_candidates?q=GUILD"]
def repo_left_out(b):   # mirrors aren't there yet
    return re.sub(r'(?s)<h4 class="ui top attached header">\s*Mirror settings.*?(?=<h4 class="ui top attached header">)', "", b.decode("utf8", "replace")).encode()

def main():
    quiet = "-q" in sys.argv; paths = [a for a in sys.argv[1:] if a.startswith("/")] or (MARKDOWN if "-m" in sys.argv else diff_pages() if "-d" in sys.argv else issue_pages() if "-i" in sys.argv else release_pages() if "-r" in sys.argv else org_pages() if "-o" in sys.argv else own_org_pages() if "-g" in sys.argv else settings_pages() if "-s" in sys.argv else repo_settings_pages() if "-e" in sys.argv else PAGES)
    jobs = []
    for who, user in (("visitor", None), ("drew", ("drew", "reference-Pass1"))) + ((("robin", ("robin", "reference-Pass1")), ("kim", ("kim", "reference-Pass1"))) if {"-o", "-s", "-g", "-e"} & set(sys.argv) else ()):
        if "-v" in sys.argv and user and "-u" not in sys.argv: continue
        a, b = opener(REF, user), opener(OURS, user)
        jobs += [(who, p, a, b) for p in paths if user or not p.startswith("/user/search_candidates")]   # Forgejo tells a visitor too who has an account
    def one(job):
        who, p, a, b = job; x, y = fetch(a, REF, p), fetch(b, OURS, p)
        if "-r" in sys.argv: x, y = ((*r[:2], re.sub(rb"\b\d+ downloads?\b", b"N downloads", r[2])) for r in (x, y))   # this very test downloads; release-writes.py compares the counts
        if "-s" in sys.argv: x, y = ((*r[:2], without_left_out(r[2])) for r in (x, y))
        if "-g" in sys.argv: x, y = ((*r[:2], org_left_out(who, p, r[2])) for r in (x, y))
        if "-e" in sys.argv: x, y = ((*r[:2], re.sub(rb'"last_login":"[^"]*"', b"", repo_left_out(r[2]))) for r in (x, y))
        d = [l for l in difflib.unified_diff(pieces(x[1], x[2]), pieces(y[1], y[2]), "forgejo", "port", lineterm="", n=1)][2:]
        return who, p, x, y, d
    bad = 0
    # signed in, a diff page saves its view style and spaces for the next one: those go one after another
    turns = lambda js: [one(j) for j in js]
    lots = [[j] for j in jobs if j[0] == "visitor" or "-d" not in sys.argv] + ([[j for j in jobs if j[0] != "visitor"]] if "-d" in sys.argv else [])
    lots.sort(key=len, reverse=True)
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        archives = [l for l in lots if "/archive/" in l[0][1]]; pages = [l for l in lots if l not in archives]   # loading an archive changes the numbers on the pages: those come first
        for who, p, x, y, d in (r for some in (pages, archives) for rs in list(pool.map(turns, some)) for r in rs):
            lines = sum(1 for l in d if l[0] in "+-"); same = x[:2] == y[:2] and not d; bad += not same
            print(f"{'same' if same else 'DIFFERS'} {who} {p} {x[0]}/{y[0]} {lines} pieces" + ("" if x[1] == y[1] else f" type {x[1]} / {y[1]}"))
            if d and not quiet and x[0] == y[0]: print("\n".join("    " + l[:220] for l in d))
    print(f"{len(jobs) - bad} of {len(jobs)} the same"); sys.exit(bad > 0)
if __name__ == "__main__": main()
