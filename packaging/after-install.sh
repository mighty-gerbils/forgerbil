#!/bin/sh
# the user it runs as, and its folder. Nothing is started: whoever comes first to a new server decides what it is
set -e
if ! getent group forgerbil >/dev/null 2>&1; then if command -v groupadd >/dev/null; then groupadd --system forgerbil; else addgroup -S forgerbil; fi; fi
if ! getent passwd forgerbil >/dev/null 2>&1; then
  # a shell: sshd starts this server's own helper with it, and lets nobody in otherwise
  if command -v useradd >/dev/null; then useradd --system --gid forgerbil --home-dir /var/lib/forgerbil --no-create-home --shell /bin/sh --comment Forgerbil forgerbil
  else adduser -S -D -H -G forgerbil -h /var/lib/forgerbil -s /bin/sh -g Forgerbil forgerbil; fi
fi
[ -d /var/lib/forgerbil ] || { mkdir -p /var/lib/forgerbil; chown forgerbil:forgerbil /var/lib/forgerbil; chmod 750 /var/lib/forgerbil; }
[ ! -d /run/systemd/system ] || systemctl daemon-reload || true
if command -v systemctl >/dev/null; then start="systemctl enable --now forgerbil"; else start="rc-service forgerbil start"; fi
echo "Forgerbil: start it with '$start', then open http://localhost:3000 and set it up. Do that before others can reach it."
