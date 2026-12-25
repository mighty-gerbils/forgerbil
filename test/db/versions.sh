#!/bin/bash
# versions.sh: a database of another Forgejo is refused at the start, in words, and left as it was; Forgejo 17.0.4's isn't. On the image; with FORGERBIL_PG=1 on
# PostgreSQL (tools/pg.sh make first).
S=~/.cache/forgerbil-scratch; C=$S/versions; bad=0; podman unshare rm -rf $C; mkdir -p $C
image="--userns=keep-id:uid=1000,gid=1000 --security-opt label=disable -e FORGERBIL_CONFIG=/var/lib/gitea/custom/conf/app.ini"; [ -z "$FORGERBIL_PG" ] || image="$image --network forgerbil-net"
change() { if [ -n "$FORGERBIL_PG" ]; then podman exec forgerbil-pg psql -U gitea -q -v ON_ERROR_STOP=1 "$1" -c "$2"; else podman unshare sqlite3 $C/$1/data/forgejo.db "PRAGMA wal_checkpoint(TRUNCATE); $2" >/dev/null; fi || echo "FAILED  $1: the database can't be changed"; }
content() { if [ -n "$FORGERBIL_PG" ]; then podman exec forgerbil-pg pg_dump -U gitea --inserts "$1" | grep -v '^.\(un\)\?restrict '; else podman unshare sqlite3 -readonly $C/$1/data/forgejo.db .dump; fi | md5sum; }
try() { # name, sql, words expected in the log ("" = it runs), a line for [database]
  d=$C/v-$1; mkdir -p $d; podman unshare cp -a $S/ref/data/custom $d/; mkdir -p $d/data; podman unshare cp $S/ref/data/data/forgejo.db $d/data/
  [ -z "$FORGERBIL_PG" ] || "$(dirname "$0")/../../tools/pg.sh" copy $d forgerbil-pg:5432; [ -z "$2" ] || change v-$1 "$2"; [ -z "$4" ] || podman unshare sed -i "s/^\[database\]/&\n$4/" $d/custom/conf/app.ini; a=$(content v-$1)
  podman run -d --log-driver k8s-file --name fv-$1 $image -v $d:/var/lib/gitea localhost/forgerbil:latest >/dev/null; sleep 5
  l=$(podman logs fv-$1 2>&1); r=$(podman inspect -f '{{.State.Running}}' fv-$1); podman rm -f -t 1 fv-$1 >/dev/null 2>&1; b=$(content v-$1)
  if [ -z "$3" ]; then [ "$r" = true ]; else [ "$r" = false ] && grep -q "$3" <<< "$l" && [ "$a" = "$b" ]; fi && echo "ok      $1" || { echo "FAILED  $1: running $r, $(head -c 400 <<< "$l")"; bad=1; }; }
try right "" "" & p="$p $!"
try fourteen "DELETE FROM forgejo_migration WHERE id = (SELECT min(id) FROM forgejo_migration)" "older changes of the tables" & p="$p $!"
try unasked "DELETE FROM forgejo_migration WHERE id = 'v17a_add_package_version_total_size'" "AUTO_MIGRATION = false" "AUTO_MIGRATION = false" & p="$p $!"
try newer "INSERT INTO forgejo_migration (id, created_unix) VALUES ('v18a_something', 1)" "newer Forgejo" & p="$p $!"
try older "UPDATE forgejo_version SET version = 43" "are 305 and 43" & p="$p $!"
wait; for n in right fourteen unasked newer older; do [ -z "$FORGERBIL_PG" ] || podman exec forgerbil-pg psql -U gitea -q postgres -c "DROP DATABASE IF EXISTS \"v-$n\" WITH (FORCE)"; done; podman unshare rm -rf $C
