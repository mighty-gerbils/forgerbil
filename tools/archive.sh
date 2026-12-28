#!/bin/sh
# archive.sh PROGRAMS PAGES NAME OUT: OUT/NAME.tar.gz, Forgerbil to unpack anywhere: bin/forgerbil, and beside it what it needs (src/server/places.ss finds it there).
# PROGRAMS has forgerbil and gxexec; PAGES is what the Containerfile's first stage takes out of Forgejo's image. The same files make the same archive.
set -e
cd "$(dirname "$0")/.."; d=$(mktemp -d)/$3; mkdir -p "$d/bin" "$d/libexec/forgerbil" "$d/share/forgerbil" "$4"
cp "$1/forgerbil" "$d/bin/"; ln -s forgerbil "$d/bin/forgejo"; ln -s forgerbil "$d/bin/gitea"
cp "$1/gxexec" tools/forgerbil-ssh "$d/libexec/forgerbil/"; cp -R tools/hooks "$d/libexec/forgerbil/"
cp -R "$2/." "$d/share/forgerbil/"; cp -R templates data "$d/share/forgerbil/"; mkdir -p "$d/share/forgerbil/public/assets"; cp -R assets/img "$d/share/forgerbil/public/assets/"
cp README.md LICENSE "$d/"; cp -R LICENSES docs "$d/"
mkdir "$d/share/forgerbil/manual"; cp -R README.md AGENTS.md docs "$d/share/forgerbil/manual/" # shown at /-/help
chmod -R u+rwX,go+rX,go-w "$d"
chmod 755 "$d/bin/forgerbil" "$d"/libexec/forgerbil/gxexec "$d"/libexec/forgerbil/forgerbil-ssh # a download may have lost it
time=$(git log -1 --format=%ct 2>/dev/null || date +%s)
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$time" -C "$(dirname "$d")" -cf - "$3" | gzip -9n > "$4/$3.tar.gz"
rm -r "$(dirname "$d")"; ls -l "$4/$3.tar.gz"
