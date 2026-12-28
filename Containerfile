# Forgerbil: the Gerbil program on Alpine, with the pages of Forgejo itself, taken out of its own image.
# Data, configuration and user are where forgejo:17-rootless has them, so either image can be started on the same volume (not both at once).
# Build: tools/image.sh
FROM codeberg.org/forgejo/forgejo:17.0.4-rootless AS forgejo
RUN mkdir -p /tmp/x && cd /tmp/x && forgejo embedded extract --destination /tmp/x 'templates/**' 'public/assets/**' 'options/label/**' 'options/gitignore/**' 'options/license/**' 'options/readme/**' 'options/locale/**' 'options/locale_next/**' >/dev/null

# this program's name where the pages and words say Forgejo's
COPY tools/names.sh /tmp/names.sh
RUN sh /tmp/names.sh /tmp/x

FROM docker.io/library/alpine:3.24
RUN apk add --no-cache git tini sqlite-libs libcrypto3 zlib openssh-server openssh-keygen openssh-client-default tzdata zstd-libs zstd xz gpg gpg-agent && rm -rf /etc/ssh && mkdir -p /var/lib/gitea/git && addgroup -g 1000 git && adduser -D -u 1000 -G git -h / git && for u in gitea forgejo gogs; do echo "$u:x:1000:1000::/:/bin/sh" >> /etc/passwd; done && mkdir -p /var/lib/gitea && chown git:git /var/lib/gitea /var/lib/gitea/git
COPY --from=forgejo /tmp/x /usr/share/forgerbil
# the few templates that are ours: the footer says which program this is, the first page doesn't promise what Forgejo's does
COPY templates /usr/share/forgerbil/templates
# and the logo
COPY assets/img /usr/share/forgerbil/public/assets/img
COPY data /usr/share/forgerbil/data
COPY LICENSE LICENSES /usr/share/licenses/forgerbil/
COPY .gerbil/bin/forgerbil .gerbil/bin/gxexec tools/forgerbil-ssh /usr/local/bin/
COPY tools/hooks /usr/local/lib/forgerbil/hooks
# scripts that call Forgejo's program for accounts and runners go on working
RUN ln -s forgerbil /usr/local/bin/forgejo && ln -s forgerbil /usr/local/bin/gitea
USER 1000:1000
# HOME is Forgejo's: in its .ssh are the keys of the servers that mirrors push to
ENV HOME=/var/lib/gitea/git FORGERBIL_ASSETS=/usr/share/forgerbil FORGERBIL_CONFIG=/var/lib/gitea/custom/conf/app.ini FORGERBIL_LISTEN=inet4:0.0.0.0:3000 FORGERBIL_GIT_HOME=/tmp FORGERBIL_GXEXEC=/usr/local/bin/gxexec LANG=C.UTF-8
VOLUME /var/lib/gitea
# git over SSH is served by OpenSSH, as one of those users: BUILTIN_SSH_SERVER_USER in app.ini
EXPOSE 3000 2222
HEALTHCHECK CMD wget -q -O /dev/null http://127.0.0.1:3000/api/healthz
ENTRYPOINT ["/sbin/tini", "--", "forgerbil"]
