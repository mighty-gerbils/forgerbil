# Backups, and putting them back

`forgerbil dump` (in the image also `forgejo dump`) writes everything a server needs into one archive, with the names Forgejo's own `dump` uses. The server goes on meanwhile.

## Making one

It is run where the server runs, as the same user, so in the same container:

```sh
umask 077
podman exec forgerbil forgejo dump --type tar.zst --file - > /backup/forge.tar.zst.new &&
  mv /backup/forge.tar.zst.new /backup/forge-$(date +%F).tar.zst
```

**Look at how it ends, not only at the file.** It ends with 0 when all is in the archive. When something isn't, it ends with 1 and says what under `LACKS`; the archive is there all the same. Messages go to standard error, so cron sends them by mail.

- With `--file NAME` the archive is made under another name first and gets its own when it is done, with mode 0600. With `--file -` the mode is the shell's business: `umask 077`.
- `--type`: `zip` (usual), `tar`, `tar.gz`, `tar.zst`, `tar.xz`, `tar.bz2`. `tar.zst` is the quick one. `tar.br`, `tar.lz4` and `tar.sz` need a program that the image doesn't have.
- For a while it needs room for the whole database as SQL (with SQLite also for a copy of it), in a folder only its user can read. That is made in `--tempdir`, else in `$TMPDIR`, else beside the archive, with `--file -` in the data folder, and removed at the end. `/tmp` of a container is often memory: don't name that for a large database. A dump that was killed leaves its folder, `.forgejo-dump-…`; the next one tells you to delete it.
- Leaving things out: `--skip-repository`, `--skip-log`, `--skip-custom-dir`, `--skip-lfs-data`, `--skip-attachment-data`, `--skip-package-data`, `--skip-index`, `--skip-repo-archives`. That isn't called a lack, you asked for it.
- `--database sqlite3` or `--database postgres` writes the SQL for the other kind of database, for moving from one to the other.

**The archive holds every secret of the server**: `app.ini` with its keys, password hashes, private repositories. Keep it as you keep the server, or encrypt it (`… --file - | age -r … > file`).

### What is in it

| name | what |
|---|---|
| `forgejo-db.sql` | the database, as it was at one moment |
| `app.ini` | the settings |
| `repos/` | the repositories, wikis too |
| `data/` | the data folder; with SQLite also the database itself, copied at the same moment as the SQL |
| `data/lfs`, `data/attachments`, `data/packages` | these stores, wherever `app.ini` keeps them |
| `data/avatars`, `data/repo-avatars`, `data/actions_log`, `data/actions_artifacts`, `data/home`, `data/ssh`, `data/jwt` | these too when they are kept outside of the data folder; it says so then |
| `custom/`, `log/` | own templates and files; logs, if there are any |

The database is read first, then the files. So a file that a row names is in the archive; one that came later may be there without its row, which does no harm (`doctor check --run storages --fix` clears them away after a day).

### What isn't in it

- **Sessions**: everybody signs in again. Temporary files and earlier dumps.
- **What the environment says** (`FORGEJO__section__KEY`), and files that `app.ini` names with `SECRET_KEY_URI` and the like. It warns of both, by name. Keep them yourself: **without `SECRET_KEY` second factors, Actions secrets, mirrors' passwords and login sources can't be read any more.**
- Files the database names that aren't on the server's own disk either: a warning, because no backup can have them. When a whole kind of them is gone (no attachment at all, say) it is said as a lack: then a disk isn't mounted, or it is the wrong bucket.
- Views, triggers and functions somebody added to the database: said as a lack.

## Trying it

A backup nobody has put back is a hope. Do the steps below once on another machine or port, without letting it send mails (`[mailer] ENABLED = false`), webhooks or mirrors to the outside.

## Putting it back

The server is stopped, the new places are empty. The paths are those of the image, where everything is below `/var/lib/gitea`; other installations have them in `app.ini`: `[repository] ROOT`, `[server] APP_DATA_PATH`, `[lfs] PATH`, `[attachment] PATH`, `[packages] PATH`.

```sh
D=/srv/forge                       # what the container sees as /var/lib/gitea
mkdir -m 700 back && tar -C back --zstd -xf forge-2027-01-31.tar.zst      # zip: unzip -d back …
mkdir -p "$D/git"
cp -a back/data "$D/data"
cp -a back/repos "$D/git/repositories"
[ ! -d back/custom ] || cp -a back/custom "$D/custom"
mkdir -p "$D/custom/conf" && cp back/app.ini "$D/custom/conf/app.ini"
```

If `app.ini` keeps a store elsewhere, move it there out of `$D/data`.

**PostgreSQL**: into a new, empty database that belongs to the server's user.

```sh
sudo -u postgres createdb -O gitea -E UTF8 -T template0 gitea
psql -v ON_ERROR_STOP=1 -q -o /dev/null -h localhost -U gitea -d gitea -f back/forgejo-db.sql && echo loaded
```

Only `loaded` counts. After an error drop the database and begin again. Then look whether `[database]` in `app.ini` names this one.

**SQLite**: nothing to do, the database lies in `data/`. Or out of the SQL, for instance when that was made from PostgreSQL:

```sh
sqlite3 -bail "$D/data/forgejo.db" < back/forgejo-db.sql && echo loaded
```

Then the owner, a look, and the start:

```sh
chown -R 1000:1000 "$D" && chmod 600 "$D/custom/conf/app.ini"       # the user in the container
podman run --rm … localhost/forgerbil:latest doctor check --all     # with the server's own options; changes nothing without --fix
```

`doctor` says which repositories have no folder, which rows lead nowhere and whether PostgreSQL's counters are right. Then start the server, sign in, clone a repository, open a release's file. Delete `back`: it holds all the secrets.

Real Forgejo 17 can be started on the same folders and database too.

## Stopping and starting

`forgejo manager restart` waits for what is under way (at most `[server] GRACEFUL_HAMMER_TIME`, usually 60 seconds), finishes workflows and mails (webhooks that wait go out after the start), and starts anew in the same process. `forgejo manager shutdown` ends it the same way; a container that runs with `--restart=always` or a service with `Restart=always` comes back at once: stop those with `podman stop` or `systemctl stop`.
