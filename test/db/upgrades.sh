#!/bin/bash
# upgrades.sh: databases of Forgejo 14.0.2 and 16.0.7, on SQLite and PostgreSQL, filled by those servers themselves; one copy is upgraded by Forgejo 17.0.4, one
# by the image's start, and tables and rows are compared. What may differ: the moment of the upgrade, and the sealed header of a webhook, which is new each time.
# Fetches the two old images (300 MB). Ports 3031 to 3034. KEEP=1 leaves the folders.
H=$(cd "$(dirname "$0")" && pwd); S=~/.cache/forgerbil-scratch; O=$S/upgrades; pg=forgerbil-oldpg; net=forgerbil-old; new=codeberg.org/forgejo/forgejo:17.0.4-rootless; ini=custom/conf/app.ini
as="--network $net --userns=keep-id:uid=1000,gid=1000 --security-opt label=disable"
clean() { podman rm -f -t 1 $pg >/dev/null 2>&1; podman network rm $net >/dev/null 2>&1; podman unshare rm -rf $O; }
clean; mkdir -p $O; podman network create $net >/dev/null
podman run -d --log-driver k8s-file --name $pg --network $net -e POSTGRES_USER=gitea -e POSTGRES_PASSWORD=test-Pass1 --tmpfs /var/lib/postgresql docker.io/library/postgres:18-alpine -c fsync=off >/dev/null
for i in $(seq 100); do podman exec $pg psql -U gitea -h 127.0.0.1 -qc 'SELECT 1' postgres >/dev/null 2>&1 && break; sleep .3; done
sql() { podman exec -i $pg psql -U gitea -q "$@"; }
one() { # version, sqlite or pg, port
  local v=$1 d=$2 p=$3 n=$1-$2 db; local f=$O/$n c=forgerbil-old-$n; mkdir -p $f/custom/conf
  if [ $d = pg ]; then sql postgres -c "CREATE DATABASE \"o$v\""; db="DB_TYPE = postgres\nHOST = $pg:5432\nNAME = o$v\nUSER = gitea\nPASSWD = test-Pass1"; else db="DB_TYPE = sqlite3\nPATH = /var/lib/gitea/data/forgejo.db"; fi
  printf "WORK_PATH = /var/lib/gitea\n[server]\nHTTP_PORT = 3000\nROOT_URL = http://localhost:$p/\nDISABLE_SSH = true\nOFFLINE_MODE = true\n[database]\n$db\n[repository]\nROOT = /var/lib/gitea/git/repositories\n[security]\nINSTALL_LOCK = true\nSECRET_KEY = test-secret-key-of-an-old-one\n[migrations]\nALLOW_LOCALNETWORKS = true\n[actions]\nENABLED = true\n[oauth2]\nJWT_SECRET = $(printf 'A%.0s' $(seq 43))\n" > $f/$ini
  podman run -d --log-driver k8s-file --name $c $as -p 127.0.0.1:$p:3000 -v $f:/var/lib/gitea data.forgejo.org/forgejo/forgejo:$v-rootless >/dev/null
  for i in $(seq 200); do curl -sf -o /dev/null http://localhost:$p/api/v1/version && break; sleep .3; done
  for u in drew robin kim; do podman exec $c forgejo -c /var/lib/gitea/$ini admin user create --username $u --password reference-Pass1 --email $u@example.invalid --must-change-password=false $([ $u = drew ] && echo --admin) >/dev/null; done
  python3 $H/upgrades/fill.py $p; sleep 1; podman stop -t 10 $c >/dev/null; podman rm $c >/dev/null
  # rows only pages make, and some that older versions left behind; one by one: 16 has rules against some already
  if [ $d = pg ]; then sql "o$v" < $H/upgrades/rows.sql 2>/dev/null; else podman unshare sqlite3 $f/data/forgejo.db < $H/upgrades/rows.sql 2>/dev/null; fi
  for x in 17 ours; do podman unshare cp -a $f $f-$x; [ $d = sqlite ] || { sql postgres -c "CREATE DATABASE \"o$v-$x\" TEMPLATE \"o$v\""; podman unshare sed -i "s/^NAME = .*/NAME = o$v-$x/" $f-$x/$ini; }; done
  podman run --rm $as -v $f-17:/var/lib/gitea --entrypoint forgejo $new -c /var/lib/gitea/$ini migrate > $f-17.log 2>&1 || echo "FAILED  $n: Forgejo itself, see $f-17.log"
  podman run -d --log-driver k8s-file --name $c $as -v $f-ours:/var/lib/gitea -e FORGERBIL_CONFIG=/var/lib/gitea/$ini ${IMAGE:-localhost/forgerbil:latest} >/dev/null
  for i in $(seq 60); do podman logs $c 2>&1 | grep -q "listening on" && break; sleep .3; done; podman stop -t 5 $c >/dev/null; podman logs $c > $f-ours.log 2>&1; podman rm $c >/dev/null
  grep -q "database is Forgejo 17.0.4's now" $f-ours.log && grep -q "listening on" $f-ours.log || { echo "FAILED  $n: $(tail -c 500 $f-ours.log)"; return; }
  for x in 17 ours; do if [ $d = pg ]; then python3 $H/upgrades/dump.py pg o$v-$x; else podman unshare python3 $H/upgrades/dump.py sqlite $f-$x/data/forgejo.db; fi > $f-$x.dump; done
  python3 $H/upgrades/same.py $n $f-17.dump $f-ours.dump
  [ $d = pg ] || [ "$(ls $f-ours/data | grep -c before-17.0.4)" = 1 ] || echo "FAILED  $n: no copy of the old database"
}
for a in "14.0.2 sqlite 3031" "16.0.7 sqlite 3032" "14.0.2 pg 3033" "16.0.7 pg 3034"; do one $a & l="$l $!"; done; wait $l; [ -n "$KEEP" ] || clean
