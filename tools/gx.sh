#!/bin/sh
# gx.sh '<command>': runs in Gerbil's build container, in this directory, one at a time.
set -e
cd "$(dirname "$0")/.."; mkdir -p "$HOME/.cache/forgerbil-scratch"
podman container inspect -f "{{.State.Status}}" "${GXNAME:-forgerbil-build}" 2>/dev/null | grep -qx "exited\|stopped" && podman rm "${GXNAME:-forgerbil-build}" >/dev/null 2>&1 || true   # one that was cut off
while podman container exists "${GXNAME:-forgerbil-build}"; do sleep 1; done
exec podman run --rm --name "${GXNAME:-forgerbil-build}" --network host --security-opt label=disable -v "$PWD:$PWD" -w "$PWD" \
  -v "$HOME/.cache/forgerbil-scratch:/scratch" -e GERBIL_PATH="$PWD/.gerbil" -e LANG=C.UTF-8 \
  ${GERBIL_TREE:+-v "$GERBIL_TREE:/opt/gerbil:ro"} "${GERBIL_IMAGE:-localhost/forgerbil-gerbil}" sh -c "export PATH=/opt/gerbil/bin:\$PATH; $1"
