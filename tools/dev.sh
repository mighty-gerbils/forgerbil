#!/bin/sh
# dev.sh [compare's arguments]: build, serve a fresh copy, compare with the reference.
cd "$(dirname "$0")/.."
tools/gx.sh 'FORGERBIL_MODULES=1 gxi build.ss compile' > ~/.cache/forgerbil-scratch/build.txt 2>&1 || { grep -v '^ *$' ~/.cache/forgerbil-scratch/build.txt | cut -c1-260 | head -40; exit 1; }
tools/serve.sh modules > /dev/null
for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null http://localhost:3018/api/healthz && break; sleep 0.3; done
python3 -I test/pages/compare.py "$@"; r=$?
podman logs forgerbil-dev 2>&1 | grep -A2 '^error' | cut -c1-500 | awk '!s[$0]++' | head -20
exit $r
