# Moving git.cons.io from Forgejo to Forgerbil

For Ober. Step by step, with a way back at every point.

> **Only with v0.2.4 or newer**, best v0.3.3, and nothing older on PostgreSQL 15 or older: there v0.3.1 cannot create a repository. Older ones have holes that are closed since. v0.1.0 has faults that let a stranger bring the server down, and some that weaken branch protection. If that image is on the server, `podman load` of the new one takes its name.

**What happens:** Forgejo stops, Forgerbil starts in its place, on the same database, the same repositories and the same `app.ini`, at the same ports. The proxy isn't touched. Addresses, accounts, passwords, tokens, SSH keys and the host key stay. Everybody signs in once more.

| Part | When | The site is |
|---|---|---|
| A. Look and prepare | any day | up |
| B. Trial on a copy | any day | up |
| C. The swap | an announced hour | down for as long as a last copy of the data takes, then seconds |
| D. Going back | if needed | down for minutes |

**What was tried:** all of this on a stand-in: Forgejo 16.0.7 without a container's folders, PostgreSQL on `localhost`, a user `gitea` with a number of its own, Forgejo's own SSH server; the trial, the swap and both ways back. **What was not:** your data, your proxy, your mail server, and podman run by root (the stand-in's was rootless). Part B is there to find out. Don't skip it. After that try the commands for copying, the trial's start, C2, C3 and D2 were made safer, and in their present form they have only been read, not run: look at what each one says.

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

Correct every value, then save it as `/root/forgerbil.env`. All later steps read it, so all of them need `bash`.

```sh
SERVICE=gitea                    # the service Forgejo runs as, without .service
INI=/etc/gitea/app.ini           # its app.ini
DATA=/var/lib/gitea              # WORK_PATH
EXTRA=()                         # every folder app.ini names that is NOT below DATA: EXTRA=(/srv/repositories /srv/lfs)
RUNUSER=gitea                    # RUN_USER: also the name in gitea@git.cons.io
DB=gitea                         # [database] NAME
DBUSER=gitea                     # [database] USER
DBPORT=5432                      # the port in [database] HOST
HTTP=3000                        # HTTP_PORT, where the proxy asks
BACKUP=/var/backups/forgerbil    # not below DATA; needs room for two copies of DATA and EXTRA
RUID=$(id -u "$RUNUSER"); RGID=$(id -g "$RUNUSER")
pg() { sudo -u postgres env PGPORT="$DBPORT" "$@"; }            # PostgreSQL's programs, as its own user
newdb() { pg createdb -O "$DBUSER" -T template0 -E "$ENC" --lc-collate="$COLLATE" --lc-ctype="$CTYPE" "$1"; }
```

```sh
. /root/forgerbil.env; cd /; mkdir -p "$BACKUP"; chmod 700 "$BACKUP"
echo "$RUID:$RGID"; du -sh "$DATA" "${EXTRA[@]}"; df -h "$DATA" "${EXTRA[@]}" "$BACKUP"
for F in "$DATA" "${EXTRA[@]}"; do find "$F" -maxdepth 3 -type l -exec ls -l {} +; done      # links that lead out of these folders?
pg psql -At -F ' ' -c "SELECT 'ENC=' || pg_encoding_to_char(encoding) || ' COLLATE=' || datcollate || ' CTYPE=' || datctype FROM pg_database WHERE datname = '$DB'" | tee -a /root/forgerbil.env
pg psql -Atc "SELECT setconfig FROM pg_db_role_setting s JOIN pg_database d ON d.oid = s.setdatabase WHERE d.datname = '$DB'"     # nothing
```

The line with `ENC=… COLLATE=… CTYPE=…` has to appear, once: it is now the last one of `/root/forgerbil.env`. A folder that a link leads to belongs into `EXTRA` too.

Stop here and ask Drew if:

- you aren't sure that every folder `app.ini` names (`ROOT`, `APP_DATA_PATH`, `PATH`, `…_PATH`) is below `$DATA` or in `EXTRA`. The steps below copy and mount what is in these two, and nothing else. **Never add a `-v FOLDER:FOLDER` to the trial by hand:** that would give it the real data;
- the last command printed something: settings of the database itself, which a dump doesn't have;
- `HOST` under `[database]` is a path (a socket) and not `localhost` or `127.0.0.1` with a port;
- `PROTOCOL` under `[server]` isn't `http`, or `START_SSH_SERVER` isn't `true`.

### A3. Podman and the image

```sh
podman --version        # 4.4 or newer, for the service file in C2
```

The image that passed all tests is a file of the [release v0.3.3](https://git.cons.io/mighty-gerbils/forgerbil/releases/tag/v0.3.3), for x86-64:

```sh
cd /root; U=https://git.cons.io/mighty-gerbils/forgerbil/releases/download/v0.3.3
curl -fLO "$U/forgerbil-0.3.3-linux-amd64-image.tar.gz"; curl -fLO "$U/sha256sums.txt"
sha256sum --ignore-missing -c sha256sums.txt                       # the file: OK
podman load < forgerbil-0.3.3-linux-amd64-image.tar.gz
podman image exists localhost/forgerbil:latest && echo there
```

`sha256sums.txt` names this playbook too: get it with `curl -fLO "$U/migrate-git.cons.io.md"` first. To build the image yourself instead, see [Building it](../README.md#building-it) in the README; that takes half an hour or more and several GB of memory, so not on this server.

### A4. The user for SSH

People clone from `gitea@…`. In the image that name has the number 1000, on the server another one, and without this file Forgerbil serves no git over SSH ("isn't one of this container with the number").

```sh
. /root/forgerbil.env; mkdir -p /etc/forgerbil
printf 'root:x:0:0:root:/root:/sbin/nologin\n%s:x:%s:%s::/:/bin/sh\n' "$RUNUSER" "$RUID" "$RGID" > /etc/forgerbil/passwd
chmod 644 /etc/forgerbil/passwd; cat /etc/forgerbil/passwd
```

If `app.ini` sets `BUILTIN_SSH_SERVER_USER`, that name goes there instead of `$RUNUSER`.

### A5. The service's environment, and two checks

What the service gives Forgejo by its environment counts before `app.ini`. This asks the running Forgejo, so it has all of it:

```sh
. /root/forgerbil.env; umask 077
tr '\0' '\n' < "/proc/$(systemctl show -p MainPID --value "$SERVICE")/environ" | grep -E '^(FORGEJO|GITEA)__' > /etc/forgerbil/environment
cut -d= -f1 /etc/forgerbil/environment; umask 022          # the names only: often there are none
```

A name that ends in `__FILE`: ask Drew, that file has to be mounted too.

The two checks only read. The first: does `app.ini` ask for something Forgerbil can't do?

```sh
. /root/forgerbil.env
podman run --rm --user "$RUID:$RGID" --security-opt label=disable -v "$INI:$INI:ro" --env-file /etc/forgerbil/environment -e FORGERBIL_CONFIG="$INI" localhost/forgerbil:latest check
```

Good: `all that app.ini asks for is there`. "Permission denied" means that `$RUNUSER` can't read `app.ini`: look at the owner and group of the file.

The second: does the database hold something Forgerbil doesn't serve? From a clone of the forgerbil repository, with `psql` installed:

```sh
read -rs PGPASSWORD; export PGPASSWORD         # type PASSWD from [database]; it isn't shown
tools/swap-check.sh "host=127.0.0.1 port=$DBPORT dbname=$DB user=$DBUSER"; unset PGPASSWORD
```

Good: `0  nothing found`. "The tables are of an older Forgejo: Forgerbil makes 6 changes at its first start" is expected with 16.0.7. **A line with `STOP` means stop.** Anything else in the list: show it to Drew.

### A6. What else uses Forgejo's program

```sh
grep -rIl 'forgejo\|gitea' /etc/cron* /etc/systemd/system /var/spool/cron /root /usr/local/bin 2>/dev/null
```

- **Backups with `forgejo dump`:** go on as `podman exec forgerbil forgejo dump …` ([backup.md](backup.md)); with `--file -`, or a file below `/var/lib/gitea`.
- **Scripts with `forgejo admin user …` or `forgejo actions …`** go on as `podman exec forgerbil forgejo admin user …`.
- **`forgejo doctor`, `manager`, `admin auth`** too. `dump-repo`, `restore-repo` and `migrate-storage` aren't there.
- **A job that updates or restarts Forgejo by itself:** switch it off at the swap (C3). It would put Forgejo back on the same data, or exchange its program.
- **fail2ban or anything that reads Forgejo's log:** the lines look different and go to the journal.
- **The proxy's rate limits:** Forgerbil takes ten wrong passwords for an account in ten minutes, then no more for a while; it doesn't count by address. If the proxy limits something today, leave it. If not, limit POSTs to `/user/login`, `/user/link_account_signin` and `/login/oauth/access_token`, and whoever gets many 401s: a few a second for each address are enough.
- **Own git hooks:** `find "$DATA" "${EXTRA[@]}" -path '*.git/hooks/*.d/*' -type f ! -name gitea` lists programs that run at each push, in the trial as well. If one of them tells or changes something elsewhere, delete it from the copy (B1) before the trial starts.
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

Was there a trial before? Then B4 first.

```sh
. /root/forgerbil.env; cd /
[ ! -e "$BACKUP/trial" ] && newdb forgerbil_trial &&
pg pg_dump -Fc "$DB" > "$BACKUP/trial.dump" &&
pg pg_restore -d forgerbil_trial < "$BACKUP/trial.dump" && echo restored
for F in "$DATA" "${EXTRA[@]}"; do mkdir -p "$BACKUP/trial$F" && cp -a "$F/." "$BACKUP/trial$F/"; done; du -sh "$BACKUP/trial"
```

**Go on only if** it says `restored` and the size is about that of A2. (Files that change while they are copied may be complained about. That doesn't matter for a trial; "No space left" does.)

### B2. Start

First only made, not started:

```sh
. /root/forgerbil.env
V=(); for F in "$DATA" "${EXTRA[@]}"; do V+=(-v "$BACKUP/trial$F:$F"); done
grep -viE '__(database__(NAME|DB_TYPE)|server__(HTTP_PORT|ROOT_URL|SSH_PORT|SSH_LISTEN_PORT|SSH_LISTEN_HOST)|mailer__ENABLED|email_0x2e_incoming__ENABLED|mirror__ENABLED|webhook__ALLOWED_HOST_LIST)(__FILE)?=' /etc/forgerbil/environment > /etc/forgerbil/environment.trial
podman create --name forgerbil-trial --network host --user "$RUID:$RGID" \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges --security-opt label=disable --no-healthcheck \
  "${V[@]}" -v "$INI:$INI:ro" -v /etc/forgerbil/passwd:/etc/passwd:ro --env-file /etc/forgerbil/environment.trial \
  -e FORGERBIL_CONFIG="$INI" -e FORGERBIL_LISTEN=inet4:127.0.0.1:3001 \
  -e FORGEJO__database__NAME=forgerbil_trial \
  -e FORGEJO__server__HTTP_PORT=3001 -e FORGEJO__server__ROOT_URL=http://localhost:3001/ \
  -e FORGEJO__server__SSH_PORT=2223 -e FORGEJO__server__SSH_LISTEN_PORT=2223 -e FORGEJO__server__SSH_LISTEN_HOST=127.0.0.1 \
  -e FORGEJO__mailer__ENABLED=false -e FORGEJO__email_0X2E_incoming__ENABLED=false \
  -e FORGEJO__mirror__ENABLED=false -e FORGEJO__webhook__ALLOWED_HOST_LIST=none.invalid \
  localhost/forgerbil:latest
podman inspect forgerbil-trial --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{println}}{{end}}{{range .Config.Env}}{{println .}}{{end}}' | grep -iE ' -> |__database__NAME='
```

**Look at this twice. It is all that keeps the trial away from the real data:**

- what stands left of each `->` begins with `$BACKUP/trial`, but for `app.ini` and `/etc/forgerbil/passwd`;
- there is one line with `NAME=`, and it says `forgerbil_trial`.

Not so? `podman rm forgerbil-trial`, and ask Drew. Otherwise:

```sh
podman start forgerbil-trial; sleep 10; podman logs forgerbil-trial | head -40
```

The log has to say:

```
forgerbil: the database is Forgejo 17.0.4's now, 6 changes in … s
forgerbil: listening on inet4:127.0.0.1:3001
forgerbil: git over SSH at port 2223 as gitea
```

Note the seconds: the swap takes as long. The real database must be as it was:

```sh
. /root/forgerbil.env; cd /; for d in "$DB" forgerbil_trial; do pg psql -Atc 'SELECT count(*) FROM forgejo_migration' "$d"; done     # 39 and 45 with 16.0.7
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
. /root/forgerbil.env; cd /
podman rm -f forgerbil-trial
pg dropdb forgerbil_trial
ls "$BACKUP/trial" | head        # the copy, not the real thing?
rm -rf "$BACKUP/trial" "$BACKUP/trial.dump"
```

---

## C. The swap

### C1. Announce it, and copy ahead

Tell people when, and that they'll have to sign in again. Shortly before, with Forgejo still up, so that the last copy is quick:

```sh
. /root/forgerbil.env
echo "KEEP=$BACKUP/before-$(date +%F-%H%M)" >> /root/forgerbil.env; . /root/forgerbil.env; echo "$KEEP"
for F in "$DATA" "${EXTRA[@]}"; do mkdir -p "$KEEP/files$F" && rsync -aH --delete "$F/" "$KEEP/files$F/"; done
df -h "$KEEP" "$DATA" "${EXTRA[@]}"
```

`$KEEP` is what the way back to 16.0.7 (D2) needs. Every swap has one of its own: when you try again after having gone back, begin here, at C1. D2 also needs room for one more copy of `$DATA` on the disk where `$DATA` is: look at the last lines, and if there isn't, note that D2 goes by `rsync` then.

### C2. The service file

Write it now, start it later. This fills in your values:

```sh
. /root/forgerbil.env; mkdir -p /etc/containers/systemd
VOLUMES=$(for F in "$DATA" "${EXTRA[@]}"; do echo "Volume=$F:$F"; done)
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
$VOLUMES
Volume=$INI:$INI:ro
Volume=/etc/forgerbil/passwd:/etc/passwd:ro
EnvironmentFile=/etc/forgerbil/environment
Environment=FORGERBIL_CONFIG=$INI
Environment=FORGERBIL_LISTEN=inet4:127.0.0.1:$HTTP
PodmanArgs=--stop-timeout=60 --no-healthcheck

[Service]
Restart=always
RestartSec=5
TimeoutStopSec=90

[Install]
WantedBy=multi-user.target
EOF
cat /etc/containers/systemd/forgerbil.container
```

Stopping it may take up to a minute: it lets pushes, mails and webhooks end first. `--stop-timeout` gives it that time (`TimeoutStopSec` alone doesn't, podman has a limit of its own).

### C3. Stop Forgejo, make the last copy

**From here the site is down.**

```sh
. /root/forgerbil.env; cd /
systemctl stop "$SERVICE"; systemctl disable "$SERVICE"
systemctl mask "$SERVICE"                                          # so that no script or update starts it again
systemctl is-active "$SERVICE"                                     # inactive
ss -ltnp | grep -E ":($HTTP|2222) " || echo "ports are free"
if [ -z "$KEEP" ] || [ -e "$KEEP/before.dump" ]; then echo "STOP: no KEEP, or it is of an earlier swap. Do C1 again"; else
  ok=yes
  for F in "$DATA" "${EXTRA[@]}"; do rsync -aH --delete "$F/" "$KEEP/files$F/" || ok=; done
  cp -a "$INI" "$KEEP/app.ini" || ok=
  pg pg_dump -Fc "$DB" > "$KEEP/before.dump.part" && pg_restore -l "$KEEP/before.dump.part" | wc -l || ok=
  [ "$ok" ] && mv "$KEEP/before.dump.part" "$KEEP/before.dump" && echo copied
fi
```

**Go on only if** the ports are free, the number of lines is some hundreds or more, and it says `copied`. If something failed, this can be done again. Or `systemctl unmask "$SERVICE"; systemctl enable --now "$SERVICE"`, and all is as before.

**Never let both run on the same data.** That is why Forgejo's service is disabled and masked: a nightly job that says `systemctl restart` starts a service that is only disabled. If `mask` says that the file exists already, the service's file is in `/etc/systemd/system`: move it to `/root` instead, and back again before `unmask` in part D.

### C4. Start Forgerbil

```sh
. /root/forgerbil.env
systemctl daemon-reload && systemctl start forgerbil
sleep 5; podman logs forgerbil | head -40
curl -s -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:$HTTP/api/healthz"        # 200
```

The same three lines as in B2, now with the real ports. It starts by itself after a reboot. (`systemctl enable` isn't needed and says so.)

If the log says `error` or `STOP` and begins again and again: `systemctl stop forgerbil`. A change of the tables that failed has changed nothing: `systemctl unmask "$SERVICE"; systemctl enable --now "$SERVICE"` brings the old Forgejo back, without part D, **as long as** `podman logs` never said `the database is Forgejo 17.0.4's now`. Move the service file away first, as in D1.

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
- When pages become slow, look at the proxy's log: scrapers, most likely ([a rule against them](proxy.md#scrapers)).
- Set up the backup: `podman exec forgerbil forgejo dump --type tar.zst --file -` ([backup.md](backup.md)), or `pg_dump -Fc` first, then `rsync` of `$DATA` and `EXTRA`, and `app.ini` with it (its `SECRET_KEY` is needed to read second factors and secrets). **Into a folder of its own, `/var/backups/forgerbil-daily` for example, never into `$KEEP`:** that is the way back.
- Keep `$KEEP` (`echo` it) and Forgejo's service file for some weeks.
- A new version: `podman load` the new image, `systemctl restart forgerbil`. Before that `podman tag localhost/forgerbil:latest localhost/forgerbil:before`, to have the old one.

---

## D. Going back

### D1. Nothing lost: Forgejo 17.0.4 on the same data

The usual way. All that was written with Forgerbil stays.

```sh
. /root/forgerbil.env
systemctl stop forgerbil; mv /etc/containers/systemd/forgerbil.container /root/; systemctl daemon-reload
podman ps --filter name=forgerbil                                  # none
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
systemctl unmask "$SERVICE"; systemctl enable --now "$SERVICE"; sleep 5
curl -s "http://127.0.0.1:$HTTP/api/v1/version"                    # 17.0.4
```

### D2. As it was before: Forgejo 16.0.7 and the copies

**All that was written since the swap is gone from the site.** It isn't deleted: the database and the files stay under names that end in `after-` and the time.

Three blocks, one after the other. **Look at what each says before the next.** Nothing is started before the third.

```sh
. /root/forgerbil.env; cd /; echo "$KEEP"; ls -l "$KEEP/before.dump"
systemctl stop forgerbil; mv /etc/containers/systemd/forgerbil.container /root/; systemctl daemon-reload
podman ps --filter name=forgerbil                                  # none
pg psql -Atc "SELECT pid, usename, application_name FROM pg_stat_activity WHERE datname = '$DB'"      # nobody: else end that program first
du -sh "$KEEP/files"; df -h "$DATA" "${EXTRA[@]}"                  # room for a copy beside the folder?
```

```sh
. /root/forgerbil.env; cd /; A=after-$(date +%F-%H%M); echo "A=$A" >> /root/forgerbil.env
[ -s "$KEEP/before.dump" ] && pg psql -c "ALTER DATABASE \"$DB\" RENAME TO \"$DB-$A\"" && newdb "$DB" &&
pg pg_restore -d "$DB" < "$KEEP/before.dump" && echo "1. restored" &&
pg psql -Atc 'SELECT count(*) FROM forgejo_migration' "$DB" &&     # 39 with 16.0.7
{ ok=yes; for F in "$DATA" "${EXTRA[@]}"; do mv "$F" "$F.$A" && cp -a "$KEEP/files$F" "$F" || { ok=; break; }; done; [ "$ok" ]; } && echo "2. copied"
```

**Go on only if it said `1. restored` and `2. copied`:**

```sh
. /root/forgerbil.env; systemctl unmask "$SERVICE"; systemctl enable --now "$SERVICE"
```

If a folder is a mount of its own it can't be renamed, and if there is no room for another copy it can't be kept. Then, after `1. restored`, for each such folder F instead: `rsync -aH --delete "$KEEP/files$F/" "$F/" && echo copied` (what was written since is then deleted).

**If one of the two didn't come**, don't start anything. What was there is still there, as `$DB-$A` and as `FOLDER.$A`. Look at the message, and call Drew. To have Forgerbil back as it was before D2:

```sh
. /root/forgerbil.env; cd /
pg psql -Atc "SELECT datname FROM pg_database"; ls -d "$DATA"*      # is there a …-$A of each?
# only if there is a database $DB-$A: the half restored one goes, the real one takes its name again
pg dropdb "$DB"; pg psql -c "ALTER DATABASE \"$DB-$A\" RENAME TO \"$DB\""
# only for each folder F of which there is an F.$A:   mv "$F" "$F.half"; mv "$F.$A" "$F"
mv /root/forgerbil.container /etc/containers/systemd/ && systemctl daemon-reload && systemctl start forgerbil
```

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
