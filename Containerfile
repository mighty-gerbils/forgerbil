# Forgerbil: the Gerbil program on Alpine, with the pages of Forgejo itself, taken out of its own image.
# Data, configuration and user are where forgejo:17-rootless has them, so either image can be started on the same volume (not both at once).
# Build: tools/image.sh
FROM codeberg.org/forgejo/forgejo:17.0.4-rootless AS forgejo
RUN mkdir -p /tmp/x && cd /tmp/x && forgejo embedded extract --destination /tmp/x 'templates/**' 'public/assets/**' 'options/label/**' 'options/locale/**' 'options/locale_next/**' >/dev/null

FROM docker.io/library/alpine:3.24
RUN apk add --no-cache git tini sqlite-libs libcrypto3 zlib && mkdir -p /var/lib/gitea/git && addgroup -g 1000 git && adduser -D -u 1000 -G git -h /var/lib/gitea/git git && mkdir -p /var/lib/gitea && chown git:git /var/lib/gitea /var/lib/gitea/git
COPY --from=forgejo /tmp/x /usr/share/forgerbil
COPY data /usr/share/forgerbil/data
COPY LICENSE LICENSES /usr/share/licenses/forgerbil/
COPY .gerbil/bin/forgerbil .gerbil/bin/gxexec /usr/local/bin/
USER 1000:1000
ENV FORGERBIL_ASSETS=/usr/share/forgerbil FORGERBIL_CONFIG=/var/lib/gitea/custom/conf/app.ini FORGERBIL_LISTEN=inet4:0.0.0.0:3000 FORGERBIL_GIT_HOME=/tmp FORGERBIL_GXEXEC=/usr/local/bin/gxexec LANG=C.UTF-8
VOLUME /var/lib/gitea
EXPOSE 3000
HEALTHCHECK CMD wget -q -O /dev/null http://127.0.0.1:3000/api/healthz
ENTRYPOINT ["/sbin/tini", "--", "forgerbil"]
