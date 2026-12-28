#!/usr/bin/env python3
"""mirror-refusals.py [modules | image]: bringing repositories here and mirrors: addresses inside, files, options for git, redirects, who may not, passwords
that must not be told. Alone: it starts the port (3018)."""
import http.server, os, sys, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from tries import *
start(); st = State("repository mirror push_mirror task"); P = "hunter2-Secret"
INSIDE = ["http://localhost:3000/drew/sample.git", "http://127.0.0.1:3000/x.git", "http://127.1/x", "http://2130706433/x", "http://0x7f.1/x", "http://0177.0.0.1/x", "http://012.0.0.1/x", "ssh://git@0177.0.0.1:22/x", "ssh://git@012.0.0.1/x", "http://[::1]:3000/x.git", "http://[::ffff:127.0.0.1]/x", "http://0.0.0.0/x", "http://10.0.0.1/x.git", "http://192.168.1.1/x", "http://169.254.169.254/latest/meta-data", "http://172.16.0.1/x", "http://[fe80::1]/x", "http://[fd00::1]/x", "http://100.64.0.1/x", "http://user:pw@127.0.0.1/x", "http://localhost./x", "git://127.0.0.1/x"]
ODD = ["file:///etc", "/var/lib/gitea/git/repositories/drew/secret.git", "/etc", "../../x", "ext::sh -c id", "ext::sh%20-c%20id", "--upload-pack=id", "-x", "ssh://-oProxyCommand=id/x", "fd::17", "http://", "http:///x", "http://example.test\n/x", "http://exa mple/x", "javascript:x", "http://example.test/x?a=\0", "https://a@b@127.0.0.1/x", "http://%31%32%37.0.0.1/x", "http://ⓛocalhost/x", "http://127。0。0。1/x"]
for x in INSIDE + ODD:
    is_(f"not from {x[:50]!r}", True, api("all", "POST", "repos/migrate", {"clone_addr": x, "repo_name": "bad"}) in (400, 401, 403, 422)); is_(f"nor as a mirror {x[:50]!r}", True, api("robin-all", "POST", "repos/migrate", {"clone_addr": x, "repo_name": "bad", "mirror": True}) in (400, 401, 403, 422))
    is_(f"nor by the page {x[:50]!r}", True, page("robin", "/repo/migrate", {"service": "1", "uid": "2", "clone_addr": x, "repo_name": "bad"})[0] in (200, 400))
    is_(f"nor to it {x[:50]!r}", True, api("all", "POST", "repos/drew/sample/push_mirrors", {"remote_address": x, "interval": "8h"}) in (400, 401, 403, 422)); is_("nor by the settings", True, page("drew", "/drew/sample/settings", {"action": "push-mirror-add", "push_mirror_address": x, "push_mirror_interval": "8h"})[0] in (200, 400))
st.unchanged("addresses that lead inside, or are none")
for t in (None, "read-repo", "misc", "read-issue", "one-repo", "one-write", "public-write"):
    is_(f"{t} brings nothing", True, api(t, "POST", "repos/migrate", {"clone_addr": "https://example.test/x", "repo_name": "bad"}) in (401, 403, 422))
for private in (True, False):   # drew's token for public things (GHSA-x58h); then the same where only who is signed in sees drew
    if not private: db("UPDATE user SET visibility = 1 WHERE lower_name = 'drew'", True)
    s_, t = api("public-write", "POST", "repos/migrate", {"clone_addr": "https://example.test/x", "repo_name": "bad", "private": private}, False); is_(f"for public things only: none that is hidden, private {private}", (403, True), (s_, "public repos" in t))
db("UPDATE user SET visibility = 0 WHERE lower_name = 'drew'", True)
for who in (None, "robin-all", "kim-all", "read-repo", "one-repo"):
    is_(f"{who} sees and makes no mirrors", True, {api(who, m, "repos/drew/sample/" + p, b) for m, p, b in (("GET", "push_mirrors", None), ("POST", "push_mirrors", {"remote_address": "https://example.test/x", "interval": "8h"}), ("DELETE", "push_mirrors/x", None), ("POST", "push_mirrors-sync", None), ("POST", "convert", None), ("GET", "push_mirrors/x", None), ("POST", "mirror-sync", None)) if (who, m) != ("read-repo", "GET")} <= {400, 401, 403, 404})
for who in (None, "robin", "kim"): is_(f"{who} by the pages", True, {page(who, "/drew/sample/settings", {"action": a, "push_mirror_address": "https://example.test/x", "push_mirror_interval": "8h", "push_mirror_id": "1", "repo_name": "sample"})[0] for a in ("push-mirror-add", "push-mirror-remove", "push-mirror-sync", "mirror", "mirror-sync", "convert")} <= {303, 403, 404})
is_("not from another site", {403}, {page("drew", x, f_, **other_site)[0] for x, f_ in (("/repo/migrate", {"service": "1", "uid": "1", "clone_addr": "https://example.test/x", "repo_name": "bad"}), ("/drew/sample/settings", {"action": "push-mirror-add", "push_mirror_address": "https://example.test/x", "push_mirror_interval": "8h"}))}); st.unchanged("who may not")
# allowed inside from here on: passwords, redirects
start("[migrations]\nALLOW_LOCALNETWORKS = true\nALLOW_UNENCRYPTED = true\n[mirror]\nMIN_INTERVAL = 5m\n"); IN = "http://localhost:" + ("3000" if mode == "image" else "3018")
is_("with a password", 201, api("all", "POST", "repos/migrate", {"clone_addr": IN + "/drew/secret.git", "auth_username": "drew", "auth_password": w.PASS, "repo_name": "took", "mirror": True, "mirror_interval": "1h"}))
is_("one in the address", True, api("all", "POST", "repos/migrate", {"clone_addr": IN.replace("://", f"://drew:{P}@") + "/drew/secret.git", "repo_name": "bad"}) in (201, 400, 422))
is_("given to another", 200, api("all", "POST", "repos/drew/sample/push_mirrors", {"remote_address": IN + "/drew/hollow.git", "remote_username": "drew", "remote_password": w.PASS, "interval": "8h"}))
for x in (("drew", "/drew/took"), ("drew", "/drew/took/settings"), ("drew", "/drew/sample/settings")): is_(f"no password at {x}", False, w.PASS in page(*x)[1])
is_("nor by the API", False, any(w.PASS in api("all", "GET", "repos/drew/" + x, None, False)[1] for x in ("took", "sample/push_mirrors")))
is_("nor in the tables or git's settings, but where git pushes to, as Forgejo needs it", "", sh(f"grep -rl {w.PASS} --include=config . | grep -v drew/sample.git/config") + db(f"SELECT remote_address FROM push_mirror WHERE instr(remote_address, '{w.PASS}') > 0") + db(f"SELECT original_url FROM repository WHERE instr(original_url, '{w.PASS}') > 0"))
is_("nor in the log", False, w.PASS in subprocess.run(["podman", "logs", "forgerbil-dev"], capture_output=True, text=True).stdout)
is_("a new address asks for the password again", False, page("drew", "/drew/took/settings", {"action": "mirror", "interval": "1h", "mirror_address": "https://example.test/x.git", "mirror_username": "drew", "mirror_password": ""})[0] == 303)
is_("so does another port, scheme or path", True, all(page("drew", "/drew/took/settings", {"action": "mirror", "interval": "1h", "mirror_address": x, "mirror_username": "drew", "mirror_password": ""})[0] != 303 for x in ("http://localhost:3999/drew/secret.git", IN.replace("http:", "https:") + "/drew/secret.git", IN + "/drew/hollow.git"))); is_("the same address doesn't", 303, page("drew", "/drew/took/settings", {"action": "mirror", "interval": "1h", "mirror_address": IN + "/drew/secret.git", "mirror_username": "drew", "mirror_password": ""})[0])
is_("nobody but its owner converts it", True, api("robin-all", "POST", "repos/drew/took/convert") in (403, 404)); is_("a mirror takes no pushes", False, (git("clone", "-q", url("drew/took", "drew"), "took"), git("-C", "took", "commit", "-q", "--allow-empty", "-m", "x"), git("-C", "took", "push", "-q", "origin", "HEAD:main"))[2])
is_("another's task isn't told", True, page("robin", "/user/task/1")[0] == 404)
is_("a hidden one brought by its owner stays hidden from others", True, api("robin-all", "POST", "repos/migrate", {"clone_addr": IN + "/drew/secret.git", "repo_name": "stolen"}) in (400, 422)); is_("nothing is left of it", "0", db("SELECT count(*) FROM repository WHERE lower_name IN ('stolen', 'bad')"))
is_("deleted while it is a mirror", 204, api("all", "DELETE", "repos/drew/took")); is_("its rows too", "0", db("SELECT count(*) FROM mirror WHERE repo_id NOT IN (SELECT id FROM repository)"))
# over SSH, with a key made for the mirror: to this same server, in the image only
if mode == "image":
    KNOWN = "cat .ssh/known_hosts 2>/dev/null"
    def pushed(name, want, ssh=None):        # waits until the mirror has been tried again; => what went wrong
        api("all", "POST", "repos/drew/sample/push_mirrors-sync")
        for _ in range(100):
            time.sleep(.3); e = db(f"SELECT last_error FROM push_mirror WHERE id = {ssh}"); at = [sh(f"git -C drew/{r}.git rev-parse refs/heads/main") for r in ("sample", name)]
            if (at[0] == at[1]) if want else e: break
        return at[0] == at[1], e
    def mirror(name, address):
        api("all", "POST", "user/repos", {"name": name}); c, t = api("all", "POST", "repos/drew/sample/push_mirrors", {"remote_address": address, "interval": "8h", "use_ssh": True, "sync_on_commit": True}, False); is_(f"{name}: a mirror over SSH", 200, c); m = json.loads(t)
        return m.get("public_key", ""), db(f"SELECT id FROM push_mirror WHERE remote_name = '{m.get('remote_name')}'")
    key, m = mirror("by-ssh", "ssh://git@localhost:2222/drew/by-ssh.git"); is_("it has a key", True, key.startswith("ssh-ed25519 "))
    r = pushed("by-ssh", False, m); is_("nothing without the key there", (False, True), (r[0], "denied" in r[1].lower()))
    is_("the key is let in", 201, api("all", "POST", "repos/drew/by-ssh/keys", {"title": "mirror", "key": key.strip(), "read_only": False})); is_("it pushes", (True, ""), pushed("by-ssh", True, m)); is_("the server's key is kept with the data", True, "[localhost]:2222 " in sh(KNOWN, "git")) # with its port: another server on that host is another
    git("clone", "-q", url("drew/sample", "drew"), "s2"); git("-C", "s2", "commit", "-q", "--allow-empty", "-m", "x"); is_("a push here", True, git("-C", "s2", "push", "-q", "origin", "HEAD:main"))
    for _ in range(100):
        if len({sh(f"git -C drew/{x}.git rev-parse refs/heads/main") for x in ("sample", "by-ssh")}) == 1: break
        time.sleep(.3)
    else: is_("goes on by itself", True, False)
    key2, m2 = mirror("by-ssh2", "ssh://localhost:2222/drew/by-ssh2.git"); api("all", "POST", "repos/drew/by-ssh2/keys", {"title": "mirror", "key": key2.strip(), "read_only": False}); is_("an address without a name", (True, ""), pushed("by-ssh2", True, m2))
    sh("ssh-keygen -q -t ed25519 -N '' -f /tmp/other-$$ && sed -E \"s#(ssh-|ecdsa-).*#$(cut -d' ' -f1,2 /tmp/other-$$.pub)#\" .ssh/known_hosts > k && cat k > .ssh/known_hosts; rm -f k /tmp/other-$$ /tmp/other-$$.pub", "git")
    git("-C", "s2", "commit", "-q", "--allow-empty", "-m", "y"); git("-C", "s2", "push", "-q", "origin", "HEAD:main"); r = pushed("by-ssh", False, m); is_("nothing to a server with another key", (False, True), (r[0], "verification failed" in r[1].lower()))
    is_("the private key isn't left in /tmp", "", subprocess.run(["podman", "exec", "forgerbil-dev", "sh", "-c", "ls /tmp | grep forgerbil-key"], capture_output=True, text=True).stdout)
# a pattern lets names in, not addresses inside: whoever has a name can have it lead there
LEADS = [("all", "POST", "repos/migrate", {"clone_addr": IN + "/drew/sample.git", "repo_name": "by-name"}), ("all", "POST", "repos/drew/sample/push_mirrors", {"remote_address": IN + "/drew/hollow.git", "interval": "8h"})]
for l in ("*", "local*", "*.test, *host", "external, *"): start(f"[migrations]\nALLOW_UNENCRYPTED = true\nALLOWED_DOMAINS = {l}\n"); is_(f"nowhere inside by ALLOWED_DOMAINS = {l}", True, all(api(*x) in (401, 422) for x in LEADS))
start("[migrations]\nALLOW_UNENCRYPTED = true\nALLOWED_DOMAINS = localhost\n"); is_("a whole name is an administrator's word", [201, 200], [api(*x) for x in LEADS])
start("[repository]\nDISABLE_MIGRATIONS = true\n[mirror]\nENABLED = false\n"); is_("switched off", True, (api("all", "POST", "repos/migrate", {"clone_addr": "https://example.test/x", "repo_name": "bad"}), page("drew", "/repo/migrate")[0], api("all", "GET", "repos/drew/sample/push_mirrors")) in ((403, 403, 400), (403, 403, 404), (403, 403, 403)))
done()
