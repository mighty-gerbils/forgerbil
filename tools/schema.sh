#!/bin/bash
# schema.sh: data/schema-sqlite.sql and data/schema-postgres.sql, one statement a line: the tables of a new Forgejo 17.0.4 as it makes them itself,
# in both databases. After tools/pg.sh make. What is written in them at the start is made by src/server/fresh.ss.
set -e
cd "$(dirname "$0")/.."; S="$HOME/.cache/forgerbil-scratch/schema"; I=codeberg.org/forgejo/forgejo:17.0.4-rootless; podman unshare rm -rf "$S"; mkdir -p "$S"
run() { podman run --rm --network forgerbil-net -v "$S:/out:U" --security-opt label=disable -e FORGEJO__security__INSTALL_LOCK=true "$@" $I sh -c 'forgejo -c "$GITEA_APP_INI" migrate >/dev/null 2>&1; cp /var/lib/gitea/data/*.db* /out/ 2>/dev/null; true'; }
run -e FORGEJO__database__DB_TYPE=sqlite3
f=$(podman unshare sh -c "ls $S/*.db")
podman unshare python3 -I - "$f" > data/schema-sqlite.sql <<'P'
import sqlite3, sys
for (s,) in sqlite3.connect(sys.argv[1]).execute("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type = 'index', name"): print(" ".join(s.split()))
P
q() { podman exec forgerbil-pg psql -U gitea -q postgres -c "$1" >/dev/null 2>&1; }
q 'DROP DATABASE IF EXISTS "schema" WITH (FORCE)'; q 'CREATE DATABASE "schema"'
run -e FORGEJO__database__DB_TYPE=postgres -e FORGEJO__database__HOST=forgerbil-pg:5432 -e FORGEJO__database__NAME=schema -e FORGEJO__database__USER=gitea -e FORGEJO__database__PASSWD=test-Pass1
podman exec forgerbil-pg pg_dump -U gitea --schema-only --no-owner --no-privileges --no-comments schema > "$S.sql"; q 'DROP DATABASE "schema" WITH (FORCE)'
python3 -I - "$S.sql" > data/schema-postgres.sql <<'P'
import re, sys
t = "\n".join(l for l in open(sys.argv[1]).read().split("\n") if not l.startswith(("--", "\\")))
for s in t.split(";\n"):
    s = " ".join(s.split()).rstrip(";").replace("public.", "")
    if s and not s.startswith(("SET ", "SELECT pg_catalog", "CREATE SCHEMA")): print(s)
P
podman unshare rm -rf "$S" "$S.sql"; wc -l data/schema-*.sql
