#!/bin/sh
# refusals.sh: what the port (3018) must not do. Each line says ok or FAILED.
curl -sf -o /dev/null http://localhost:3018/api/healthz || { echo "FAILED  no server at localhost:3018"; exit 1; }
B=http://localhost:3018; T=$(mktemp -d ~/.cache/forgerbil-scratch/no-XXXXXX); trap 'rm -rf "$T"' EXIT; cd "$T"; bad=0
is() { [ "$2" = "$3" ] && echo "ok      $1" || { echo "FAILED  $1: $3, not $2"; bad=1; }; }
code() { curl -s -o body -w '%{http_code}' --path-as-is "$@"; }
sql() { podman exec forgerbil-dev sqlite3 /var/lib/gitea/data/forgejo.db "$1" 2>/dev/null || podman unshare sqlite3 ~/.cache/forgerbil-scratch/copy/data/forgejo.db "$1"; }
for p in /assets/../templates/home.tmpl /assets/%2e%2e/templates/home.tmpl /assets/..%2f..%2ftemplates/home.tmpl /assets/css/ /assets/ /avatars/..%2f..%2fcustom%2fconf%2fapp.ini /avatars/ '/assets/css/index.css%00.png' \
  /drew/sample/raw/branch/main/../../../../../custom/conf/app.ini /drew/sample/src/branch/..%2f..%2fHEAD '/drew/sample/src/branch/--output=x' '/drew/sample/src/commit/--all' /drew/..%2fsample; do is "404 for $p" 404 "$(code "$B$p")"; done
is "a visitor gets 404 for a private repository" 404 "$(code $B/drew/secret)"
is "and for its files" 404 "$(code $B/drew/secret/src/branch/main)"
is "and for its raw files" 404 "$(code $B/drew/secret/raw/branch/main/one.txt)"
is "a form from another site (Sec-Fetch-Site)" 403 "$(code -H 'Sec-Fetch-Site: cross-site' -d 'user_name=drew&password=reference-Pass1' $B/user/login)"
is "a form from another site (Origin)" 403 "$(code -H 'Origin: http://evil.test' -d 'user_name=drew&password=reference-Pass1' $B/user/login)"
is "this site's own form" 303 "$(code -c jar -H 'Origin: http://localhost:3018' -d 'user_name=drew&password=reference-Pass1' $B/user/login)"
is "the cookie is HttpOnly" 1 "$(grep -c '^#HttpOnly_.*session' jar)"
is "signed in: the private repository" 200 "$(code -b jar $B/drew/secret)"
old=$(awk '$6=="session"{print $7}' jar)
is "no sign-out by a link" 404 "$(code -b jar $B/user/logout)"
is "signed out" 303 "$(code -b jar -c jar -X POST $B/user/logout)"
is "the old session is gone" 404 "$(code -b session=$old $B/drew/secret)"
is "a made-up session is nobody" 404 "$(code -b session=0123456789abcdef0123456789abcdef $B/drew/secret)"
for to in '//evil.test' 'https://evil.test' '/\evil.test'; do
  l=$(curl -s -o /dev/null -D - -b "redirect_to=$(printf %s "$to" | sed 's/%/%25/g; s/\\/%5C/g; s/:/%3A/g; s/\//%2F/g')" -d 'user_name=drew&password=reference-Pass1' $B/user/login | tr -d '\r' | sed -n 's/^Location: //p'); is "after signing in, not to $to" / "$l"; done
is "an odd Host doesn't become a link" 0 "$(curl -s -H 'Host: evil.test' $B/drew/sample | grep -c evil.test)"
C=$(curl -s $B/drew/diffs/commits/branch/main | grep -o 'commit/[0-9a-f]\{40\}' | head -1); P=$(git --git-dir ~/.cache/forgerbil-scratch/copy/git/repositories/drew/secret.git rev-parse HEAD 2>/dev/null)
is "a commit is there" 200 "$(code $B/drew/diffs/$C)"
for p in commits/branch/main commit/${P:-0123456789} commit/${P:-0123456789}.diff commit/${P:-0123456789}.patch "blob_excerpt/${P:-0123456789}?path=README.md"; do is "a private repository's $p" 404 "$(code "$B/drew/secret/$p")"; done
for p in commit/HEAD commit/--all commit/main commit/refs%2Fheads%2Fmain commit/00000000 "$C.zip" "$C/x" "blob_excerpt/--all?path=x" "blob_excerpt/${C#commit/}?path=../../etc/passwd" "commits/branch/--all" "commits/branch/main/..%2Fx"; do is "no such page: $p" 404 "$(code "$B/drew/diffs/$p")"; done
is "files= is a name, not a pattern" 0 "$(curl -s "$B/drew/diffs/$C?files=:(glob)**" | grep -c 'class="diff-file-box')"
is "nor an option" 0 "$(curl -s "$B/drew/diffs/$C?files=--output=/tmp/x" | grep -c 'class="diff-file-box')"
is "a search is text, not an option" 200 "$(code "$B/drew/diffs/commits/branch/main/search?q=--output=/tmp/x")"
is "a search shown again is escaped" 0 "$(curl -s "$B/drew/diffs/commits/branch/main/search?q=%22%3E%3Cscript%3Ealert(1)%3C/script%3E" | grep -c '<script>alert')"
is "huge numbers are no trouble" 200 "$(code "$B/drew/diffs/commits/branch/main?page=99999999999999999999&limit=999999999")"
is "a raw diff is text" 1 "$(curl -s -D - -o /dev/null $B/drew/diffs/$C.diff | grep -ic 'content-type: text/plain')"
for p in issues issues/1 pulls pulls/1 pulls/1.diff pulls/1.patch pulls/1/files pulls/1/commits; do is "a private repository's $p" 404 "$(code "$B/drew/secret/$p")"; done
for p in issues/0 issues/99999999999999999999 issues/1x issues/--all pulls/30/commits/HEAD pulls/30/commits/--all pulls/30/files/--all pulls/30/files/main..HEAD "pulls/30/files/$(printf %040d 0)" pulls/1.diff issues/30.diff pulls/30.zip; do is "no such page: $p" 404 "$(code "$B/drew/talk/$p")"; done
sql "INSERT INTO review (type, reviewer_id, issue_id, content, created_unix, updated_unix) VALUES (0, 1, (SELECT id FROM issue WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'talk') AND \"index\" = 30), 'x', 1, 1)"
sql "INSERT INTO comment (type, poster_id, issue_id, review_id, tree_path, line, content, created_unix, updated_unix, invalidated) SELECT 21, 1, issue_id, max(id), 'README.md', 1, 'a-pending-remark', 1, 1, 0 FROM review WHERE type = 0"
is "a review not sent yet is its writer's alone" 0 "$(for p in pulls/30 pulls/30/files; do curl -s "$B/drew/talk/$p"; done | grep -c a-pending-remark)"
curl -s -o /dev/null -c mine -d 'user_name=drew&password=reference-Pass1' $B/user/login
is "its writer sees it" yes "$(curl -s -b mine "$B/drew/talk/pulls/30/files" | grep -q a-pending-remark && echo yes)"
sql "UPDATE issue SET name = '<script>alert(1)</script> \`<b>x</b>\`', content = '<script>alert(2)</script> [x](javascript:alert(3)) - [ ] <img src=x onerror=alert(4)>' WHERE \"index\" = 5"
sql "UPDATE label SET name = '<script>alert(5)</script>', color = '\"><script>alert(6)</script>'"
is "text of issues and labels is escaped" 0 "$(for p in issues issues/5 "issues?state=all&q=%22%3E%3Cscript%3Ealert(7)%3C/script%3E&labels=%22%3E%3Cscript%3Ealert(8)%3C/script%3E"; do curl -s "$B/drew/talk/$p"; done | grep -Eic '<script>alert|href="javascript|<img[^>]*onerror')"
is "text in a query is escaped" 0 "$(curl -s "$B/drew/sample?x=<script>alert(1)</script>" | grep -c '<script>alert')"
is "raw HTML is sent as text" 1 "$(curl -s -D - -o /dev/null $B/drew/sample/raw/branch/main/README.md | grep -ic 'content-type: text/plain')"
for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null -d 'user_name=nosuch&password=x' $B/user/login; done
is "the eleventh wrong password waits" 429 "$(code -d 'user_name=nosuch&password=x' $B/user/login)"
sql "INSERT INTO protected_branch (repo_id, branch_name) VALUES (1, 'main')"
git clone -q http://drew:reference-Pass1@localhost:3018/drew/sample.git a && cd a && git -c user.name=D -c user.email=d@example.test commit -q --allow-empty -m x
is "no push to a repository with a protected branch" 1 "$(git push origin main 2>&1 | grep -c 403)"; cd ..
sql "DELETE FROM protected_branch"; sql "UPDATE repository SET is_archived = 1 WHERE id = 1"
is "no push to an archived one" 1 "$(git -C a push origin main 2>&1 | grep -c 403)"
sql "UPDATE repository SET is_archived = 0 WHERE id = 1"
sql "INSERT INTO two_factor (uid, created_unix) VALUES (1, 1)"
is "a password alone isn't enough with a second factor" 403 "$(code -d 'user_name=drew&password=reference-Pass1' $B/user/login)"
is "nor for git" 401 "$(code -u drew:reference-Pass1 "$B/drew/secret.git/info/refs?service=git-upload-pack")"
sql "DELETE FROM two_factor"; sql "UPDATE user SET prohibit_login = 1 WHERE id = 1"
is "an account that may not sign in" 401 "$(code -u drew:reference-Pass1 "$B/drew/secret.git/info/refs?service=git-upload-pack")"
sql "UPDATE user SET prohibit_login = 0 WHERE id = 1"
exit $bad
