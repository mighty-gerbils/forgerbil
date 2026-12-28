#!/bin/sh
# inside.sh PACKAGE: run by try.sh as root in a new system whose services run: install, start, use, stop, remove
bad=0; ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAILED $1: $3, not $2"; bad=1; fi; }
P=$1; . /etc/os-release
case $ID in
debian|ubuntu) export DEBIAN_FRONTEND=noninteractive; apt-get -qq update; apt-get -qq install -y "$P" >/tmp/log 2>&1; r=$?; gone="apt-get -qq remove -y forgerbil";;
fedora) dnf -q install -y "$P" >/tmp/log 2>&1; r=$?; gone="dnf -q remove -y forgerbil";;
arch) pacman -Sy --noconfirm >/tmp/log 2>&1; pacman -U --noconfirm "$P" >>/tmp/log 2>&1; r=$?; gone="pacman -R --noconfirm forgerbil";;
alpine) apk add --allow-untrusted "$P" >/tmp/log 2>&1; r=$?; gone="apk del forgerbil";;
esac
ok "installs" 0 $r; [ $r = 0 ] || { tail -20 /tmp/log; exit 1; }
if [ -d /run/systemd/system ]; then start="systemctl enable --now forgerbil" stop="systemctl stop forgerbil" on="systemctl start forgerbil"; else start="rc-service forgerbil start" stop="rc-service forgerbil stop" on=$start; fi
answers() { for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do curl -m 2 -s -o /dev/null localhost:3000/ && break; sleep 1; done; curl -s -o /dev/null -w "%{http_code}" "localhost:3000$1"; }
as() { (cd /var/lib/forgerbil && su -s /bin/sh forgerbil -c "$1"); }
command -v curl >/dev/null || apk add -q curl
ok "nothing runs before it is started" 000 "$(curl -s -o /dev/null -w '%{http_code}' localhost:3000/)"
$start >/tmp/start 2>&1; ok "starts" 0 $?
ok "the page to install" 200 "$(answers /)"
# as an administrator would by the environment, with git over SSH
printf 'FORGEJO__server__START_SSH_SERVER=true\nFORGEJO__server__SSH_LISTEN_PORT=2222\nFORGEJO__server__SSH_PORT=2222\nFORGEJO__server__SSH_DOMAIN=localhost\n' >> /etc/forgerbil/environment
ini=/var/lib/forgerbil/custom/conf/app.ini; grep -q '^INSTALL_LOCK' $ini && sed -i 's/^INSTALL_LOCK.*/INSTALL_LOCK = true/' $ini || printf '\n[security]\nINSTALL_LOCK = true\n' >> $ini
$stop >/dev/null 2>&1; ok "stops" 000 "$(curl -s -o /dev/null -w '%{http_code}' localhost:3000/)"
$on >/dev/null 2>&1; ok "healthy" 200 "$(answers /api/healthz)"
as 'forgerbil admin user create --admin --username ada --password ada-Pass-12 --email ada@example.org --must-change-password=false' >/tmp/ada 2>&1; ok "an account by the shell" 0 $?
api() { curl -s -o /tmp/answer -w '%{http_code}' -u ada:ada-Pass-12 -H 'Content-Type: application/json' -d "$2" "localhost:3000/api/v1/$1"; }
ok "a repository" 201 "$(api user/repos '{"name":"one","auto_init":true,"default_branch":"main"}')"
rm -rf /root/.ssh /tmp/one; mkdir -m 700 /root/.ssh; ssh-keygen -q -t ed25519 -N '' -f /root/.ssh/id_ed25519; ok "a key" 201 "$(api user/keys "{\"title\":\"k\",\"key\":\"$(cat /root/.ssh/id_ed25519.pub)\"}")"
export GIT_SSH_COMMAND="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
a=0; while [ $a -lt 10 ] && ! ssh-keyscan -p 2222 localhost 2>/dev/null | grep -q ssh-; do a=$((a+1)); sleep 1; done; [ $a -lt 10 ] || echo "FAILED no SSH after 10 seconds"  # it starts a moment after HTTP
git clone -q ssh://forgerbil@localhost:2222/ada/one.git /tmp/one >/tmp/git 2>&1; r=$?; ok "clones over SSH" 0 $r; [ $r = 0 ] || cat /tmp/git
(cd /tmp/one && echo hi > a && git add a && git -c user.name=ada -c user.email=ada@example.org commit -qm "By SSH" && git push -q) >/tmp/git 2>&1; r=$?; ok "pushes over SSH" 0 $r; [ $r = 0 ] || cat /tmp/git
(cd /tmp/one && echo ho > b && git add b && git -c user.name=ada -c user.email=ada@example.org commit -qm "By HTTP" && git push -q http://ada:ada-Pass-12@localhost:3000/ada/one.git HEAD:main) >/tmp/git 2>&1; r=$?; ok "pushes over HTTP" 0 $r; [ $r = 0 ] || cat /tmp/git
for p in / /ada/one /ada/one/commits/branch/main /-/help /assets/img/logo.svg /ada/one/archive/main.tar.gz; do ok "$p" 200 "$(answers $p)"; done
ok "the commits are there" "By HTTP By SSH Initial commit" "$(as 'git -C /var/lib/forgerbil/data/forgejo-repositories/ada/one.git log --format=%s main 2>/dev/null || git -C "$(find /var/lib/forgerbil -type d -name one.git | head -1)" log --format=%s main' | tr '\n' ' ' | sed 's/ $//')"
ok "all in its own folder, for itself" "750 forgerbil" "$(stat -c '%a %U' /var/lib/forgerbil)"
ok "a backup" yes "$(as 'umask 077; forgerbil dump --type tar.zst --file - 2>/tmp/dump' | head -c 4 | od -An -tx1 | grep -q '28 b5 2f fd' && echo yes || { tail -3 /tmp/dump; echo no; })"
$gone >/tmp/log 2>&1; ok "goes away" 0 $?; sleep 1
ok "and has stopped" 000 "$(curl -s -o /dev/null -w '%{http_code}' localhost:3000/)"
ok "what was written stays" yes "$([ -n "$(find /var/lib/forgerbil -type d -name one.git)" ] && echo yes)"
if [ $bad = 1 ]; then { journalctl -u forgerbil --no-pager 2>/dev/null || cat /var/log/forgerbil.log; } | grep -v ' [23]0[0-9] ' | tail -20; fi
exit $bad
