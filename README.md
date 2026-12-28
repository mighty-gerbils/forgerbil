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

- **Others' holes are looked for in our own code.** Forgerbil does what Forgejo does, so it could make the same mistakes. All flaws published for Gitea, Forkejo and Forgejo were held against our code, 302 by December 27, 2026, and what we lacked is repaired. New ones are looked at before each release.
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
| Commands | Forgejo's own, `dump` for backups among them ([docs/backup.md](docs/backup.md)) |
| Quota | rules and groups, by the API |
| Mails | about issues, pull requests, reviews and releases, to who follows them |
| Administration | accounts, organisations, repositories, webhooks for all, notices, reported content, tasks done by themselves; by page and API |
| Languages | all of Forgejo's own, for pages and mails |

**Not there yet:** federation, signing in with Twitter or PAM, and the commands `dump-repo`, `restore-repo` and `migrate-storage`. An address it doesn't know is a 404, though Forgejo's pages link to it. [AGENTS.md](AGENTS.md) has the whole list, and every known difference from Forgejo.

## Try it

You need Linux, `podman` and `git`; everything is built in containers.

**1. Get the image.** For x86-64 it is a file of each [release](https://git.cons.io/mighty-gerbils/forgerbil/releases): `podman load < forgerbil-…-linux-amd64.tar.gz`, and go on with 2.

Or build it. Gerbil from source first (needed once; half an hour with `--build-arg JOBS=16`, longer with the usual 8), then the program and its image. The pages are taken out of Forgejo's own image.

```sh
git clone https://git.cons.io/mighty-gerbils/forgerbil.git && cd forgerbil
podman build -t localhost/forgerbil-gerbil -f Containerfile.gerbil .
tools/image.sh
```

**2. Start it.** Data, database and settings go into the volume `forge`:

```sh
podman volume create forge
podman run -d --name forgerbil --stop-timeout 60 -p 127.0.0.1:3000:3000 -p 127.0.0.1:2222:2222 -v forge:/var/lib/gitea \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges localhost/forgerbil:latest
```

**3. Fill in the page** at <http://localhost:3000>: SQLite or PostgreSQL, the address, and an administrator under the last heading. Whoever comes first decides, so do it before others can reach the server.

Without a page, for scripts: settings by the environment (`FORGEJO__section__KEY`, as for Forgejo's own image), and accounts from the shell.

```sh
podman run -d --name forgerbil --stop-timeout 60 … -e FORGEJO__security__INSTALL_LOCK=true -e FORGEJO__server__ROOT_URL=https://code.example.org/ localhost/forgerbil:latest
podman exec forgerbil forgerbil admin user create --admin --username me --password 'change-Me-1' --email me@example.test
```

`podman exec forgerbil forgerbil help` lists the commands. They are called and answer as Forgejo's do, and `forgejo` is another name for the same program, so scripts written for Forgejo find it.

`podman logs forgerbil` shows what it does.

TLS, rate limits and a firewall aren't its work: before it faces the internet, put a reverse proxy in front.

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
   podman run --rm -v /path/to/app.ini:/var/lib/gitea/custom/conf/app.ini:ro localhost/forgerbil check
   ```

   Go on when both find nothing, or when you can live without what they say.
4. **Rehearse on a copy.** Stop Forgejo, copy its data (`cp -a`; with PostgreSQL also `pg_dump` into another database, named in the copy's `app.ini`), start Forgejo again, and do the steps below with the copy on another port. That copy is your backup too.

### The swap

`FORGEJO` and `DATA` stand for the name of your container and its volume or folder. For Forgejo's **rootless** image:

```sh
podman stop FORGEJO
podman run -d --name forgerbil --stop-timeout 60 --restart unless-stopped -p 127.0.0.1:3000:3000 -p 2222:2222 -v DATA:/var/lib/gitea \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges localhost/forgerbil:latest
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
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges localhost/forgerbil:latest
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

- `src/template/`: Go's text/template and html/template. `src/server/`: the server.
- [AGENTS.md](AGENTS.md) says what each module does, how the tests work, and the rules and traps. Despite the name it is for people too.
- The comparison tests need a reference Forgejo at `localhost:3017` with test data (`test/data/`). How to set that one up isn't scripted yet.
- What any Gerbil program could use goes into Gerbil's standard library instead, as `:std/text/diff` did.

## License

GPL-3.0-or-later, like Forgejo, whose templates, styles and scripts it shows and whose behaviour it ports. [LICENSES](LICENSES/README.md) lists what comes from elsewhere. Forgerbil is not made or endorsed by the Forgejo project.
