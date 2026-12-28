#!/bin/sh
# publish.sh VERSION AMD64.tar.gz ARM64.tar.gz IMAGE…: gives the two images away as one, IMAGE:VERSION, and IMAGE:latest unless VERSION has a "-".
# IMAGE is docker.io/gerbil/forgerbil, git.cons.io/mighty-gerbils/forgerbil. The logins are podman's own (REGISTRY_AUTH_FILE says where): sign in
# before, with --password-stdin. The names for everybody are pushed last, so that none leads to half a release. What this machine calls
# localhost/forgerbil isn't touched. TLS=no is for a registry of one's own, to rehearse.
set -eu
[ $# -ge 4 ] || { sed -n '2,5s/^# //p' "$0" >&2; exit 2; }
version=${1#v}; amd64=$(readlink -f "$2"); arm64=$(readlink -f "$3"); shift 3
case $version in *[!0-9A-Za-z.-]* | '') echo "not a version: $version" >&2; exit 2 ;; esac
tls=--tls-verify=true; [ "${TLS:-}" != no ] || tls=--tls-verify=false
work=$(mktemp -d "${TMPDIR:-/var/tmp}/publish-XXXXXX"); trap 'podman unshare rm -rf "$work"' EXIT; trap 'exit 130' INT TERM HUP
pod() { podman --root "$work/store" --runroot "$work/run" "$@"; }
for a in amd64 arm64; do
  eval "file=\$$a"; pod load -q -i "$file" > "$work/said"; id=$(sed -n '$s/^Loaded image: *//p' "$work/said"); id=$(pod image inspect "$id" --format '{{.Id}}')
  is=$(pod image inspect "$id" --format '{{.Architecture}}'); [ "$is" = "$a" ] || { echo "$file is for $is, not $a" >&2; exit 1; }
  pod tag "$id" "localhost/ours:$a"; for n in $(pod image inspect "$id" --format '{{join .RepoTags " "}}'); do [ "$n" = "localhost/ours:$a" ] || pod untag "$id" "$n"; done
done
for image; do for a in amd64 arm64; do echo "$image:$version-$a"; pod push -q $tls "localhost/ours:$a" "docker://$image:$version-$a"; done; done
tags=$version; case $version in *-*) ;; *) tags="$version latest" ;; esac
n=0
for image; do
  for t in $tags; do
    n=$((n + 1)); pod manifest create "localhost/list:$n" > /dev/null
    for a in amd64 arm64; do pod manifest add $tls "localhost/list:$n" "docker://$image:$version-$a" > /dev/null; done
    pod manifest push -q --all $tls "localhost/list:$n" "docker://$image:$t"; echo "$image:$t"
  done
done
# as somebody without a login finds it
echo '{}' > "$work/nobody.json"
for image; do for t in $tags; do
  l=$(REGISTRY_AUTH_FILE="$work/nobody.json" pod manifest inspect $tls "$image:$t" | grep -o '"architecture": *"[a-z0-9]*"' | sort | tr -d '\n ')
  [ "$l" = '"architecture":"amd64""architecture":"arm64"' ] || { echo "$image:$t can't be had without a login, or lacks one of the two: $l" >&2; exit 1; }
done; done
echo "all there, for everybody"
