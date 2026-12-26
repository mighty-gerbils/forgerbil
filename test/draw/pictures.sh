#!/bin/sh
# pictures.sh <folder>: PNGs of every kind for check.ss, by ImageMagick, each with its points beside it (.rgba)
set -e; mkdir -p "$1"; cd "$1"
magick -size 37x23 plasma:red-blue \( -size 37x23 gradient: \) -alpha off -compose CopyOpacity -composite base.png
for k in "rgba8 PNG32 8" "rgba16 PNG64 16" "rgb8 PNG24 8" "rgb16 PNG48 16"; do set -- $k; for w in None PNG; do magick base.png -depth $3 -interlace $w $2:$1-$w.png; done; done
for d in 1 2 4 8 16; do for w in None PNG; do magick base.png -alpha off -colorspace Gray -depth $d -interlace $w -define png:color-type=0 -define png:bit-depth=$d gray$d-$w.png; done; done
for d in 1 2 4 8; do for w in None PNG; do magick base.png -alpha off -colors $((1 << d)) -interlace $w -define png:color-type=3 -define png:bit-depth=$d pal$d-$w.png; done; done
magick base.png -interlace None -define png:color-type=4 -define png:bit-depth=8 graya8.png; magick base.png -interlace PNG -define png:color-type=4 -define png:bit-depth=16 graya16.png
magick base.png -channel A -threshold 50% +channel -colors 15 -define png:color-type=3 palclear.png
for f in 0 1 2 3 4; do magick base.png -define png:compression-filter=$f PNG32:filter$f.png; done
for f in *.png; do magick $f -depth 8 RGBA:${f%.png}.rgba; done; magick base.png -resize 256x256 PNG32:for-scaling.png
