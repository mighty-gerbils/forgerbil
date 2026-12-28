# A container as a service

With systemd the container starts with the machine, starts again when it fails, and writes to the journal. It runs as you, without root: podman makes a service of your own out of one file. For that it needs podman 4.4 or later.

A [package](../README.md#a-package) brings its service along, so this page is for the [container](../README.md#a-container) only.

## The file

Save this as `~/.config/containers/systemd/forgerbil.container`:

```systemd
[Unit]
Description=Forgerbil

[Container]
Image=docker.io/gerbil/forgerbil:latest
ContainerName=forgerbil
PublishPort=127.0.0.1:3000:3000
PublishPort=127.0.0.1:2222:2222
Volume=forge:/var/lib/gitea
ReadOnly=true
Tmpfs=/tmp
DropCapability=all
NoNewPrivileges=true
PodmanArgs=--stop-timeout=60

[Service]
Restart=always
RestartSec=5
TimeoutStartSec=900
TimeoutStopSec=90

[Install]
WantedBy=default.target
```

It says the same as the `podman run` in the README. The first start gets the image, so it may take up to 15 minutes (`TimeoutStartSec`). A stop lets pushes, mails and webhooks end first, for a minute at most.

## Starting it

```sh
mkdir -p ~/.config/containers/systemd  # before you save the file
podman rm -f forgerbil                 # if podman run made one
systemctl --user daemon-reload         # after every change of the file
systemctl --user start forgerbil
loginctl enable-linger                 # run without you signed in
```

Without the last line it starts when you sign in and ends when you sign out.

`systemctl --user enable` isn't needed, and fails: `WantedBy` in the file does that already.

If the server is new, go on with [the first page](../README.md#the-first-page). If you began with `podman run`, everything is as it was: the data is in the volume `forge`.

## Looking after it

| | |
|---|---|
| is it running? | `systemctl --user status forgerbil` |
| what does it say? | `journalctl --user -u forgerbil -f` |
| after a change of `app.ini` | `systemctl --user restart forgerbil` |
| stop it | `systemctl --user stop forgerbil` |
| a [command](../README.md#the-command-line) | `podman exec forgerbil forgerbil admin user list` |

Stopping removes the container, not the volume.

## Settings in the file

What you gave `podman run` with `-e` goes below `[Container]`, a line for each:

```systemd
Environment=FORGEJO__server__ROOT_URL=https://code.example.org/
```

Passwords are better kept in a file that only you can read (`chmod 600`):

```systemd
EnvironmentFile=%h/.config/forgerbil.env
```

## A new release

Make a [backup](backup.md), then:

```sh
podman pull docker.io/gerbil/forgerbil
systemctl --user restart forgerbil
```

To stay with one release, name it in the file: `Image=docker.io/gerbil/forgerbil:VERSION`.

Podman can also do it by itself, once a day: add `AutoUpdate=registry` below `[Container]` and run `systemctl --user enable --now podman-auto-update.timer`. Nobody makes a backup for you then.

## When it doesn't start

- **`Unit forgerbil.service not found`**: podman couldn't read the file. This says why: `/usr/lib/systemd/user-generators/podman-user-generator --user --dryrun`.
- **`Failed to connect to bus`**: you became this user with `su` or `sudo`. Sign in as them by SSH, or use `machinectl shell USER@`.
- **`address already in use`**: another program has port 3000 or 2222. Change the number in the middle: `PublishPort=127.0.0.1:3001:3000`.

## For the whole machine

As root, save the file in `/etc/containers/systemd/`, with `WantedBy=multi-user.target`, and leave out `--user` and `loginctl`. Root has volumes of its own: a volume `forge` you made as yourself isn't there.
