# Forgerbil

<img src="assets/img/logo.svg" width="160" align="right" alt="A gerbil with Forgejo's branch for a hat">

[Forgejo](https://forgejo.org) in [Gerbil Scheme](https://git.cons.io/mighty-gerbils/gerbil): a port of Forgejo 17.0.4's server, for one container on Alpine, with SQLite or PostgreSQL.

- **Security first.** A hole goes before a feature. Every flaw published for Forgejo, Gitea and Forkejo is held against our own code: see [Security](#security).
- **The same pages.** Forgejo's own templates, styles and scripts, unchanged but for the logo and the name: it says Forgerbil, in every language. What other programs rely on (`X-Forgejo-*` headers, `FORGEJO__…` settings, `.forgejo/` folders, the tables) keeps its name. A server's own name, `APP_NAME` in `app.ini`, counts as before. Gerbil runs Go's templates, with html/template's escaping by context.
- **The same data.** Forgejo 17's own tables, repository folders and `app.ini`. Stop one server, start the other on the same volume.
- **Made to be swapped in.** Its first job is to replace the Forgejo at [git.cons.io](https://git.cons.io): see [Replacing a Forgejo](#replacing-a-forgejo).
- **Checked against the original.** The tests do the same things to Forgejo and to Forgerbil and compare pages, API answers and database rows.

> **New.** Nearly all that Forgejo does is there and is compared with Forgejo itself, answer by answer and row by row, on SQLite and PostgreSQL. But no forge that people depend on has run on it yet: try it on a copy of yours first. Swapping it in is easy, and so is going back.

## Security

**A forge holds your work and the keys to publish it, so a hole goes before a feature here.**

- **Others' holes are looked for in our own code.** Forgerbil does what Forgejo does, so it could make the same mistakes. All flaws published for Gitea, Forkejo and Forgejo were held against our code, 328 by December 30, 2026, and what we lacked is repaired. New ones are looked at before each release, and each release's notes say what it closed.
- **What must not work is tried.** More than 6,000 tries before each release do what an attacker would. Holes we close are added to them.
- **Where Forgejo's way and the safe way differ, we take the safe one**, and [write down the difference](AGENTS.md#not-there-yet-and-what-differs).
- **Strangers' data is limited** in size, number and time, and requests to other servers go only where they may.
- **No promises we can't keep.** Nobody from outside has examined this code yet.

[docs/security.md](docs/security.md) says how it is done, what we don't promise, and what your part is.

## What works

| | |
|---|---|
| Accounts | registering (with a mail to confirm, a captcha, allowed and blocked domains), signing in with a password and a second factor (one-time codes, security keys), a forgotten password, the dashboard, settings (profile, password, addresses, SSH keys, access tokens), rights by an organisation's teams |
| Code | browsing with colours, raw files, history, commits and diffs, archives |
| Git | clone, fetch and push over HTTP and SSH, deploy keys |
| Issues | reading, writing, templates and forms, labels, milestones, assignees, reactions, pins, locks |
| Pull requests | opening, comparing, reviews with remarks on lines, by people and teams, CODEOWNERS, merging, updating, retargeting; by pushing to `refs/for/…` without a fork; maintainers may change a fork's branch |
| Rules | protected branches (who pushes and merges, approvals, checks, files, by pattern) and protected tags, held for pushes, merges, the pages and the API |
| Holes reported in private | a repository's page Security: its SECURITY.md, reports that only their writer and the administrators see, advisories that are published; Forgejo has nothing like it |
| Releases | releases, tags, their files and feeds |
| Files shown | Markdown, Org, tables of CSV with their changes, recorded terminals, code in colours |
| Making repositories | empty, with a first commit (README, licence, .gitignore, labels), from a template with its names filled in, forks; for oneself or an organisation, by page and API |
| A repository's settings | name, visibility, which parts are on, how to merge, trackers and wikis elsewhere, collaborators and teams, deploy keys, topics, archiving, giving away, deleting; watching and starring; old addresses lead to the new ones |
| Organisations | their home page with its README, making one, members, teams and their units, repositories, labels, inviting people, blocked users, following, settings, deleting |
| REST API | `/api/v1` for users, repositories, code, issues, pull requests, reviews, releases, notifications, organisations and teams, the settings of repositories, to read and to change |
| People | their pages, followers, stars, activity; explore; one's own issues, pull requests, milestones and notifications over all repositories; feeds |
| Work on issues | attached files, dependencies, tracked time, stopwatches |
| Code from the browser | writing, uploading, deleting files, patches, cherry-picks; branches, blame, search, graph, activity |
| Wikis | pages, history, search, git; by page and API |
| Projects | boards of repositories, people and organisations |
| Packages | generic files, container images, npm, PyPI, Go, Helm, Composer, Maven, Cargo, Debian, Alpine, Arch, RPM, ALT, NuGet, RubyGems, Conan, Conda, CRAN, Chef, pub, Swift, Vagrant; rules for cleaning up |
| Large files | Git LFS over HTTP and SSH, with locks; files come along with repositories and mirrors |
| Mirrors | bringing a repository here with its wiki, and from GitHub, GitLab, Forgejo, Gitea, Gogs, GitBucket, OneDev, Codebase, Pagure and Bitbucket its issues, pull requests, labels, milestones and releases; keeping it up to date, pushing to other servers |
| Signatures | GPG and SSH keys, signed commits and tags, rules that want them, commits signed by the server itself (its key stays where Forgejo has it) |
| Signing in elsewhere | through LDAP, OpenID Connect, OpenID 2, GitHub, GitLab, Gitea and others; and an OAuth2 and OpenID Connect provider for other programs |
| Actions | workflows as Forgejo's, run by its own `forgejo-runner`: pushes, pull requests, schedules, by hand; matrices, reusable workflows, secrets, variables, artifacts, logs; by page and API |
| Search | the code of all repositories, with `[indexer] REPO_INDEXER_ENABLED = true` |
| Storage | files beside the database in folders, or in S3 and what speaks like it |
| Commands | Forgejo's own, for accounts, backups, repairs: [The command line](#the-command-line) |
| Quota | rules and groups, by the API |
| Mails | about issues, pull requests, reviews and releases, to who follows them |
| Administration | accounts, organisations, repositories, webhooks for all, notices, reported content, tasks done by themselves; by page and API |
| Languages | all of Forgejo's own, for pages and mails |

**Not there yet:** federation, signing in with Twitter or PAM, and the commands `dump-repo`, `restore-repo` and `migrate-storage`. An address it doesn't know is a 404, though Forgejo's pages link to it. [AGENTS.md](AGENTS.md) has the whole list, and every known difference from Forgejo.

## Installing it

Take whichever suits the machine: the server is the same. The programs and packages are files of each [release](https://git.cons.io/mighty-gerbils/forgerbil/releases/latest); `VERSION` below stands for its number.

### A program

For Linux, one program without any library of the system's, and beside it the pages it serves. Unpack it where you like and start it:

```sh
curl -fLO https://git.cons.io/mighty-gerbils/forgerbil/releases/download/vVERSION/forgerbil-VERSION-linux-amd64.tar.gz
tar xzf forgerbil-VERSION-linux-amd64.tar.gz
forgerbil-VERSION-linux-amd64/bin/forgerbil web
```

It needs `git` (2.40 or later; Debian 12's is older, take the container there) and `curl` or `wget` on the machine. Everything it keeps goes into `~/.local/share/forgerbil`, or where `GITEA_WORK_DIR` says. Go on with [the first page](#the-first-page).

Git over SSH needs OpenSSH's `sshd`, which runs helpers only when nobody but root can change them. So it works from a package or a folder of root's, not from a home folder; HTTP works from anywhere.

On Windows use WSL2 or the container; on a Mac the container.

### A container

For x86-64 and ARM64. This one command gets the image from [Docker Hub](https://hub.docker.com/r/gerbil/forgerbil) and starts it; `docker` takes the same words.

```sh
podman run -d --name forgerbil --stop-timeout 60 -p 127.0.0.1:3000:3000 -p 127.0.0.1:2222:2222 -v forge:/var/lib/gitea \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges docker.io/gerbil/forgerbil
```

Go on with [the first page](#the-first-page). Data, database and settings are in the volume `forge`, which is made when it isn't there. `podman logs forgerbil` shows what it does.

`:latest` is what you get; name a release, `docker.io/gerbil/forgerbil:VERSION`, to stay with it. The same images are at `git.cons.io/mighty-gerbils/forgerbil`. For a new release:

```sh
podman pull docker.io/gerbil/forgerbil
podman rm -f forgerbil          # not the volume: that stays
podman run …                    # as before
```

**To start it with the machine**, as a systemd service of your own user: [A container as a service](docs/service.md).

**Without the first page**, for scripts: settings by the environment, as for Forgejo's own image, and accounts from the shell.

```sh
podman run -d --name forgerbil … -e FORGEJO__security__INSTALL_LOCK=true -e FORGEJO__server__ROOT_URL=https://code.example.org/ docker.io/gerbil/forgerbil
podman exec forgerbil forgerbil admin user create --admin --username ada --email ada@example.org --random-password
```

**On a machine without internet**: get `forgerbil-VERSION-linux-amd64-image.tar.gz` from the [release](https://git.cons.io/mighty-gerbils/forgerbil/releases/latest) somewhere else, bring it there, and `podman load < forgerbil-VERSION-linux-amd64-image.tar.gz`. The image is then called `localhost/forgerbil`: say that at the end of `podman run`.

### A package

Download the one for your system from the [release](https://git.cons.io/mighty-gerbils/forgerbil/releases/latest), then:

| | |
|---|---|
| Debian, Ubuntu | `apt install ./forgerbil_VERSION_amd64.deb` |
| Fedora, RHEL | `dnf install ./forgerbil-VERSION-1.x86_64.rpm` |
| Arch | `pacman -U forgerbil-VERSION-1-x86_64.pkg.tar.zst` |
| Alpine | `apk add --allow-untrusted ./forgerbil_VERSION_x86_64.apk` |

It brings a service, a user `forgerbil` and git over SSH. Start it with `systemctl enable --now forgerbil`, on Alpine `rc-service forgerbil start`. Data is in `/var/lib/forgerbil`, and stays when the package is removed; `/etc/forgerbil/environment` says where the server answers.

### The first page

At <http://localhost:3000>: SQLite or PostgreSQL, the address, and an administrator under the last heading. **Whoever comes first decides**, so do it before others can reach the server.

What else the program can do is under [The command line](#the-command-line).

TLS, rate limits and a firewall aren't its work: before it faces the internet, put a reverse proxy in front.

### Building it

You need Linux, `podman` and `git`; everything is built in containers. Gerbil from source first (needed once; half an hour with `--build-arg JOBS=16`, longer with the usual 8), then the program and its image. The pages are taken out of Forgejo's own image.

```sh
git clone https://git.cons.io/mighty-gerbils/forgerbil.git && cd forgerbil
podman build -t localhost/forgerbil-gerbil -f Containerfile.gerbil .
tools/image.sh
```

## The command line

One program is the server and the tool to look after it. Without a command it serves; with one it does that and ends.

```sh
forgerbil                              # the server (also: forgerbil web)
forgerbil help                         # all commands
forgerbil admin user create --help     # what is said there of one
forgerbil --version
```

Commands are called and answer as Forgejo's do, and `forgejo` is another name for the same program, so scripts written for Forgejo go on working.

### Where to run it

On the machine the server runs on, **as the user the server runs as**. No password is asked: whoever can read `app.ini` may do everything here.

| installed as | call it |
|---|---|
| a program | `bin/forgerbil COMMAND` |
| a container | `podman exec forgerbil forgerbil COMMAND` (with `-it` for one that asks something) |
| a package | `sudo -u forgerbil forgerbil COMMAND` |

Most commands work whether the server runs or not. `manager` and `admin sendmail` talk to the running one. `migrate` is for when it is stopped.

### First steps

```sh
# an administrator, with a password made up for them and shown once
forgerbil admin user create --admin --username ada --email ada@example.org --random-password

# a new password for who forgot theirs; they choose their own at the next sign-in
forgerbil admin user change-password --username ada --password 'Something-4-now'

# somebody lost their phone: their second factor goes
forgerbil admin user reset-mfa --username ada

# a token for a script: nothing but the token is printed
TOKEN=$(forgerbil admin user generate-access-token --username ada --token-name backup --scopes read:repository --raw)

# a backup of everything, while the server goes on; so it also comes out of a container
umask 077; forgerbil dump --type tar.zst --file - > forge.tar.zst

# is all well?
forgerbil check && forgerbil doctor check
```

### Settings: which `app.ini`

These go with every command, before or after it, as `--name value` or `--name=value`:

| | |
|---|---|
| `--config FILE`, `-c` | this `app.ini` |
| `--work-path FOLDER`, `-w` | the folder everything is below; `app.ini` is then its `custom/conf/app.ini` |
| `--custom-path FOLDER`, `-C` | the folder with your own templates, languages and public files |

Without `--config` the first of these counts: `FORGERBIL_CONFIG`, then `GITEA_APP_INI`; `custom/conf/app.ini` below `--work-path`, `GITEA_WORK_DIR` or `FORGEJO_WORK_DIR`; `/etc/gitea/app.ini`; the package's, `/var/lib/forgerbil/custom/conf/app.ini`; `~/.local/share/forgerbil/custom/conf/app.ini`.

In the environment:

| | |
|---|---|
| `FORGERBIL_LISTEN` | where the server answers: `127.0.0.1:3000` (usual), `:3000` for every address, `[::1]:3000`. `HTTP_PORT` in `app.ini` isn't looked at |
| `FORGEJO__section__KEY` | any setting; counts before `app.ini`: `FORGEJO__server__ROOT_URL=https://code.example.org/` |
| `FORGERBIL_STOP_SECONDS` | how long work under way may go on when the server is told to stop: 50 |

A package's service reads these from `/etc/forgerbil/environment`; commands in your shell don't. So keep in `app.ini` what both need, and when you changed the address, tell `manager` and `admin sendmail` too: `sudo -u forgerbil env FORGERBIL_LISTEN=127.0.0.1:8080 forgerbil manager processes`.

### How it ends

`0` when it is done. `1` when not, with `Command error: …` on standard error. Switches can be turned off: `--must-change-password=false`. A password on the command line stays in your shell's history and is seen by others on the machine for a moment: prefer `--random-password`.

### The server

| command | what it does |
|---|---|
| `forgerbil`, `forgerbil web` | serves, until it gets SIGTERM or Ctrl-C; then it finishes what is under way. Its log goes to standard output |
| `check` | says what `app.ini` asks for and Forgerbil doesn't have; changes nothing |
| `migrate` | makes the tables of a new database, or those of a Forgejo from 14.0.2 on into 17.0.4's. The server does it by itself when it starts, unless `[database] AUTO_MIGRATION = false` |
| `manager shutdown`, `manager restart` | stops the running server, or starts it again; what is under way is finished first |
| `manager reload-templates` | your own templates are read anew |
| `manager flush-queues` | waits until mails, webhooks and what follows pushes are done. `--timeout 60s`; `--non-blocking` doesn't wait |
| `manager processes` | what the server is doing now. `--no-system`: only requests; `--json`; `--stacktraces` also counts its threads |

### People

All begin with `admin user`.

| command | what it does |
|---|---|
| `create --username NAME --email ADDRESS` | a new account, with `--password …` or `--random-password` (`--random-password-length 12`). `--admin`, `--restricted`, `--fullname …`. They have to change the password at the first sign-in, unless it is the server's first account or you say `--must-change-password=false`. `--access-token` makes a token as well, with `--access-token-name …` and `--access-token-scopes …` |
| `list` | everybody; `--admin`: administrators |
| `change-password --username NAME --password …` | they have to choose their own at the next sign-in, unless `--must-change-password=false` |
| `must-change-password NAME …` | they have to change it at the next sign-in; `--all`, with `--exclude NAME,…`; `--unset` takes it back |
| `reset-mfa --username NAME` | takes away all second factors |
| `generate-access-token --username NAME` | a token, shown once. `--token-name …`, `--scopes …`, `--raw` prints only the token |
| `delete --username NAME` | or `--email ADDRESS`, `--id N`. An account that owns repositories or packages, or is in an organisation, stays; **`--purge` deletes these too**, with organisations only they own, their issues and comments |
| `create-authorized-integration` | takes tokens another server signs for this person: `--username NAME --name … --issuer URL`, rules as `--claim-eq claim=value` (also `--claim-in`, `--claim-glob`, `--claim-glob-in`), `--description …`, `--scope …`, `--repo OWNER/NAME` |

Scopes are `all`, or `read:` or `write:` with one of `activitypub`, `admin`, `issue`, `misc`, `notification`, `organization`, `package`, `repository`, `user`, separated by commas: `write:repository,read:user`. `public-only` with them keeps a token to public things.

### Backup and repair

| command | what it does |
|---|---|
| `dump` | everything a server needs in one archive. `--file NAME`, or `-` for standard output; `--type` `zip` (usual), `tar`, `tar.gz`, `tar.zst`, `tar.xz`, `tar.bz2`; `--database sqlite3` or `postgres` writes for the other kind; `--tempdir FOLDER`; `--quiet`, `--verbose`; leave out with `--skip-repository`, `--skip-log`, `--skip-custom-dir`, `--skip-lfs-data`, `--skip-attachment-data`, `--skip-package-data`, `--skip-index`, `--skip-repo-archives`. **It holds all secrets.** [docs/backup.md](docs/backup.md) says how to put it back |
| `doctor check` | looks for what is wrong. `--list` names the checks; `--run NAME,…` does some (with `--default` the usual ones too), `--all` all; `--fix` repairs what can be |
| `doctor cleanup-commit-status` | deletes statuses of commits that say the same as the one before; `--dry-run` only counts, `--verbose` tells more, `--delete-chunk-size 1000` is how many go at once |
| `admin repo-sync-releases` | puts releases right that don't agree with git's tags |

### Runners for Actions

| command | what it does |
|---|---|
| `actions generate-runner-token` | what `forgejo-runner register` asks for; `--scope OWNER` or `OWNER/REPOSITORY` for a runner of theirs only |
| `forgejo-cli actions generate-secret` | a secret for the next one |
| `forgejo-cli actions register --secret …` | makes a runner known without asking anybody, for scripts; the same again changes it. Also `--secret-stdin`, `--secret-file FILE`; `--name …`, `--scope …`, `--labels a,b` or `--keep-labels`, `--version …`, `--ephemeral`. Prints the runner's UUID |

### Signing in from elsewhere

All begin with `admin auth`.

| command | what it does |
|---|---|
| `list` | the sources, with their numbers; `--vertical-bars`, `--min-width`, `--tab-width`, `--padding` and `--pad-char` shape the table |
| `add-oauth`, `add-ldap`, `add-ldap-simple`, `add-smtp` | a new one, with `--name …` |
| `update-oauth`, `update-ldap`, `update-ldap-simple`, `update-smtp` | changes what you name of the one with `--id N` |
| `delete --id N` | takes one away that nobody uses |

```sh
forgerbil admin auth add-oauth --name company --provider openidConnect --key ID --secret SECRET \
  --auto-discover-url https://login.example.org/.well-known/openid-configuration
forgerbil admin auth add-ldap --name staff --security-protocol ldaps --host ldap.example.org --port 636 \
  --bind-dn cn=reader,dc=example,dc=org --bind-password … --user-search-base ou=people,dc=example,dc=org \
  --user-filter '(&(objectClass=person)(uid=%s))' --email-attribute mail --username-attribute uid
```

<details><summary>All options</summary>

- **OAuth2 and OpenID Connect:** `--provider`, `--key`, `--secret`, `--auto-discover-url`, `--scopes`, `--icon-url`, `--skip-local-2fa`, `--allow-username-change`, `--attribute-ssh-public-key`. Own addresses: `--use-custom-urls true` with `--custom-auth-url`, `--custom-token-url`, `--custom-profile-url`, `--custom-email-url`, `--custom-tenant-id`. Who may in: `--required-claim-name`, `--required-claim-value`. Groups: `--group-claim-name`, `--admin-group`, `--restricted-group`, `--group-team-map`, `--group-team-map-removal`, `--dyn-group-maps`, `--dyn-group-maps-removal`, `--quota-group-claim-name`, `--quota-group-map`, `--quota-group-map-removal`.
- **LDAP, both kinds:** `--security-protocol` (`unencrypted`, `ldaps`, `starttls`), `--host`, `--port`, `--skip-tls-verify`, `--user-search-base`, `--user-filter`, `--admin-filter`, `--restricted-filter`, `--username-attribute`, `--firstname-attribute`, `--surname-attribute`, `--email-attribute`, `--public-ssh-key-attribute`, `--avatar-attribute`, `--allow-deactivate-all`, `--skip-local-2fa`, `--active` or `--not-active`, `--synchronize-users` or `--disable-synchronize-users`.
- **`add-ldap` besides:** `--bind-dn`, `--bind-password`, `--attributes-in-bind`, `--page-size`. **`add-ldap-simple` besides:** `--user-dn`.
- **SMTP:** `--host`, `--port`, `--auth-type` (`PLAIN`, `LOGIN`, `CRAM-MD5`), `--force-smtps`, `--skip-verify`, `--helo-hostname`, `--disable-helo`, `--allowed-domains`, `--skip-local-2fa`, `--active`.

</details>

### And the rest

| command | what it does |
|---|---|
| `admin sendmail --title … --content …` | a mail to everybody who may sign in; it asks first, `--force` doesn't |
| `generate secret SECRET_KEY` | a value for `app.ini`; also `INTERNAL_TOKEN`, `JWT_SECRET`. **Never change the `SECRET_KEY` of a server in use**: second factors and stored passwords can't be read without it |
| `embedded list [PATTERN …]`, `embedded view FILE` | the templates, languages and public files that came with it; `--include-vendored` also those of other projects |
| `embedded extract PATTERN …` | copies some out to be changed: `--custom` to where the server looks for yours, `--destination FOLDER` elsewhere; `--overwrite`, or `--rename` to keep the old one |

Not there: `dump-repo`, `restore-repo`, `migrate-storage`, `cert`. Taken for the sake of old scripts, without effect: `admin regenerate`, `manager logging release-and-reopen`, `--debug`, `--flat`, and `doctor`'s `--log-file` and `--color`.

## Replacing a Forgejo

There is nothing to convert by hand: Forgerbil opens the database, repositories and `app.ini` that are there. Stop Forgejo, start Forgerbil in its place; to go back, do the reverse. Forgejo carries on with what was written in between.

### Before

1. **The version has to be 14.0.2 or newer, up to 17.0.** A database older than 17.0.4 is made into 17.0.4's when Forgerbil first starts, as Forgejo itself would do it, in one step that is done or not done. From then on an older Forgejo can't use it any more: going back means Forgejo 17.0.4, or the database from before. With SQLite Forgerbil keeps that beside the new one (`forgejo.db.before-17.0.4-…`: delete it when all is well); **with PostgreSQL take a `pg_dump` first**. With `AUTO_MIGRATION = false` under `[database]` Forgerbil stops instead. A Forgejo older than 14.0.2 has to be brought to a newer one first, by its own instructions. (In December 2026 git.cons.io runs 16.0.7: that can be swapped directly.)
2. **The database has to be SQLite or PostgreSQL** (`DB_TYPE` in `app.ini`), not MySQL. `SSL_MODE` may be `disable`, `allow`, `prefer`, `require` (TLS, no certificate looked at), `verify-ca` or `verify-full` (one that is trusted, for that host; for an authority of your own set `SSL_CERT_FILE`). On another version or database Forgerbil stops at once and changes nothing.
3. **See what would be missed.** This only reads, and lists what your forge uses and Forgerbil doesn't serve yet.

   ```sh
   tools/swap-check.sh /path/to/forgejo.db                          # the PATH under [database] in app.ini
   tools/swap-check.sh "host=localhost dbname=NAME user=USER"       # PostgreSQL; the password in PGPASSWORD
   ```

   The settings are looked at the same way: this reads `app.ini`, says what in it Forgerbil can't do, and ends. (A storage in S3 that can't work is the one thing that stops it.)

   ```sh
   podman run --rm -v /path/to/app.ini:/var/lib/gitea/custom/conf/app.ini:ro docker.io/gerbil/forgerbil check
   ```

   Go on when both find nothing, or when you can live without what they say.
4. **Rehearse on a copy.** Stop Forgejo, copy its data (`cp -a`; with PostgreSQL also `pg_dump` into another database, named in the copy's `app.ini`), start Forgejo again, and do the steps below with the copy on another port. That copy is your backup too.

### The swap

`FORGEJO` and `DATA` stand for the name of your container and its volume or folder. For Forgejo's **rootless** image:

```sh
podman stop FORGEJO
podman run -d --name forgerbil --stop-timeout 60 --restart unless-stopped -p 127.0.0.1:3000:3000 -p 2222:2222 -v DATA:/var/lib/gitea \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges docker.io/gerbil/forgerbil
```

For Forgejo's **usual** image, which keeps everything in `/data`. Its SSH server runs as root, Forgerbil's doesn't: it gets the host keys, and a copy of `app.ini` that says so. Forgejo keeps its own and still works when you go back.

```sh
podman stop FORGEJO
podman run --rm -v DATA:/data docker.io/library/alpine:3.24 sh -c '
  chown 1000:1000 /data/ssh /data/ssh/ssh_host_*_key && cd /data/gitea/conf &&
  sed "/^SSH_LISTEN_PORT\|^START_SSH_SERVER\|^SSH_SERVER_HOST_KEYS/d; s|^\[server\]|&\nSTART_SSH_SERVER = true\nSSH_LISTEN_PORT = 2222\nSSH_SERVER_HOST_KEYS = /data/ssh/ssh_host_ed25519_key,/data/ssh/ssh_host_ecdsa_key,/data/ssh/ssh_host_rsa_key|" app.ini > forgerbil.ini &&
  chown 1000:1000 forgerbil.ini && chmod 600 forgerbil.ini'
podman run -d --name forgerbil --stop-timeout 60 --restart unless-stopped -p 127.0.0.1:3000:3000 -p 22:2222 -v DATA:/data \
  -e FORGERBIL_CONFIG=/data/gitea/conf/forgerbil.ini \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges docker.io/gerbil/forgerbil
```

For a Forgejo **installed without a container**, the same rules apply (tried there and back with PostgreSQL on `localhost` and Forgejo's built-in SSH server):

- every folder that `app.ini` names is mounted at the same path as outside, `-v /var/lib/forgejo:/var/lib/forgejo` for example, and `app.ini` itself with `:ro`;
- `FORGERBIL_CONFIG` says where `app.ini` is;
- a PostgreSQL that `app.ini` looks for at `localhost` is only found with `--network host` instead of `-p`; `-e FORGERBIL_LISTEN=inet4:127.0.0.1:3000` then keeps the pages behind the proxy;
- the same goes for a mail server at `localhost` (`[mailer]`), and `PROTOCOL = sendmail` or `smtp+unix` doesn't work from the container: there is no sendmail in it;
- the server runs as the user who owns the files: `--user UID:GID`, and with rootless podman `--userns keep-id:uid=UID,gid=GID` as well. When UID isn't 1000, git over SSH needs to know that user: mount a file with the line `gitea:x:UID:GID::/:/bin/sh` (the name in `RUN_USER`) with `-v FILE:/etc/passwd:ro`.

Use the ports Forgejo had (the first number of each `-p`), and the proxy in front needs no change: addresses, links, access tokens, SSH keys and the host key stay the same, so git asks nobody anything. People sign in once more. Settings given as `FORGEJO__section__KEY` in the environment count before those in `app.ini`, as with Forgejo.

**Git over SSH** is served by OpenSSH inside the container, when `START_SSH_SERVER = true` in `app.ini` (as in the rootless image), at `SSH_LISTEN_PORT`, for the user `BUILTIN_SSH_SERVER_USER` (or `RUN_USER`). That user has to exist in the image: `git`, `gitea`, `forgejo` and `gogs` do. If your host's own `sshd` runs `forgejo serv` instead, that way isn't supported: let Forgerbil have a port. Not supported either: certificates and the proxy protocol.

Then look: `podman logs forgerbil` says `listening on` and `git over SSH at port`, `/api/healthz` answers 200, and signing in, a repository's page, `git clone` and `git push` work both ways.

### Going back

```sh
podman stop forgerbil
podman start FORGEJO
```

If Forgerbil changed the tables of an older Forgejo at its first start, `FORGEJO` has to be a 17.0.4 now. To go back to the older one, put the database from before in its place; what was written since is lost then.

Before `podman start`, delete the folder `indexers/issues.bleve` in Forgejo's data folder (`APP_DATA_PATH`; in the rootless image `/var/lib/gitea/data`): Forgejo makes it anew when it starts. It is the index of its search, which Forgerbil doesn't keep up; with the old one Forgejo doesn't find issues that were written in between. Nothing else is in it.

If SSH keys were added or removed in between and Forgejo uses OpenSSH (its usual image does, the rootless one doesn't), run `forgejo admin regenerate keys` once as its user: it keeps a list of keys in a file, which Forgerbil doesn't write.

**Never run both on the same data at once.** Take care that no service manager starts the other one again.

### Moving git.cons.io

[docs/migrate-git.cons.io.md](docs/migrate-git.cons.io.md) is the whole move as a list of steps: checks, a trial on a copy, the swap, and two ways back. It fits any Forgejo that was installed without a container, with PostgreSQL on the same machine.

## Speed

`tools/measure.py`, both servers on one desktop computer:

| | Forgejo | Forgerbil |
|---|---|---|
| a repository's home page | 266 a second | 483 a second |
| the sign-in page | 6400 a second | 2646 a second |
| memory after that | 286 MB | 89 MB |

## Working on it

`make doc` writes the manual ([docs](docs/README.md)) as a site into `build/doc`; a server shows the same under *Help*.

- `src/template/`: Go's text/template and html/template. `src/server/`: the server.
- [AGENTS.md](AGENTS.md) says what each module does, how the tests work, and the rules and traps. Despite the name it is for people too.
- The comparison tests need a reference Forgejo at `localhost:3017` with test data (`test/data/`). How to set that one up isn't scripted yet.
- What any Gerbil program could use goes into Gerbil's standard library instead, as `:std/text/diff` did.

## License

GPL-3.0-or-later, like Forgejo, whose templates, styles and scripts it shows and whose behaviour it ports. [LICENSES](LICENSES/README.md) lists what comes from elsewhere. Forgerbil is not made or endorsed by the Forgejo project.
