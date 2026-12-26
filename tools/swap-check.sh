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
[ "$v" = 305/44 ] || { echo "STOP: the tables are version ${v:-unknown}, Forgerbil needs 305/44. Bring Forgejo to 14.0.2 or newer first."; bad=1; }
# since Forgejo 14 those two stay as they are; the changes are written down by name. Forgerbil makes those in data/upgrades.txt itself
here=$(dirname "$0")/../data; ours=$(sed -n 's/^-- //p' "$here/upgrades.txt")
quoted() { sed "s/.*/'&'/" | paste -sd, -; }
all=$(grep . "$here/migrations.txt" | quoted); old=$(grep . "$here/migrations.txt" | grep -vxF "$ours")
if [ "$v" = 305/44 ]; then
  [ "$(q "$db" "SELECT count(*) FROM forgejo_migration WHERE id NOT IN ($all)")" = 0 ] || { echo "STOP: the tables are of a Forgejo newer than 17.0.4."; bad=1; }
  if [ "$(q "$db" "SELECT count(*) FROM forgejo_migration WHERE id IN ($(echo "$old" | quoted))")" != "$(echo "$old" | wc -l)" ]; then echo "STOP: the tables are of a Forgejo older than 14.0.2. Bring it to a newer one first."; bad=1
  else m=$(($(grep -c . "$here/migrations.txt") - $(q "$db" "SELECT count(*) FROM forgejo_migration WHERE id IN ($all)"))); [ $m = 0 ] || echo "The tables are of an older Forgejo: Forgerbil makes $m changes at its first start. Keep a copy of the database."; fi
fi
echo "Not served yet, and used here:"
n "\"user\" WHERE type = 0 AND passwd <> '' AND passwd_hash_algo <> '' AND passwd_hash_algo NOT LIKE 'pbkdf2%' AND passwd_hash_algo NOT LIKE 'argon2%' AND passwd_hash_algo NOT LIKE 'scrypt%' AND passwd_hash_algo NOT LIKE 'bcrypt%'" "accounts whose password is kept in a way that isn't known: can't sign in until it is set anew"
n "login_source WHERE is_active AND type NOT IN (2, 3, 5, 6)" "sources of accounts that aren't there (PAM, SSPI): LDAP, SMTP, OAuth2 and OpenID Connect are"
n "login_source WHERE is_active AND type = 6 AND cfg LIKE '%\"Provider\":\"twitter\"%'" "Twitter as a service to sign in by"
n "user_open_id" "addresses to sign in by OpenID 2: not served, OpenID Connect is"
n "public_key WHERE type = 3" "SSH certificates (principals): refused; ordinary and deploy keys work"
[ $bad = 0 ] && echo "      0  nothing found"
exit $((bad > 0))
