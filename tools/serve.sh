#!/bin/sh
# serve.sh [modules | image | profile]: starts the built server on a copy of the reference Forgejo's data, at http://localhost:3018 (container forgerbil-dev).
# The reference's own files are never opened by it.
set -e
GERBIL_TREE="${GERBIL_TREE-$HOME/.cache/forgerbil-scratch/staging-diff/out/gerbil}"
[ -d "$GERBIL_TREE" ] || { GERBIL_TREE=; GERBIL_IMAGE="${GERBIL_IMAGE:-localhost/forgerbil-gerbil}"; }  # no tree of one's own: Containerfile.gerbil's
cd "$(dirname "$0")/.."
scratch="$HOME/.cache/forgerbil-scratch"
podman rm -f -t 2 forgerbil-dev >/dev/null 2>&1 || true
rm -rf "$scratch/copy"; mkdir -p "$scratch/copy"
podman unshare cp -a "$scratch/ref/data/." "$scratch/copy/"
podman unshare chown -R 0:0 "$scratch/copy"
case "$1" in
  image)
    exec podman run -d --name forgerbil-dev --userns keep-id:uid=1000,gid=1000 --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges --security-opt label=disable \
      -p 127.0.0.1:3018:3000 -p 127.0.0.1:3028:2222 -v "$scratch/copy:/var/lib/gitea" localhost/forgerbil:latest ;;
  modules) set -- sh -c "export PATH=/opt/gerbil/bin:\$PATH GERBIL_PATH=$PWD/.gerbil; exec gxi -e '(import :forgerbil/src/server/main)' -e '(main)'" ;;
  profile) FORGERBIL_MISSING= ; set -- sh -c "export PATH=/opt/gerbil/bin:\$PATH GERBIL_PATH=$PWD/.gerbil; exec gxprof --eager -o /var/lib/gitea/profile.out $PWD/tools/profile.ss $FORGERBIL_PROFILE" ;;
  *) set -- /app/forgerbil ;;
esac
exec podman run -d --name forgerbil-dev --network host --security-opt label=disable -v "$PWD/.gerbil/bin:/app:ro" -v "$PWD:$PWD:ro" -v "$scratch/embedded:/assets:ro" -v "$PWD/data:/assets/data:ro" \
  -v "$scratch/copy:/var/lib/gitea" -e FORGERBIL_CONFIG=/var/lib/gitea/custom/conf/app.ini -e FORGERBIL_ASSETS=/assets -e FORGERBIL_MISSING="${FORGERBIL_MISSING-1}" \
  -e LANG=C.UTF-8 -e FORGERBIL_GIT_HOME=/tmp ${GERBIL_TREE:+-v "$GERBIL_TREE:/opt/gerbil:ro"} "${GERBIL_IMAGE:-localhost/gerbil-test:v0.19-js}" "$@"
