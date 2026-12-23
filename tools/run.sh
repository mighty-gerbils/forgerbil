#!/bin/sh
# run.sh '<command>': like gx.sh, for commands that build nothing: several may run at once.
set -e
cd "$(dirname "$0")/.."; mkdir -p "$HOME/.cache/forgerbil-scratch"
exec podman run --rm --network host --security-opt label=disable -v "$PWD:$PWD:ro" -w "$PWD" --cpus 4 \
  -v "$HOME/.cache/forgerbil-scratch:/scratch" -e GERBIL_PATH="$PWD/.gerbil" -e LANG=C.UTF-8 \
  ${GERBIL_TREE:+-v "$GERBIL_TREE:/opt/gerbil:ro"} "${GERBIL_IMAGE:-localhost/forgerbil-gerbil}" sh -c "export PATH=/opt/gerbil/bin:\$PATH; $1"
