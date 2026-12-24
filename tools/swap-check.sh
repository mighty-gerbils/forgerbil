#!/bin/sh
# swap-check.sh DATABASE: what a Forgejo's database holds that Forgerbil can't serve yet. Only reads. DATABASE is
#   path/to/forgejo.db (needs sqlite3; best on a copy), or for PostgreSQL what psql takes: "host=… dbname=… user=…" or postgres://…
#   (needs psql; the password in PGPASSWORD or ~/.pgpass, not here).
[ -n "$1" ] || { echo "usage: tools/swap-check.sh path/to/forgejo.db | 'host=HOST dbname=NAME user=USER'" >&2; exit 2; }
case "$1" in
  *=*|postgres://*|postgresql://*) q() { PGOPTIONS="-c default_transaction_read_only=on" psql -X -q -At -d "$1" -c "$2" 2>/dev/null; } ;;
  *) [ -f "$1" ] || { echo "no such file: $1" >&2; exit 2; }; q() { sqlite3 -readonly "$1" "$2" 2>/dev/null; } ;;
esac
bad=0; n() { c=$(q "$db" "SELECT count(*) FROM $1") || c="?"; [ "$c" = 0 ] || { bad=$((bad + 1)); printf '%7s  %s\n' "$c" "$2"; }; }
db=$1; [ "$(q "$db" "SELECT 1")" = 1 ] || { echo "the database can't be read: is the address right, the password in PGPASSWORD, psql or sqlite3 installed?" >&2; exit 2; }
v=$(q "$db" "SELECT (SELECT version FROM version) || '/' || (SELECT version FROM forgejo_version)")
[ "$v" = 305/44 ] || { echo "STOP: the tables are version ${v:-unknown}, Forgerbil needs 305/44. Start Forgejo 17.0.4 on it once."; bad=1; }
# since Forgejo 14 those two stay as they are; the changes are written down by name: 45 up to 17.0.4, of which 7 are 17's
m=$(q "$db" "SELECT (SELECT count(*) FROM forgejo_migration) || '/' || (SELECT count(*) FROM forgejo_migration WHERE id LIKE 'v17a%')")
[ "$v" != 305/44 ] || [ "$m" = 45/7 ] || { echo "STOP: the tables aren't Forgejo 17.0.4's (changes of the tables, all and 17's own: ${m:-unknown}, not 45/7). Start Forgejo 17.0.4 on it once."; bad=1; }
echo "Not served yet, and used here:"
n "\"user\" WHERE type = 0 AND passwd <> '' AND passwd_hash_algo NOT LIKE 'pbkdf2\$%'" "accounts whose password is kept another way than pbkdf2: can't sign in until they did so once on Forgejo"
n "login_source WHERE is_active" "other ways to sign in (LDAP, OAuth, ...)"
n "public_key WHERE type = 3" "SSH certificates (principals): refused; ordinary and deploy keys work"
n "protected_branch WHERE require_signed_commits" "protected branches that take signed commits only: signatures can't be checked, so they take nothing new"
n "commit_status" "statuses of commits (by CI): read for required checks, new ones can't be sent"
n "webhook WHERE is_active AND type = 'sourcehut_builds'" "webhooks for sourcehut builds: not sent"
n "action_run" "runs of Actions"
n "package" "packages"
n "lfs_meta_object" "LFS files"
n "mirror" "mirrors: not updated"
n "push_mirror" "repositories mirrored elsewhere: not updated"
n "project" "projects"
n "repo_unit WHERE type = 5" "repositories with a wiki turned on"
[ $bad = 0 ] && echo "      0  nothing found"
exit $((bad > 0))
