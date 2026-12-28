#!/bin/sh
# serve.sh [modules | image | profile]: starts the built server on a copy of the reference Forgejo's data, at http://localhost:3018 (container forgerbil-dev).
# The reference's own files are never opened by it.
set -e
cd "$(dirname "$0")/.."
scratch="$HOME/.cache/forgerbil-scratch"
podman rm -f -t 2 forgerbil-dev >/dev/null 2>&1 || true
rm -rf "$scratch/copy"; mkdir -p "$scratch/copy"
podman unshare cp -a "$scratch/ref/data/." "$scratch/copy/"
podman unshare chown -R 0:0 "$scratch/copy"
[ -z "$FORGERBIL_PG" ] || tools/pg.sh copy "$scratch/copy" $([ "$1" = image ] && echo forgerbil-pg:5432 || echo 127.0.0.1:3432)
# FORGERBIL_INI: a file with more settings for this copy, and a sendmail that keeps the mails in <copy>/mails
[ -z "$FORGERBIL_INI" ] || podman unshare sh -c 'cat "$1" >> "$3/custom/conf/app.ini"; cp "$2" "$3/sendmail"; mkdir -p "$3/mails"' sh "$FORGERBIL_INI" test/mail/sendmail "$scratch/copy"
# FORGERBIL_CA: a certificate this copy trusts, and no others: for servers made up in tests
[ -z "$FORGERBIL_CA" ] || podman unshare cp "$FORGERBIL_CA" "$scratch/copy/ca.pem"
case "$1" in
  image)
    exec podman run -d --stop-timeout 60 --log-driver k8s-file --name forgerbil-dev ${FORGERBIL_PG:+--network forgerbil-net} ${FORGERBIL_LISTEN:+-e FORGERBIL_LISTEN} --userns keep-id:uid=1000,gid=1000 --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges --security-opt label=disable -e FORGERBIL_PWNED ${FORGERBIL_CA:+-e SSL_CERT_FILE=/var/lib/gitea/ca.pem} \
      -p 127.0.0.1:3018:3000 -p 127.0.0.1:3028:2222 -v "$scratch/copy:/var/lib/gitea" localhost/forgerbil:latest ;;
  modules) set -- sh -c "export PATH=/opt/gerbil/bin:\$PATH GERBIL_PATH=$PWD/.gerbil; exec gxi -e '(import :forgerbil/src/server/main)' -e '(main)'" ;;
  profile) FORGERBIL_MISSING= ; set -- sh -c "export PATH=/opt/gerbil/bin:\$PATH GERBIL_PATH=$PWD/.gerbil; exec gxprof --eager -o /var/lib/gitea/profile.out $PWD/tools/profile.ss $FORGERBIL_PROFILE" ;;
  *) set -- /app/forgerbil ;;
esac
exec podman run -d --stop-timeout 60 --log-driver k8s-file --name forgerbil-dev --network host --security-opt label=disable -v "$PWD/.gerbil/bin:/app:ro" -v "$PWD:$PWD:ro" -v "$scratch/embedded:/assets:ro" -v "$PWD/data:/assets/data:ro" \
  -v "$scratch/copy:/var/lib/gitea" -e FORGERBIL_CONFIG=/var/lib/gitea/custom/conf/app.ini -e FORGERBIL_ASSETS=/assets -e FORGERBIL_HOOKS="$PWD/tools/hooks" -e FORGERBIL_MANUAL="$PWD" -e FORGERBIL_PWNED -e FORGERBIL_MISSING="${FORGERBIL_MISSING-1}" \
  -e FORGERBIL_LISTEN="${FORGERBIL_LISTEN:-inet4:127.0.0.1:3018}" ${FORGERBIL_CA:+-e SSL_CERT_FILE=/var/lib/gitea/ca.pem} -e LANG=C.UTF-8 -e FORGERBIL_GIT_HOME=/tmp ${GERBIL_TREE:+-v "$GERBIL_TREE:/opt/gerbil:ro"} "${GERBIL_IMAGE:-localhost/forgerbil-gerbil}" "$@"
