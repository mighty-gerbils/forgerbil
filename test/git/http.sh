#!/bin/sh
# http.sh: git over HTTP against the port (3018, on its copy of the data). Each line says ok or FAILED.
# Not at the same time as refusals.sh, which locks accounts on that copy.
curl -sf -o /dev/null http://localhost:3018/api/healthz || { echo "FAILED  no server at localhost:3018"; exit 1; }
B=http://localhost:3018; U=http://drew:reference-Pass1@localhost:3018; T=$(mktemp -d ~/.cache/forgerbil-scratch/git-XXXXXX); trap 'rm -rf "$T"' EXIT; cd "$T"
export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=Drew GIT_AUTHOR_EMAIL=drew@example.test GIT_COMMITTER_NAME=Drew GIT_COMMITTER_EMAIL=drew@example.test
bad=0
ok() { n=$1; shift; if "$@" >out 2>&1; then echo "ok      $n"; else echo "FAILED  $n"; sed 's/^/        /' out | head -8; bad=1; fi; }
no() { n=$1; w=$2; shift 2; if "$@" >out 2>&1; then echo "FAILED  $n (it was let through)"; bad=1; elif grep -q "$w" out; then echo "ok      $n"; else echo "FAILED  $n"; sed 's/^/        /' out | head -8; bad=1; fi; }
same() { [ "$2" = "$3" ] && echo "ok      $1" || { echo "FAILED  $1: '$2' and '$3'"; bad=1; }; }
db() { sqlite3 -readonly ~/.cache/forgerbil-scratch/copy/data/forgejo.db "$1"; }

ok "clone a public repository as a visitor" git clone -q $B/drew/sample.git a
ok "clone without .git, protocol 0" git -c protocol.version=0 clone -q $B/drew/sample b
same "both have the same commit" "$(git -C a rev-parse HEAD)" "$(git -C b rev-parse HEAD)"
ok "a shallow clone" git clone -q --depth 1 $B/drew/sample.git shallow
no "a private one asks for a name" "could not read Username" git clone $B/drew/secret.git x
no "a repository that isn't there asks too" "could not read Username" git clone $B/drew/nothing.git x
no "a wrong password is refused" "Authentication failed" git clone http://drew:wrong@localhost:3018/drew/secret.git x
ok "clone a private one, signed in" git clone -q $U/drew/secret.git secret
cd a; echo "hello" > hello.txt; git add .; git commit -qm "Add hello"
no "a visitor can't push" "could not read Username" git push origin main
git remote set-url origin $U/drew/sample.git
ok "push a commit" git push -q origin main
ok "push a new branch" git push -q origin main:refs/heads/topic/one
same "who pushes is told where to open a pull request" "$(grep -c "remote: Create a new pull request for 'topic/one':" out) $(grep -c 'remote:   http.*/drew/sample/compare/main\.\.\.topic/one' out)" "1 1"
ok "a push of many branches" sh -c 'for i in $(seq 1200); do echo "create refs/heads/many/$i HEAD"; done | git update-ref --stdin && git push -q origin "refs/heads/many/*"'
same "names each, in more than one packet" "$(grep -c 'remote: Create a new' out) $(grep -c 'remote:   http.*/compare/main\.\.\.many/[0-9]* *$' out)" "1200 1200"
ok "and takes them back, told nothing" sh -c 'git push -q origin $(seq -f ":many/%g" 1200) 2>&1 | grep -c Create | grep -qx 0'
ok "a push that asks for no side band" sh -c 'GIT_TRACE_PACKET=0 git -c sendpack.sideband=false push -q origin main:refs/heads/topic/plain && git push -q origin :topic/plain'
same "the database has the branch" "$(db "select commit_id from branch where name='topic/one' and is_deleted=0")" "$(git rev-parse HEAD)"
same "and where main points" "$(db "select commit_id from branch where name='main' and repo_id=1")" "$(git rev-parse HEAD)"
ok "delete the branch" git push -q origin :topic/one
same "the database knows" "$(db "select is_deleted from branch where name='topic/one'")" 1
head -c 6000000 /dev/urandom > big.bin; for i in $(seq 300); do echo "file $i" > "f$i.txt"; done; git add .; git commit -qm "Something big"
ok "push six megabytes" git push -q origin main
ok "clone them back" git clone -q $U/drew/sample.git ../c
same "the big file is whole" "$(sha256sum < big.bin)" "$(sha256sum < ../c/big.bin)"
git commit -q --amend -m "Another history"
no "not a fast forward" "rejected" sh -c 'cd ../c && git commit -q --allow-empty -m x && git push -q && cd ../a && git push -q origin main'
ok "forced" git push -qf origin main
ok "a tag" sh -c 'git tag v2 && git push -q origin v2'
cd ../secret; echo one > one.txt; git add .; git commit -qm "First"; git branch -M main
ok "the first push to an empty repository" git push -q origin main
same "it isn't empty any more" "$(db "select is_empty from repository where lower_name='secret'")" 0
same "a visitor still sees nothing of it" "$(curl -s $B/drew/secret -o /dev/null -w '%{http_code}')" 404
cd ../c; ( for i in 1 2 3 4 5 6; do git clone -q $B/drew/sample.git ../many$i & done; wait ); same "six clones at once" "$(cat ../many*/big.bin | wc -c)" 36000000
git -C .. init -q --bare fsck 2>/dev/null; ok "the repository is sound" podman exec forgerbil-dev git -c safe.directory='*' -C /var/lib/gitea/git/repositories/drew/sample.git fsck --full
exit $bad
