# Settings

Everything the server can be told is in one file, `app.ini`, in Forgejo's form. A Forgejo's own `app.ini` works as it is.

## Where it is

| installed as | file |
|---|---|
| a package | `/var/lib/forgerbil/custom/conf/app.ini` |
| a container | `/var/lib/gitea/custom/conf/app.ini`, in the volume |
| a program | `~/.local/share/forgerbil/custom/conf/app.ini` |

The first page writes it. **After a change restart the server.** [More about finding it](../README.md#settings-which-app-ini).

```ini
APP_NAME = Our code

[server]
ROOT_URL = https://code.example.org/

[service]
DISABLE_REGISTRATION = true
```

Each setting can also come from the environment, and then counts before the file: `FORGEJO__server__ROOT_URL=https://code.example.org/`. A `.` in a section's name is written `_0X2E_`, a `-` `_0X2D_`.

```sh
forgerbil check        # says which settings Forgerbil can't do; changes nothing
```

The server says the same when it starts. A few settings can also be changed at **Site administration → Configuration → Settings**, without a restart.

## The address

`ROOT_URL` under `[server]` is what people type, with `https://`. It is in every link, mail and sign-in. Where the server listens is another matter: the environment's `FORGERBIL_LISTEN` says it, `127.0.0.1:3000` if nothing does. `HTTP_PORT` isn't looked at.

`LANDING_PAGE` is what visitors see first: `home`, `explore`, `organizations`, `login`, or an address here, `/guild`.

## Who gets in

Under `[service]`:

| setting | usual | |
|---|---|---|
| `DISABLE_REGISTRATION` | `false` | only administrators make accounts |
| `ALLOW_ONLY_EXTERNAL_REGISTRATION` | `false` | new accounts only by [another service](sign-in-services.md) |
| `REQUIRE_SIGNIN_VIEW` | `false` | nobody sees anything without signing in, this help included |
| `REGISTER_EMAIL_CONFIRM` | `false` | a new account has to answer a mail; needs [mail](mail.md) |
| `REGISTER_MANUAL_CONFIRM` | `false` | an administrator lets each new account in |
| `EMAIL_DOMAIN_ALLOWLIST` | | only addresses of these domains |
| `ENABLE_CAPTCHA` | `false` | a picture to read when registering |
| `DEFAULT_USER_VISIBILITY` | `public` | or `limited`, `private` |
| `DEFAULT_ALLOW_CREATE_ORGANIZATION` | `true` | |

**An open server gets visits from robots that register.** Use at least the captcha and confirmation by mail.

Under `[security]`:

| setting | usual | |
|---|---|---|
| `GLOBAL_TWO_FACTOR_REQUIREMENT` | `none` | `admin` or `all`: they get no further without a second factor |
| `MIN_PASSWORD_LENGTH` | `8` | |
| `PASSWORD_CHECK_PWN` | `false` | asks a service on the internet whether a password is known to thieves; only the beginning of its hash goes there |
| `LOGIN_REMEMBER_DAYS` | `31` | |
| `DISABLE_GIT_HOOKS` | `true` | leave it so: who may write a git hook may do on the machine what the server may |
| `SECRET_KEY`, `INTERNAL_TOKEN` | | made at the first start. **Never change `SECRET_KEY`**, and [keep it](backup.md) |

## Repositories

Under `[repository]`:

| setting | usual | |
|---|---|---|
| `ROOT` | | the folder they are in |
| `DEFAULT_BRANCH` | `main` | |
| `DEFAULT_PRIVATE` | `last` | `private`, `public`, or what somebody chose last |
| `FORCE_PRIVATE` | `false` | |
| `MAX_CREATION_LIMIT` | `-1` | how many each may own; `-1` is any number |
| `ENABLE_PUSH_CREATE_USER`, `ENABLE_PUSH_CREATE_ORG` | `false` | pushing to an address that isn't there makes the repository |
| `DISABLED_REPO_UNITS` | | parts nobody gets, `repo.wiki, repo.projects` |
| `DISABLE_HTTP_GIT` | `false` | git by SSH only |

`[attachment]` limits files in issues: `MAX_SIZE` (2048 MB), `MAX_FILES`, `ALLOWED_TYPES`.

## How it looks

`APP_NAME` is the name in titles and mails. Under `[ui]`, `DEFAULT_THEME` is `forgejo-auto`, which follows the visitor's system; `forgejo-light` and `forgejo-dark` don't.

Your own files go into the folder `custom` beside `conf`:

| | |
|---|---|
| `custom/public/assets/img/logo.svg`, `favicon.svg` | the logo |
| `custom/templates/custom/header.tmpl` | what each page has in its head |
| `custom/templates/home.tmpl` | your own front page |
| `custom/public/robots.txt` | what search engines are told |

`forgerbil embedded list` names all files that come with the server, `forgerbil embedded extract --custom PATTERN` copies one to where it can be changed. A changed template has to be looked at again after each new release.

## Tasks

What is done by itself, such as fetching mirrors or cleaning up, has a section `[cron.NAME]` with `ENABLED` and `SCHEDULE`. **Site administration → Dashboard** starts one now, **Monitoring → Cron tasks** lists them. Off until you switch them on:

```ini
[cron.git_gc_repos]
ENABLED = true
SCHEDULE = @every 72h
```

## Sessions

People stay signed in over a restart. `[session] SESSION_LIFE_TIME` is how long without a visit, in seconds. `PROVIDER = memory` forgets everybody at each start.

## The log

One line for each request and event, to standard output only: `journalctl -u forgerbil`, or `podman logs forgerbil`. Files and levels under `[log]` have no effect.
