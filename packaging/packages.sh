#!/bin/sh
# packages.sh ARCHIVE VERSION ARCH OUT: deb, rpm, apk and Arch packages of what tools/archive.sh made. ARCH is Go's name (amd64, arm64). With nFPM, in a container. Arch Linux is for amd64 only.
set -e
here=$(cd "$(dirname "$0")/.." && pwd); version=${2#v}; arch=$3; mkdir -p "$4"; out=$(cd "$4" && pwd); d=$(mktemp -d); mkdir "$d/x"
tar xzf "$1" -C "$d/x" --strip-components=1; cp "$here"/packaging/* "$d/"
package() { # nFPM's name, the system's own service, what it needs
  kind=$1 service=$2; shift 2
  { cat <<END
name: forgerbil
arch: $arch
version: "$version"
section: vcs
priority: optional
maintainer: Drew Crampsie <https://git.cons.io/mighty-gerbils/forgerbil>
description: |
  A forge for git, with Forgejo's pages, API and data
  Repositories, issues, pull requests, packages and actions, on SQLite or PostgreSQL.
  Forgejo 17's server in Gerbil Scheme.
homepage: https://git.cons.io/mighty-gerbils/forgerbil
license: GPL-3.0-or-later
scripts: { postinstall: after-install.sh, preremove: before-remove.sh }
contents:
  - { src: x/bin/forgerbil, dst: /usr/bin/forgerbil, file_info: { mode: 0755 } }
  - { src: x/libexec/forgerbil, dst: /usr/libexec/forgerbil, type: tree }
  - { src: x/share/forgerbil, dst: /usr/share/forgerbil, type: tree }
  - { src: x/docs, dst: /usr/share/doc/forgerbil, type: tree }
  - { src: x/LICENSES, dst: /usr/share/licenses/forgerbil, type: tree }
  - { src: x/LICENSE, dst: /usr/share/licenses/forgerbil/LICENSE }
  - { src: environment, dst: /etc/forgerbil/environment, type: config|noreplace, file_info: { mode: 0640 } }
  - $service
depends:
END
    for n; do echo "  - \"$n\""; done; } > "$d/$kind.yaml"
  "${DOCKER:-podman}" run --rm --security-opt label=disable -v "$d:/w" -v "$out:/out" -w /w docker.io/goreleaser/nfpm:v2.49.2 package -p "$kind" -f "$kind.yaml" -t /out/
}
systemd="{ src: forgerbil.service, dst: /usr/lib/systemd/system/forgerbil.service }"
package deb "$systemd" "git (>= 1:2.40)" openssh-server openssh-client gpg xz-utils zstd bzip2 curl tzdata ca-certificates
package rpm "$systemd" "git >= 2.40" openssh-server openssh gnupg2 xz zstd bzip2 curl tzdata ca-certificates
[ "$arch" != amd64 ] || package archlinux "$systemd" "git>=2.40" openssh gnupg xz zstd bzip2 curl tzdata ca-certificates
package apk "{ src: forgerbil.initd, dst: /etc/init.d/forgerbil, file_info: { mode: 0755 } }" "git>=2.40" openssh-server openssh-keygen openssh-client-default gpg gpg-agent xz zstd tzdata ca-certificates-bundle
rm -r "$d"; ls -l "$out"
