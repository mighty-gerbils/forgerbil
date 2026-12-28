#!/bin/sh
# refusals.sh: what the port (3018) must not do. Each line says ok or FAILED.
curl -sf -o /dev/null http://localhost:3018/api/healthz || { echo "FAILED  no server at localhost:3018"; exit 1; }
B=http://localhost:3018; T=$(mktemp -d ~/.cache/forgerbil-scratch/no-XXXXXX); trap 'rm -rf "$T"' EXIT; cd "$T"; bad=0
is() { [ "$2" = "$3" ] && echo "ok      $1" || { echo "FAILED  $1: $3, not $2"; bad=1; }; }
code() { curl -s -o body -w '%{http_code}' --path-as-is "$@"; }
sql() { podman exec forgerbil-dev sqlite3 /var/lib/gitea/data/forgejo.db "$1" 2>/dev/null || podman unshare sqlite3 ~/.cache/forgerbil-scratch/copy/data/forgejo.db "$1" || { echo "FAILED  the database refuses: $1" >&2; touch "$T/refused"; }; }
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
is "the pages' scripts are led on" "303 $B/drew/sample/issues/1" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' --data-urlencode redirect=/drew/sample/issues/1 $B/-/fetch-redirect)"
for to in '//evil.test' 'https://evil.test/' '/\evil.test' 'javascript:alert(1)' ''; do is "but not to $to" 400 "$(code --data-urlencode "redirect=$to" $B/-/fetch-redirect)"; done
# the manual at /-/help: nothing but its own pages, whatever is asked for
is "a visitor may read the manual" 200 "$(code $B/-/help)"; is "it is the manual" 1 "$(grep -c '<h1 id="forgerbil-s-manual">' body)"
is "a page of it" 200 "$(code $B/-/help/tokens)"; is "with this server's address" 0 "$(grep -c 'code\.example\.org' body)"
for p in no-such-page index README.md nav.ss ../../../data/app.ini ..%2f..%2fdata%2fletters.txt %2e%2e/README '..%00' tokens.md tokens/x TOKENS migrate-git.cons.io docs/tokens; do is "not a page of the manual: $p" 404 "$(code "$B/-/help/$p")"; done
is "nothing is sent there" 404 "$(code -d x=1 $B/-/help)"
is "what is looked for in it is only text" "200 0" "$(code -G --data-urlencode 'q="><script>x</script>' $B/-/help) $(grep -c '<script>x' body)"
is "it finds pages" 1 "$(code -o body -G --data-urlencode 'q=token scope' $B/-/help >/dev/null; grep -c 'href="/-/help/tokens"><strong>' body)"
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
sql "INSERT INTO review (type, reviewer_id, issue_id, content, created_unix, updated_unix) VALUES (0, 1, (SELECT id FROM issue WHERE repo_id = (SELECT id FROM repository WHERE lower_name = 'talk' AND owner_name = 'drew') AND \"index\" = 30), 'x', 1, 1)"
sql "INSERT INTO comment (type, poster_id, issue_id, review_id, tree_path, line, content, created_unix, updated_unix, invalidated) SELECT 21, 1, issue_id, max(id), 'poem.txt', 3, 'a-pending-remark', 1, 1, FALSE FROM review WHERE type = 0 GROUP BY issue_id ORDER BY max(id) DESC LIMIT 1"
is "a review not sent yet is its writer's alone" 0 "$(for p in pulls/30 pulls/30/files; do curl -s "$B/drew/talk/$p"; done | grep -c a-pending-remark)"
curl -s -o /dev/null -c mine -d 'user_name=drew&password=reference-Pass1' $B/user/login
is "its writer sees it" yes "$(curl -s -b mine "$B/drew/talk/pulls/30/files" | grep -q a-pending-remark && echo yes)"
sql "UPDATE issue SET name = '<script>alert(1)</script> \`<b>x</b>\`', content = '<script>alert(2)</script> [x](javascript:alert(3)) - [ ] <img src=x onerror=alert(4)>' WHERE \"index\" = 5"
# PostgreSQL keeps 7 letters of a colour at most
sql "UPDATE label SET name = '<script>alert(5)</script>'"; [ -n "$FORGERBIL_PG" ] && c='"><b>' || c='"><script>alert(6)</script>'; sql "UPDATE label SET color = '$c'"
is "text of issues and labels is escaped" 0 "$(for p in issues issues/5 "issues?state=all&q=%22%3E%3Cscript%3Ealert(7)%3C/script%3E&labels=%22%3E%3Cscript%3Ealert(8)%3C/script%3E"; do curl -s "$B/drew/talk/$p"; done | grep -Eic '<script>alert|href="javascript|<img[^>]*onerror')"
is "text in a query is escaped" 0 "$(curl -s "$B/drew/sample?x=<script>alert(1)</script>" | grep -c '<script>alert')"
is "raw HTML is sent as text" 1 "$(curl -s -D - -o /dev/null $B/drew/sample/raw/branch/main/README.md | grep -ic 'content-type: text/plain')"
for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null -d 'user_name=nosuch&password=x' $B/user/login; done
is "the eleventh wrong password waits" 429 "$(code -d 'user_name=nosuch&password=x' $B/user/login)"
sql "INSERT INTO protected_branch (repo_id, branch_name) VALUES (1, 'main')"
git clone -q http://drew:reference-Pass1@localhost:3018/drew/sample.git a && cd a && git -c user.name=D -c user.email=d@example.test commit -q --allow-empty -m x
is "no push to a protected branch" 1 "$(git push origin main 2>&1 | grep -c 'Not allowed to push to protected branch main')"; cd ..
sql "DELETE FROM protected_branch"; sql "UPDATE repository SET is_archived = 1 WHERE id = 1"
is "no push to an archived one" 1 "$(git -C a push origin main 2>&1 | grep -c 403)"
sql "UPDATE repository SET is_archived = 0 WHERE id = 1"
sql "INSERT INTO two_factor (uid, created_unix) VALUES (1, 1)"
is "a password alone isn't enough with a second factor" "303 $B/user/two_factor 303" "$(curl -s -o /dev/null -c half -w '%{http_code} %{redirect_url}' -d 'user_name=drew&password=reference-Pass1' $B/user/login) $(code -b half $B/user/settings)"
is "nor for git" 401 "$(code -u drew:reference-Pass1 "$B/drew/secret.git/info/refs?service=git-upload-pack")"
sql "DELETE FROM two_factor"; sql "UPDATE user SET prohibit_login = 1 WHERE id = 1"
is "an account that may not sign in" 401 "$(code -u drew:reference-Pass1 "$B/drew/secret.git/info/refs?service=git-upload-pack")"
sql "UPDATE user SET prohibit_login = 0 WHERE id = 1"
# Writing. robin may only read drew/talk here, and has nothing in drew/secret.
sql "UPDATE access SET mode = 1 WHERE user_id = 2 AND repo_id = 5; UPDATE collaboration SET mode = 1 WHERE user_id = 2 AND repo_id = 5; INSERT INTO issue (repo_id, \"index\", poster_id, name, content, is_closed, is_pull) VALUES ((SELECT id FROM repository WHERE lower_name = 'secret'), 1, 1, 'hidden', '', FALSE, FALSE); INSERT INTO comment (type, poster_id, issue_id, content) VALUES (0, 1, (SELECT max(id) FROM issue), 'hidden-words')" >/dev/null
sleep 1; curl -s -o /dev/null -c drew -d 'user_name=drew&password=reference-Pass1' $B/user/login; curl -s -o /dev/null -c robin -d 'user_name=robin&password=reference-Pass1' $B/user/login
H=$(sql "SELECT max(id) FROM comment"); HI=$(sql "SELECT max(id) FROM issue"); K=$(sql "SELECT id FROM comment WHERE issue_id = (SELECT id FROM issue WHERE repo_id = 5 AND \"index\" = 1) AND type = 0 AND poster_id = 1 LIMIT 1"); L=$B/drew/talk
# (a notification that was read isn't a change)
state() { { refs; for t in review review_state pull_request branch issue comment issue_label issue_assignees label milestone reaction action; do sql "SELECT * FROM $t" ; done; sql "SELECT id, comment_id FROM notification ORDER BY id"; } > "$T/$1"; md5sum < "$T/$1"; }
refs() { podman unshare git -c safe.directory="*" -C ~/.cache/forgerbil-scratch/copy/git/repositories/drew/talk.git for-each-ref; }
code -b drew $L/issues/4/unlock >/dev/null; code -b drew -d reason=Spam $L/issues/4/lock > /dev/null
# drew's remark that isn't sent yet, on pull request 31
R="origin=diff&side=proposed&line=20&path=poem.txt&before_commit_id=ea0a1e42bd26303c2ec01923ce97db3ff61c9656&latest_commit_id=0deedbc5a3097fc423d465e91247cb8e03fab988&content=not-sent-yet"
code -b drew -d "${R/not-sent-yet/sent}&single_review=true" $L/pulls/31/files/reviews/comments >/dev/null; SC=$(sql "SELECT max(id) FROM comment WHERE type = 21")
is "a remark, not sent yet" 200 "$(code -b drew -d "$R" $L/pulls/31/files/reviews/comments)"; PC=$(sql "SELECT max(id) FROM comment WHERE type = 21"); PR=$(sql "SELECT review_id FROM comment WHERE id = $PC"); before=$(state before)
for p in issues/1/title issues/1/content pulls/31/title "comments/$K" "comments/$K/delete" issues/1/deadline; do is "a reader can't change another's $p" 403 "$(code -b robin -d 'title=x&content=x&content_version=0' $L/$p)"; done
for p in issues/1/lock issues/1/unlock issues/1/pin issues/1/delete pulls/30/delete issues/labels issues/milestone issues/assignee issues/status issues/move_pin labels/new labels/edit labels/delete labels/initialize milestones/new milestones/1/edit milestones/1/close milestones/delete; do
  is "a reader can't $p" 404 "$(code -b robin -d 'action=close&id=1&issue_ids=1&title=x&color=%23aaaaaa&reason=Spam&template_name=Default&position=1' $L/$p)"; done
is "a reader can't unpin" 404 "$(code -b robin -X DELETE $L/issues/unpin/1)"
is "a reader can't write in a locked issue" 400 "$(code -b robin -d 'content=x' $L/issues/4/comments)"
for p in issues/new issues/1/comments issues/1/title issues/1/watch issues/1/reactions/react "comments/$H" "comments/$H/delete" "comments/$H/reactions/react" issues/status markup labels/new milestones/new; do is "nothing can be written to a private repository: $p" 404 "$(code -b robin -d 'title=x&content=heart&text=x&action=close&issue_ids=1&watch=true' $B/drew/secret/$p)"; done
for p in "comments/$H" "comments/$H/delete" "comments/$H/reactions/react"; do is "nor through another repository, not even by its owner: $p" 404 "$(code -b drew -d 'content=heart' $L/$p)"; done
for p in labels milestone assignee status; do is "nor its issues: $p" 404 "$(code -b drew -d "action=close&id=1&issue_ids=1,$HI" $L/issues/$p)"; done
for p in issues/new issues/1/comments issues/1/title "comments/$K" labels/new milestones/new; do is "a visitor is sent to sign in: $p" 303 "$(code -d 'title=x&content=x' $L/$p)"; is "nor may another site: $p" 403 "$(code -b drew -H 'Sec-Fetch-Site: cross-site' -d 'title=x&content=x' $L/$p)"; done
for p in issues/1/delete issues/1/lock "comments/$K/delete" labels/delete milestones/1/close; do is "a link changes nothing: $p" 404 "$(code -b drew $L/$p)"; done
for p in issues/0/title issues/x/title issues/-1/title issues/99999999999999999999/title issues/1/nosuch comments/0 comments/x/delete comments/$K/nosuch issues/1/reactions issues/1/reactions/x/y milestones/x/close; do is "nothing there: $p" 404 "$(code -b drew -d 'title=x' $L/$p)"; done
# Pull requests: 30 is open, 34 closed; robin has a fork and may only read here
is "a reader can't merge" 400 "$(code -b robin -d 'do=merge' $L/pulls/30/merge)"; is "nor aim it elsewhere" 403 "$(code -b robin -d 'target_branch=done' $L/pull/31/target_branch)"; for b in 'main%5E' 'main%7E1' 'main%40%7B1%7D' '--all' 'main:poem.txt'; do is "no such branch: $b" 404 "$(code -b drew -d "target_branch=$b" $L/pull/30/target_branch)"; done
is "nor delete its branch" 404 "$(code -b robin -X POST $L/pulls/34/cleanup)"; is "nor bring it up to date (told on the next page)" 303 "$(code -b robin -X POST "$L/pulls/30/update?style=rebase")"
for p in pulls/30/merge pulls/34/cleanup pulls/30/update pull/30/target_branch compare/main...clean; do is "a visitor is sent to sign in: $p" 303 "$(code -d 'do=merge&title=x' $L/$p)"; is "nor may another site: $p" 403 "$(code -b drew -H 'Sec-Fetch-Site: cross-site' -d 'do=merge&title=x' $L/$p)"; done
for p in pulls/30/merge pulls/34/cleanup pulls/30/update pull/30/target_branch; do is "a link changes nothing: $p" 404 "$(code -b drew $L/$p)"; done
for p in pulls/1/merge pulls/0/merge pulls/x/merge pulls/30/merge/x pulls/30/cleanup issues/30/merge pull/1/target_branch pull/30/x pulls/32/update; do is "nothing there: $p" 404 "$(code -b drew -d 'do=merge&target_branch=done' $L/$p)"; done
for p in main...--all main...--output=x --all...main main...refs%2Fheads%2Fclean 'main...clean%40%7B0%7D' 'main...clean:poem.txt' main...nobody:main main...robin:nosuch main...drew/nosuch:main main...a/b/c:main main...drew/secret:main main...drew/secret:main.diff; do is "nothing to compare: $p" 404 "$(code -b robin $L/compare/$p)"; is "nor to open: $p" 404 "$(code -b robin -d title=x $L/compare/$p)"; done
for p in main...HEAD 'main...clean%5E' 'main%7E1...clean'; do is "compared, as in Forgejo: $p" 200 "$(code -b robin $L/compare/$p)"; is "but nothing is opened of what is no branch: $p" 400 "$(code -b robin -d title=x $L/compare/$p)"; done
for p in compare compare/main compare/main...main compare/main...main.diff; do is "a private repository's $p" 404 "$(code -b robin $B/drew/secret/$p)"; is "nor for a visitor" 404 "$(code $B/drew/secret/$p)"; done; is "nor to open one there" 404 "$(code -b robin -d title=x $B/drew/secret/compare/main...main)"
is "a branch into itself" 400 "$(code -b drew -d title=x $L/compare/main...main)"; is "the same again" 400 "$(code -b drew -d title=x $L/compare/main...clean)"; is "a tag isn't a branch" 404 "$(code -b drew -d title=x $L/compare/main...v9)"; is "a direct comparison isn't one either" 400 "$(code -b drew -d title=x $L/compare/main..clean)"
is "a style that is off" 400 "$(code -b drew -d 'do=fast-forward-only' $L/pulls/30/merge)"; is "another commit than was looked at" 200 "$(code -b drew -d "do=merge&head_commit_id=$(printf %040d 1)" $L/pulls/30/merge)"
sql "INSERT INTO protected_branch (repo_id, branch_name, enable_merge_whitelist) VALUES (5, '**', TRUE)" >/dev/null; is "no merge where branches are protected" 400 "$(code -b drew -d 'do=merge' $L/pulls/30/merge)"; code -b drew -X POST $L/pulls/30/update >/dev/null; code -b drew -X POST $L/pulls/34/cleanup >/dev/null; sql "DELETE FROM protected_branch" >/dev/null
# Reviews
for p in pulls/31 pulls/31/files; do is "someone else doesn't see it: $p" 0 "$(curl -s -b robin $L/$p | grep -c not-sent-yet)"; done; is "its writer does" 1 "$(curl -s -b drew $L/pulls/31/files | grep -c not-sent-yet | sed 's/^[1-9].*/1/')"
is "nor answers it" 404 "$(code -b robin -d "$R&single_review=true&reply=$PR" $L/pulls/31/files/reviews/comments)"; is "nor settles it" 404 "$(code -b robin -d "origin=diff&action=Resolve&comment_id=$PC" $L/issues/resolve_conversation)"
for p in "comments/$PC" "comments/$PC/delete" "comments/$PC/reactions/react"; do is "nor touches it: $p" 40 "$(code -b robin -d 'content=heart&content_version=0' $L/$p | cut -c1-2)"; done
is "nor drops it" 40 "$(code -b robin -d "review_id=$PR" $L/issues/dismiss_review | cut -c1-2)"
is "a reader can't settle a conversation" 403 "$(code -b robin -d 'origin=diff&action=Resolve&comment_id='$SC $L/issues/resolve_conversation)"
is "nor drop a review" 40 "$(code -b robin -d "review_id=3" $L/issues/dismiss_review | cut -c1-2)"; is "nor ask someone" 40 "$(code -b robin -d "action=attach&id=1&issue_ids=$(sql "SELECT id FROM issue WHERE repo_id = 5 AND \"index\" = 31")" $L/issues/request_review | cut -c1-2)"
for p in issues/resolve_conversation issues/request_review issues/dismiss_review; do is "a visitor is sent to sign in: $p" 303 "$(code -d x=1 $L/$p)"; is "not another site: $p" 403 "$(code -b drew -H 'Sec-Fetch-Site: cross-site' -d x=1 $L/$p)"; is "not in a private repository: $p" 404 "$(code -b robin -d "comment_id=44&review_id=2&issue_ids=30&id=1&action=Resolve" $B/drew/secret/$p)"; is "not through another repository: $p" 40 "$(code -b drew -d "comment_id=44&review_id=3&issue_ids=30&id=1&action=Resolve" $B/drew/sample/$p | cut -c1-2)"; is "a link changes nothing: $p" 404 "$(code -b drew $L/$p)"; done
for p in files/reviews/comments files/reviews/submit viewed-files; do is "a visitor is sent to sign in: $p" 303 "$(code -d "$R" $L/pulls/31/$p)"; is "not another site: $p" 403 "$(code -b drew -H 'Sec-Fetch-Site: cross-site' -d "$R" $L/pulls/31/$p)"; is "a link changes nothing: $p" 404 "$(code -b drew $L/pulls/31/$p)"; is "an issue has none: $p" 404 "$(code -b drew -d "$R" $L/pulls/1/$p)"; done
for c in line=0 line=x line=99999999 'line=-99' 'line=20&extra_lines_count=50' 'line=20&extra_lines_count=-1' 'line=20&path=../../etc/passwd' 'line=20&path=--output%3Dx' 'line=20&path=' 'line=20&origin=x' 'line=20&side=x' "line=20&latest_commit_id=--all" "line=20&latest_commit_id=$(printf %040d 1)" 'line=20&before_commit_id=main'; do
  q=$R; IFS='&' read -ra set <<< "$c"; for v in "${set[@]}"; do q=$(sed "s,\(^\|&\)${v%%=*}=[^&]*,," <<< "$q")"&$v"; done; is "no remark there: $c" 400 "$(code -b robin -d "single_review=true&$q" $L/pulls/31/files/reviews/comments)"; done
is "an empty review is told on the next page" 200 "$(code -b drew -d "type=reject&content=&commit_id=0deedbc5a3097fc423d465e91247cb8e03fab988" $L/pulls/31/files/reviews/submit)"
for c in type=approve 'type=x&content=x' 'type=comment&content=x&commit_id=--all' 'type=comment&content=x&commit_id=main'; do is "no such review: $c" 400 "$(code -b drew -d "$c" $L/pulls/31/files/reviews/submit)"; done
for c in x '{}' '{"files":3}' '{"files":{"a":true},"headCommitSHA":"--all"}' '[1]'; do is "no such files: $c" 400 "$(code -b drew -H 'Content-Type: application/json' --data-binary "$c" $L/pulls/31/viewed-files)"; done
is "nothing of that changed a thing" "$before" "$(state after)"; diff "$T/before" "$T/after" | cut -c1-300 | head -10
is "a reader's new issue" 200 "$(code -b robin -d 'title=mine&content=x&label_ids=1&milestone_id=1&assignee_ids=1&ref=refs/heads/main' $L/issues/new)"
is "has no label, milestone, assignee or branch of its choosing" "0|0|0|" "$(sql "SELECT (SELECT count(*) FROM issue_label WHERE issue_id = i.id), milestone_id, (SELECT count(*) FROM issue_assignees WHERE issue_id = i.id), ref FROM issue i WHERE name = 'mine'")"
M=$(sql "SELECT \"index\" FROM issue WHERE name = 'mine'")
is "its writer may change it" 200 "$(code -b robin -d 'title=mine%20still' $L/issues/$M/title)"; is "and close it" 200 "$(code -b robin -d 'content=&status=close' $L/issues/$M/comments)"
is "a label of another repository isn't put on" 0 "$(sql "INSERT INTO label (repo_id, name, color) VALUES (1, 'elsewhere', '#aaaaaa')" >/dev/null; id=$(sql "SELECT max(id) FROM label"); curl -s -o /dev/null -b drew -d "action=attach&id=$id&issue_ids=1" $L/issues/labels; sql "SELECT count(*) FROM issue_label WHERE label_id = $id")"
is "nor a milestone of another" 404 "$(sql "INSERT INTO milestone (repo_id, name) VALUES (1, 'elsewhere')" >/dev/null; code -b drew -d "id=$(sql "SELECT max(id) FROM milestone")&issue_ids=1" $L/issues/milestone)"
is "someone blocked can't write" 400 "$(sql "INSERT INTO forgejo_blocked_user (user_id, block_id, created_unix) VALUES (1, 2, 1)" >/dev/null; code -b robin -d 'content=x' $L/issues/1/comments)"
is "nor open an issue" 400 "$(code -b robin -d 'title=x' $L/issues/new)"; is "nor react" 403 "$(code -b robin -d 'content=heart' $L/issues/1/reactions/react)"; is "nor remark on a line" 40 "$(code -b robin -d "$R&single_review=true" $L/pulls/31/files/reviews/comments | cut -c1-2)"; is "nor review" 40 "$(code -b robin -d "type=comment&content=x&commit_id=0deedbc5a3097fc423d465e91247cb8e03fab988" $L/pulls/31/files/reviews/submit | cut -c1-2)"; sql "DELETE FROM forgejo_blocked_user" >/dev/null
is "a preview is cleaned" 0 "$(curl -s -b drew --data-urlencode 'text=<script>x</script><img src=x onerror=y> [a](javascript:z)' -d mode=comment $L/markup | grep -c '<script\|onerror\|href="javascript:')"
is "a title is escaped" 0 "$(curl -s -o /dev/null -b drew --data-urlencode 'title=<script>t</script>' $L/issues/2/title; curl -s $L/issues/2 | grep -c '<script>t')"
is "a note for the next page is cleaned" 0 "$(curl -s -b drew -b 'flash=error=%3Cscript%3Ef%3C%2Fscript%3E%3Cimg%20src%3Dx%20onerror%3Df%3E' $L/labels | grep -c '<script>f\|onerror=f')"
for b in 'x' '--b' '--b--' "$(printf -- '--b\r\nContent-Disposition: form-data; name="title"')" "$(printf -- '--b\r\n\r\nx\r\n--b--')"; do is "a broken form is no accident" 400 "$(code -b drew -H 'Content-Type: multipart/form-data; boundary=b' --data-binary "$b" $L/issues/new)"; done
is "nor one without a boundary" 400 "$(code -b drew -H 'Content-Type: multipart/form-data' --data-binary x $L/issues/new)"; is "nor broken JSON" 400 "$(code -b drew -H 'Content-Type: application/json' --data-binary '{"due_date": [' $L/issues/1/deadline)"
is "a form of 5 MB is refused" 413 "$(head -c 5000000 /dev/zero | tr '\0' a | code -b drew -H 'Content-Type: application/x-www-form-urlencoded' --data-binary @- $L/issues/new)"
sql "UPDATE repository SET is_archived = 1 WHERE id = 5" >/dev/null; for p in issues/new issues/1/comments labels/new; do is "an archived repository stays as it is: $p" 404 "$(code -b drew -d 'title=x&content=x&color=%23aaaaaa' $L/$p)"; done; sql "UPDATE repository SET is_archived = 0 WHERE id = 5" >/dev/null
[ -e "$T/refused" ] && bad=1; exit $bad
