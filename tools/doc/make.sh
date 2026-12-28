#!/bin/sh
# make.sh [OUT]: the manual as a site, in build/doc or OUT below this folder.
set -e
cd "$(dirname "$0")/../.."; out=${1:-build/doc}; mkdir -p "$out"
podman run --rm --network none --security-opt label=disable -v "$PWD:$PWD:ro" -v "$PWD/$out:$PWD/$out" -w "$PWD" -e GERBIL_PATH=/tmp/gerbil -e LANG=C.UTF-8 "${GERBIL_IMAGE:-localhost/forgerbil-gerbil}" \
  sh -c 'PATH=/opt/gerbil/bin:$PATH exec gxi tools/doc/make.ss -- "$1"' sh "$out"
