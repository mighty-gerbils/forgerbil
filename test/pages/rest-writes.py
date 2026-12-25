#!/usr/bin/env python3
"""rest-writes.py [-v]: writes.py for what is small: templates of issues and pull requests, pictures of people, organisations and repositories, one's
own new name, deleting one's own account, merging later and by hand. After tools/ref-copy.sh and a fresh port."""
import base64, importlib.util, json, os, re, struct, sys, urllib.error, urllib.request, zlib
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("file_writes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "file-writes.py")); f = importlib.util.module_from_spec(s); s.loader.exec_module(f)
w, sent, ask, get, rest, D, R, N = f.w, f.sent, f.ask, f.get, f.rest, f.D, f.R, f.N; K = "kim"; b64 = lambda b: base64.b64encode(b if isinstance(b, bytes) else b.encode()).decode()
def png(w, h, colour):
    part = lambda k, b: struct.pack(">I", len(b)) + k + b + struct.pack(">I", zlib.crc32(k + b)); return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress((b"\0" + bytes(colour) * w) * h)) + part(b"IEND", b"")
RED, BLUE, WIDE = png(64, 64, (200, 0, 0)), png(64, 64, (0, 0, 200)), png(5000, 2, (1, 2, 3))
def picture(who, path, data, name="a.png", more=(("source", "local"),), meant=None):   # by a form in parts
    import urllib.error, urllib.request
    def step(base):
        body = b"".join(b'--XyZ\r\nContent-Disposition: form-data; name="%s"\r\n\r\n%s\r\n' % (k.encode(), v.encode()) for k, v in more) + b'--XyZ\r\nContent-Disposition: form-data; name="avatar"; filename="%s"\r\nContent-Type: image/png\r\n\r\n%s\r\n--XyZ--\r\n' % (name.encode(), data)
        try: x = f.r.who_asks(base, who).open(urllib.request.Request(base + path, body, {"Origin": base, "Content-Type": "multipart/form-data; boundary=XyZ"}), timeout=60)
        except urllib.error.HTTPError as e: x = e
        t = x.read(); return (0, None, None, "as meant" if x.status == meant[base == f.w.OURS] else f"not as meant {x.status}") if meant else f.r.tell(x, t)
    step.__doc__ = f"{who} gives {path} the picture {name} ({len(data)})"; return step
A = "repos/drew/forms"; T = "/drew/forms"; X = "/drew/talk/pulls/30"; WHEN = {"dates": {"author": "2026-01-02T03:04:05Z", "committer": "2026-01-02T03:04:05Z"}, "author": {"name": "drew", "email": "drew@example.test"}}
def write(path, text, repo=A, **more): return ask(D, "POST", f"{repo}/contents/{path}", {"content": b64(text), "message": "Add " + path, "branch": "main", **WHEN, **more})
FORM = """name: A bug
about: Something is <b>wrong</b>
title: "[Bug] "
labels: ["bug", "none such"]
assignees: [drew]
ref: main
body:
  - type: markdown
    attributes: {value: "## Hello\\n\\n*please* say"}
  - type: input
    id: version
    attributes: {label: Version, description: "Which **one**?", placeholder: "1.0", value: "2"}
    validations: {required: true, is_number: true}
  - type: textarea
    id: what
    attributes: {label: "What happened", render: sh, value: "ls"}
  - type: textarea
    id: more
    attributes: {label: More}
  - type: dropdown
    id: where
    attributes: {label: Where, multiple: true, options: [Here, There, "Else where"]}
  - type: checkboxes
    id: sure
    attributes: {label: Sure, options: [{label: "I *read* it", required: true}, {label: Two}]}
"""
S = ".forgejo/ISSUE_TEMPLATE/"
SETTINGS = {"visibility": "0", "language": "en-US"}
def shown(path, v, who="drew"):              # a text made a page by the API: HTML, not JSON
    def step(base):
        data = (v if isinstance(v, str) else json.dumps(v)).replace("http://HERE", base).encode(); h = {"Content-Type": "text/plain" if isinstance(v, str) else "application/json"}
        if who: h["Authorization"] = "Basic " + base64.b64encode(f"{who}:{w.PASS}".encode()).decode()
        try: r = urllib.request.urlopen(urllib.request.Request(f"{base}/api/v1/{path}", data, h), timeout=30)
        except urllib.error.HTTPError as e: return (e.status, None, None, "")
        return (r.status, "text/html", None, r.read().decode().replace(base.split("//")[1], "HOST").replace("localhost:3017", "HOST").replace("/>", ">"))
    step.__doc__ = f"{who} has {path} show {str(v)[:60]!r}"; return step
I_ = "0123456789abcdef0123456789abcdef01234567"   # addresses in short
WHOLE = {"Mode": "comment", "Context": "drew/talk", "Text": " and\n".join("http://HERE/drew/talk/" + x for x in ("issues/1", "issues/1.", "pulls/30#issuecomment-5", "pulls/30#diff", "issues/3?x=1", "pulls/30/files", "issues/x", "pulls/30/commits/" + I_, "commit/" + I_, "commit/" + I_ + "#diff-0123456789012345", "src/commit/" + I_ + "/a%20b/README.md", "commits/commit/" + I_, "compare/" + I_ + "..." + I_, "compare/" + I_ + ".." + I_ + "?files=a%20b.txt#L3", "compare/main...clean", "tree/" + I_))
         + " and\nhttp://HERE/drew/sample/issues/1 and http://HERE/drew/sample/commit/" + I_ + " and http://HERE/drew/sample/pulls/1/commits/" + I_ + " and https://elsewhere.test/a/b/issues/1 and https://elsewhere.test/a/b/commit/" + I_ + "/x and https://elsewhere.test/sub/a/b/compare/" + I_ + "..." + I_ + " and `http://HERE/drew/talk/issues/1` and [x](http://HERE/drew/talk/issues/1) and **see http://HERE/drew/talk/issues/1**"}
MD = "# One\n\n- [ ] a box\n- [x] #1 @robin\n\n[l](docs/x.md) ![p](p.png) <script>x</script> <b>b</b>\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
STEPS = [
  *[shown(p, {"Text": MD, "Mode": m, "Context": c}) for p in ("markdown", "markup", "repos/drew/talk/markdown", "repos/drew/talk/markup") for m, c in (("gfm", "drew/talk"), ("markdown", ""), ("comment", "drew/talk/src/branch/main"))], shown("markdown", {"Text": MD, "Mode": "markdown", "Context": "drew/talk", "Wiki": True}),
  shown("repos/drew/talk/markup", WHOLE), shown("repos/drew/talk/markdown", WHOLE), shown("markup", {"Text": "x", "Mode": "nothing"}), shown("markup", {"Text": MD, "Mode": "file", "FilePath": "a/x.md", "Context": "drew/talk", "BranchPath": "branch/main"}), shown("markup", {"Text": "x", "Mode": "file", "FilePath": "x.zip"}), shown("markdown/raw", MD), shown("markdown/raw", ""), shown("markdown", {"Text": MD}, None),
  ask(D, "POST", "user/repos", {"name": "forms", "auto_init": True, "default_branch": "main", "readme": "Default"}), ask(D, "POST", A + "/labels", {"name": "bug", "color": "#aabbcc"}), get(D, T + "/issues/new/choose"), get(D, T + "/issues/new"),
  write(S + "bug.yaml", FORM), write(S + "idea.md", "---\nname: Idea\nabout: An idea\ntitle: 'Idea: '\nlabels: bug\nref: main\n---\n\n## Which\n\nSay <!-- it --> here\n"), write(S + "plain.md", "No head\n"), write(S + "bad.yaml", "name: Bad\nabout: x\nbody: [{type: nothing}]\n"), write(S + "worse.yml", "name: [\n"), write(S + "config.yml", "blank_issues_enabled: false\ncontact_links:\n  - {name: Chat, url: 'https://example.test/chat', about: Talk <b>}\n"),
  write(".forgejo/pull_request_template.md", "---\ntitle: 'PR: '\n---\nWhat does it do?\n"), ask(N, "GET", A + "/issue_templates"), ask(N, "GET", A + "/issue_config"), ask(N, "GET", A + "/issue_config/validate"),
  get(D, T + "/issues/new/choose"), get(R, T + "/issues/new/choose"), get(N, T + "/issues/new/choose"), get(D, T + "/issues/new"), *[get(D, T + "/issues/new?template=" + x) for x in (S.replace("/", "%2F") + "bug.yaml", S + "idea.md", S + "plain.md", S + "bad.yaml", S + "worse.yml", S + "none.md", "README.md", "../../x")], get(D, T + "/issues/new?template=" + S + "bug.yaml&field:version=7&title=Mine&more=x"), get(D, T + "/issues/new?template=" + S + "bug.yaml&version=7&where=1"),
  sent(D, T + "/issues/new", {"title": "[Bug] one", "template-file": S + "bug.yaml", "form-field-version": "3", "form-field-what": "ls -l\n```\nx", "form-field-more": "*text*", "form-field-where": "0,2", "form-field-sure-0": "on"}, "n"), rest, ask(N, "GET", A + "/issues/1"), get(N, T + "/issues/1"),
  sent(D, T + "/issues/new", {"title": "two", "template-file": S + "bug.yaml", "form-field-version": "3"}), rest, sent(D, T + "/issues/new", {"title": "three", "content": "from words", "template-file": S + "idea.md"}), rest,
  write("x.txt", "x", new_branch="side"), get(D, T + "/compare/main...side"), get(D, T + "/compare/main...side?expand=1"), sent(D, T + "/compare/main...side", {"title": "PR", "content": "x"}), rest, write("..forgejo", "x"),
  # pictures
  picture(D, "/user/settings/avatar", RED), get(N, "/drew"), ask(N, "GET", "users/drew"), picture(D, "/user/settings/avatar", b"no picture"), picture(D, "/user/settings/avatar", b"\x89PNG\r\n\x1a\nbroken"), picture(D, "/user/settings/avatar", WIDE), picture(D, "/user/settings/avatar", b"<svg xmlns='http://www.w3.org/2000/svg'/>", "a.svg"), picture(N, "/user/settings/avatar", RED),
  picture(D, "/org/guild/settings/avatar", BLUE), picture(K, "/org/guild/settings/avatar", RED), get(N, "/guild"), picture(D, T + "/settings/avatar", BLUE), picture(R, T + "/settings/avatar", RED), get(N, T), ask(N, "GET", A), picture(D, "/admin/users/2/avatar", BLUE), get(N, "/robin"), picture(R, "/admin/users/1/avatar", RED),
  *[ask(w, "POST", x + "/avatar", {"image": b64(p)}) for w, x, p in ((R, "user", RED), (R, "user", b"nothing"), (D, "orgs/guild", RED), (K, "orgs/guild", BLUE), (D, A, RED), (R, A, BLUE), (N, "user", RED))], ask(D, "POST", "user/avatar", {"image": "%%%"}), ask(D, "POST", "user/avatar", {}),
  get(N, "/robin"), ask(R, "DELETE", "user/avatar"), ask(D, "DELETE", "orgs/guild/avatar"), ask(R, "DELETE", A + "/avatar"), ask(D, "DELETE", A + "/avatar"), sent(D, "/user/settings/avatar/delete"), sent(D, "/user/settings/avatar", {"source": "lookup", "gravatar": "drew@example.test"}), picture(D, T + "/settings/avatar", RED), sent(D, T + "/settings/avatar/delete"),
  # merging later: when its checks are there
  ask(D, "POST", "repos/drew/talk/branch_protections", {"rule_name": "main", "enable_push": True, "enable_status_check": True, "status_check_contexts": ["ci/*"]}), get(D, X), sent(R, X + "/merge", {"do": "merge", "merge_when_checks_succeed": "true"}), sent(D, X + "/merge", {"do": "merge", "merge_title_field": "Later", "merge_when_checks_succeed": "true"}), rest, get(D, X), get(R, X), sent(D, X + "/merge", {"do": "squash", "merge_when_checks_succeed": "true"}), rest,
  sent(R, X + "/cancel_auto_merge"), sent(D, X + "/cancel_auto_merge"), rest, sent(D, X + "/cancel_auto_merge"), get(D, X), ask(D, "POST", "repos/drew/talk/pulls/30/merge", {"Do": "squash", "MergeTitleField": "By API", "merge_when_checks_succeed": True}), ask(D, "POST", "repos/drew/talk/pulls/30/merge", {"Do": "squash", "merge_when_checks_succeed": True}), ask(D, "DELETE", "repos/drew/talk/pulls/30/merge"), ask(D, "DELETE", "repos/drew/talk/pulls/30/merge"),
  ask(D, "POST", "repos/drew/talk/pulls/30/merge", {"Do": "merge", "MergeTitleField": "By API", "merge_when_checks_succeed": True}), ask(D, "POST", "repos/drew/talk/statuses/clean", {"context": "ci/x", "state": "failure"}), rest, ask(N, "GET", "repos/drew/talk/pulls/30"), ask(D, "POST", "repos/drew/talk/statuses/clean", {"context": "ci/x", "state": "success"}), rest, rest, get(D, X),
  # by hand: it says which commit it was
  ask(D, "DELETE", "repos/drew/talk/branch_protections/main"), sent(D, "/drew/talk/pulls/31/merge", {"do": "manually-merged", "merge_commit_id": "main"}), ask(D, "PATCH", "repos/drew/talk", {"has_pull_requests": True, "allow_manual_merge": True, "autodetect_manual_merge": False}), sent(D, "/drew/talk/pulls/31/merge", {"do": "manually-merged", "merge_commit_id": "0" * 40}), sent(R, "/drew/talk/pulls/31/merge", {"do": "manually-merged", "merge_commit_id": "main"}), get(D, "/drew/talk/pulls/31"),
  # one's own name, and the end
  sent(K, "/user/settings", {"name": "Drew", **SETTINGS}), sent(K, "/user/settings", {"name": "a b", **SETTINGS}), sent(K, "/user/settings", {"name": "admin", **SETTINGS}), sent(K, "/user/settings", {"name": "kimberly", "full_name": "Kim", **SETTINGS}), get(N, "/kim"), get(N, "/kimberly"), get(K, "/user/settings"), get(N, "/kim/none"), ask(K, "GET", "user"), sent(K, "/user/settings", {"name": "KIMBERLY", "full_name": "Kim", **SETTINGS}), sent(K, "/user/settings", {"name": "kim", "full_name": "Kim", **SETTINGS}), get(N, "/kimberly"),
  sent(R, "/user/settings/account/delete", {"password": "wrong"}), sent(R, "/user/settings/account/delete", {"password": f.w.PASS}), sent(D, "/user/settings/account/delete", {"password": f.w.PASS}), sent(N, "/user/settings/account/delete", {"password": f.w.PASS}), get(K, "/user/settings/account"),
]
PAGES = [T, "/drew", "/robin", "/guild", "/user/settings", X, "/drew/talk/pulls/31", T + "/issues/3", "/kim", T + "/settings"]
def meant(doc, method, path, fields, ref, ours):
    # words for a picture that isn't one or a name that can't be; statuses that fit better than 500; addresses without the server's own name; nobody is told where a renamed account's page leads that isn't there
    if "gives /" in doc and "picture" in doc: return ref[:3] == ours[:3] and "flash=error" in ref[3] and "flash=error" in ours[3]
    if "user/avatar" in doc: return ref[0] in (400, 500) and ours[0] == 422
    if "cancel_auto_merge" in doc: return (ref[0], re.sub(r"^http://localhost:\d+", "", ref[2] or ""), ref[3]) == (ours[0], ours[2], ours[3])
    if "('name', 'a b')" in doc: return (ref[0], ours[0]) == (200, 303) and "can only contain" in ref[3] and "can only contain" in ours[3]
    if "('name', 'admin')" in doc: return ref[:3] == ours[:3] and "reserved" in ref[3] and "reserved" in ours[3]
    if "markdown show" in doc and 'href="drew/talk/docs' in ref[3]: return ref[:3] == ours[:3]      # a wiki's text without a wiki: Forgejo's links lead nowhere
    return "GET /kim/none" in doc and (ref[0], ours[0]) == (307, 404)
f.w.MEANT = meant
less = f.w.PAGE; f.w.PAGE = lambda path, lines, ours: [l for l in less(path, lines, ours) if "KiB" not in l and not re.fullmatch(r"[\d.]+", l)]   # what git makes of a repository on the disk
if __name__ == "__main__": sys.exit(f.w.main(STEPS, f.p.TABLES + ["pull_auto_merge", "attachment", "user_redirect", "user", "org_user", "email_address"], PAGES, f.p.before))
