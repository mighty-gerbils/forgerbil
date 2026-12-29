#!/usr/bin/env python3
"""api.py [-v] [path…]: asks the reference (3017) and the port (3018) the same of their API, as a visitor, with passwords and with tokens
of different scopes (-o: about organisations and what teams give; test/data/make-tokens.py and make-orgs.py make them; the port needs a copy of the data made after that), and compares the status,
the headers and the JSON, field by field and in order. -v shows every difference."""
import base64, concurrent.futures, http.client, itertools, json, os, re, sys, threading, urllib.error, urllib.parse, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); sys.dont_write_bytecode = True; import named   # ours says Forgerbil: read as Forgejo
REF, OURS = "http://localhost:3017", "http://localhost:3018"
T = json.load(open(os.path.expanduser("~/.cache/forgerbil-scratch/tokens.json")))
basic = lambda n, p="reference-Pass1": "Basic " + base64.b64encode(f"{n}:{p}".encode()).decode()
WHO = {"visitor": None, "drew": basic("drew"), "robin": basic("robin"), "kim": basic("kim"), **{"token " + n: "token " + t for n, t in T.items()}}
HEADERS = ("Content-Type", "Link", "X-Total-Count", "Access-Control-Expose-Headers", "X-Page", "X-PerPage", "X-Total", "X-PageCount", "X-HasMore", "X-Gitea-Object-Type", "Cache-Control", "Content-Disposition")
# where the port differs on purpose: (who, path, what), each a pattern
MEANT = [(r".", r"^(nothing|repos/drew)$", r"."),                    # an address that isn't there: JSON
  (r".", r"^pulls|/pulls(\?|$)", r"merged_by"),              # Forgejo leaves out who merged in a list
  (r".", r".", r"parent\.permissions\."),                    # Forgejo gives the rights in the fork
  (r"robin|kim|public", r"^users/drew/repos", r"^(Link|X-Total-Count)|^\["),  # Forgejo counts, and leaves room for, private ones they can't see
  (r"one-repo|one-write", r".", r"user\.(language|last_login|active)"),     # an administrator's token for some repositories isn't an administrator's: of others it tells what everybody is told
  (r"one-repo|one-write", r".", r"user_can_|permissions\."),           # Forgejo says a token for another repository could write here
  (r".", r"^repos/search\?sort=updated&order=desc", r"^\.data\[[34]\]"),   # two changed in the same second: SQLite's order
  (r".", r"^repos/drew/sample/contents/\.git/", r"."),        # Forgejo: 500
  (r".", r"since=x", r"message"), (r".", r"sha=nope", r"^(0|\.)"),    # Forgejo: an empty text
  (r".", r"branches/main%5E", r"."),                          # main^ is no branch's name
  # organisations. Who can't see one is told the same everywhere, as if it weren't there; Forgejo lists its public members, labels and repositories, or says 401 or 403
  (r"visitor", r"^(orgs|users)/(hall|cellar)", r"."), (r"kim", r"^(orgs|users)/cellar|orgs/cellar/perm", r"."),
  (r".", r"^users/\w+/orgs/(robin|nothing)/", r"."), (r".", r"^teams/\d+/repos/drew/", r"^\."),   # no organisation at all: other words, or 200
  (r"robin|kim", r"^users/\w+/orgs/hall/perm", r"^(status 200 / 403|\.|Cache)"),                  # what somebody else may do there is for its members to know
  (r"visitor", r"^orgs$", r"email"), # an e-mail address isn't for visitors
  (r"robin-public|one-repo|notify", r"^orgs(\?|$)", r"."), (r"robin-public", r"^user/teams", r"."),  # Forgejo forgets to ask what the token is for
  (r"robin-public", r"^users/guild/repos", r"^X-Total"), (r"robin-public", r"^users/cellar", r"."),
  (r".", r"/permission$", r"^\.user\."),                      # Forgejo shows them as the repository's owner would see them, the port as who asks
  (r"token", r"^users?/", r"required scope"),                # which of several scopes are named
  # who hides that they belong to an organisation is told to its members only; feeds tell what is about a part one may read, and a token too; so labels
  (r"visitor|robin|kim|token", r"^repos/(guild|hall|cellar)/\w+/(assignees|reviewers|collaborators)$", r"."), (r"robin", r"^repos/cellar/safe/(labels|milestones)", r"."),
  (r"robin|kim", r"^(users/(drew|guild)|repos/guild/closed)/(activities/feeds|heatmap)", r"."), (r"token (read-user|user-and-repo|read-repo|read-issue|one-repo)", r"/(activities/feeds|heatmap)", r"."),
  # a token for public things acts for nobody as an administrator: not told what only those see of others, nor given more than others where its owner has no part
  (r"token public", r"^(users/|user/follow|repos/search|user/(starred|subscriptions)|repos/)", r"\.(login_name|source_id|email|language|is_admin|last_login|active|prohibit_login)\b|permissions\.|user_can_"), (r"token public", r"^repos/robin/talk/", r"."),
  (r"token (robin-)?public$", r"^user/(emails|settings|applications|gpg_key_token|list_blocked)", r"."),   # one's own account isn't for public things
  (r"token (read-user|user-and-repo)", r"^user/(times|stopwatches)", r"."),   # whose issues they are needs a token that reads issues
  (r"robin|kim|token", r"/issues/\d+/(dependencies|blocks)$", r"^(\.|\[)")]      # an issue one can't read has neither title nor address

def ask(base, path, who=None, method="GET", headers={}):
    r = urllib.request.Request(base + "/api/v1/" + path, method=method, headers={**({"Authorization": who} if who else {}), **headers})
    try: a = urllib.request.urlopen(r, timeout=60)
    except urllib.error.HTTPError as e: a = e
    return a.status, {h: a.headers[h] for h in HEADERS if a.headers[h]}, a.read()
def clean(base, a):
    status, headers, body = a; headers = {k: re.sub("http://localhost:301[78]", "HOST", v) for k, v in headers.items()}; text = body.decode("utf8", "replace")
    text = re.sub("http://localhost:301[78]", "HOST", text)       # the copy keeps the reference's ROOT_URL
    if "json" not in headers.get("Content-Type", ""): return status, headers, text
    try: v = json.loads(text, object_pairs_hook=lambda p: [["{}", k, x] for k, x in p] or "{}")
    except ValueError: return status, headers, text
    # Go goes through a map for a commit's files: their order is chance
    def walk(v):
        if not isinstance(v, list): return v
        if v and v[0] == "{}" and v[1] == "files" and isinstance(v[2], list): return ["{}", "files", sorted(v[2], key=str)]
        if v and v[0] == "{}" and v[1] == "units" and isinstance(v[2], list): return ["{}", "units", sorted(v[2])]   # so it does for a team's units
        # repositories of the same name, sorted by name: which comes first is SQLite's choice
        if v and isinstance(v[0], list) and any(isinstance(x, list) and x[:2] == ["{}", "full_name"] for x in v[0]):
            get = lambda r, k: next(x[2] for x in r if x[1] == k); v = [r for _, g in itertools.groupby(v, lambda r: get(r, "name")) for r in sorted(g, key=lambda r: get(r, "id"))]
        return [walk(x) for x in v]
    return status, headers, walk(v)
def flat(v, at=""):
    if isinstance(v, list):
        if v and v[0] == "{}": yield from flat(v[2], at + "." + v[1]); return
        named = v and all(isinstance(x, list) and x and x[0] == "{}" for x in v)
        if not v: yield at, "[]"
        for i, x in enumerate(v): yield from flat(x, at if named else f"{at}[{i}]")
    else: yield at, json.dumps(v, ensure_ascii=False)
def meant(who, path, what): return any(re.search(w, who) and re.search(p, path) and re.search(d, what) for w, p, d in MEANT)
def differences(a, b):
    out = [] if a[0] == b[0] else [f"status {a[0]} / {b[0]}"]
    out += [f"{h}: {a[1].get(h)} / {b[1].get(h)}" for h in HEADERS if a[1].get(h) != b[1].get(h)]
    if a[0] == 401 and b[0] == 401: return out      # Forgejo repeats the token it was given; the port doesn't
    if a[2] != b[2]:
        x, y = (list(flat(v)) if isinstance(v, list) else list(enumerate(str(v).splitlines())) for v in (a[2], b[2]))
        dx, dy = dict(x), dict(y); some = [f"{k}: {str(dx.get(k, '(none)'))[:150]} / {str(dy.get(k, '(none)'))[:150]}" for k in dict.fromkeys([k for k, _ in x] + [k for k, _ in y]) if dx.get(k) != dy.get(k)]
        out += some or ["the fields come in another order"]
    return out

def paths():
    one = json.loads(ask(REF, "repos/drew/diffs/commits?limit=50&stat=false&files=false&verification=false")[2]); ids = [c["sha"] for c in one]
    many = ["version", "settings/ui", "settings/api", "settings/repository", "settings/attachment", "user", "user/repos", "user/repos?order_by=newest", "user/repos?order_by=x", "users/search", "users/search?q=ro", "users/search?uid=1", "users/search?sort=newest&limit=1", "users/drew", "users/robin", "users/DREW", "users/nobody", "users/drew/repos", "users/drew/repos?limit=2&page=2", "users/robin/repos",
      "repos/search", "repos/search?q=dif", "repos/search?limit=2", "repos/search?limit=2&page=2", "repos/search?page=9", "repos/search?sort=updated&order=desc", "repos/search?sort=id", "repos/search?sort=x", "repos/search?mode=fork", "repos/search?mode=source", "repos/search?mode=x", "repos/search?uid=1", "repos/search?uid=2", "repos/search?uid=1&exclusive=true", "repos/search?private=false", "repos/search?is_private=true", "repos/search?q=drew/talk",
      "repos/search?q=pull&includeDesc=true", "repositories/1", "repositories/2", "repositories/99", "repositories/x", "nothing", "repos/drew", "repos/nobody/x", "repos/drew/nothing"]
    many += [f"repos/drew/sample/actions/{q}" for q in ("variables/NOPE", "runs/999999", "runs/999999/jobs", "runs/999999/artifacts", "runs/999999/logs", "jobs/999999", "jobs/999999/logs", "artifacts/999999", "artifacts/999999/zip", "runners/999999")] + ["packages/drew/generic/none/1", "packages/drew/generic/none/1/files"]
    for r in ("drew/sample", "drew/secret", "robin/talk"):
        many += [f"repos/{r}{p}" for p in ("", "/branches", "/tags", "/forks", "/commits?limit=3", "/contents", "/languages", "/labels", "/milestones", "/issues", "/pulls", "/issues/comments")]
    s = "repos/drew/sample/"; many += [s + p for p in ("branches/main", "branches/feature", "branches/nope", "branches/main%5E", "tags/v1.0", "tags/nope", "commits?sha=v1.0", "commits?sha=main~1", "commits?sha=nope", "commits?path=README.md", "commits?path=nope", "commits?limit=1&page=2", "commits?not=v1.0", "commits?stat=false&files=false&verification=false",
      "git/commits/main", "git/commits/nope", "git/commits/a%20b", "contents/README.md", "contents/README.md?ref=v1.0", "contents/README.md?ref=nope", "contents/nope", "contents/.git/config", "raw/README.md", "raw/main/README.md", "raw/v1.0/README.md", "raw/README.md?ref=feature", "raw/nope", "contents/src", "contents/?ref=feature")]
    d = "repos/drew/diffs/"; many += [d + "branches", d + "tags", d + "commits", d + "commits?page=2", d + "commits?limit=50&page=2", d + "contents", d + "contents/docs", d + "contents/twenty", d + "contents/twenty/01.txt", d + "contents/gr%C3%B6%C3%9Fe%20%E2%98%83.txt", d + "commits?path=numbers.txt", d + "commits?sha=side"]
    many += [d + "git/commits/" + i for i in ids if ids.index(i) < 25] + [d + "git/commits/" + ids[0][:9], d + "contents?ref=" + ids[0], d + "contents?ref=" + ids[0][:9], d + "raw/" + ids[0] + "/numbers.txt"]
    t = "repos/drew/talk/"; many += [t + p for p in ("labels", "labels?limit=2&page=2", "labels?sort=mostissues", "labels/1", "labels/bug", "labels/99", "milestones", "milestones?state=closed", "milestones?state=open", "milestones?name=1", "milestones/1", "milestones/99", "issues", "issues?limit=5&page=2", "issues?state=closed", "issues?state=all&type=pulls", "issues?state=all&type=issues", "issues?state=all&sort=oldest",
      "issues?sort=mostcomment", "issues?sort=leastupdate", "issues?sort=nearduedate", "issues?labels=bug", "issues?labels=nolabel", "issues?labels=bug,nolabel", "issues?milestones=1", "issues?created_by=robin", "issues?created_by=nobody", "issues?assigned_by=drew", "issues?mentioned_by=drew", "issues?since=2099-01-01T00:00:00Z", "issues?before=2099-01-01T00:00:00Z", "issues?since=x", "issues/comments", "issues/comments?limit=3", "issues/999", "issues/x", "issues/1/labels", "issues/999/comments",
      "issues/comments/1", "issues/comments/2", "issues/comments/999", "pulls", "pulls?state=all", "pulls?state=closed", "pulls?state=all&sort=oldest", "pulls?state=all&sort=leastupdate", "pulls?state=all&sort=mostcomment", "pulls?state=all&base=main", "pulls?poster=robin&state=all", "pulls?poster=nobody", "pulls?labels=1&state=all", "pulls?milestone=1&state=all", "pulls/1", "pulls/999", "pulls/30.diff", "pulls/30.patch")]
    many += [t + f"issues/{n}" for n in (1, 2, 3, 4, 5, 30, 31)] + [t + f"issues/{n}/comments" for n in (1, 2, 30)] + [t + f"pulls/{n}{p}" for n in range(30, 35) for p in ("", "/commits", "/files", "/files?limit=1")]
    return many
FEW = ["user", "version", "settings/ui", "users/drew", "users/robin", "users/search", "user/repos", "users/drew/repos", "repos/search", "repositories/2", "repos/drew/sample", "repos/drew/secret", "repos/drew/secret/contents", "repos/drew/secret/issues", "repos/drew/sample/branches", "repos/drew/sample/issues", "repos/drew/talk/pulls?limit=1", "repos/drew/talk/labels", "repos/robin/talk"]

def org_paths():             # guild, hall and cellar of test/data/make-orgs.py, their teams, and what each person may see of their repositories
    many = ["orgs", "orgs?limit=1&page=2", "user/orgs", "user/orgs?limit=1", "user/teams", "user/repos", "repos/search", "repos/search?team_id=7", "users/search", "users/guild", "users/cellar", "users/guild/repos", "users/cellar/repos"]
    for o in ("guild", "hall", "cellar", "Guild", "nothing", "robin"):
        many += [f"orgs/{o}{p}" for p in ("", "/members", "/members?limit=1&page=2", "/public_members", "/teams", "/teams?limit=2", "/teams/search?q=e", "/teams/search?q=OWN&include_desc=false", "/labels", "/labels?limit=1&page=1", "/labels/12", "/labels/1", "/labels/of%20the%20guild", "/members/robin", "/members/kim", "/members/nobody", "/public_members/robin", "/public_members/drew", "/repos", "/list_blocked")]
        many += [f"users/{u}/orgs/{o}/permissions" for u in ("drew", "robin", "kim")]
    many += [f"users/{u}/orgs" for u in ("drew", "robin", "kim", "nobody", "guild")] + [f"teams/{n}{p}" for n in (4, 5, 6, 7, 8, 9, 10, 11, 99, "x") for p in ("", "/members", "/members/robin", "/members/nobody", "/repos", "/repos/guild/closed", "/repos/cellar/safe", "/repos/drew/sample")]
    return many + [f"repos/{r}{p}" for r in ("guild/open", "guild/closed", "hall/table", "cellar/vault", "cellar/safe") for p in ("", "/branches", "/forks", "/commits", "/contents", "/contents/README.md", "/raw/README.md", "/tags", "/releases", "/labels", "/milestones", "/issues", "/issues?type=pulls", "/issues/1", "/issues/1/comments", "/pulls", "/pulls/2", "/pulls/2/files", "/issues/2")]
ORG_WHO = ["visitor", "drew", "robin", "kim", "token kim-all", "token read-org", "token robin-public", "token one-repo", "token notify"]

SET_WHO = ["visitor", "drew", "robin", "kim"] + ["token " + n for n in T]
def set_paths():             # a repository's settings as they are read, and who stars and watches what
    for r in ("drew/sample", "drew/talk", "drew/secret", "guild/open", "hall/plans", "cellar/vault", "robin/talk", "nobody/nothing"):
        for q in ("collaborators", "collaborators/robin", "collaborators/nobody", "collaborators/robin/permission", "collaborators/drew/permission", "collaborators/kim/permission", "collaborators/nobody/permission", "assignees", "reviewers", "teams", "teams/owners",
                  "teams/nothing", "keys", "keys/1", "keys/999", "keys?fingerprint=x", "topics", "topics?limit=1&page=2", "stargazers", "stargazers?limit=1", "subscribers", "subscribers?limit=1&page=2", "subscription"): yield f"repos/{r}/{q}"
        yield f"user/starred/{r}"
    for u in ("drew", "robin", "kim", "guild", "nobody"): yield f"users/{u}/starred"; yield f"users/{u}/subscriptions"
    yield from ("user/starred", "user/subscriptions", "user/subscriptions?limit=2", "user/subscriptions?limit=2&page=2", "topics/search?q=e", "topics/search", "topics/search?q=nothing-like-this")

def new_paths():             # people, what happened, git's own objects, statuses, what an issue needs, time spent, administration (-n)
    yield from ("user/emails", "user/settings", "user/followers", "user/following", "user/following/robin", "user/following/nobody", "user/gpg_keys", "user/gpg_keys/1", "user/times", "user/stopwatches", "gitignore/templates", "gitignore/templates/Go", "gitignore/templates/nothing", "licenses", "licenses/MIT", "licenses/nothing",
                "label/templates", "label/templates/Default", "label/templates/nothing", "signing-key.gpg", "nodeinfo", "repos/issues/search", "repos/issues/search?state=closed&limit=3", "repos/issues/search?type=pulls&q=a", "repos/issues/search?created=true", "repos/issues/search?labels=bug", "repos/issues/search?owner=guild", "repos/issues/search?milestones=1", "repos/issues/search?priority_repo_id=2", "repositories/1", "orgs/guild/activities/feeds", "orgs/cellar/activities/feeds")
    for u in ("drew", "robin", "kim", "guild", "nobody"): yield from (f"users/{u}/{q}" for q in ("followers", "following", "following/drew", "tokens", "tokens?limit=1&page=2", "activities/feeds", "activities/feeds?limit=3&page=2", "activities/feeds?only-performed-by=true", "activities/feeds?date=2026-12-23", "heatmap", "gpg_keys"))
    for r in ("drew/sample", "drew/talk", "drew/diffs", "drew/secret", "drew/empty", "guild/closed", "robin/talk"):
        yield from (f"repos/{r}/{q}" for q in ("assignees", "reviewers", "activities/feeds", "activities/feeds?limit=2&page=2", "git/refs", "git/refs/heads", "git/refs/heads/main", "git/refs/tags/v1.0", "git/refs/nothing", "git/trees/main", "git/trees/main?recursive=true", "git/trees/main?per_page=2&page=2", "git/trees/nothing", "git/tags/0123456789012345678901234567890123456789", "git/blobs/0123456789012345678901234567890123456789", "git/notes/main",
                                              "commits/main/status", "commits/main/statuses", "statuses/main", "commits/nothing/status", "compare/main...main", "compare/main...feature", "compare/HEAD...main", "compare/main...HEAD", "push_mirrors", "compare/nothing...main", "editorconfig/README.md", "signing-key.gpg", "times", "times/drew", "issues/pinned", "pulls/pinned", "new_pin_allowed", "issue_templates", "issue_config", "issue_config/validate", "flags", "media/README.md", "archive/main.zip/x", "branches/main/x"))
    for n in (1, 2, 3, 30, 31, 999): yield from (f"repos/drew/talk/issues/{n}/{q}" for q in ("timeline", "timeline?limit=3&page=2", "dependencies", "blocks", "times", "assets", "subscriptions", "reactions", "comments"))
    yield from (f"repos/drew/talk/pulls/{q}" for q in ("main/feature", "main/nothing", "30/merge", "33/merge", "30/reviews"))
    for r in ("drew/sample", "drew/shelf", "drew/talk", "guild/closed", "drew/secret", "drew/empty", "hall/table", "drew/nowhere"):
        yield from (f"repos/{r}/wiki/{q}" for q in ("pages", "pages?limit=3&page=2", "pages?page=9", "page/Home", "page/Second-Page", "page/with-dash.-", "page/100%25+Free+%26+%3Cb%3E", "page/Notes%2F2026", "page/_Sidebar", "page/Nowhere", "page/Home.md", "revisions/Second-Page", "revisions/Second-Page?page=2", "revisions/page-9-moved", "revisions/Nowhere"))
    yield from ("admin/users", "admin/users?limit=1&page=2", "admin/users?login_name=x", "admin/users?is_2fa_enabled=false", "admin/users?sort=newest", "admin/orgs", "admin/emails", "admin/emails/search?q=ro", "admin/users/robin/emails", "admin/users/robin/orgs", "admin/users/robin/tokens", "admin/users/nobody/emails", "admin/cron/nothing", "admin/hooks", "admin/nothing")

def main():
    verbose = "-v" in sys.argv; given = [a for a in sys.argv[1:] if not a.startswith("-")]
    jobs = [(w, p) for w in SET_WHO for p in (given or set_paths())] if "-s" in sys.argv else [(w, p) for w in SET_WHO for p in (given or new_paths())] if "-n" in sys.argv else [(w, p) for w in ORG_WHO for p in (given or org_paths())] if "-o" in sys.argv else [(w, p) for w in WHO for p in (given or (paths() if w in ("visitor", "drew", "robin") else FEW))]
    # to the same port with the same port number: the text of a page's address is as long on both sides
    def one(job): w, p = job; return job, [d for d in differences(clean(REF, ask(REF, p, WHO[w])), clean(OURS, ask(OURS, p, WHO[w]))) if not meant(w, p, d)]
    with concurrent.futures.ThreadPoolExecutor(8) as pool: done = list(pool.map(one, jobs))
    bad = [(j, d) for j, d in done if d]
    for (w, p), d in bad: print(f"{w}: {p}\n   " + "\n   ".join(d if verbose else d[:4] + ([f"… {len(d) - 4} more"] if len(d) > 4 else [])))
    print(f"{len(done) - len(bad)} of {len(done)} answers are the same")
    return 1 if bad else 0
sys.exit(main())
