# Storage

| what | where |
|---|---|
| database | the file `PATH` under `[database]`, or PostgreSQL |
| repositories and wikis | `ROOT` under `[repository]`, always a folder on this machine |
| everything else | below `APP_DATA_PATH` under `[server]`, or in S3 |

"Everything else" has these areas: `attachments`, `lfs`, `avatars`, `repo-avatars`, `packages`, `actions_log`, `actions_artifacts`.

## In S3

Any server that speaks S3 will do. For all areas at once:

```ini
[storage]
STORAGE_TYPE = minio
MINIO_ENDPOINT = s3.example.org
MINIO_ACCESS_KEY_ID = …
MINIO_SECRET_ACCESS_KEY = …
MINIO_BUCKET = forge
MINIO_LOCATION = eu-north-1
MINIO_USE_SSL = true
```

The word `minio` stands for S3 of any kind. One area only, with the rest in folders:

```ini
[storage.packages]
STORAGE_TYPE = minio
MINIO_ENDPOINT = s3.example.org
…
```

- `SERVE_DIRECT = true` sends whoever fetches a file straight to S3, with an address that is good for a short while. Pictures always come from this server.
- `MINIO_BUCKET_LOOKUP` is `auto`, `dns` or `path`: how the bucket is named in addresses.
- The key has to be here or in the environment (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`). A role of the machine isn't asked for.

If the bucket can't work, the server says why and doesn't start: it would otherwise write new files where the old ones aren't.

## Moving files there

There is no command for it (Forgejo's `migrate-storage`). Stop the server, copy each area's folder into the bucket under the area's name with a tool for S3, and then change `app.ini`:

```sh
rclone copy DATA/packages s3:forge/packages
```

`DATA` is `APP_DATA_PATH`. Look into `app.ini` first: a section of its own, such as `[attachment]` with `PATH`, may say another folder.

`forgerbil doctor check --run storages` tells what is missing in folders; in S3 it doesn't look.
