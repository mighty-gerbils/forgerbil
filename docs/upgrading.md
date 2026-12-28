# A new release

[Releases](https://git.cons.io/mighty-gerbils/forgerbil/releases) say what changed. Take them soon: some close holes.

1. **Make a [backup](backup.md)**: `forgerbil dump --type tar.zst --file forge.tar.zst`.
2. Put the new program in place of the old:

   | installed as | |
   |---|---|
   | a package | download the new file and install it as you did the first; then `systemctl restart forgerbil` |
   | a container | `podman pull docker.io/gerbil/forgerbil`, then `podman rm -f forgerbil` and the same `podman run` as before; as a [service](service.md), `podman pull` and `systemctl --user restart forgerbil` |
   | a program | stop it, unpack the new one, start that |

3. Look: the log says `listening on`, `/api/healthz` answers 200, and `forgerbil doctor check` finds nothing.

Restarting lets pushes, mails and webhooks under way end first; give it up to a minute (`--stop-timeout 60`).

## The database

If a release needs other tables it makes them when it starts, in one step that is done or not done. SQLite's file is copied first (`….before-…`); with PostgreSQL take a `pg_dump`. `AUTO_MIGRATION = false` under `[database]` lets you do it yourself: `forgerbil migrate`.

Forgerbil keeps Forgejo 17's tables, so between its releases there is mostly nothing to do. An older Forgejo's database (14.0.2 and later) is brought up the first time: see [Replacing a Forgejo](../README.md#replacing-a-forgejo).

## Going back

Start the old program again. If the new one changed the tables, put the database from before in its place.

## Your own templates

Compare those in `custom/templates` with the new ones, `forgerbil embedded view templates/…`: an old one may lack what a page needs now.
