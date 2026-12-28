#!/bin/bash
# ssh.sh: git over SSH against a fresh port (3018, SSH at 3028) with the keys of test/data/make-keys.py: what works, and what must not.
S=~/.cache/forgerbil-scratch; T=$(mktemp -d $S/git-XXXXXX); trap 'rm -rf "$T"' EXIT; cd "$T"; bad=0; tried=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=drew@example.test GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=drew@example.test GIT_SSH_VARIANT=ssh
OPTS="-F /dev/null -o IdentitiesOnly=yes -o IdentityAgent=none -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o LogLevel=ERROR -o BatchMode=yes -o ConnectTimeout=10"
key() { export GIT_SSH_COMMAND="ssh $OPTS -i $S/keys/$1"; }
on() { k=$1; shift; timeout 20 ssh $OPTS -i $S/keys/$k -p 3028 git@127.0.0.1 "$@" </dev/null; }
db() { podman unshare sqlite3 -cmd '.timeout 5000' $S/copy/data/forgejo.db "$1"; }
U=ssh://git@127.0.0.1:3028
ok() { tried=$((tried + 1)); echo "ok      $1"; }; no() { tried=$((tried + 1)); echo "FAILED  $1: $(head -c 300 out | tr '\n' ' ')"; bad=1; }
may() { n=$1; shift; "$@" > out 2>&1 && ok "$n" || no "$n"; }; not() { n=$1; shift; "$@" > out 2>&1 && no "not: $n" || ok "not: $n"; }
says() { grep -qF -- "$2" out && ok "$1" || no "$1"; }; lacks() { grep -qF -- "$2" out && no "$1" || ok "$1"; }

for i in $(seq 50); do ssh-keyscan -p 3028 127.0.0.1 2>/dev/null | grep -q ssh && break; sleep .3; done   # sshd starts after the pages

# what works
for k in drew drew-rsa; do key $k; may "$k: clone" git clone -q $U/drew/sample.git $k; done
cd drew; may "the short address" git ls-remote $U/drew/sample; may "another case" git ls-remote $U/Drew/SAMPLE.git; echo by-ssh > ssh.txt; git add .; git commit -qm "By SSH"; may "push" git push origin HEAD:main; lacks "no hint for the home branch" "pull request"
may "push a branch" git push origin HEAD:refs/heads/by-ssh; says "a hint for another" "Create a new pull request for 'by-ssh'"; may "delete it" git push origin :by-ssh
[ "$(curl -s localhost:3018/drew/sample/raw/branch/main/ssh.txt)" = by-ssh ] && ok "it is there" || no "it isn't there"
may "protocol 2" env GIT_TRACE_PACKET=1 git -c protocol.version=2 ls-remote $U/drew/sample.git; says "is spoken" "version 2"
may "an archive" git archive --remote=$U/drew/sample.git main README.md
dd if=/dev/urandom of=big bs=1M count=40 2>/dev/null; git add big; git commit -qm big; may "40 MB" git push origin HEAD:refs/heads/big; may "and back" git clone -q -b big $U/drew/sample.git ../big; may "the same" cmp big ../big/big; cd ..
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do git ls-remote $U/drew/sample.git > many$i 2>&1 & done; wait; [ "$(cat many* | grep -c HEAD)" = 12 ] && ok "twelve at once" || no "twelve at once"
key reader; may "a deploy key that reads" git ls-remote $U/drew/secret.git; key writer; may "one that writes" git -C drew push $U/drew/secret.git HEAD:refs/heads/deployed
key robin; may "a team that writes the code" git -C drew push $U/guild/closed.git HEAD:refs/heads/robins; may "one that reads it" git ls-remote $U/cellar/safe.git

# keys that say nothing
key stranger; not "an unknown key" git ls-remote $U/drew/sample.git; says "and it isn't told more" "Permission denied (publickey)"
not "another user's name" ssh $OPTS -i $S/keys/drew -p 3028 root@127.0.0.1; not "nor the account's" ssh $OPTS -i $S/keys/drew -p 3028 drew@127.0.0.1; not "gitea, when it is git" ssh $OPTS -i $S/keys/drew -p 3028 gitea@127.0.0.1
not "a password" ssh $OPTS -o BatchMode=no -o PreferredAuthentications=password,keyboard-interactive -o PubkeyAuthentication=no -o NumberOfPasswordPrompts=0 -p 3028 git@127.0.0.1
db "UPDATE public_key SET content = (SELECT content FROM public_key WHERE id = 3) WHERE id = 2"; not "a fingerprint with another key" on drew; db "UPDATE public_key SET content = '$(cut -d' ' -f1,2 $S/keys/drew.pub)' WHERE id = 2"; may "without a comment" on drew
db "UPDATE public_key SET type = 3 WHERE id = 2"; not "a principal isn't a key" on drew; db "UPDATE public_key SET type = 1 WHERE id = 2"

# a session is for git only
for c in ls "sh -c id" "id;id" '$(id)' "git-upload-pack" "git-upload-pack ''" "git upload-pack 'drew/sample.git'" "git-shell -c id" "scp -t /tmp" "git-upload-pack '/drew/sample.git'; id" "git-upload-pack --upload-pack=id 'drew/sample.git'" \
  "git-upload-pack '../../etc'" "git-upload-pack 'drew/../drew/sample.git'" "git-upload-pack '/drew/sample.git/../secret'" "git-upload-pack '--help/x'" "git-upload-pack 'drew'" "git-upload-pack 'drew/'" "git-upload-pack '/var/lib/gitea/git/repositories/drew/sample.git'" \
  "git-upload-pack 'drew/sample.git" 'git-upload-pack "drew/sam$(id)ple"' "git-upload-pack 'drew/sam%ple'" "git-upload-pack 'drew/sample.wiki.git'" "git-upload-pack 'nobody/nothing'" "git-lfs-authenticate drew/sample.git upload" "git-receive-pack" $'ls\ngit-upload-pack x' "git-upload-pack 'drew/sample.git
id'"; do if on drew "$c" > out 2>&1 && ! grep -qa 'refs/heads' out; then no "not: $c"; elif grep -q 'uid=' out; then no "it ran: $c"; else ok "not: ${c//$'\n'/ }"; fi; done
on drew "git-upload-pack 'nobody/nothing'" > out 2>&1; says "why is told" "Forgerbil: Cannot find repository: nobody/nothing"; on drew "$(head -c 100000 /dev/zero | tr '\0' x) y" > out 2>&1; says "a very long command" "Unknown git command"
not "a file system" timeout 10 sftp $OPTS -i $S/keys/drew -P 3028 git@127.0.0.1:/; on drew -t > out 2>&1; lacks "no terminal" '$ '
on drew -o SendEnv=FORGERBIL_KEY > out 2>&1; FORGERBIL_KEY=3 ssh $OPTS -o SendEnv=FORGERBIL_KEY -i $S/keys/drew -p 3028 git@127.0.0.1 > out 2>&1 </dev/null; says "whose key it is can't be sent along" "Hi there, drew!"
FORGERBIL_KEY=3 ssh $OPTS -o SetEnv=FORGERBIL_KEY=3 -i $S/keys/drew -p 3028 git@127.0.0.1 > out 2>&1 </dev/null; says "nor set" "Hi there, drew!"
env GIT_PROTOCOL='version=2;id $(id)' ssh $OPTS -o SendEnv=GIT_PROTOCOL -i $S/keys/drew -p 3028 git@127.0.0.1 "git-upload-pack 'drew/sample.git'" </dev/null > out 2>&1; lacks "a wrong protocol does nothing" "uid="
ssh $OPTS -i $S/keys/drew -p 3028 -N -L 39999:127.0.0.1:3000 git@127.0.0.1 2>/dev/null & f=$!; sleep 1; not "a way through to other ports" curl -s -m 3 localhost:39999/api/healthz; kill $f 2>/dev/null; wait $f 2>/dev/null

# who may do what
r() { key $1; not "$1: $2 $3" git ls-remote $U/$2.git; says "as if it weren't there" "Cannot find repository"; }
w() { key $1; not "$1 pushes to $2: $3" git -C drew push $U/$2.git HEAD:refs/heads/wrong; }
r robin drew/secret "private"; r kim guild/closed "issues only"; r kim cellar/vault "hidden"; r reader drew/sample "a deploy key elsewhere"; r writer guild/closed "a deploy key elsewhere"
w robin drew/sample "only reads"; w robin cellar/safe "a team that reads"; w kim guild/open "issues only"; w reader drew/secret "a deploy key that only reads"; w writer drew/sample "elsewhere"; w stranger drew/sample "nobody"; w drew drew/nothing "isn't there"
db "UPDATE repository SET is_archived = 1 WHERE id = 1"; w drew drew/sample "archived"; says "why" "archived"; db "UPDATE repository SET is_archived = 0, is_mirror = 1 WHERE id = 1"; w drew drew/sample "a mirror"; db "UPDATE repository SET is_mirror = 0 WHERE id = 1"
db "INSERT INTO protected_branch (repo_id, branch_name) VALUES (1, 'wrong')"; w drew drew/sample "a closed branch"; says "why" "Not allowed to push to protected branch wrong"; db "DELETE FROM protected_branch"
db "INSERT INTO protected_branch (repo_id, branch_name, can_push, enable_whitelist, whitelist_deploy_keys, whitelist_user_i_ds) VALUES (2, 'wrong', TRUE, TRUE, FALSE, '[1]')"; w writer drew/secret "a branch closed to deploy keys"; says "why" "protected branch wrong"; db "UPDATE protected_branch SET whitelist_deploy_keys = TRUE"; key writer; may "and open to them" git -C drew push $U/drew/secret.git HEAD:refs/heads/wrong
not "but not by force" git -C drew push -f $U/drew/secret.git HEAD~1:refs/heads/wrong; not "nor thrown away" git -C drew push $U/drew/secret.git :refs/heads/wrong; key drew; not "nor main" git -C drew push $U/drew/sample.git :refs/heads/main; says "why" "default branch"; key writer; db "DELETE FROM protected_branch"
db "INSERT INTO protected_tag (repo_id, name_pattern, allowlist_user_i_ds) VALUES (1, 'v*', '[2]')"; key drew; not "a protected tag" git -C drew push $U/drew/sample.git HEAD:refs/tags/v9; says "why" "Tag v9 is protected"; may "another" git -C drew push $U/drew/sample.git HEAD:refs/tags/w9; db "DELETE FROM protected_tag"
# a deploy key isn't who owns the repository, though the list has them
db "INSERT INTO protected_tag (repo_id, name_pattern, allowlist_user_i_ds) VALUES (2, 'v*', '[1]')"; key writer; not "a protected tag, by a deploy key" git -C drew push $U/drew/secret.git HEAD:refs/tags/v9; says "why" "Tag v9 is protected"; may "another one" git -C drew push $U/drew/secret.git HEAD:refs/tags/w9; key drew; may "its owner can" git -C drew push $U/drew/secret.git HEAD:refs/tags/v9; db "DELETE FROM protected_tag"
db "UPDATE user SET prohibit_login = 1 WHERE id = 1"; not "an account that may not sign in" on drew; says "why" "disabled"; db "UPDATE user SET prohibit_login = 0, is_active = 0 WHERE id = 1"; not "nor one that isn't active" on drew; db "UPDATE user SET is_active = 1 WHERE id = 1"
db "DELETE FROM public_key WHERE id = 2"; not "a key taken away" on drew
[ -z "$(podman unshare sh -c "git -c safe.directory='*' -C $S/copy/git/repositories/drew/sample.git branch --list wrong")" ] && ok "no branch was made" || no "a branch was made"

# the door between the script and the server
for p in key serve done; do for s in "" x "$(head -c 32 /dev/zero | tr '\0' 0 | sed 's/0/00/g')"; do [ "$(curl -s -o /dev/null -w '%{http_code}' --data-binary "$s
2" localhost:3018/api/internal/ssh/$p)" = 404 ] && ok "$p without the secret" || no "$p without the secret"; done; done
[ "$(podman exec forgerbil-dev stat -c %a /tmp/forgerbil-ssh)" = 700 ] && [ "$(podman exec forgerbil-dev stat -c %a /tmp/forgerbil-ssh/secret)" = 600 ] && ok "the secret is for the server only" || no "others can read the secret"
[ -z "$(podman exec forgerbil-dev ls /tmp/forgerbil-ssh | grep ask-)" ] && ok "no questions are left behind" || no "questions are left behind"
podman logs forgerbil-dev 2>&1 | grep -A3 '^error' > out; [ -s out ] && no "errors in the log" || ok "no errors in the log"
echo "$tried tried, failed: $bad"; exit $bad
