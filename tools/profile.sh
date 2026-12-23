#!/bin/sh
# profile.sh <path> [seconds]: where the time goes while a page is asked for over and over (gxprof, on the compiled modules). Run dev.sh first.
set -e
cd "$(dirname "$0")/.."
path="$1"; seconds="${2:-8}"; scratch="$HOME/.cache/forgerbil-scratch"
FORGERBIL_PROFILE=$((seconds + 3)) tools/serve.sh profile > /dev/null
for i in $(seq 40); do curl -s -o /dev/null http://localhost:3018/api/healthz && break; sleep 0.2; done
python3 -I - "$path" "$seconds" <<'P'
import http.client, sys, time
c = http.client.HTTPConnection("127.0.0.1", 3018); end = time.time() + float(sys.argv[2]); n = 0; began = time.time()
while time.time() < end: c.request("GET", sys.argv[1], headers={"Accept": "text/html"}); r = c.getresponse(); r.read(); n += 1
print(f"{sys.argv[1]}: {r.status}, {n} pages, {1000*(time.time()-began)/n:.2f} ms each")
P
podman wait forgerbil-dev > /dev/null
podman logs forgerbil-dev 2>&1 | grep -v ' 200 ' | tail -5
tools/run.sh "gxprof -k -o /scratch/copy/profile.out" | head -${LINES_SHOWN:-70}
