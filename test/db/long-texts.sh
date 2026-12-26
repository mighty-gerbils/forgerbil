#!/bin/bash
# long-texts.sh [IMAGE [PORT [SECONDS]]]: a server with long texts in its database, asked for them all the time, has to live. With a Gerbil before
# bcb9d38fe it crashed within half a minute (exit 139): a text coming out of C could move the heap without the program noticing.
S=~/.cache/forgerbil-scratch; I=${1:-localhost/forgerbil:latest}; P=${2:-3988}; N=${3:-45}; C=stress-$P; D=$S/stress-$P
podman rm -f -t 1 $C >/dev/null 2>&1; podman unshare rm -rf $D; mkdir -p $D; podman unshare cp -a $S/ref/data/. $D/; podman unshare chown -R 0:0 $D
podman unshare sqlite3 $D/data/forgejo.db "UPDATE issue SET content = replace(hex(zeroblob(3000)), '00', 'long text ') WHERE repo_id IN (SELECT id FROM repository WHERE lower_name = 'talk'); UPDATE comment SET content = replace(hex(zeroblob(600)), '00', 'long text ') WHERE type = 0"
podman run -d --log-driver k8s-file --name $C --userns keep-id:uid=1000,gid=1000 --read-only --tmpfs /tmp --cap-drop all --security-opt label=disable -p 127.0.0.1:$P:3000 -v $D:/var/lib/gitea $I >/dev/null
for i in $(seq 60); do curl -m 2 -sf -o /dev/null localhost:$P/api/healthz && break; sleep .3; done
end=$(($(date +%s)+N)); n=$S/stress-$P.n; : > $n
for w in 1 2 3; do (while [ $(date +%s) -lt $end ]; do for u in "api/v1/repos/drew/talk/issues?state=all&limit=50" drew/talk/issues/1 drew/talk/issues api/v1/repos/drew/talk/issues/comments; do curl -s -m 20 -o /dev/null -w "%{http_code}\n" "localhost:$P/$u"; done >> $n; [ "$(podman inspect -f '{{.State.Running}}' $C)" = true ] || break; done) & done; wait
r="$(podman inspect -f '{{.State.Running}} {{.State.ExitCode}}' $C)"; bad=$(grep -vc '^200$' $n)
echo "$I: $(wc -l < $n) answers, $bad not 200; running and exit code: $r"
podman rm -f -t 1 $C >/dev/null; podman unshare rm -rf $D $n
[ "$bad" = 0 ] && [ "$r" = "true 0" ] && echo ok || { echo FAILED; exit 1; }
