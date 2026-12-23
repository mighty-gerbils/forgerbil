#!/bin/sh
# run.sh '<command>': like gx.sh, for commands that build nothing: several may run at once.
set -e
GERBIL_TREE="${GERBIL_TREE-$HOME/.cache/forgerbil-scratch/staging-diff/out/gerbil}"
[ -d "$GERBIL_TREE" ] || { GERBIL_TREE=; GERBIL_IMAGE="${GERBIL_IMAGE:-localhost/forgerbil-gerbil}"; }  # no tree of one's own: Containerfile.gerbil's
cd "$(dirname "$0")/.."; mkdir -p "$HOME/.cache/forgerbil-scratch"
exec podman run --rm --network host --security-opt label=disable -v "$PWD:$PWD:ro" -w "$PWD" --cpus 4 \
  -v "$HOME/.cache/forgerbil-scratch:/scratch" -e GERBIL_PATH="$PWD/.gerbil" -e LANG=C.UTF-8 \
  ${GERBIL_TREE:+-v "$GERBIL_TREE:/opt/gerbil:ro"} "${GERBIL_IMAGE:-localhost/gerbil-test:v0.19-js}" sh -c "export PATH=/opt/gerbil/bin:\$PATH; $1"
