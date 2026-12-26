#!/bin/sh
# tokens.sh: access tokens for git over HTTP, against a fresh port (3018) with the tokens of test/data/make-tokens.py. Each line says ok or FAILED.
B=localhost:3018; J=~/.cache/forgerbil-scratch/tokens.json; T=$(mktemp -d ~/.cache/forgerbil-scratch/git-XXXXXX); trap 'rm -rf "$T"' EXIT
t() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$J" "$1"; }
cd "$T"; export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=Drew GIT_AUTHOR_EMAIL=drew@example.test GIT_COMMITTER_NAME=Drew GIT_COMMITTER_EMAIL=drew@example.test; bad=0
# asks NAME STATUS WHO:PASSWORD REPOSITORY SERVICE
asks() { s=$(curl -s -o /dev/null -w '%{http_code}' -u "$3" "http://$B/$4.git/info/refs?service=git-$5"); [ "$s" = "$2" ] && echo "ok      $1" || { echo "FAILED  $1: $s, not $2"; bad=1; }; }
for r in drew/sample drew/secret; do for w in upload-pack receive-pack; do
  asks "write:repository, $r $w" 200 "drew:$(t write-repo)" $r $w; asks "all, $r $w" 200 "drew:$(t all)" $r $w
  asks "a token as the name, $r $w" 200 "$(t write-repo):x-oauth-basic" $r $w; asks "and no password, $r $w" 200 "$(t write-repo):" $r $w
  asks "read:issue, $r $w" 403 "drew:$(t read-issue)" $r $w; asks "write:issue, $r $w" 403 "drew:$(t write-issue)" $r $w; asks "an unknown token, $r $w" 401 "drew:0000000000000000000000000000000000000000" $r $w; asks "a wrong password, $r $w" 401 "drew:wrong" $r $w
done; done
asks "read:repository may fetch" 200 "drew:$(t read-repo)" drew/secret upload-pack; asks "but not push" 403 "drew:$(t read-repo)" drew/secret receive-pack
asks "public only: a public one" 200 "drew:$(t public)" drew/sample upload-pack; asks "public only: a private one isn't there" 404 "drew:$(t public)" drew/secret upload-pack
asks "public only, writing: a public one" 200 "drew:$(t public-write)" drew/sample receive-pack; asks "public only, writing: a private one isn't there" 404 "drew:$(t public-write)" drew/secret receive-pack
asks "one repository: that one" 200 "drew:$(t one-write)" drew/secret receive-pack; asks "one repository: others can be read" 200 "drew:$(t one-write)" drew/sample upload-pack; asks "but not written" 404 "drew:$(t one-write)" drew/sample receive-pack
asks "another's token doesn't open drew's" 404 "drew:$(t robin-all)" drew/secret upload-pack; asks "it may begin a push, for refs/for/" 200 "drew:$(t robin-all)" drew/sample receive-pack
# says NAME STATUS HEADER REPOSITORY SERVICE: the token alone, as "token …" or "Bearer …"
says() { s=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: $3" "http://$B/$4.git/info/refs?service=git-$5"); [ "$s" = "$2" ] && echo "ok      $1" || { echo "FAILED  $1: $s, not $2"; bad=1; }; }
for k in token Token Bearer bearer; do
  says "$k: a private one" 200 "$k $(t all)" drew/secret upload-pack; says "$k: to write" 200 "$k $(t write-repo)" drew/secret receive-pack; says "$k: that only reads" 403 "$k $(t read-repo)" drew/secret receive-pack
  says "$k: read:issue" 403 "$k $(t read-issue)" drew/secret upload-pack; says "$k: public only" 404 "$k $(t public)" drew/secret upload-pack; says "$k: another's" 404 "$k $(t robin-all)" drew/secret upload-pack
  says "$k: unknown" 401 "$k 0000000000000000000000000000000000000000" drew/secret upload-pack; says "$k: a password" 401 "$k reference-Pass1" drew/secret upload-pack; says "$k: nothing" 401 "$k" drew/secret upload-pack; says "$k: two words" 401 "$k $(t all) x" drew/secret upload-pack
done
s=$(curl -s -o /dev/null -w '%{http_code}' "http://$B/drew/secret.git/info/refs?service=git-upload-pack&token=$(t all)"); [ "$s" = 401 ] && echo "ok      a token in git's address counts for nothing" || { echo "FAILED  a token in the address: $s"; bad=1; }
if git clone -q "http://drew:$(t write-repo)@$B/drew/sample.git" a && cd a && echo t > token.txt && git add . && git commit -qm "By a token" && git push -q origin main; then echo "ok      clone and push with a token"; else echo "FAILED  clone and push with a token"; bad=1; fi
[ "$(curl -s "http://$B/api/v1/repos/drew/sample/raw/token.txt")" = t ] && echo "ok      it is there" || { echo "FAILED  it isn't there"; bad=1; }
git remote set-url origin "http://drew:$(t read-repo)@$B/drew/sample.git"; git commit -q --allow-empty -m x; if git push -q origin main 2>/dev/null; then echo "FAILED  pushed with a token that only reads"; bad=1; else echo "ok      no push with a token that only reads"; fi
exit $bad
