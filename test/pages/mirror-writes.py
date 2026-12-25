#!/usr/bin/env python3
"""mirror-writes.py [-v]: writes.py for mirrors and bringing repositories here: each server takes from and gives to itself (http://localhost:3000 inside its
own container). After tools/ref-copy.sh and a fresh port on the image, both with FORGERBIL_INI=test/pages/mirrors.ini."""
import importlib.util, json, os, re, subprocess, sys, time
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("file_writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "file-writes.py")); f = importlib.util.module_from_spec(s); s.loader.exec_module(f)
sent, ask, get, D, R, N, w = f.sent, f.ask, f.get, f.D, f.R, f.N, f.w; IN = "http://localhost:3000"
def db(base, q): return subprocess.run(["podman", "unshare", "sqlite3", "-readonly", "-cmd", ".timeout 5000", f"{w.SCRATCH}/{w.FOLDER[base]}/data/forgejo.db", q], capture_output=True, text=True).stdout.strip()
def quiet(base):                             # until all is brought here and nothing waits
    same = 0; last = None
    for _ in range(120):
        n = db(base, "SELECT (SELECT count(*) FROM repository WHERE status = 1) || '' || (SELECT count(*) FROM task WHERE status < 2) || '/' || (SELECT coalesce(sum(last_update), 0) FROM push_mirror) || '/' || (SELECT count(*) FROM branch) || '/' || (SELECT coalesce(sum(updated_unix), 0) FROM mirror)")
        same = same + 1 if n == last and n.startswith("00") else 0; last = n
        if same > 7: return
        time.sleep(.15)
def rest(base): quiet(base); return (0, None, None, "")
rest.__doc__ = "until all is there"
def refs(*repos):                            # what lies in them; where a mirror's git config leads isn't said by both the same way
    def step(base): quiet(base); return (0, None, None, "\n".join(r + "\n" + subprocess.run(["podman", "unshare", "sh", "-c", f'git -c safe.directory="*" -C {w.SCRATCH}/{w.FOLDER[base]}/git/repositories/{r}.git for-each-ref'], capture_output=True, text=True).stdout for r in repos))
    step.__doc__ = f"what lies in {repos}"; return step
take = lambda who, name, meant=None, **k: ask(who, "POST", "repos/migrate", {"clone_addr": IN + "/drew/sample.git", "repo_name": name, **k}, meant=meant)
form = lambda who, name, **k: sent(who, "/repo/migrate", {"service": "1", "uid": "1" if who == D else "2", "clone_addr": IN + "/drew/sample.git", "repo_name": name, **k}); M = "/drew/mir/settings"
STEPS = [
  get(D, "/repo/migrate"), get(D, "/repo/migrate?service_type=1"), get(D, "/repo/migrate?service_type=1&mirror=1"), get(N, "/repo/migrate"),
  take(D, "plain"), take(D, "withwiki", wiki=True, private=True, description="Brought <b>"), take(D, "plain"), take(D, "a b"), *[],  # what fails later leaves a broken repository in Forgejo: that is in mirror-refusals.py
  take(D, "nothing2", clone_addr="ftp://localhost/x"), take(D, "nothing3", clone_addr="/etc"), take(D, "nothing4", clone_addr=""), take(R, "theirs", repo_owner="drew"), take(N, "nobody"),
  take(D, "hidden2", clone_addr=IN + "/drew/secret.git", auth_username="drew", auth_password=w.PASS), take(D, "guilds", repo_owner="guild"), rest, refs("drew/plain", "drew/withwiki", "drew/withwiki.wiki", "drew/hidden2", "guild/guilds"),
  form(D, "byform"), rest, get(D, "/drew/byform"), form(D, "byform"), form(D, "a b"), form(D, "bad", clone_addr=""), form(D, "bad", clone_addr="ftp://x"), form(R, "robins", private="on"), rest, refs("drew/byform", "robin/robins"),
  take(D, "mir", mirror=True, mirror_interval="1h", wiki=True), form(D, "mirform", mirror="on"), rest, get(D, "/drew/mir"), get(N, "/drew/mirform"), ask(N, "GET", "repos/drew/mir"), get(D, M),
  ask(D, "POST", "repos/drew/sample/branches", {"new_branch_name": "newer", "old_branch_name": "main"}), ask(R, "POST", "repos/drew/mir/mirror-sync"), ask(D, "POST", "repos/drew/mir/mirror-sync"), rest, refs("drew/mir"), ask(D, "DELETE", "repos/drew/sample/branches/newer"), sent(D, M, {"action": "mirror-sync"}), rest, refs("drew/mir"), ask(D, "POST", "repos/drew/sample/mirror-sync"),
  ask(D, "PATCH", "repos/drew/mir", {"mirror_interval": "2h", "enable_prune": False}), ask(D, "PATCH", "repos/drew/mir", {"mirror_interval": "1s"}), sent(D, M, {"action": "mirror", "interval": "3h0m0s", "enable_prune": "on", "mirror_address": IN + "/drew/talk.git", "mirror_username": "", "mirror_password": ""}), sent(D, M, {"action": "mirror", "interval": "x", "mirror_address": IN + "/drew/talk.git"}), sent(R, M, {"action": "mirror", "interval": "3h"}), rest, get(D, M),
  ask(D, "POST", "repos/drew/mir/contents/x", {"content": "eA=="}), sent(D, "/drew/mir/_new/main/", {"tree_path": "x", "content": "x", "commit_choice": "direct"}), get(D, "/drew/mir/issues"), get(D, "/drew/mir/pulls"), sent(D, M, {"action": "convert", "repo_name": "wrong"}), sent(D, M, {"action": "convert", "repo_name": "mir"}), get(D, "/drew/mir"), ask(D, "POST", "repos/drew/mirform/convert"), ask(D, "POST", "repos/drew/mirform/convert"),
  # giving to others
  ask(D, "POST", "user/repos", {"name": "target"}), ask(D, "POST", "repos/drew/plain/push_mirrors", {"remote_address": IN + "/drew/target.git", "remote_username": "drew", "remote_password": w.PASS, "interval": "8h", "sync_on_commit": True}), ask(D, "POST", "repos/drew/plain/push_mirrors", {"remote_address": IN + "/drew/target.git", "interval": "1s"}), ask(D, "POST", "repos/drew/plain/push_mirrors", {"remote_address": "x", "interval": "8h"}), ask(R, "POST", "repos/drew/plain/push_mirrors", {"remote_address": IN + "/drew/target.git", "interval": "8h"}),
  rest, ask(D, "GET", "repos/drew/plain/push_mirrors"), ask(R, "GET", "repos/drew/plain/push_mirrors"), ask(D, "POST", "repos/drew/plain/push_mirrors-sync"), rest, refs("drew/target"), get(D, "/drew/plain/settings"), ask(D, "POST", "repos/drew/plain/branches", {"new_branch_name": "more", "old_branch_name": "main"}), rest, refs("drew/target"),
  sent(D, "/drew/plain/settings", {"action": "push-mirror-add", "push_mirror_address": IN + "/drew/target.git", "push_mirror_username": "drew", "push_mirror_password": w.PASS, "push_mirror_interval": "10h", "push_mirror_branch_filter": "main"}), sent(D, "/drew/plain/settings", {"action": "push-mirror-add", "push_mirror_address": "nothing", "push_mirror_interval": "10h"}), sent(D, "/drew/plain/settings", {"action": "push-mirror-add", "push_mirror_address": IN + "/drew/target.git", "push_mirror_interval": "z"}),
  rest, get(D, "/drew/plain/settings"), sent(D, "/drew/plain/settings", {"action": "push-mirror-update", "push_mirror_id": "1", "push_mirror_interval": "20h"}), sent(D, "/drew/plain/settings", {"action": "push-mirror-sync", "push_mirror_id": "1"}), rest, sent(D, "/drew/plain/settings", {"action": "push-mirror-remove", "push_mirror_id": "2"}), sent(D, "/drew/plain/settings", {"action": "push-mirror-remove", "push_mirror_id": "99"}), ask(D, "GET", "repos/drew/plain/push_mirrors"),
]
NAMES = re.compile(r"remote_mirror_[\w-]+")
label = w.LABEL
def named(folder, text):
    text = NAMES.sub("remote_mirror_X", label(folder, text))
    if text.startswith("{"):
        v = json.loads(text)
        for k in ("last_update", "updated_unix", "next_update_unix", "created_unix", "start_time", "end_time"): v[k] = ((v[k] if isinstance(v[k], str) else v[k] > w.START - 10 and "now") if v[k] else v[k]) if k in v else None
        for k in ("encrypted_remote_address", "payload_content", "public_key", "private_key"): v[k] = bool(v.get(k))
        if v.get("name") == "hidden2": v["default_branch"] = "main"                                                  # an empty one: Forgejo doesn't say which will be its home
        if v.get("op_type") == 20: v["ref_name"] = v["ref_name"].replace("refs/tags/newer", "refs/heads/newer")      # a mirror's branch that has gone: Forgejo takes it for a tag
        if "is_deleted" in v: v["deleted_by_id"] = 0; v["pusher_id"] = 0 if v["is_deleted"] else v["pusher_id"]     # a mirror's branch that has gone: Forgejo names nobody, the port its owner
        if "lower_tag_name" in v: v["note"] = v["num_commits"] = v["publisher_id"] = "of a tag"                     # Forgejo leaves these out for a mirror's tags
        if "Format" in str(v.get("message")): v["message"] = ""
        text = json.dumps(v, sort_keys=True)
    return text
w.LABEL = named
PAGES = ["/drew/plain", "/drew/mir", "/drew/mirform", "/drew/withwiki/wiki", "/drew/byform", "/drew", "/drew/plain/settings"]
less = w.PAGE; w.PAGE = lambda path, lines, ours: [re.sub(r"\b[\d.]+ KiB", "SIZE", re.sub(r"^[\d.]+$", "N", l)) for l in less(path, lines, ours)]        # packed by git, or not yet
below = w.PAGE; w.PAGE = lambda path, lines, ours: [l.replace("below-b-bold-b-one", "below-bold-one") for l in below(path, lines, ours) if l != "</input>"]   # the id of a heading with HTML in it: of its words here, of its text in Forgejo
w.MEANT = lambda who, method, path, fields, ref, ours: "/contents/x" in who and (ref[0], ours[0]) == (500, 403) or '"hidden2"' in who and ref[:3] == ours[:3] and ref[3].replace('default_branch: ""', 'default_branch: "main"') == ours[3] or "repos/migrate" in who and ref[:3] == ours[:3] and ref[3].replace("has_releases: true", "has_releases: false") == ours[3]   # an empty one has a home already; the answer tells the units there are now, Forgejo's those from before
if __name__ == "__main__": sys.exit(w.main(STEPS, ["repository", "mirror", "push_mirror", "repo_unit", "branch", "release", "action", "task"], PAGES, f.p.before))
