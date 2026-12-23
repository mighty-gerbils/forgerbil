#!/bin/sh
# image.sh: builds the program, then the image localhost/forgerbil:latest.
set -e
cd "$(dirname "$0")/.."
tools/gx.sh 'gxi build.ss compile && cp -L /opt/gerbil/bin/gxexec .gerbil/bin/gxexec'
podman build -q --format docker -t localhost/forgerbil:latest .
