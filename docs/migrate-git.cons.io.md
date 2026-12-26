# Moving git.cons.io from Forgejo to Forgerbil

For Ober. Step by step, with a way back at every point.

> **HOLD (2026-12-25): don't do part C, the swap, with v0.1.0.** A review after the release found faults that let a stranger bring the server down, and some that weaken branch protection. They are being repaired; the swap waits for the next release. Parts A and B, the trial, are fine, with one exception:
>
> **In the trial never mount a real folder.** If `app.ini` names a folder that isn't below `$DATA`, don't use `-v FOLDER:FOLDER` in part B: the trial would write to the live files. Wait for the next version of this file, which copies such folders first.

**What happens:** Forgejo stops, Forgerbil starts in its place, on the same database, the same repositories and the same `app.ini`, at the same ports. The proxy isn't touched. Addresses, accounts, passwords, tokens, SSH keys and the host key stay. Everybody signs in once more.

| Part | When | The site is |
|---|---|---|
| A. Look and prepare | any day | up |
| B. Trial on a copy | any day | up |
| C. The swap | **not with v0.1.0**, then an announced hour | down for as long as a last copy of the data takes, then seconds |
| D. Going back | if needed | down for minutes |

**What was tried:** all of this on a stand-in: Forgejo 16.0.7 without a container's folders, PostgreSQL on `localhost`, a user `gitea` with a number of its own, Forgejo's own SSH server; the trial, the swap and both ways back. **What was not:** your data, your proxy, your mail server, and podman run by root (the stand-in's was rootless). Part B is there to find out. Don't skip it.

**Before anything else, save this file and the image somewhere other than git.cons.io.** It is the server that will be down.

---

## A. Look and prepare

All commands as root on the server, in `bash`.

### A1. Find out what is there

```sh
systemctl list-units --type=service | grep -i 'forgejo\|gitea'     # the service's name
systemctl cat NAME-OF-THE-SERVICE                                  # its User=, the path of app.ini (--config), Environment=
```

Then what `app.ini` says, without its secrets:

```sh
grep -nE '^\[|^(RUN_USER|WORK_PATH|HTTP_ADDR|HTTP_PORT|ROOT_URL|PROTOCOL|APP_DATA_PATH|START_SSH_SERVER|SSH_[A-Z_]*PORT|SSH_LISTEN_HOST|BUILTIN_SSH_SERVER_USER|DB_TYPE|HOST|NAME|USER|SSL_MODE|ROOT|PATH|ROOT_PATH|STORAGE_TYPE)\b' /PATH/TO/app.ini
```

### A2. Write it down once

Correct every value, then save it as `/root/forgerbil.env`. All later steps read it.

```sh
SERVICE=gitea                    # the service Forgejo runs as, without .service
INI=/etc/gitea/app.ini           # its app.ini
DATA=/var/lib/gitea              # WORK_PATH; repositories and APP_DATA_PATH are below it
RUNUSER=gitea                    # RUN_USER: also the name in gitea@git.cons.io
DB=gitea                         # [database] NAME
DBUSER=gitea                     # [database] USER
HTTP=3000                        # HTTP_PORT, where the proxy asks
BACKUP=/var/backups/forgerbil    # needs room for two copies of DATA
RUID=$(id -u "$RUNUSER"); RGID=$(id -g "$RUNUSER")
```

```sh
. /root/forgerbil.env; mkdir -p "$BACKUP"; chmod 700 "$BACKUP"
echo "$RUID:$RGID"; du -sh "$DATA"; df -h "$DATA" "$BACKUP"
```

Stop here and ask Drew if:

- `ROOT`, `APP_DATA_PATH` or any other path in `app.ini` is **not** below `$DATA`. Wait for the next version of this file: see HOLD above;
- `HOST` under `[database]` is a path (a socket) and not `localhost` or `127.0.0.1` with a port;
- `PROTOCOL` under `[server]` isn't `http`, or `START_SSH_SERVER` isn't `true`.

### A3. Podman and the image

```sh
podman --version        # 4.4 or newer, for the service file in C2
```

The image that passed all tests is a file of the [release v0.1.0](https://git.cons.io/mighty-gerbils/forgerbil/releases/tag/v0.1.0), for x86-64:

```sh
cd /root; U=https://git.cons.io/mighty-gerbils/forgerbil/releases/download/v0.1.0
curl -fLO "$U/forgerbil-v0.1.0-trial-only-linux-amd64.tar.gz"; curl -fLO "$U/sha256sums.txt"
sha256sum -c sha256sums.txt                                        # both files: OK
podman load < forgerbil-v0.1.0-trial-only-linux-amd64.tar.gz
podman image exists localhost/forgerbil:latest && echo there
```

`sha256sums.txt` names this playbook too: get it with `curl -fLO "$U/migrate-git.cons.io.md"` first. To build the image yourself instead, see [Try it](../README.md#try-it) in the README; that takes half an hour or more and several GB of memory, so not on this server.

### A4. The user for SSH

People clone from `gitea@…`. In the image that name has the number 1000, on the server another one, and without this file Forgerbil serves no git over SSH ("isn't one of this container with the number").

```sh
. /root/forgerbil.env; mkdir -p /etc/forgerbil
printf 'root:x:0:0:root:/root:/sbin/nologin\n%s:x:%s:%s::/:/bin/sh\n' "$RUNUSER" "$RUID" "$RGID" > /etc/forgerbil/passwd
chmod 644 /etc/forgerbil/passwd; cat /etc/forgerbil/passwd
```

If `app.ini` sets `BUILTIN_SSH_SERVER_USER`, that name goes there instead of `$RUNUSER`.

### A5. Two checks

They only read. The first: does `app.ini` ask for something Forgerbil can't do?

```sh
. /root/forgerbil.env
podman run --rm --user "$RUID:$RGID" --security-opt label=disable -v "$INI:$INI:ro" -e FORGERBIL_CONFIG="$INI" localhost/forgerbil:latest check
```

Good: `all that app.ini asks for is there`. "Permission denied" means that `$RUNUSER` can't read `app.ini`: look at the owner and group of the file.

The second: does the database hold something Forgerbil doesn't serve? From a clone of the forgerbil repository, with `psql` installed:

```sh
read -rs PGPASSWORD; export PGPASSWORD         # type PASSWD from [database]; it isn't shown
tools/swap-check.sh "host=127.0.0.1 dbname=$DB user=$DBUSER"; unset PGPASSWORD
```

Good: `0  nothing found`. "The tables are of an older Forgejo: Forgerbil makes 6 changes at its first start" is expected with 16.0.7. **A line with `STOP` means stop.** Anything else in the list: show it to Drew.

### A6. What else uses Forgejo's program

```sh
grep -rIl 'forgejo\|gitea' /etc/cron* /etc/systemd/system /var/spool/cron /root /usr/local/bin 2>/dev/null
```

- **Backups with `forgejo dump`:** there is no `dump` in Forgerbil. Replace them with `pg_dump` and a copy of `$DATA` (C6).
- **Scripts with `forgejo admin user …` or `forgejo actions …`** go on as `podman exec forgerbil forgejo admin user …`.
- **`forgejo doctor`, `manager`, `admin auth`** aren't there.
- **fail2ban or anything that reads Forgejo's log:** the lines look different and go to the journal.
- **Own files** in `$DATA/custom` (or `GITEA_CUSTOM`): check in part B that own templates, logos and themes look right.

### A7. Forgejo 17.0.4, for going back

At its first start Forgerbil brings the tables to 17.0.4. The Forgejo 16.0.7 of today can't use them after that, 17.0.4 can. With its program at hand, going back loses nothing.

Download the Linux binary of 17.0.4 and its checksum from <https://codeberg.org/forgejo/forgejo/releases>, check it, and keep it. Don't install it yet:

```sh
sha256sum -c forgejo-17.0.4-linux-amd64.sha256
install -m 755 forgejo-17.0.4-linux-amd64 /usr/local/bin/forgejo-17.0.4
/usr/local/bin/forgejo-17.0.4 --version
```

---

## B. Trial on a copy

Forgejo stays up. The copy gets its own database, folder and ports, listens on this machine only, and sends no mails, webhooks or mirrors.

### B1. Copy

```sh
. /root/forgerbil.env; cd /
sudo -u postgres createdb -O "$DBUSER" forgerbil_trial
sudo -u postgres pg_dump -Fc "$DB" > "$BACKUP/trial.dump"
sudo -u postgres pg_restore -d forgerbil_trial < "$BACKUP/trial.dump" && echo restored
mkdir -p "$BACKUP/trial"; cp -a "$DATA/." "$BACKUP/trial/"
```

(Files that change while they are copied may be complained about. That doesn't matter for a trial.)

### B2. Start

```sh
. /root/forgerbil.env
podman run -d --name forgerbil-trial --network host --user "$RUID:$RGID" \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges --security-opt label=disable \
  -v "$BACKUP/trial:$DATA" -v "$INI:$INI:ro" -v /etc/forgerbil/passwd:/etc/passwd:ro \
  -e FORGERBIL_CONFIG="$INI" -e FORGERBIL_LISTEN=inet4:127.0.0.1:3001 \
  -e FORGEJO__database__NAME=forgerbil_trial \
  -e FORGEJO__server__HTTP_PORT=3001 -e FORGEJO__server__ROOT_URL=http://localhost:3001/ \
  -e FORGEJO__server__SSH_PORT=2223 -e FORGEJO__server__SSH_LISTEN_PORT=2223 -e FORGEJO__server__SSH_LISTEN_HOST=127.0.0.1 \
  -e FORGEJO__mailer__ENABLED=false -e FORGEJO__email_0X2E_incoming__ENABLED=false \
  -e FORGEJO__mirror__ENABLED=false -e FORGEJO__webhook__ALLOWED_HOST_LIST=none.invalid \
  localhost/forgerbil:latest
sleep 10; podman logs forgerbil-trial | head -40
```

**Look twice at `-v "$BACKUP/trial:$DATA"` and `NAME=forgerbil_trial`:** they keep the trial away from the real data.

The log has to say:

```
forgerbil: the database is Forgejo 17.0.4's now, 6 changes in … s
forgerbil: listening on inet4:127.0.0.1:3001
forgerbil: git over SSH at port 2223 as gitea
```

Note the seconds: the swap takes as long. The real database must be as it was:

```sh
for d in "$DB" forgerbil_trial; do sudo -u postgres psql -Atc 'SELECT count(*) FROM forgejo_migration' "$d"; done     # 39 and 45 with 16.0.7
```

### B3. Try it

From your own computer: `ssh -L 3001:localhost:3001 -L 2223:localhost:2223 YOU@SERVER`, then <http://localhost:3001>.

- [ ] sign in, with the second factor if you have one. Codes work; security keys don't in the trial, they are tied to the real address
- [ ] the start page, an organisation, its teams
- [ ] a large repository: files, history, a file with colours, blame
- [ ] an issue with pictures, a pull request with its changes and reviews
- [ ] a release and one of its files; a package, if there are any; a wiki
- [ ] write a comment, open an issue, merge a pull request
- [ ] a private repository, signed out: it has to be a 404
- [ ] `/admin` as an administrator
- [ ] `git clone ssh://gitea@localhost:2223/OWNER/REPO.git`, a commit, `git push`; the same by `http://localhost:3001/OWNER/REPO.git`
- [ ] a token: `curl -H "Authorization: token …" http://localhost:3001/api/v1/user`

Then what went wrong without being seen:

```sh
podman logs forgerbil-trial 2>&1 | grep -A5 '^error\|" 500 \| 500 ' | head -50
```

Send that, and all that looked wrong, to Drew. **Go on only when he and you are content.**

### B4. Clean up

```sh
. /root/forgerbil.env
podman rm -f forgerbil-trial
sudo -u postgres dropdb forgerbil_trial
ls "$BACKUP/trial" | head        # the copy, not the real thing?
rm -rf "$BACKUP/trial" "$BACKUP/trial.dump"
```

---

## C. The swap (not with v0.1.0: see HOLD at the top)

### C1. Announce it, and copy ahead

Tell people when, and that they'll have to sign in again. Shortly before, with Forgejo still up, so that the last copy is quick:

```sh
. /root/forgerbil.env
rsync -aH --delete "$DATA/" "$BACKUP/data/"
```

### C2. The service file

Write it now, start it later. This fills in your values:

```sh
. /root/forgerbil.env; mkdir -p /etc/containers/systemd
cat > /etc/containers/systemd/forgerbil.container <<EOF
[Unit]
Description=Forgerbil
After=postgresql.service
Conflicts=$SERVICE.service

[Container]
Image=localhost/forgerbil:latest
ContainerName=forgerbil
Network=host
User=$RUID
Group=$RGID
ReadOnly=true
Tmpfs=/tmp
DropCapability=all
NoNewPrivileges=true
SecurityLabelDisable=true
Volume=$DATA:$DATA
Volume=$INI:$INI:ro
Volume=/etc/forgerbil/passwd:/etc/passwd:ro
Environment=FORGERBIL_CONFIG=$INI
Environment=FORGERBIL_LISTEN=inet4:127.0.0.1:$HTTP

[Service]
Restart=always
TimeoutStopSec=60

[Install]
WantedBy=multi-user.target
EOF
cat /etc/containers/systemd/forgerbil.container
```

If the service of A1 has `Environment=FORGEJO__…` or `GITEA__…` lines, copy them into `[Container]`.

### C3. Stop Forgejo, make the last copy

**From here the site is down.**

```sh
. /root/forgerbil.env; cd /
systemctl stop "$SERVICE"; systemctl disable "$SERVICE"
systemctl is-active "$SERVICE"                                     # inactive
ss -ltnp | grep -E ":($HTTP|2222) " || echo "ports are free"
sudo -u postgres pg_dump -Fc "$DB" > "$BACKUP/before.dump" && pg_restore -l "$BACKUP/before.dump" | wc -l
rsync -aH --delete "$DATA/" "$BACKUP/data/" && cp -a "$INI" "$BACKUP/app.ini" && echo copied
```

**Go on only if** the ports are free, the number of lines is some hundreds or more, and it says `copied`. Otherwise `systemctl enable --now "$SERVICE"` and all is as before.

**Never let both run on the same data.** That is why Forgejo's service is disabled.

### C4. Start Forgerbil

```sh
. /root/forgerbil.env
systemctl daemon-reload && systemctl start forgerbil
sleep 5; podman logs forgerbil | head -40
curl -s -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:$HTTP/api/healthz"        # 200
```

The same three lines as in B2, now with the real ports. It starts by itself after a reboot. (`systemctl enable` isn't needed and says so.)

### C5. Look from outside

- [ ] <https://git.cons.io>: sign in, open a repository, an issue, a pull request
- [ ] `git clone ssh://gitea@git.cons.io:2222/mighty-gerbils/forgerbil.git`: **no** warning about a changed host key
- [ ] `git push` by SSH and by HTTPS
- [ ] write a comment that notifies somebody: does the mail come?
- [ ] a webhook: its settings page has a button to test it
- [ ] Actions, if used: the runner is online under `/admin/actions/runners`, and a job runs
- [ ] `podman logs forgerbil 2>&1 | grep -A5 '^error' | head`

All well: tell people. Not well, and not quickly mended: part D. Deciding early is cheap.

### C6. The days after

- Look at the log once a day: `journalctl -u forgerbil --since today | grep -A5 error`.
- Set up the backup, if it was `forgejo dump`: `pg_dump -Fc` first, then `rsync` of `$DATA`, and `app.ini` with it (its `SECRET_KEY` is needed to read second factors and secrets).
- Keep `$BACKUP/before.dump`, `$BACKUP/data` and Forgejo's service file for some weeks.
- A new version: `podman load` the new image, `systemctl restart forgerbil`. Before that `podman tag localhost/forgerbil:latest localhost/forgerbil:before`, to have the old one.

---

## D. Going back

### D1. Nothing lost: Forgejo 17.0.4 on the same data

The usual way. All that was written with Forgerbil stays.

```sh
. /root/forgerbil.env
systemctl stop forgerbil; mv /etc/containers/systemd/forgerbil.container /root/; systemctl daemon-reload
ls -d "$DATA"/data/indexers/issues.bleve && rm -r "$DATA"/data/indexers/issues.bleve      # below APP_DATA_PATH; Forgejo makes its search index anew
systemctl edit "$SERVICE"
```

In the editor, the program of A7 with the arguments that `systemctl cat` shows in `ExecStart=`:

```ini
[Service]
ExecStart=
ExecStart=/usr/local/bin/forgejo-17.0.4 web --config /etc/gitea/app.ini
```

```sh
systemctl enable --now "$SERVICE"; sleep 5
curl -s "http://127.0.0.1:$HTTP/api/v1/version"                    # 17.0.4
```

### D2. As it was before: Forgejo 16.0.7 and the copies

**All that was written since the swap is gone from the site.** It isn't deleted: the database stays as `…_after`, the files as `….after`.

```sh
. /root/forgerbil.env; cd /
systemctl stop forgerbil; mv /etc/containers/systemd/forgerbil.container /root/; systemctl daemon-reload
sudo -u postgres psql -c "ALTER DATABASE \"$DB\" RENAME TO \"${DB}_after\""
sudo -u postgres createdb -O "$DBUSER" "$DB"
sudo -u postgres pg_restore -d "$DB" < "$BACKUP/before.dump" && echo restored
mv "$DATA" "$DATA.after" && cp -a "$BACKUP/data" "$DATA" && echo copied
systemctl enable --now "$SERVICE"
```

If `$DATA` is a mount of its own, it can't be renamed: `rsync -aH --delete "$BACKUP/data/" "$DATA/"` instead (what was written since is then deleted).

---

## If something goes wrong

| What you see | What it is |
|---|---|
| `no git over SSH: the user gitea … isn't one of this container` | the numbers in `/etc/forgerbil/passwd` (A4) aren't those of `User=` |
| `STOP`, or it ends at once | the log says why; nothing was changed. Mostly the wrong database or version |
| "Permission denied" on a file | not everything below `$DATA` belongs to `$RUNUSER`, or `app.ini` can't be read by them |
| can't connect to the database | `Network=host` is missing, or `HOST` in `app.ini` isn't `localhost` or `127.0.0.1` |
| 502 from the proxy | Forgerbil listens at `FORGERBIL_LISTEN`, not at `HTTP_PORT`: both have to be the port the proxy asks |
| signing in leads back to signing in | `ROOT_URL` isn't the address in the browser |
| anything else | `podman logs forgerbil`, and tell Drew |
