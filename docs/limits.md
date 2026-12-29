# Search, quota and other limits

## Searching all code

Off at first, because the index takes room, about as much as the code:

```ini
[indexer]
REPO_INDEXER_ENABLED = true
REPO_INDEXER_EXCLUDE = **.min.js, vendor/**
MAX_FILE_SIZE = 1048576
```

Then **Explore → Code** searches all repositories somebody may read, and an organisation's or person's page all of theirs. The first time the server needs a while to read everything. `REPO_INDEXER_REPO_TYPES` says which kinds are read: `sources,forks,mirrors,templates`.

Without it each repository can still be searched on its own page, and issues everywhere.

## Quota

How much each person or organisation may keep:

```ini
[quota]
ENABLED = true

[quota.default]
TOTAL = 2 GiB
```

That is for everybody who has no group of their own. More precise rules are made by [the API](api.md), as an administrator: a **rule** limits the sum of some subjects, a **group** has rules, and people are put into groups.

```sh
api=https://code.example.org/api/v1/admin
post() { curl -H "Authorization: token TOKEN" -H "Content-Type: application/json" -d "$2" "$api/$1"; }
post quota/groups '{"name": "large", "rules": [
  {"name": "20-gb-of-git", "limit": 20000000000, "subjects": ["size:git:all"]},
  {"name": "no-packages", "limit": 0, "subjects": ["size:assets:packages:all"]}]}'
post users/ada/quota/groups '{"groups": ["large"]}'
```

Subjects are `size:all`; `size:repos:all`, `:public`, `:private`; `size:git:all`, `size:git:lfs`; `size:assets:all`, `size:assets:attachments:all` (`:issues`, `:releases`), `size:assets:artifacts`, `size:assets:packages:all`. A limit is in bytes, `-1` is none. `DEFAULT_GROUPS` under `[quota]` names the groups of whoever has none.

Somebody over their limit can still read and delete, but not push or upload. **Settings → Storage overview** shows people where they are.

## Other limits

| setting | usual | |
|---|---|---|
| `[repository] MAX_CREATION_LIMIT` | `-1` | repositories each |
| `[attachment] MAX_SIZE` | `2048` | MB for one file in an issue or release; `0` is any |
| `[repository.upload] FILE_MAX_SIZE` | `50` | MB for one file uploaded into the code by the pages; `0` is any |
| `[server] LFS_MAX_FILE_SIZE` | `0` | bytes for one large file; `0` is any |
| `[packages] LIMIT_TOTAL_OWNER_SIZE` | `-1` | all packages of one owner |
| `[api] MAX_RESPONSE_ITEMS` | `50` | of one list |

How often somebody may ask is limited by [the proxy](proxy.md).
