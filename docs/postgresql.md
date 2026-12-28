# PostgreSQL

SQLite is the usual choice: one file, nothing to look after, and quick enough for a team. Take PostgreSQL when many people work at once, or because you run one anyway.

```sql
CREATE ROLE forgerbil LOGIN PASSWORD 'something long';
CREATE DATABASE forgerbil OWNER forgerbil TEMPLATE template0 ENCODING 'UTF8';
```

Choose it on the first page, or write:

```ini
[database]
DB_TYPE = postgres
HOST = 127.0.0.1:5432
NAME = forgerbil
USER = forgerbil
PASSWD = `something long`
SSL_MODE = disable
```

Backquotes keep a password with `#` or `;` in it whole. The tables are made at the first start.

## TLS to the database

| `SSL_MODE` | |
|---|---|
| `disable` | none: right for the same machine |
| `allow`, `prefer` | if the server has it |
| `require` | always, without looking at the certificate |
| `verify-ca` | the certificate has to be a trusted one |
| `verify-full` | and for this host: the choice over a network |

For an authority of your own set `SSL_CERT_FILE` in the environment.

## From SQLite to PostgreSQL

`forgerbil dump --database postgres` writes the database as SQL for the other kind. Put that into an empty database, change `[database]`, and start. [Backups](backup.md#putting-it-back) has the steps. Try it on a copy first.

## Not there

MySQL. A second server for reading (`HOST_REPLICA`) isn't asked.
