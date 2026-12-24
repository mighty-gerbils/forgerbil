#!/bin/bash
# versions.sh: a database of another Forgejo is refused at the start, in words, and left as it was; Forgejo 17.0.4's isn't. On the image.
S=~/.cache/forgerbil-scratch; C=$S/versions; bad=0; podman unshare rm -rf $C; mkdir -p $C
try() { # name, sql, words expected in the log ("" = it runs)
  d=$C/$1; mkdir -p $d; podman unshare cp -a $S/ref/data/custom $d/; mkdir -p $d/data; podman unshare cp $S/ref/data/data/forgejo.db $d/data/
  podman unshare sqlite3 $d/data/forgejo.db "PRAGMA wal_checkpoint(TRUNCATE); $2" >/dev/null; a=$(podman unshare sqlite3 -readonly $d/data/forgejo.db .dump | md5sum)
  podman run -d --name fv-$1 --userns=keep-id:uid=1000,gid=1000 --security-opt label=disable -v $d:/var/lib/gitea -e FORGERBIL_CONFIG=/var/lib/gitea/custom/conf/app.ini localhost/forgerbil:latest >/dev/null; sleep 5
  l=$(podman logs fv-$1 2>&1); r=$(podman inspect -f '{{.State.Running}}' fv-$1); podman rm -f -t 1 fv-$1 >/dev/null 2>&1; b=$(podman unshare sqlite3 -readonly $d/data/forgejo.db .dump | md5sum)
  if [ -z "$3" ]; then [ "$r" = true ]; else [ "$r" = false ] && grep -q "$3" <<< "$l" && [ "$a" = "$b" ]; fi && echo "ok      $1" || { echo "FAILED  $1: running $r, $(head -c 400 <<< "$l")"; bad=1; }; }
try right "" "" & p="$p $!"
try fourteen "DELETE FROM forgejo_migration WHERE id NOT LIKE 'v14a%'" "it lacks 32 changes" & p="$p $!"
try sixteen "DELETE FROM forgejo_migration WHERE id LIKE 'v17a%'" "it lacks 7 changes" & p="$p $!"
try newer "INSERT INTO forgejo_migration (id, created_unix) VALUES ('v18a_something', 1)" "newer Forgejo" & p="$p $!"
try older "UPDATE forgejo_version SET version = 43" "are 305 and 43" & p="$p $!"
wait; podman unshare rm -rf $C
