#!/bin/sh
# ref-copy.sh: a second real Forgejo, on a copy of the reference's data, at http://localhost:3019 (container forgerbil-ref-copy): tests that write use it.
set -e
scratch="$HOME/.cache/forgerbil-scratch"
podman rm -f -t 2 forgerbil-ref-copy >/dev/null 2>&1 || true
podman unshare rm -rf "$scratch/ref-copy"; mkdir -p "$scratch/ref-copy"
podman unshare cp -a "$scratch/ref/data/." "$scratch/ref-copy/"
[ -z "$FORGERBIL_PG" ] || "$(dirname "$0")/pg.sh" copy "$scratch/ref-copy" forgerbil-pg:5432
# FORGERBIL_INI: a file with more settings for this copy, and a sendmail that keeps the mails in <copy>/mails
[ -z "$FORGERBIL_INI" ] || podman unshare sh -c 'cat "$1" >> "$3/custom/conf/app.ini"; cp "$2" "$3/sendmail"; mkdir -p "$3/mails"' sh "$FORGERBIL_INI" "$(dirname "$0")/../test/mail/sendmail" "$scratch/ref-copy"
exec podman run -d --log-driver k8s-file --name forgerbil-ref-copy ${FORGERBIL_PG:+--network forgerbil-net} --userns=keep-id:uid=1000,gid=1000 -p 127.0.0.1:3019:3000 -p 127.0.0.1:3029:2222 --security-opt label=disable -v "$scratch/ref-copy:/var/lib/gitea" codeberg.org/forgejo/forgejo:17.0.4-rootless
