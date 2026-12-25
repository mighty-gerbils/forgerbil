#!/bin/bash
# real-packages.sh: apk, apt, pacman and dnf themselves, against the port (localhost:3018, after tools/serve.sh image): a package of their own distribution is sent there, its key
# is trusted, the index read, the package installed. Needs the network, once, for the packages.
B=http://localhost:3018/api/packages/drew; A=drew:reference-Pass1; bad=0; D=$(mktemp -d ~/.cache/forgerbil-scratch/real-XXXX)
ok() { if [ "$2" = 0 ]; then echo "ok $1"; else bad=1; echo "FAILED $1"; tail -5 $D/said | cut -c1-300; fi; }
run() { podman run --rm --network host --security-opt label=disable -v $D:/d "$@" > $D/said 2>&1; }
run docker.io/library/alpine:3.23 sh -ec "apk fetch -q -o /d tini-static; f=\$(ls /d/tini-static*.apk); apk add -q curl; curl -sf -u $A -T \$f $B/alpine/v3/main
  curl -sfOJ --output-dir /etc/apk/keys $B/alpine/key; ls /etc/apk/keys; echo $B/alpine/v3/main > /etc/apk/repositories; apk update; apk add tini-static; apk verify /d/*.apk; tini-static --version"; ok apk $?
run ${DEB:-docker.io/library/golang:1.26-trixie} sh -ec "cd /tmp; apt-get update -q; apt-get download -q tini; mv tini_*.deb tini.deb; curl -sf -u $A -T tini.deb $B/debian/pool/trixie/main/upload
  curl -sf $B/debian/repository.key -o /etc/apt/keyrings/f.asc; rm -rf /etc/apt/sources.list.d/* /etc/apt/sources.list /var/lib/apt/lists/*; echo 'deb [signed-by=/etc/apt/keyrings/f.asc] $B/debian trixie main' > /etc/apt/sources.list
  apt-get update; apt-get install -y tini; apt-cache policy tini; tini --version"; ok apt $?
run docker.io/library/archlinux:latest sh -ec "pacman -Sydw --noconfirm --cachedir /tmp tree; f=\$(ls /tmp/tree-*.pkg.tar.zst); curl -sf -u $A -T \$f $B/arch/extra; curl -sf $B/arch/repository.key -o /tmp/key; pacman-key --init; pacman-key --add /tmp/key
  pacman-key --lsign-key \$(gpg --show-keys --with-colons /tmp/key | grep ^fpr | head -1 | cut -d: -f10); printf '[options]\nArchitecture = auto\nSigLevel = Required\nDisableSandbox\n[drew]\nServer = $B/arch/extra/\$arch\n' > /tmp/conf; sed -i 's|extra/\$|extra/\$arch|' /tmp/conf
  rm -rf \$f /var/lib/pacman/sync; cat /tmp/conf; pacman --config /tmp/conf --noconfirm -Sy tree; tree --version"; ok pacman $?
run docker.io/library/fedora:latest sh -ec "cd /tmp; dnf -q download tree || dnf -q -y install --downloadonly --destdir /tmp tree; f=\$(ls tree-*.x86_64.rpm); curl -sf -u $A -T \$f '$B/rpm/f/upload?sign=true'; rm -f /etc/yum.repos.d/* \$f; curl -sf $B/rpm/f.repo -o /etc/yum.repos.d/f.repo; cat /etc/yum.repos.d/f.repo; curl -sf $B/rpm/repository.key -o /tmp/key; rpm --import /tmp/key
  dnf -y install tree; tree --version; rpm -qi tree | grep -i signature"; ok dnf $?
podman unshare rm -rf $D; exit $bad
