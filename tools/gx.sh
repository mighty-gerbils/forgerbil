#!/bin/sh
# gx.sh '<command>': runs in Gerbil's build container, in this directory, one at a time.
set -e
GERBIL_TREE="${GERBIL_TREE-$HOME/.cache/forgerbil-scratch/staging-diff/out/gerbil}"
[ -d "$GERBIL_TREE" ] || { GERBIL_TREE=; GERBIL_IMAGE="${GERBIL_IMAGE:-localhost/forgerbil-gerbil}"; }  # no tree of one's own: Containerfile.gerbil's
cd "$(dirname "$0")/.."; mkdir -p "$HOME/.cache/forgerbil-scratch"
while podman container exists forgerbil-build; do sleep 1; done
exec podman run --rm --name forgerbil-build --network host --security-opt label=disable -v "$PWD:$PWD" -w "$PWD" \
  -v "$HOME/.cache/forgerbil-scratch:/scratch" -e GERBIL_PATH="$PWD/.gerbil" -e LANG=C.UTF-8 \
  ${GERBIL_TREE:+-v "$GERBIL_TREE:/opt/gerbil:ro"} "${GERBIL_IMAGE:-localhost/gerbil-test:v0.19-js}" sh -c "export PATH=/opt/gerbil/bin:\$PATH; $1"
