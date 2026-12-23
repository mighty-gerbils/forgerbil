#!/bin/sh
# swap-check.sh forgejo.db: what a Forgejo's database holds that Forgerbil can't serve yet. Only reads; needs sqlite3. Best on a copy.
[ -f "$1" ] || { echo "usage: tools/swap-check.sh path/to/forgejo.db" >&2; exit 2; }
q() { sqlite3 -readonly "$1" "$2" 2>/dev/null; }
bad=0; n() { c=$(q "$db" "SELECT count(*) FROM $1") || c="?"; [ "$c" = 0 ] || { bad=$((bad + 1)); printf '%7s  %s\n' "$c" "$2"; }; }
db=$1; v=$(q "$db" "SELECT (SELECT version FROM version) || '/' || (SELECT version FROM forgejo_version)")
[ "$v" = 305/44 ] || { echo "STOP: the tables are version ${v:-unknown}, Forgerbil needs 305/44. Start Forgejo 17.0.4 on it once."; bad=1; }
echo "Not served yet, and used here:"
n "two_factor" "accounts with a second factor: can't sign in"
n "webauthn_credential" "security keys"
n "user WHERE type = 0 AND passwd <> '' AND passwd_hash_algo NOT LIKE 'pbkdf2\$%'" "accounts whose password is kept another way than pbkdf2: can't sign in until they did so once on Forgejo"
n "login_source WHERE is_active = 1" "other ways to sign in (LDAP, OAuth, ...)"
n "public_key WHERE type = 3" "SSH certificates (principals): refused; ordinary and deploy keys work"
n "protected_branch" "protected branches: no pushes to those repositories, no merges"
n "protected_tag" "protected tags"
n "webhook WHERE is_active = 1" "webhooks: not sent"
n "action_run" "runs of Actions"
n "package" "packages"
n "lfs_meta_object" "LFS files"
n "mirror" "mirrors: not updated"
n "push_mirror" "repositories mirrored elsewhere: not updated"
n "project" "projects"
n "repo_unit WHERE type = 5" "repositories with a wiki turned on"
[ $bad = 0 ] && echo "      0  nothing found"
exit $((bad > 0))
