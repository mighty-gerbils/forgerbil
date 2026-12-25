#!/bin/bash
# tls.sh: PostgreSQL over TLS, with each SSL_MODE, on the image; after tools/pg.sh make. The server gets a certificate of its own, for its name, by a CA made here.
S=~/.cache/forgerbil-scratch; I=localhost/${IMAGE:-forgerbil}:latest; D=$S/tls; C=forgerbil-tls; cd "$(dirname "$0")/../.."; bad=0
podman unshare rm -rf $D; mkdir -p $D/keys; cd $D/keys
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=forgerbil-test-ca -keyout ca.key -out ca.pem 2>/dev/null
certificate() { cd $D/keys; openssl req -newkey rsa:2048 -nodes -subj "/CN=$1" -keyout server.key -out server.csr 2>/dev/null; openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 30 -extfile <(echo "subjectAltName=DNS:$1") -out server.crt 2>/dev/null
  for f in server.key server.crt; do podman exec -i -u postgres forgerbil-pg sh -c "umask 077; cat > /var/lib/postgresql/data/$f" < $f; done; sql -c "ALTER SYSTEM SET ssl = on" -c "SELECT pg_reload_conf()" >/dev/null; sleep 1; cd - >/dev/null; }
sql() { podman exec -i forgerbil-pg psql -U gitea -q -At postgres "$@"; }
cd - >/dev/null
try() { # what, SSL_MODE, trusted CA or -, expected: tls plain refused
  podman rm -f -t 1 $C >/dev/null 2>&1; podman unshare rm -rf $D/data; mkdir -p $D/data; podman unshare cp -a $S/ref/data/. $D/data/; tools/pg.sh copy $D/data forgerbil-pg:5432 >/dev/null
  podman unshare sed -i "s/^SSL_MODE.*//; s/^NAME = data/&\nSSL_MODE = $2/" $D/data/custom/conf/app.ini
  podman run -d --name $C --network forgerbil-net --userns keep-id:uid=1000,gid=1000 --read-only --tmpfs /tmp --cap-drop all --security-opt label=disable $([ $3 = - ] || echo "-v $D/keys/ca.pem:/ca.pem:ro -e SSL_CERT_FILE=/ca.pem") -p 127.0.0.1:3798:3000 -v $D/data:/var/lib/gitea $I >/dev/null
  got=refused; for i in $(seq 40); do [ "$(podman inspect -f '{{.State.Running}}' $C)" = true ] || break; curl -m 2 -sf -o /dev/null localhost:3798/api/healthz && { curl -s -o /dev/null localhost:3798/drew/talk; got=$(sql -c "SELECT CASE WHEN bool_and(ssl) THEN 'tls' WHEN bool_or(ssl) THEN 'mixed' ELSE 'plain' END FROM pg_stat_ssl JOIN pg_stat_activity USING (pid) WHERE datname = 'data'"); break; }; sleep .3; done
  [ "$got" = "$4" ] && echo "ok $1" || { bad=1; echo "FAILED $1: $got, not $4"; podman logs $C 2>&1 | tail -3 | cut -c1-300; }; }
sql -c "ALTER SYSTEM SET ssl = off" -c "SELECT pg_reload_conf()" >/dev/null; sleep 1
try "no TLS there, prefer" prefer - plain; try "no TLS there, require" require - refused
certificate forgerbil-pg
try "disable" disable - plain; try "prefer" prefer - tls; try "require, an unknown CA" require - tls; try "verify-full, an unknown CA" verify-full - refused; try "verify-ca, an unknown CA" verify-ca - refused; try "verify-full, a known CA" verify-full ca tls
certificate elsewhere; try "verify-full, another name" verify-full ca refused; try "an unknown mode" sometimes - refused
podman rm -f -t 1 $C >/dev/null 2>&1; podman unshare rm -rf $D; exit $bad
