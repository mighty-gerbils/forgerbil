#!/bin/sh
# image.sh IMAGE: starts it as the README says (DOCKER=docker for the other one) and uses it: page, account, repository, git over HTTP and SSH, stop. On ports 3000 and 2222 of this machine.
D=${DOCKER:-podman}; n=forgerbil-try-image; bad=0; ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAILED $1: $3, not $2"; bad=1; fi; }
t=$(mktemp -d); trap '$D rm -f $n >/dev/null 2>&1; $D volume rm $n >/dev/null 2>&1; rm -rf "$t"' EXIT
$D run -d --name $n --stop-timeout 60 -p 127.0.0.1:3000:3000 -p 127.0.0.1:2222:2222 -v $n:/var/lib/gitea --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges \
  -e FORGEJO__security__INSTALL_LOCK=true -e FORGEJO__server__ROOT_URL=http://localhost:3000/ "$1" >/dev/null; ok "starts" 0 $?
code() { curl -m 9 -s -o /dev/null -w '%{http_code}' "localhost:3000$1"; }
i=0; while [ $i -lt 30 ] && [ "$(code /api/healthz)" != 200 ]; do i=$((i+1)); sleep 1; done; ok "healthy" 200 "$(code /api/healthz)"
$D exec $n forgerbil admin user create --admin --username ada --password ada-Pass-12 --email ada@example.org --must-change-password=false >/dev/null; ok "an account by the shell" 0 $?
api() { curl -s -o /dev/null -w '%{http_code}' -u ada:ada-Pass-12 -H 'Content-Type: application/json' -d "$2" "localhost:3000/api/v1/$1"; }
ok "a repository" 201 "$(api user/repos '{"name":"one","auto_init":true,"default_branch":"main"}')"
ssh-keygen -q -t ed25519 -N '' -f "$t/key"; ok "a key" 201 "$(api user/keys "{\"title\":\"k\",\"key\":\"$(cat "$t/key.pub")\"}")"
i=0; while [ $i -lt 15 ] && ! ssh-keyscan -p 2222 localhost 2>/dev/null | grep -q ssh-; do i=$((i+1)); sleep 1; done
export GIT_SSH_COMMAND="ssh -F none -i $t/key -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
git clone -q ssh://git@localhost:2222/ada/one.git "$t/one"; ok "clones over SSH" 0 $?
new() { echo "$1" > "$t/one/$1" && git -C "$t/one" add "$1" && git -C "$t/one" -c user.name=ada -c user.email=ada@example.org -c commit.gpgsign=false commit -qm "$1"; }
new a && git -C "$t/one" push -q; ok "pushes over SSH" 0 $?
new b && git -C "$t/one" push -q http://ada:ada-Pass-12@localhost:3000/ada/one.git HEAD:main; ok "pushes over HTTP" 0 $?
for p in / /ada/one /ada/one/src/branch/main/b /-/help /assets/img/logo.svg; do ok "$p" 200 "$(code $p)"; done
$D stop $n >/dev/null; ok "stops by itself" 0 "$($D inspect $n --format '{{.State.ExitCode}}')"
[ $bad = 0 ] || $D logs $n 2>&1 | tail -20; exit $bad
