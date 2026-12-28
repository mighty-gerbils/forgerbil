#!/bin/bash
# own-tables.sh: Forgejo 17.0.4 itself on a copy of the reference's data that has our own tables with rows in them (data/own-sqlite.sql): it starts, its pages
# work, a repository and a person can be deleted, and the tables stay as they were. By itself: localhost:3037, container forgerbil-own-tables.
S=~/.cache/forgerbil-scratch; D=$S/own-tables; N=forgerbil-own-tables; B=http://localhost:3037; R=$(cd "$(dirname "$0")/../.." && pwd); bad=0
end() { podman rm -f -t 2 $N >/dev/null 2>&1; podman unshare rm -rf "$D"; }
trap end EXIT; end; mkdir -p "$D"; podman unshare cp -a "$S/ref/data/." "$D/"
db() { podman unshare sqlite3 -cmd '.timeout 5000' "$D/data/forgejo.db" "$1"; }
is() { if [ "$2" = "$3" ]; then echo "ok $1"; else echo "FAILED $1: $3, not $2"; bad=1; fi; }
sed 's/$/;/' "$R/data/own-sqlite.sql" | podman unshare sqlite3 "$D/data/forgejo.db"
db "INSERT INTO forgerbil_vulnerability_repo (repo_id, created_unix) SELECT id, 1 FROM repository; INSERT INTO forgerbil_vulnerability (repo_id, number, reporter_id, state, title, severity, affected, content, created_unix, updated_unix, public_title, public_severity, public_affected, public_fixed, public_cve, public_content, public_names, published_unix, corrected_unix) SELECT r.id, 100000 + u.id, u.id, 3, 'zanzibar', 1, '', 'zanzibar', 1, 1, 'zanzibar', 1, '', '', '', 'zanzibar', 1, 1, 1 FROM repository r, user u; INSERT INTO forgerbil_vulnerability_comment (repo_id, vulnerability_id, poster_id, content, created_unix, updated_unix) SELECT repo_id, id, reporter_id, 'zanzibar', 1, 1 FROM forgerbil_vulnerability"
rows() { for t in forgerbil_vulnerability forgerbil_vulnerability_comment forgerbil_vulnerability_repo; do db "SELECT * FROM $t"; done | md5sum; }
was=$(rows)
podman run -d --log-driver k8s-file --name $N --userns=keep-id:uid=1000,gid=1000 -p 127.0.0.1:3037:3000 --security-opt label=disable -v "$D:/var/lib/gitea" codeberg.org/forgejo/forgejo:17.0.4-rootless >/dev/null
for i in $(seq 150); do curl -m 2 -sf -o /dev/null $B/api/healthz && break; sleep .3; done
is "it starts" 200 "$(curl -s -o /dev/null -w '%{http_code}' $B/api/healthz)"
for p in / /drew/sample /drew/sample/issues /drew/talk/pulls /explore/repos /drew; do is "$p" 200 "$(curl -s -m 30 -o /dev/null -w '%{http_code}' $B$p)"; done
is "it knows no such page" 404 "$(curl -s -o /dev/null -w '%{http_code}' $B/drew/sample/security)"
U=drew:reference-Pass1; api() { curl -s -m 30 -o /dev/null -w '%{http_code}' -u $U -X "$1" -H 'Content-Type: application/json' "$B/api/v1/$2" ${3:+-d "$3"}; }
is "a person is made" 201 "$(api POST admin/users '{"username":"gone","email":"gone@example.test","password":"reference-Pass1","must_change_password":false}')"
is "a repository is deleted" 204 "$(api DELETE repos/drew/sample)"; is "a person is deleted" 204 "$(api DELETE 'admin/users/gone?purge=true')"
is "an issue is made" 201 "$(api POST repos/drew/talk/issues '{"title":"after"}')"
is "our tables are as they were" "$was" "$(rows)"
is "its doctor has nothing against them" 0 "$(podman exec $N forgejo doctor check --run check-db-version,check-db-consistency 2>&1 | grep -ci 'forgerbil\|\[F\]\|panic')"
podman restart -t 5 $N >/dev/null; for i in $(seq 150); do curl -m 2 -sf -o /dev/null $B/api/healthz && break; sleep .3; done; is "it starts again" 200 "$(curl -s -o /dev/null -w '%{http_code}' $B/api/healthz)"
is "errors" "" "$(podman logs $N 2>&1 | grep -i 'forgerbil_\|\[F\]\|panic' | head -3)"
exit $bad
