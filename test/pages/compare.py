#!/usr/bin/env python3
"""compare.py [path…]: asks the reference Forgejo (3017) and the port (3018) for the same pages and shows each difference.
As a visitor, and signed in as the test user. Tags and text are compared one by one: only white space between them doesn't count."""
import concurrent.futures, difflib, html, http.client, http.cookiejar, json, os, re, sys, urllib.error, urllib.parse, urllib.request
from html.parser import HTMLParser
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); sys.dont_write_bytecode = True; import named   # ours says Forgerbil: read as Forgejo
LANG = next((a[2:] for a in sys.argv[1:] if a.startswith("-l")), None)   # -lde-DE: in that language, with any of the others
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

class Inside(urllib.request.HTTPRedirectHandler):     # badges lead to another site: that isn't asked, where it leads is what counts
    def redirect_request(self, req, fp, code, msg, headers, to):
        if re.match(r"https?://(?!localhost:\d+/)", to): raise Outside(to)
        return super().redirect_request(req, fp, code, msg, headers, to)
class Outside(Exception): pass
def opener(base, user=None):
    o = urllib.request.build_opener(Inside, urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
    if user: o.open(base + "/user/login", urllib.parse.urlencode({"user_name": user[0], "password": user[1]}).encode(), timeout=30).read()
    if LANG: o.open(base + "/?lang=" + LANG, timeout=30).read()
    return o
def fetch(o, base, path):
    try: r = o.open(urllib.request.Request(base + path, headers={"Accept": "text/html"}), timeout=30)
    except urllib.error.HTTPError as e: r = e
    except Outside as e: return 303, "text/plain", str(e).encode()
    return r.status, r.headers.get("Content-Type"), r.read()
FOOTER = re.compile(r'(?s)(<footer class="page-footer".*?<div class="left-links"[^>]*>)(.*?)</div>')   # ours says Forgerbil (templates/base): what counts is which parts are there
def footer(m): return m[1] + " ".join(str(x) for x in ('forgerbil"' in m[2] or '(<a' not in m[2] and 'https://forgejo.org"' in m[2], "17.0.4" in m[2], "/admin/config" in m[2], m[2].count("<strong>"))) + "</div>"
def pieces(kind, body):
    if "+xml" in (kind or ""):               # feeds: white space in the Markdown in them doesn't count
        return re.sub(r"\s+", "", re.sub(r"localhost:301[789]", "HOST", html.unescape(re.sub("<(pubDate|updated)>.*?</", "<", body.decode("utf8", "replace"), count=1)))).replace("><", ">\n<").split("\n")
    if "html" not in (kind or ""): return body.decode("utf8", "replace").splitlines()
    p = Pieces(); p.feed(FOOTER.sub(footer, body.decode("utf8", "replace")).replace("%!s(<nil>)", "").replace("%!s(&lt;nil&gt;)", "")); p.close()
    return [re.sub(r"\b\d+ms\b", "Nms", re.sub(r"localhost:301[789]", "HOST", x)) for x in p.out]

def issue_pages():
    lists = [k + q for k in ("/drew/talk/issues", "/drew/talk/pulls") for q in ("", "?state=closed", "?state=all", "?state=all&sort=oldest", "?type=created_by", "?type=assigned", "?poster=1&state=all")]
    more = ["/drew/talk/issues" + q for q in ("?page=2", "?page=9", "?labels=1", "?labels=1,-3", "?labels=0", "?labels=x", "?milestone=1", "?milestone=-1", "?assignee=1", "?assignee=-1", "?sort=recentupdate", "?sort=leastupdate", "?sort=mostcomment", "?sort=leastcomment", "?sort=nearduedate", "?sort=farduedate",
        "?state=all&q=is%3Aclosed", "?q=author%3Arobin", "?archived=true")] + ["/drew/talk/pulls?type=review_requested", "/drew/talk/pulls?type=reviewed_by&state=all", "/drew/sample/issues", "/drew/sample/pulls", "/drew/talk/issues/999", "/drew/talk/issues/30", "/drew/talk/pulls/1"]
    return lists + more + [f"/drew/talk/issues/{n}" for n in (1, 2, 3, 4, 5)] + [f"/drew/talk/pulls/{n}" for n in range(30, 35)] + [f"/drew/talk/pulls/{n}/{t}" for n in range(30, 35) for t in ("commits", "files")] + ["/drew/talk/pulls/30.diff", "/drew/talk/pulls/30.patch"]

EMPTY = [f"/drew/empty{x}" for x in ("", *("/" + y for y in """issues issues/new issues/1 pulls pulls/1 labels milestones milestones/new projects projects/new packages releases releases.rss releases.atom releases/new tags tags/list wiki actions
  activity activity/contributors activity/code-frequency activity/recent-commits badges/issues.svg badges/stars.svg badges/release.svg stars watchers forks fork search search?q=x find/branch/main branches branches/list commits commits/branch/main
  src/branch/main src/branch/main/README.md raw/branch/main/README.md blame/branch/main/README.md media/branch/main/README.md commit/0000000000000000000000000000000000000000 compare compare/main...main graph archive/main.zip rss/branch/main atom/branch/main
  _new/main/ _new _upload/main/ _edit/main/README.md _delete/main/README.md _diffpatch/main/ settings settings/branches settings/tags settings/units settings/hooks settings/keys settings/collaboration settings/actions/runners settings/lfs nothing""".split()))]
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
    return [s + p for p in ("", "/account", "/appearance", "/applications", "/authorized-integrations", "/keys", "/organization", "/organization?page=2", "/repos", "/repos?page=2", "/blocked_users", "/security", "/security/two_factor/enroll", "/nothing")] + [new + q for q in ("", "?name=a&resource=all&scope=read:issue&scope=write:user", "?set_page=2&scope=&resource=public-only", "?set_page=1&repo_search=a", "?repo_search=drew/s&scope=read:misc", "?repo_search=%25", "?resource=repo-specific&add_selected_repo=drew/sample&scope=read:issue",
      "?selected_repo=drew/talk&selected_repo=drew/sample&remove_selected_repo=drew/talk&page=1", "?selected_repo=nobody/nothing", "?selected_repo=x", "?selected_repo=drew/secret")]
# what the port leaves out on purpose there: GPG keys, OAuth2 applications, deleting an account
LEFT_OUT = [r'<h4 class="ui top attached header">\s*Manage GPG keys.*?(?=(?:</div>\s*){5}<footer)', r'<h4 class="ui top attached header">\s*Authorized OAuth2 applications.*?(?=</div>\s*<div class="ui g-modal-confirm delete modal" id="regenerate-token")', r'<h4 class="ui top attached error header">\s*Delete your account.*?(?=</div>\s*<div class="ui g-modal-confirm delete modal" id="delete-email")']
def without_left_out(b):
    t = b.decode("utf8", "replace")
    for x in LEFT_OUT: t = re.sub("(?s)" + x, "", t)
    t = re.sub(r'<img src="data:image/png;base64,[^"]*" alt="[A-Z2-7]{64}"', '<img alt="SECRET"', re.sub(r'(Or enter the secret: )[A-Z2-7]{64}', r'\1SECRET', t))  # each enrolment its own; the picture is read in factor-writes.py
    return re.sub(r'value="[0-9a-f]{64}"', 'value="TEXT TO SIGN"', t).encode()

def org_left_out(who, path, b):   # who doesn't own an organisation isn't told its teams in the hidden dialog
    t = b.decode("utf8", "replace")
    if "/-/search" in path and t.startswith("{"):
        d = json.loads(t); [x["units"].sort() for x in d["data"]]; return json.dumps(d).encode()   # Go's maps have no order
    return (t if who == "drew" else re.sub(r'(?s)(<div class="team-list">).*?(?=<div class="inline">)', r"\1", t)).encode()

def repo_settings_pages():   # the settings of repositories (-e), who stars and watches them, the box for collaborators
    repos = ["drew/sample", "drew/talk", "robin/talk", "drew/secret", "drew/empty", "drew/shelf", "guild/open", "guild/closed", "hall/table", "cellar/vault"]
    return [f"/{r}{p}" for r in repos for p in ("", "/settings", "/settings/units", "/settings/collaboration", "/settings/keys", "/settings/branches", "/settings/tags", "/settings/nothing", "/stars", "/watchers")] + ["/drew/talk/watchers?page=2", "/drew/talk/stars?page=x", "/drew/talk/stars/x",
      "/drew/nowhere/settings", "/user/search_candidates?q=r", "/user/search_candidates?q=", "/user/search_candidates?q=GUILD"]
def repo_left_out(b):   # mirrors aren't there yet
    return re.sub(r'(?s)<h4 class="ui top attached header">\s*Mirror settings.*?(?=<h4 class="ui top attached header">)', "", b.decode("utf8", "replace")).encode()

def people_pages():    # people, what everybody may look through, one's own lists (-p)
    q = ["", "?tab=repositories", "?tab=activity", "?tab=stars", "?tab=watching", "?tab=followers", "?tab=following", "?tab=overview", "?tab=nothing", "?q=a", "?q=nothing&sort=oldest", "?page=9", "?tab=activity&date=2026-12-22", "?sort=alphabetically&language=Go"]
    own = [f"/{k}{x}" for k in ("issues", "pulls") for x in ("", "?type=your_repositories", "?type=assigned", "?type=created_by", "?type=mentioned", "?type=review_requested", "?type=reviewed_by", "?state=closed", "?sort=oldest", "?q=a", "?type=your_repositories&page=2", "?type=your_repositories&sort=mostcomment&state=closed", "?labels=1")]
    return [f"/{u}{x}" for u in ("drew", "robin", "kim", "DREW") for x in q] + [f"/{u}{e}" for u in ("drew", "robin", "guild", "nobody") for e in (".rss", ".atom", ".keys", ".gpg", ".png")] + ["/avatar/nothing", "/user/avatar/drew/64"] \
      + ["/explore", "/explore/repos", "/explore/repos?q=a", "/explore/repos?sort=oldest", "/explore/repos?sort=moststars", "/explore/repos?sort=alphabetically&page=2", "/explore/repos?only_show_relevant=true", "/explore/repos?topic=1&q=x", "/explore/users", "/explore/users?q=ro", "/explore/users?sort=oldest", "/explore/users?sort=reversealphabetically", "/explore/organizations", "/explore/organizations?sort=alphabetically", "/explore/topics/search?q=a", "/explore/code", "/sitemap.xml", "/explore/users/sitemap-1.xml", "/explore/repos/sitemap-1.xml"] \
      + own + ["/milestones", "/milestones?state=closed", "/milestones?q=a", "/milestones?sort=furthestduedate", "/notifications", "/notifications?q=read", "/notifications?page=2", "/notifications/subscriptions", "/notifications/subscriptions?state=closed", "/notifications/watching", "/notifications/new", "/notifications?div-only=true", "/org/guild/issues", "/org/guild/pulls", "/org/guild/milestones", "/org/guild/issues?state=closed", "/org/cellar/issues", "/user/stopwatches"]
def file_pages():                           # drew/papers and drew/nooks, of make-papers.sh
    at = "/drew/papers/src/branch/main/"; files = ["README.org", "notes/more.org", "fruit.csv", "semi.csv", "wrong.csv", "nothing.csv", "many.csv", "new.csv", "tables.tsv", "show.cast"]
    commits = [c["sha"] for c in json.loads(urllib.request.urlopen(REF + "/api/v1/repos/drew/papers/commits?limit=9").read())]
    return ["/drew/papers", "/drew/papers/src/branch/main/notes", *(at + f for f in files), at + "fruit.csv?display=source", at + "README.org?display=source", *("/drew/papers/commit/" + c + q for c in commits for q in ("", "?style=split")),
            *(f"/drew/papers/src/commit/{commits[-1]}/{f}" for f in ("bars.csv", "words.csv", "tabs.tsv", "fruit.csv")),
            "/drew/nooks", *("/drew/nooks/src/branch/main/" + f for f in ("docs", "both", "links", "other", "broken", ".github", "links/README.md", "broken/README.md", "both/readme.org"))]

def code_pages():      # branches, who wrote which line, searching, finding a file, the graph, activity, feeds (-c)
    at = ["/branches", "/branches?q=a", "/branches?page=2", "/blame/branch/main/README.md", "/find/branch/main", "/tree-list/branch/main", "/search", "/search?q=a", "/search?q=the&mode=regexp", "/search?q=nothingatall", "/graph", "/graph?mode=monochrome", "/activity", "/activity/daily", "/activity/monthly", "/activity/yearly", "/activity/contributors", "/activity/code-frequency", "/activity/recent-commits", "/rss/branch/main", "/atom/branch/main", "/rss/branch/main/README.md", ".rss", ".atom",
      "/badges/issues.svg", "/badges/issues/open.svg", "/badges/issues/closed.svg", "/badges/pulls/open.svg", "/badges/release.svg", "/badges/stars.svg", "/badges/topics/nothing.svg", "/_edit/main/README.md", "/_new/main/", "/_new/main/docs/x.txt", "/_delete/main/README.md", "/_upload/main/", "/_diffpatch/main/", "/_edit/main/nothing.txt", "/_edit/nowhere/README.md", "/issues/new/choose", "/contributors", "/nothing"]
    more = ["/drew/diffs/blame/branch/main/numbers.txt", "/drew/diffs/blame/branch/main/words.txt", "/drew/diffs/blame/branch/main/docs", "/drew/diffs/blame/branch/main/nosuch.txt", "/drew/diffs/blame/commit/0123456789", "/drew/diffs/blame/tag/v1/numbers.txt", "/drew/diffs/graph?page=2", "/drew/diffs/graph?branch=refs/heads/side", "/drew/diffs/graph?branch=refs/heads/nothing", "/drew/diffs/search?q=line&page=2", "/drew/diffs/search?q=line&path=docs", "/drew/diffs/find/tag/v1", "/drew/diffs/tree-list/tag/v1", "/drew/sample/branches/list", "/drew/diffs/branches/list"] \
      + [f"/{r}/{p}" for r in ("drew/sample", "drew/diffs") for p in ("commits/HEAD", "src/HEAD", "compare/HEAD", "compare/HEAD...main", "tags.rss", "tags.atom", "releases.rss")] + ["/drew/sample/compare/v1.0...HEAD", "/drew/diffs/raw/branch/main/box.svg", "/drew/diffs/media/branch/main/box.svg", "/drew/diffs/src/branch/main/box.svg", "/drew/diffs/src/branch/main/box.svg?display=source", "/drew/diffs/raw/branch/main/words.txt"]
    return [f"/{r}{p}" for r in ("drew/sample", "drew/diffs", "drew/talk", "drew/shelf", "guild/closed", "drew/empty") for p in at] + more
def code_left_out(b):   # what the editor can show beforehand comes in any order there, and here it is Markdown only; when the page was made; the name in the title of a page that isn't there
    t = re.sub(r' data-previewable-extensions="[^"]*"', "", b.decode("utf8", "replace"))
    t = re.sub(r'(<absolute-date date="[^"]{11})[^"]*', r"\1", t)
    return re.sub(r"(?s)^(.*?<title>Page not found).*?</title>.*?</head>", r"\1", t).encode()
def wiki_pages():      # wikis (-w), made by test/data/make-wiki.py
    q = ["", "/", "/Home", "/Second-Page", "/second-page", "/with-dash", "/with-dash.-", "/100%25+Free+%26+%3Cb%3E", "/Notes%2F2026", "/Notes/2026", "/2000-01-02+meeting.-", "/page.md.-", "/page.md", "/Home.md", "/gr%C3%B6%C3%9Fe-%E2%98%82", "/page10", "/page-9-moved", "/page9", "/_Sidebar", "/_Footer", "/Nowhere", "/../Home", "/a%2F..%2FHome",
         "?action=_pages", "?action=_new", "?action=_new&title=A+%3Cb%3E", "?action=nothing", "/Second-Page?action=_revision", "/page-9-moved?action=_revision", "/Second-Page?action=_revision&page=2", "/Second-Page?action=_edit", "/_Sidebar?action=_edit", "/Nowhere?action=_edit", "/Nowhere?action=_revision",
         "/search", "/search?q=needle", "/search?q=another+moved", "/search?q=nothingatall", "/search?q=%25", "/raw/Home", "/raw/Home.md", "/raw/Second-Page", "/raw/nothing.png", "/raw/", "/commit/0123456789", "/commit/nothex"]
    return [f"/{r}/wiki{x}" for r in ("drew/sample", "drew/shelf", "guild/closed") for x in q] + [f"/{r}/wiki{x}" for r in ("drew/talk", "drew/secret", "drew/empty", "hall/table", "cellar/safe", "drew/nowhere") for x in ("", "/Home", "?action=_pages", "?action=_new", "/Home?action=_edit", "/raw/x", "/search?q=a")] \
      + ["/drew/sample.wiki", "/drew/sample.wiki/Home", "/drew/sample", "/drew/shelf", "/guild/closed"] + [f"/drew/sample/wiki/commit/{c}{e}" for c in wiki_commits() for e in ("", ".diff", ".patch", "?style=split")]
def wiki_commits():
    d = json.load(urllib.request.urlopen(REF + "/api/v1/repos/drew/sample/wiki/revisions/Second-Page")); h = json.load(urllib.request.urlopen(REF + "/api/v1/repos/drew/sample/wiki/revisions/page-9-moved"))
    return [d["commits"][0]["sha"], d["commits"][-1]["sha"], h["commits"][0]["sha"][:12]]
def admin_pages():     # administration (-a): only drew may
    at = ["", "/self_check", "/users", "/users?q=ro", "/users?status_filter[is_admin]=1", "/users?status_filter[is_2fa_enabled]=0&sort=oldest", "/users?sort=reverselastlogin", "/users?page=9", "/users/new", "/users/1", "/users/2", "/users/2/edit", "/users/1/edit", "/users/8", "/users/999", "/orgs", "/orgs?q=gu", "/orgs?sort=newest", "/repos", "/repos?q=sam", "/repos?sort=gitsize", "/repos/unadopted", "/emails", "/emails?q=ro", "/emails?is_primary=true&sort=reverseemail", "/notices", "/hooks", "/system-hooks/forgejo/new", "/default-hooks/slack/new", "/system-hooks/999", "/config", "/config/settings", "/monitor/cron", "/monitor/stats", "/monitor/queue", "/monitor/stacktrace", "/auths", "/packages", "/applications", "/actions/runners", "/nothing"]
    return ["/admin" + p for p in at]
def admin_left_out(b):   # the applications aren't there yet; how the servers do and what they are is each its own
    t = b.decode("utf8", "replace")
    t = re.sub(r'(?s)<details class="item toggleable-item"[^>]*>\s*<summary>Integrations</summary>.*?(<a class="(?:active )?item" href="/admin/hooks">.*?</a>).*?</details>', r"\1", t)
    t = re.sub(r'(?s)<tr>(?:(?!</tr>).)*? value="(?:archive_cleanup|delete_repo_archives|delete_missing_repos|delete_generated_repository_avatars|resync_all_ssh\w+|update_checker|rebuild_issue_indexer)"(?:(?!</tr>).)*</tr>', "", t)   # tasks that have nothing to do here
    t = re.sub(r'(?s)(<td>(?:@[^<]*|-)</td>)\s*<td>(?:(?!</tr>).)*</tr>', r"\1</tr>", t)      # when they ran, and how often
    t = re.sub(r'(<absolute-date date="[^"]{11})[^"]*', r"\1", t)                             # signing in for this very test
    return re.sub(r'(?s)<dl class="admin-dl-horizontal".*?</dl>', "", t).encode()

def main():
    quiet = "-q" in sys.argv; paths = [a for a in sys.argv[1:] if a.startswith("/")] or (MARKDOWN if "-m" in sys.argv else EMPTY if "-n" in sys.argv else diff_pages() if "-d" in sys.argv else issue_pages() if "-i" in sys.argv else release_pages() if "-r" in sys.argv else org_pages() if "-o" in sys.argv else own_org_pages() if "-g" in sys.argv else settings_pages() if "-s" in sys.argv else repo_settings_pages() if "-e" in sys.argv else wiki_pages() if "-w" in sys.argv else people_pages() if "-p" in sys.argv else file_pages() if "-f" in sys.argv else code_pages() if "-c" in sys.argv else admin_pages() if "-a" in sys.argv else PAGES)
    jobs = []
    for who, user in (("visitor", None), ("drew", ("drew", "reference-Pass1"))) + ((("robin", ("robin", "reference-Pass1")), ("kim", ("kim", "reference-Pass1"))) if {"-o", "-s", "-g", "-e", "-p", "-c", "-a", "-w", "-f"} & set(sys.argv) else ()):
        if "-v" in sys.argv and user and "-u" not in sys.argv: continue
        a, b = opener(REF, user), opener(OURS, user)
        jobs += [(who, p, a, b) for p in paths if user or not p.startswith("/user/search_candidates")]   # Forgejo tells a visitor too who has an account
    def one(job):
        who, p, a, b = job; x, y = fetch(a, REF, p), fetch(b, OURS, p)
        if "-r" in sys.argv: x, y = ((*r[:2], re.sub(rb"\b\d+ downloads?\b", b"N downloads", r[2])) for r in (x, y))   # this very test downloads; release-writes.py compares the counts
        if "-s" in sys.argv: x, y = ((*r[:2], without_left_out(r[2])) for r in (x, y))
        if "-g" in sys.argv: x, y = ((*r[:2], org_left_out(who, p, r[2])) for r in (x, y))
        if "-e" in sys.argv: x, y = ((*r[:2], re.sub(rb'"last_login":"[^"]*"', b"", repo_left_out(r[2]))) for r in (x, y))
        if "-c" in sys.argv: x, y = ((*r[:2], code_left_out(r[2])) for r in (x, y))
        if "-a" in sys.argv: x, y = ((*r[:2], admin_left_out(r[2])) for r in (x, y))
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
