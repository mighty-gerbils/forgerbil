#!/usr/bin/env python3
"""command-writes.py [-v]: Forgejo's commands beside ours, typed the same way into both containers: how each ends, what it prints, the rows it leaves.
After tools/ref-copy.sh and a fresh port on the image (tools/serve.sh image), on SQLite. What Forgejo writes into its log and the
words of errors aren't compared (-v shows those of errors that differ)."""
import importlib.util, json, os, re, subprocess, sys
sys.dont_write_bytecode = True; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
s = importlib.util.spec_from_file_location("writes", os.path.dirname(os.path.abspath(__file__)) + "/writes.py"); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
V = "-v" in sys.argv; found = [0, 0]; REF, OURS = "forgerbil-ref-copy", "forgerbil-dev"; FOLDER = {REF: "ref-copy", OURS: "copy"}
def is_(name, want, got):
    found[0] += 1
    if want != got: found[1] += 1; print(f"FAILED {name}: {str(got)[:600]}\n   not {str(want)[:600]}", flush=True)
    elif V: print("ok     ", name)
def cli(c, *a, stdin=""):
    r = subprocess.run(["podman", "exec", "-i", c, "forgejo", *(["-c", "/var/lib/gitea/custom/conf/app.ini"] if c == REF else []), *a], input=stdin, capture_output=True, text=True, timeout=120)
    return r.returncode, "\n".join(l for l in r.stdout.split("\n") if not re.match(r"\d{4}/\d\d/\d\d \d\d:\d\d:\d\d ", l)).rstrip(), r.stderr
def db(c, sql, write=False): return subprocess.run(["podman", "unshare", "sqlite3", *([] if write else ["-readonly"]), "-cmd", ".timeout 5000", f"{w.SCRATCH}/{FOLDER[c]}/data/forgejo.db", sql], capture_output=True, text=True).stdout.strip()
def rows(sql, name=None): is_(name or sql, db(REF, sql), db(OURS, sql))
def both(*a, stdin="", clean=lambda s: s, words=True):
    x, y = cli(REF, *a, stdin=stdin), cli(OURS, *a, stdin=stdin); is_(" ".join(a), (min(x[0], 1), clean(x[1]) if words else ""), (min(y[0], 1), clean(y[1]) if words else ""))
    if V and x[0] and y[0]: print("   said:", x[2].strip().split("\n")[-1][:200], "\n   ours:", y[2].strip()[:200])
    return x, y

# 1. admin auth
SECRETS = ("BindPassword", "BindPasswordEncrypt", "BindPasswordEncrypted", "ClientSecret", "ClientSecretEncrypted")
def sources():
    def of(c):
        out = []
        for l in db(c, "SELECT id || '|' || type || '|' || name || '|' || is_active || '|' || is_sync_enabled || '|' || cfg FROM login_source ORDER BY id").split("\n"):
            if l: *f, cfg = l.split("|", 5); g = json.loads(cfg); out.append((f, {k: (bool(v) if k in SECRETS else v.upper() if k == "Auth" else v) for k, v in g.items() if v not in (None, "", False, 0, [], {})}))
        return out
    a, b = of(REF), of(OURS); is_("the sources", [x for x in a if x not in b], [x for x in b if x not in a])
A = ("admin", "auth"); DIR = ("--name", "directory", "--security-protocol", "unencrypted", "--host", "ldap.test", "--port", "389", "--user-search-base", "ou=people,dc=test", "--user-filter", "(&(objectClass=person)(uid=%s))", "--email-attribute", "mail")
both(*A, "list"); both(*A, "add-ldap", *DIR, "--bind-dn", "cn=reader,dc=test", "--bind-password", "directory-Pass1", "--synchronize-users", "--page-size", "50", "--username-attribute", "uid", "--firstname-attribute=givenName", "--admin-filter", "(memberOf=cn=admins)", "--not-active"); sources()
both(*A, "add-ldap", *DIR); sources(); both(*A, "add-ldap", "--name", "less"); both(*A, "add-ldap", *["wrong" if x == "unencrypted" else "other" if x == "directory" else x for x in DIR]); sources()
both(*A, "add-ldap-simple", "--name", "simple", "--security-protocol", "StartTLS", "--skip-tls-verify", "--host", "ldap2.test", "--port", "636", "--user-dn", "uid=%s,ou=people,dc=test", "--user-filter", "(uid=%s)", "--email-attribute", "mail", "--public-ssh-key-attribute", "sshKey"); sources()
both(*A, "add-smtp", "--name", "post", "--host", "mail.test", "--port", "587", "--auth-type", "login", "--allowed-domains", "a.test,b.test", "--skip-verify", "--helo-hostname", "us.test"); both(*A, "add-smtp", "--name", "post2", "--host", "mail.test"); both(*A, "add-smtp", "--name", "post3", "--host", "mail.test", "--port", "25", "--auth-type", "wrong"); sources()
both(*A, "add-oauth", "--name", "hub", "--provider", "github", "--key", "the-key", "--secret", "the-Secret1", "--scopes", "user:email,read:org", "--use-custom-urls", "true", "--custom-auth-url", "https://hub.test/a", "--custom-token-url", "https://hub.test/t", "--custom-profile-url", "https://hub.test/p", "--custom-email-url", "https://hub.test/e", "--group-claim-name", "groups", "--admin-group", "chiefs", "--skip-local-2fa"); sources()
both(*A, "add-oauth", "--name", "open", "--provider", "openidConnect", "--key", "k", "--secret", "s", "--auto-discover-url", "nowhere"); sources()
both(*A, "list"); both(*A, "list", "--vertical-bars", "--min-width", "10", "--padding", "3", "--pad-char", "."); both(*A, "list", "--wrong")
ID = {n: db(REF, f"SELECT id FROM login_source WHERE name = '{n}'") for n in ("directory", "simple", "post", "hub")}
both(*A, "update-ldap", "--id", ID["directory"], "--host", "ldap3.test", "--active", "--disable-synchronize-users"); both(*A, "update-ldap", "--id", ID["simple"], "--host", "x"); both(*A, "update-ldap", "--host", "x"); both(*A, "update-ldap", "--id", "999", "--host", "x"); both(*A, "update-ldap-simple", "--id", ID["simple"], "--name", "simpler", "--user-dn", "cn=%s,dc=test")
both(*A, "update-smtp", "--id", ID["post"], "--port", "465", "--force-smtps", "--active=false"); both(*A, "update-oauth", "--id", ID["hub"], "--key", "another", "--icon-url", "https://hub.test/i.png"); both(*A, "update-oauth", "--key", "x"); sources()
for c in (REF, OURS): is_(c + ": no password lies open", "", db(c, "SELECT name FROM login_source WHERE cfg LIKE '%directory-Pass1%'"))   # a service's ClientSecret does lie open, in Forgejo's rows as in ours
for c in (REF, OURS): db(c, f"UPDATE user SET login_type = 2, login_source = {ID['simple']} WHERE lower_name = 'kim'", write=True)
both(*A, "delete", "--id", ID["simple"]); both(*A, "delete", "--id", ID["post"]); both(*A, "delete", "--id", "999"); both(*A, "delete"); both(*A, "delete", "--id", "x"); sources(); both(*A, "list")
for c in (REF, OURS): db(c, "UPDATE user SET login_type = 0, login_source = 0 WHERE lower_name = 'kim'", write=True)
# the other server's rows can be used: ours change what Forgejo made
print("sources made by one, changed by the other …"); x = db(REF, f"SELECT cfg FROM login_source WHERE id = {ID['hub']}").replace("'", "''"); db(OURS, f"UPDATE login_source SET cfg = '{x}' WHERE id = {ID['hub']}", write=True); both(*A, "update-oauth", "--id", ID["hub"], "--scopes", "one", "--scopes", "two"); sources()

# 2. doctor: the same names; the same broken rows go
names = lambda s: sorted(next((x for x in l.split() if re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)+|paths|storages", x)), "") for l in s.split("\n")[1:] if l.strip())
x, y = cli(REF, "doctor", "check", "--list"), cli(OURS, "doctor", "check", "--list"); is_("doctor check --list", (0, names(x[1])), (y[0], names(y[1]))); stars = lambda s: sorted(names("\n" + l)[0] for l in s.split("\n")[1:] if "*" in l); is_("which are run without being asked", stars(x[1]), stars(y[1]))
both("doctor", "check", "--run", "none-of-these", words=False)
BROKEN = """INSERT INTO label (repo_id, org_id, name) VALUES (99999, 0, 'lost'), (0, 0, 'nobody'); INSERT INTO issue_label (issue_id, label_id) VALUES (1, 99999); INSERT INTO stopwatch (issue_id, user_id) VALUES (99999, 1), (1, 99999); INSERT INTO collaboration (repo_id, user_id, mode) VALUES (99999, 1, 2);
 INSERT INTO tracked_time (issue_id, user_id, time, deleted) VALUES (99999, 1, 5, 0); INSERT INTO release (repo_id, tag_name) VALUES (99999, 'v0'); INSERT INTO access (user_id, repo_id, mode) VALUES (99999, 1, 1); INSERT INTO user_redirect (lower_name, redirect_user_id) VALUES ('gone', 99999); INSERT INTO topic (name, repo_count) VALUES ('empty', 0);
 INSERT INTO action (user_id, op_type, act_user_id, repo_id) VALUES (1, 1, 1, 99999); UPDATE repository SET is_archived = NULL WHERE id = 1; UPDATE team SET can_create_org_repo = 0 WHERE lower_name = 'owners'; UPDATE user SET num_stars = 77 WHERE id = 1"""
for c in (REF, OURS): db(c, BROKEN, write=True)
T = ("label", "issue_label", "stopwatch", "collaboration", "tracked_time", "release", "access", "user_redirect", "topic", "action", "repository", "team", "user", "issue", "comment", "attachment", "pull_request", "team_unit", "oauth2_application"); count = lambda c: {t: db(c, f"SELECT count(*) FROM {t}") for t in T}
CHECKS = ("--run", "check-db-consistency,fix-owner-team-create-org-repo", "--run", "recalculate-stars-number"); was = count(OURS); y = cli(OURS, "doctor", "check", "--run", "check-db-consistency"); is_("without --fix nothing is changed", was, count(OURS)); is_("but it is said", True, "Labels" in y[1])
x, y = both("doctor", "check", *CHECKS, "--fix", words=False); is_("the same rows are left", count(REF), count(OURS)); rows("SELECT is_archived FROM repository WHERE id = 1"); rows("SELECT id, can_create_org_repo FROM team ORDER BY id"); rows("SELECT id, num_stars FROM user WHERE type = 0 ORDER BY id")
for c in (REF, OURS): db(c, "INSERT INTO commit_status (\"index\", repo_id, state, sha, context, description) VALUES (901, 1, 'success', 'aa', 'ci', 'x'), (902, 1, 'success', 'aa', 'ci', 'x'), (903, 1, 'failure', 'aa', 'ci', 'x'), (904, 1, 'success', 'aa', 'ci', 'x')", write=True)
STATUS = "SELECT \"index\", state, context FROM commit_status WHERE sha = 'aa' ORDER BY \"index\""; both("doctor", "cleanup-commit-status", "--dry-run", words=False); rows(STATUS, "a dry run leaves them"); both("doctor", "cleanup-commit-status", words=False); rows(STATUS, "what says the same again goes")

# 3. manager
for a in (("flush-queues",), ("flush-queues", "--timeout", "5s"), ("reload-templates",), ("flush-queues", "--timeout", "soon")): both("manager", *a, words="soon" not in a)
# on purpose: one that doesn't wait doesn't say that it is done, an unknown command is an error, and Forgejo prints an inner struct as it is: "{200 Logging Restarted <nil>}"
for a, said in ((("flush-queues", "--non-blocking"), ("Flushed", "Flushing")), (("logging", "release-and-reopen"), ("{200 Logging Restarted <nil>}", "Logging Restarted"))): is_("manager " + " ".join(a), ((0, said[0]), (0, said[1])), tuple(cli(c, "manager", *a)[:2] for c in (REF, OURS)))
is_("manager wrong", (0, 1), tuple(cli(c, "manager", "wrong")[0] for c in (REF, OURS)))
x, y = cli(REF, "manager", "processes", "--json"), cli(OURS, "manager", "processes", "--json"); is_("processes --json: the same fields", sorted(json.loads(x[1])), sorted(json.loads(y[1]))); is_("processes says the numbers", True, bool(re.search(r"Total Number of Processes: \d+", cli(OURS, "manager", "processes")[1])))

# 4. embedded, releases, integrations, a mail without a mailer
both("embedded", "list", "templates/base/*.tmpl"); both("embedded", "view", "templates/base/footer.tmpl"); both("embedded", "view", "templates/base/*"); both("embedded", "view", "none/such"); both("embedded", "list", "--include-vendored", "options/license/MIT")
for c in (REF, OURS): subprocess.run(["podman", "exec", c, "sh", "-c", "mkdir -p /tmp/out"], check=True)
both("embedded", "extract", "--destination", "/tmp/out", "options/license/M*"); both("embedded", "extract", "--destination", "/tmp/out", "options/license/MIT"); both("embedded", "extract", "--rename", "--destination", "/tmp/out", "options/license/MIT"); both("embedded", "extract", "--destination", "/none", "options/license/MIT"); both("embedded", "extract")
f = [subprocess.run(["podman", "exec", c, "sh", "-c", "cd /tmp/out && find . -type f | sort | xargs sha256sum"], capture_output=True, text=True).stdout for c in (REF, OURS)]; is_("the same files", f[0], f[1])
for c in (REF, OURS): db(c, "DELETE FROM release WHERE is_tag = 1 AND repo_id IN (SELECT id FROM repository WHERE lower_name = 'shelf')", write=True)
both("admin", "repo-sync-releases", words=False); rows("SELECT repo_id, tag_name, sha1, is_tag FROM release WHERE is_draft = 0 ORDER BY 1, 2", "releases and tags agree")
G = ("admin", "user", "create-authorized-integration"); L = "urn:forgejo:authorized-integrations:actions"; hide = lambda s: re.sub(r'"audience": "[^"]*"', '"audience": "…"', s)
both(*G, "--username", "drew", "--name", "one", "--issuer", L, "--claim-eq", "sub=repo:drew/sample:ref:refs/heads/main", "--claim-in", "event=push,schedule", "--scope", "read:repository", "--repo", "drew/sample", clean=hide)
both(*G, "--username", "drew", "--name", "two", "--issuer", L, "--claim-glob", "sub=repo:drew/*", clean=hide); both(*G, "--username", "drew", words=False); both(*G, "--username", "nobody", "--name", "x", "--issuer", L); both(*G, "--username", "drew", "--name", "x", "--issuer", L, "--claim-eq", "none"); both(*G, "--username", "drew", "--name", "x", "--issuer", L, "--repo", "drew"); both(*G, "--username", "drew", "--name", "x", "--issuer", L, "--scope", "wrong")
rows("SELECT user_id, name, description, issuer, scope, claim_rules, resource_all_repos FROM authorized_integration ORDER BY id")
both("admin", "sendmail", "--title", "x", "--content", "y", "--force", words=False); both("admin", "sendmail", "--title", "x", "--content", "y", stdin="n\n", words=False); both("admin", "sendmail", "--content", "y", words=False)
print(f"{found[0]} tried, {found[1]} failed"); sys.exit(1 if found[1] else 0)
