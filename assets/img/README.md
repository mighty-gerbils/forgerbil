# Forgerbil's logo

`logo.svg`, `favicon.svg`, for the smallest sizes, `forgejo-loading.svg`, which is shown while something is being made (its name is the one Forgejo's templates ask for), and the PNGs made from the first two; `avatar_default.png` stands for who has no picture. In the image they take the place of Forgejo's files of the same names.

The gerbil is that of [Gerbil Scheme](https://cons.io), as cons.io's favicon has it. Its hat is the branch from the [Forgejo logo](https://codeberg.org/forgejo/governance/src/branch/main/branding#logo) by [Caesar Schinas](https://caesarschinas.com/), [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), changed: without its lower end, in other proportions and with an outline.

These pictures are under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) as well. Forgerbil isn't made or endorsed by the Forgejo project.

After a change:

```sh
rsvg-convert -w 512 -h 512 logo.svg -o logo.png
rsvg-convert -w 200 -h 200 logo.svg -o avatar_default.png
rsvg-convert -w 180 -h 180 favicon.svg -o favicon.png
rsvg-convert -w 148 -h 148 logo.svg | magick -size 180x180 xc:white - -gravity center -composite PNG24:apple-touch-icon.png
```
