#!/usr/bin/env python3
"""weight-refusals.py [modules | image]: what a push may contain and still keep nobody waiting, take no memory and lose nothing: trees that name 10^10 files, a file of
1 GB, commits without a readable author, 9,000 of them, a client that hangs up; and that a pull request's branch isn't thrown away or forgotten while nobody
looked. Starts the port itself, on a fresh copy with test/data/make-tokens.py. Three to five minutes; needs 200 MB of disk and a gigabyte that is all zeros."""
import importlib.util, json, os, re, shlex, socket, subprocess, sys, threading, time, urllib.request
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("tries", os.path.join(os.path.dirname(os.path.abspath(__file__)), "tries.py")); t = importlib.util.module_from_spec(s); s.loader.exec_module(t)
is_, db, page, api, url, sh, B, TOKENS = t.is_, t.db, t.page, t.api, t.url, t.sh, t.B, t.TOKENS; R = "/drew/heavy"; A = "repos/drew/heavy/"; C = t.work.name + "/c"; BARE = "drew/heavy.git"
os.mkdir(C); ENV = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0", **{f"GIT_{a}_{b}": "x@example.test" if b == "EMAIL" else "x" for a in ("AUTHOR", "COMMITTER") for b in ("NAME", "EMAIL")})
def run(*a, i=None, check=True):
    r = subprocess.run(["git", *a], cwd=C, env=ENV, input=i if i is None or isinstance(i, bytes) else i.encode(), capture_output=True, timeout=600)
    if check and r.returncode: raise RuntimeError(f"git {a}: {r.stderr.decode()[:500]}")
    return r.stdout.decode("utf8", "replace").strip()
def push(*what, repo="drew/heavy", who="drew"): return subprocess.run(["git", "push", "-q", url(repo, who), *what], cwd=C, env=ENV, capture_output=True, timeout=600).returncode
def later(name, want, look, seconds=30):
    end = time.time() + seconds
    while (got := look()) != want and time.time() < end: time.sleep(.2)
    is_(name, want, got)
on_disk = lambda script: sh(script.replace("GIT", f"git -c safe.directory='*' -C {BARE}")).strip()
def pull(head, base="main"): st, b = api("all", "POST", A + "pulls", {"head": head, "base": base, "title": head}, False); is_("opened: " + head, 201, st); return json.loads(b)["number"]
of_pull = lambda n, c: db(f"SELECT {c} FROM pull_request WHERE base_repo_id = (SELECT id FROM repository WHERE lower_name = 'heavy') AND \"index\" = {n}"); head = lambda n: on_disk(f"GIT rev-parse refs/pull/{n}/head")
class Beside:                                # somebody else, all the while: how long the slowest page took, and the most memory the server had
    def __enter__(self): self.go = True; self.slowest = 0; self.first = self.memory(); self.most = self.first; self.threads = [threading.Thread(target=f) for f in (self.ask, self.watch)]; [x.start() for x in self.threads]; return self
    def memory(self): return max([int(l.split()[0]) for l in subprocess.run(["podman", "top", "forgerbil-dev", "rss", "comm"], capture_output=True, text=True).stdout.split("\n")[1:] if l.split()[1:] and l.split()[1] not in ("git", "sh")] or [0]) // 1024
    def ask(self):
        while self.go:
            a = time.time()
            try: urllib.request.urlopen(B + "/", timeout=60).read()
            except OSError: self.slowest = 99
            self.slowest = max(self.slowest, time.time() - a); time.sleep(.1)
    def watch(self):
        while self.go: self.most = max(self.most, self.memory()); time.sleep(.5)
    def __exit__(self, *_): self.go = False; [x.join() for x in self.threads]
    def fine(self, name, megabytes=600, seconds=1.5): is_(f"others are answered meanwhile: {name}", True, self.slowest < seconds or round(self.slowest, 1)); is_(f"memory stays: {name}", True, self.most - self.first < megabytes or (self.first, self.most))

t.start("\n[server]\nLFS_START_SERVER = true\n")
is_("a repository", 201, api("all", "POST", "user/repos", {"name": "heavy", "auto_init": True, "default_branch": "main"})); subprocess.run(["git", "clone", "-q", url("drew/heavy", "drew"), C], check=True, env=ENV); root = run("rev-parse", "HEAD"); repo = db("SELECT id FROM repository WHERE lower_name = 'heavy'")
line = lambda: int(db(f"SELECT count(*) FROM action WHERE repo_id = {repo} AND op_type = 5 AND user_id = 1"))

# ten levels of ten folders, all the same: 10^10 files in 150 KB
def bomb(words):
    o = run("hash-object", "-w", "--stdin", i=words); mode = "100644 blob"
    for _ in range(10): o = run("mktree", i="".join(f"{mode} {o}\t{c}\n" for c in "abcdefghij")); mode = "040000 tree"
    return run("commit-tree", o, "-p", root, "-m", "small")
one, two = bomb("1"), bomb("2")
with Beside() as b:
    is_("they are taken", 0, push(one + ":refs/heads/one", two + ":refs/heads/two")); n = pull("one", "two"); time.sleep(1); is_("such a pull request can't be merged", True, of_pull(n, "status") in ("0", "4") or of_pull(n, "status")); is_("nor by force", 405, api("all", "POST", f"{A}pulls/{n}/merge", {"do": "merge", "force_merge": True}))
    is_("one by refs/for/", True, push(one + ":refs/for/two/x") in (0, 1)); is_("the whole tree isn't listed", 422, api("all", "GET", f"{A}git/trees/{one}?recursive=1")); is_("its top is", 200, api("all", "GET", f"{A}git/trees/{one}"))
    for p in (f"/pulls/{n}", f"/pulls/{n}/files", f"/compare/two...one", f"/commit/{one}", f"/tree-list/commit/{one}", "/src/branch/one/a/b", "/branches"): page("drew", R + p)
    is_("a remark on it", 201, api("all", "POST", f"{A}issues/{n}/comments", {"body": "x"}))
b.fine("trees without end"); was = line(); is_("on the default branch", 0, push("-f", one + ":main")); later("the push after it is told of", was + 1, line); is_("and back", 0, push("-f", root + ":main")); page("drew", R)

# a file of 1 GB
with open(C + "/big.bin", "wb") as f: f.truncate(1 << 30)
os.link(C + "/big.bin", C + "/README.txt"); os.link(C + "/big.bin", C + "/page.md"); run("rm", "-q", "--ignore-unmatch", "README.md"); run("add", "-A"); run("commit", "-q", "-m", "zeros"); at = run("rev-parse", "HEAD"); is_("a large file", 0, push(at + ":refs/heads/large")); time.sleep(1)
def loaded(path, method="GET"):
    r = urllib.request.urlopen(urllib.request.Request(B + path, method=method), timeout=300); n = 0
    while (x := r.read(1 << 20)): n += len(x)
    return n, r.headers["Content-Type"], r.headers["X-Content-Type-Options"]
with Beside() as b:
    for p in ("src/branch/large", "src/branch/large/big.bin", "src/branch/large/page.md", "blame/branch/large/page.md", f"commit/{at}"): is_("page " + p, 200, page("drew", f"{R}/{p}")[0])
    is_("not to be edited", 404, page("drew", R + "/_edit/large/page.md")[0]); is_("the commit names it", True, "big.bin" in page("drew", f"{R}/commit/{at}")[1])
    want = ((1 << 30), "application/octet-stream", "nosniff"); is_("raw", want, loaded(R + "/raw/branch/large/big.bin")); is_("asked twice at once", 2, sum(x == 1 << 30 for x in t.many(2, lambda _: loaded(R + "/raw/branch/large/big.bin")[0])))
    blob = run("rev-parse", at + ":big.bin"); is_("by its name", want, loaded(f"{R}/raw/blob/{blob}")); is_("media", want, loaded(R + "/media/branch/large/big.bin")); is_("API", want, loaded(f"/api/v1/{A}raw/big.bin?ref=large")); is_("shown alone", want, loaded(R + "/render/branch/large/page.md"))
    is_("HEAD", (0, *want[1:]), loaded(R + "/raw/branch/large/big.bin", "HEAD")); is_("contents", 200, api("all", "GET", A + "contents/big.bin?ref=large"))
b.fine("1 GB", 700)

# a commit whose author and date nobody can read: git takes none any more (transfer.fsckObjects, as in Forgejo), but old repositories hold some
run("checkout", "-q", "-f", "-B", "w", root); tree = run("rev-parse", root + "^{tree}"); text = f"tree {tree}\nparent {root}\nauthor broken\ncommitter broken\n\nodd\n"; odd = run("hash-object", "-t", "commit", "-w", "--stdin", "--literally", i=text); is_("an odd commit isn't taken", 1, push(odd + ":refs/heads/odd"))
is_("one is there already", odd, on_disk(f"printf %s {shlex.quote(text)} | GIT hash-object -t commit -w --stdin --literally")); is_("a branch of it", 201, api("all", "POST", A + "branches", {"new_branch_name": "odd", "old_ref_name": odd})); later("its branch is known", odd, lambda: db(f"SELECT commit_id FROM branch WHERE repo_id = {repo} AND name = 'odd'"))
was = line(); open(C + "/a.txt", "w").write("1\n"); run("add", "-A"); run("commit", "-q", "-m", "ordinary"); is_("an ordinary push", 0, push("HEAD:refs/heads/plain")); later("is told of", True, lambda: line() > was)
for p in ("", "/src/branch/odd", "/commits/branch/odd", f"/commit/{odd}", "/branches", "/graph", f"/pulls/{pull('odd')}"): is_("page " + (p or "/"), 200, page("drew", R + p)[0])
is_("API: branches", 200, api("all", "GET", A + "branches")); is_("API: the commit", 200, api("all", "GET", A + "git/commits/" + odd))

# 9,000 commits and a tag at once, on a branch with a pull request
run("checkout", "-q", "-B", "many", root); open(C + "/m.txt", "w").write("1\n"); run("add", "-A"); run("commit", "-q", "-m", "first"); first = run("rev-parse", "HEAD"); push("HEAD:refs/heads/many"); n = pull("many")
run("fast-import", "--quiet", "--force", i="".join(f"commit refs/heads/many\ncommitter x <x@example.test> {1700000000 + i} +0000\ndata 2\nx\n" + (f"from {first}\n" if i == 0 else "") + "\n" for i in range(9000))); last = run("rev-parse", "many")
with Beside() as b:
    is_("9,000 commits", 0, push("many:refs/heads/many", "many:refs/tags/after-many")); later("the pull request follows", last, lambda: head(n), 120); later("the feed says how many", "1", lambda: db(f"SELECT count(*) FROM action WHERE repo_id = {repo} AND user_id = 1 AND op_type = 5 AND content LIKE '%\"Len\":9000%'"), 60); later("the tag is known", "9002", lambda: db(f"SELECT num_commits FROM release WHERE repo_id = {repo} AND tag_name = 'after-many'"), 60)
    is_("its page", 200, page("drew", f"{R}/pulls/{n}")[0]); is_("squashed", 200, api("all", "POST", f"{A}pulls/{n}/merge", {"do": "squash"}))
b.fine("9,000 commits")
is_("the page of its commits, before half a minute is over", 200, page("drew", f"{R}/pulls/{n}/commits")[0])

# who pushes hangs up as soon as all is sent: the branch moves, and what follows happens
run("fetch", "-q", "origin"); run("checkout", "-q", "-B", "gone", "origin/main"); open(C + "/g.txt", "w").write("1\n"); run("add", "-A"); run("commit", "-q", "-m", "one"); before = run("rev-parse", "HEAD"); push("HEAD:refs/heads/gone"); n = pull("gone")
open(C + "/g.txt", "w").write("2\n"); run("commit", "-q", "-a", "-m", "two"); new = run("rev-parse", "HEAD"); command = f"{before} {new} refs/heads/gone\0 report-status side-band-64k agent=x".encode()
body = b"%04x" % (len(command) + 4) + command + b"0000" + subprocess.run(["git", "pack-objects", "--stdout", "--revs", "-q"], cwd=C, env=ENV, input=f"{new}\n^{before}\n".encode(), capture_output=True, check=True).stdout
where = B[7:].split(":"); c = socket.create_connection((where[0], int(where[1]))); c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, b"\1\0\0\0\0\0\0\0")
c.sendall((f"POST {R}.git/git-receive-pack HTTP/1.1\r\nHost: {B[7:]}\r\nAuthorization: Basic {t.b64('drew:' + t.w.PASS)}\r\nContent-Type: application/x-git-receive-pack-request\r\nContent-Length: {len(body)}\r\n\r\n").encode() + body); time.sleep(.05); c.close()
later("the branch moved", new, lambda: on_disk("GIT rev-parse refs/heads/gone")); later("its row too", new, lambda: db(f"SELECT commit_id FROM branch WHERE repo_id = {repo} AND name = 'gone'")); later("and the pull request", new, lambda: head(n))

# a branch that is ahead of its pull request, as when much waits before it: not merged, not thrown away, then caught up with
open(C + "/g.txt", "w").write("3\n"); run("commit", "-q", "-a", "-m", "three"); newest = run("rev-parse", "HEAD"); push("HEAD:refs/heads/spare"); time.sleep(1); on_disk(f"GIT update-ref refs/heads/gone {newest}")
is_("not merged as it was", 409, api("all", "POST", f"{A}pulls/{n}/merge", {"do": "merge", "delete_branch_after_merge": True})); is_("its branch is there", newest, on_disk("GIT rev-parse refs/heads/gone")); later("it catches up", newest, lambda: head(n)); later("looked at", "2", lambda: of_pull(n, "status"))
is_("now it is", 200, api("all", "POST", f"{A}pulls/{n}/merge", {"do": "merge", "delete_branch_after_merge": True})); is_("with its branch", "", on_disk("GIT for-each-ref refs/heads/gone")); is_("and all commits are in", newest, on_disk(f"GIT merge-base main {newest}"))

# somebody brings a long branch up to date; elsewhere people go on working
run("fetch", "-q", "origin"); run("checkout", "-q", "-B", "long", root); run("fast-import", "--quiet", "--force", i="".join(f"commit refs/heads/long\ncommitter x <x@example.test> {1700000000 + i} +0000\ndata 2\nx\n" + (f"from {root}\n" if i == 0 else "") + f"M 100644 inline l.txt\ndata {len(str(i)) + 1}\n{i}\n\n" for i in range(3000))); is_("a long branch", 0, push("long:refs/heads/long")); n = pull("long"); later("looked at", "2", lambda: of_pull(n, "status"))
def rebase():
    try: urllib.request.urlopen(urllib.request.Request(f"{B}/api/v1/{A}pulls/{n}/update?style=rebase", b"{}", {"Content-Type": "application/json", "Authorization": "token " + TOKENS["all"]}), timeout=200)
    except OSError: pass
x = threading.Thread(target=rebase); a = time.time(); x.start(); time.sleep(1); b = time.time(); is_("an edit in another repository", 201, api("all", "POST", "repos/drew/talk/contents/meanwhile.txt", {"content": t.b64("x\n"), "branch": "main"})); is_("doesn't wait", True, time.time() - b < 3 or time.time() - b); is_("the other was still at it", True, x.is_alive()); x.join(); is_("and that ends", True, time.time() - a < 150 or time.time() - a)

# a file in LFS elsewhere isn't told of
oid = "ab" * 32; db(f"INSERT INTO lfs_meta_object (oid, size, repository_id, created_unix, updated_unix) SELECT '{oid}', 5, id, 1, 1 FROM repository WHERE lower_name = 'secret' AND owner_id = 1", True)
run("checkout", "-q", "-f", "-B", "lfs", root); open(C + "/p.dat", "w").write(f"version https://git-lfs.github.com/spec/v1\noid sha256:{oid}\nsize 5\n"); run("add", "-A"); run("commit", "-q", "-m", "a pointer"); push("HEAD:refs/heads/lfs"); is_("its lines are shown as they are", True, "sha256:" + oid in page("drew", f"{R}/commit/{run('rev-parse', 'HEAD')}")[1])

# who is on a tag rule's list makes such a tag by the page
is_("a rule for tags", 201, api("all", "POST", "repos/drew/talk/tag_protections", {"name_pattern": "w*", "whitelist_usernames": ["robin"]})); page("robin", "/drew/talk/branches/_new/branch/main", {"new_branch_name": "w1", "create_tag": "true"}); is_("robin's tag", "1", db("SELECT count(*) FROM release WHERE tag_name = 'w1'"))
page("drew", "/drew/talk/branches/_new/branch/main", {"new_branch_name": "w2", "create_tag": "true"}); is_("not drew's", "0", db("SELECT count(*) FROM release WHERE tag_name = 'w2'"))

# a push whose consequences were lost when the server stopped
run("fetch", "-q", "origin"); run("checkout", "-q", "-f", "-B", "late", "origin/main"); open(C + "/late.txt", "w").write("1\n"); run("add", "-A"); run("commit", "-q", "-m", "one"); push("HEAD:refs/heads/late"); n = pull("late"); is_("approved by robin", True, api("robin-all", "POST", f"{A}pulls/{n}/reviews", {"event": "APPROVED", "body": "ok"}) == 200 or db(f"INSERT INTO review (type, reviewer_id, issue_id, content, official, commit_id, stale, dismissed, created_unix, updated_unix, original_author_id, reviewer_team_id) SELECT 1, 2, issue_id, 'ok', 1, '', 0, 0, 1, 1, 0, 0 FROM pull_request WHERE base_repo_id = {repo} AND \"index\" = {n}", True) == "")
open(C + "/late.txt", "w").write("2\n"); run("commit", "-q", "-a", "-m", "two"); new = run("rev-parse", "HEAD"); push("HEAD:refs/heads/spare2"); time.sleep(1); subprocess.run(["podman", "stop", "-t", "60", "forgerbil-dev"], capture_output=True); on_disk(f"GIT update-ref refs/heads/late {new}"); subprocess.run(["podman", "start", "forgerbil-dev"], check=True, capture_output=True)
later("the pull request has it after the start", new, lambda: head(n), 60); later("the approval is of the old one", "1", lambda: db(f"SELECT count(*) FROM review WHERE stale = 1 AND issue_id = {of_pull(n, 'issue_id')}"))
t.done()
