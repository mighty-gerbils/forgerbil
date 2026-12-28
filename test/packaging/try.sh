#!/bin/bash
# try.sh FOLDER [deb|rpm|arch|apk …]: every package that packaging/packages.sh made, in a new container of its system with systemd (OpenRC on Alpine) as there: installed, started,
# used by git over SSH and HTTP, removed. For the processor this runs on (Arch Linux is for x86-64 only). They run side by side, on no port of this machine.
f=$(realpath "$1") || exit 1; shift; cd "$(dirname "$0")"; m=$(uname -m); case $m in x86_64) d=amd64 all="deb rpm arch apk";; *) d=arm64 all="deb rpm apk";; esac; kinds=${*:-$all}; T=$(mktemp -d); trap 'rm -r "$T"' EXIT
one() { # kind, base, the package, what makes its services run
  local n=forgerbil-try-$1 p; p=$(cd "$f" && ls $3 2>/dev/null | head -1); [ "$p" ] || { echo "FAILED no $3"; return 1; }
  printf 'FROM %s\nRUN %s\nCMD ["/sbin/init"]\n' "$2" "$4" | podman build -q -t "localhost/$n" - >/dev/null || return 1
  podman run -d --rm --name "$n" --systemd=always --cap-add all --ulimit core=0 -v "$f:/p:ro" -v "$PWD/inside.sh:/inside.sh:ro" "localhost/$n" >/dev/null || return 1
  sleep 4; timeout 600 podman exec "$n" sh /inside.sh "/p/$p"; local r=$?; podman rm -f -t 2 "$n" >/dev/null; return $r; }
declare -A of; for k in $kinds; do
  case $k in
  deb) one deb docker.io/library/debian:stable "*_$d.deb" 'apt-get -qq update && apt-get -qq install -y systemd systemd-sysv >/dev/null 2>&1';;
  rpm) one rpm registry.fedoraproject.org/fedora:latest "*.$m.rpm" 'dnf -q install -y systemd >/dev/null 2>&1';;
  arch) one arch docker.io/library/archlinux:latest "*-$m.pkg.tar.zst" 'true';;
  apk) one apk docker.io/library/alpine:latest "*_$m.apk" "apk add -q openrc && mkdir -p /run/openrc && touch /run/openrc/softlevel && printf 'auto lo\\niface lo inet loopback\\n' > /etc/network/interfaces";;
  esac > "$T/$k" 2>&1 & of[$k]=$!; done
bad=0; for k in $kinds; do wait ${of[$k]} && s=ok || { s=FAILED; bad=1; }; echo "== $k: $s, $(grep -c '^ok' "$T/$k") right"; grep -v '^ok' "$T/$k"; done; exit $bad
