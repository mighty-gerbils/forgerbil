#!/bin/sh
# image.sh: builds the program, then the image localhost/forgerbil:latest.
set -e
cd "$(dirname "$0")/.."
tools/gx.sh 'grep -q ___W_CFUN /opt/gerbil/current/include/gambit.h || { echo "this Gerbil is too old: a text from SQLite can crash the server (AGENTS.md)" >&2; exit 1; }'
tools/gx.sh 'gxi build.ss compile && cp -L /opt/gerbil/bin/gxexec .gerbil/bin/gxexec'
podman build -q --format docker -t localhost/forgerbil:latest .
