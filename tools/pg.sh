#!/bin/sh
# pg.sh make: a throwaway PostgreSQL (container forgerbil-pg, localhost:3432) with the reference's data in the database `gitea`: Forgejo makes
#   its tables there, then the rows of its own dump are loaded. Again after the reference's data has changed.
# pg.sh copy FOLDER HOST: a copy of that database, called as FOLDER, and an app.ini in FOLDER that says so. serve.sh and ref-copy.sh do it when
#   FORGERBIL_PG is set; tests then find tools/pg/sqlite3 in the PATH, which asks PostgreSQL (tools/lanes.sh pg does all of this).
set -e
S="$HOME/.cache/forgerbil-scratch"; I=codeberg.org/forgejo/forgejo:17.0.4-rootless; sql() { podman exec -i forgerbil-pg psql -U gitea -q -At -v ON_ERROR_STOP=1 "$@"; }
case "$1" in
  make)
    podman network exists forgerbil-net || podman network create forgerbil-net >/dev/null
    podman rm -f -v -t 2 forgerbil-pg >/dev/null 2>&1 || true; rm -f "$S"/pg-booleans-*; podman unshare rm -rf "$S/pg"; mkdir -p "$S/pg/empty/custom/conf" "$S/pg/ref"
    podman run -d --log-driver k8s-file --name forgerbil-pg --network forgerbil-net -p 127.0.0.1:3432:5432 -e POSTGRES_USER=gitea -e POSTGRES_PASSWORD=test-Pass1 -e POSTGRES_DB=gitea docker.io/library/postgres:${PG_VERSION:-15}-alpine -c fsync=off -c max_connections=300 >/dev/null
    podman unshare cp -a "$S/ref/data/." "$S/pg/ref/"
    podman unshare cat "$S/ref/data/custom/conf/app.ini" | sed 's/^DB_TYPE = sqlite3/DB_TYPE = postgres\nHOST = DBHOST\nNAME = DBNAME\nUSER = gitea\nPASSWD = `test-Pass1`/; /^PATH = .*forgejo.db/d' > "$S/pg/app.ini"
    sed 's/DBNAME/gitea/; s/DBHOST/forgerbil-pg:5432/' "$S/pg/app.ini" > "$S/pg/empty/custom/conf/app.ini"
    for i in $(seq 60); do podman exec forgerbil-pg pg_isready -h 127.0.0.1 -q && break; sleep .5; done
    run() { podman run --rm --network forgerbil-net --userns=keep-id:uid=1000,gid=1000 --security-opt label=disable -v "$1:/var/lib/gitea" --entrypoint sh $I -c "$2"; }
    run "$S/pg/empty" 'forgejo -c /var/lib/gitea/custom/conf/app.ini migrate >/dev/null 2>&1'
    run "$S/pg/ref" 'mkdir -p /tmp/gitea && cd /tmp && forgejo -c /var/lib/gitea/custom/conf/app.ini dump -q -d postgres -R -L --skip-custom-dir --skip-attachment-data --skip-package-data --skip-index --skip-repo-archives --type tar -f -' | tar xO forgejo-db.sql > "$S/pg/dump.sql"
    { echo "SET session_replication_role = replica;"; sql gitea -c "SELECT 'TRUNCATE ' || string_agg('\"' || tablename || '\"', ',') || ';' FROM pg_tables WHERE schemaname = 'public' AND tablename NOT IN ('forgejo_version', 'forgejo_migration', 'version')"
      grep -v '^CREATE\|^/\*\|^INSERT INTO "version"' "$S/pg/dump.sql"; } | sql -o /dev/null gitea
    podman unshare rm -rf "$S/pg/ref" "$S/pg/empty" ;;
  copy)
    name=$(basename "$2"); sql postgres -c "DROP DATABASE IF EXISTS \"$name\" WITH (FORCE)" -c "CREATE DATABASE \"$name\" TEMPLATE gitea" 2>&1 | grep -v 'does not exist, skipping' || true
    sed "s/DBNAME/$name/; s/DBHOST/$3/" "$S/pg/app.ini" | podman unshare tee "$2/custom/conf/app.ini" >/dev/null ;;
esac
