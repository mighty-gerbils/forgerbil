#!/usr/bin/env python3
"""choice-writes.py [-v]: writes.py for settings kept in the database (whose pictures come from Gravatar, editors to open a repository with) and for folders
without a repository: found, adopted, deleted, by pages and API. After tools/ref-copy.sh and a fresh port, both with FORGERBIL_INI=test/pages/choice.ini."""
import importlib.util, os, subprocess, sys
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("sw", os.path.join(os.path.dirname(os.path.abspath(__file__)), "settings-writes.py")); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
w, D, R, N, api, sent = m.w, m.D, m.R, m.N, m.api, m.sent; A = "/admin"; C = A + "/config"; U = A + "/repos/unadopted"; MINE = "/user/settings/repos"
def get(who, path): return w.post(who, path, None, method="GET")
# on purpose: a redirect has no page of its own here, and a name that leads elsewhere is a folder that isn't there (500 in Forgejo)
w.MEANT = lambda who, method, path, fields, ref, ours: ref[0] == 303 and ref[0::2] == ours[0::2] or ref[0] == 500 and ours[0] == 303 and "../" in str(who)
def sh(script, words):
    def step(base): r = subprocess.run(["podman", "unshare", "sh", "-c", f"cd {w.SCRATCH}/{w.FOLDER[base]}/git/repositories && {script}"], capture_output=True, text=True); return (0, None, None, r.stdout + r.stderr)
    step.__doc__ = words; return step
left = sh("for n in drew/left drew/bare drew/other robin/lost guild/theirs; do cp -a drew/sample.git $n.git; done; rm -rf drew/bare.git; git init -q --bare --initial-branch=main drew/bare.git; mkdir -p nobody drew/Upper.git drew/a.wiki.git drew/plain; cp -a drew/sample.git nobody/x.git; git -C drew/other.git symbolic-ref HEAD refs/heads/none", "folders are left behind")
there = sh("ls -d drew/left.git drew/bare.git drew/other.git robin/lost.git guild/theirs.git nobody/x.git 2>/dev/null; for n in drew/left drew/other robin/lost guild/theirs; do echo $n; git -c safe.directory='*' -C $n.git for-each-ref 2>/dev/null; cat $n.git/HEAD; done; true", "what is there")
adopt = lambda who, name, action="adopt", **k: sent(who, U, {"id": name, "action": action, "q": "", "page": "1", **k}); own = lambda who, name, action="adopt": sent(who, MINE + "/unadopted", {"id": name, "action": action})
seen = [get(None, "/drew/sample"), get(None, "/drew/diffs/commits/branch/main"), get(D, "/robin"), get(None, "/explore/users"), get(None, "/guild"), api(None, "GET", "/users/robin"), api(None, "GET", "/orgs/guild"), get(R, "/user/settings"), get(D, A + "/users/2/edit"), get(None, "/robin.png"), get(None, "/user/avatar/robin/40"), get(None, "/user/avatar/drew/0")]
kept = w.rows; w.rows = lambda folder, table: (m.was if table == "access" else kept)(folder, table)   # settings-writes.py leaves out a row there that only its own steps make differ
KEYS = ("picture.disable_gravatar", "picture.enable_federated_avatar", "repository.open-with.editor-apps")
STEPS = [
  get(D, C + "/settings"), get(R, C + "/settings"), get(N, C + "/settings"), *seen,
  sent(D, C, {"key": KEYS[0], "value": "true"}), get(D, C + "/settings"), *seen, sent(D, C, {"key": KEYS[1], "value": "true"}), *seen[:4], sent(D, C, {"key": KEYS[0], "value": "false"}), *seen, get(D, C + "/settings"), sent(D, C, {"key": KEYS[1], "value": "x"}), *seen[:3],
  sent(D, C, {"key": "nothing", "value": "true"}), sent(D, C, {"key": "", "value": ""}), sent(R, C, {"key": KEYS[0], "value": "true"}), sent(N, C, {"key": KEYS[0], "value": "true"}),
  sent(D, C + "?key=" + KEYS[2], {"value": "Mine <b> = mine://open?u={url}\n\n nonsense \n=x\ny=\n VS = vscode://x={url} \r\nJet=jetbrains://y"}), get(D, C + "/settings"), get(None, "/drew/sample"), sent(D, C + "?key=" + KEYS[2], {"value": ""}), get(D, C + "/settings"), get(None, "/drew/sample"),
  # folders
  left, get(D, U), get(D, U + "?search=true"), get(D, U + "?search=true&q=drew"), get(D, U + "?search=true&q=dr*/l*"), get(D, U + "?search=true&q=*/lost"), get(D, U + "?search=true&page=9"), get(R, U), get(N, U), get(D, MINE), get(D, MINE + "?page=2"), get(R, MINE),
  *[api(who, "GET", "/admin/unadopted" + q) for who in (D, R, N) for q in ("", "?query=robin", "?query=drew/le*", "?limit=2", "?limit=2&page=2")],
  api(R, "POST", "/admin/unadopted/robin/lost"), api(N, "POST", "/admin/unadopted/robin/lost"), api(R, "DELETE", "/admin/unadopted/robin/lost"), adopt(R, "robin/lost"), own(R, "lost"), own(R, "lost", "delete"), adopt(D, "robin/lost", "nothing"), there,
  api(D, "POST", "/admin/unadopted/drew/left"), api(D, "POST", "/admin/unadopted/drew/left"), api(D, "POST", "/admin/unadopted/drew/nothing"), api(D, "POST", "/admin/unadopted/nobody/x"), api(D, "DELETE", "/admin/unadopted/drew/sample"), adopt(D, "robin/lost"), adopt(D, "robin/lost"), adopt(D, "nonsense"), adopt(D, "nobody/x"), adopt(D, "guild/theirs"), own(D, "bare"), own(D, "other"), own(D, "../robin/talk", "delete"), own(D, "sample", "delete"), there,
  get(D, "/drew/left"), get(D, "/robin/lost"), get(D, "/guild/theirs"), get(D, "/drew/bare"), get(D, "/drew/other"), get(N, "/drew/left"), get(D, "/drew/left/branches"), get(D, "/drew/left/tags"),
  sh("cp -a drew/sample.git drew/away.git; cp -a drew/sample.git robin/away.git; cp -a drew/sample.git drew/away2.git", "more of them"), adopt(D, "robin/away", "delete"), own(D, "away", "delete"), api(D, "DELETE", "/admin/unadopted/drew/away2"), api(D, "DELETE", "/admin/unadopted/drew/away2"), sh("ls -d drew/away*.git robin/away.git 2>/dev/null; true", "gone"), get(D, U + "?search=true"),
]
PAGES = ["/drew", MINE, "/robin/lost/activity"]
if __name__ == "__main__": sys.exit(w.main(STEPS, ["system_setting", "repository", "repo_unit", "branch", "release", "access", "action", "user", "watch"], PAGES))
