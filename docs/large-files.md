# Large files

git keeps every version of every file in every clone. For pictures, models and recordings use Git LFS: the repository then has only a small note for each, and the file itself is fetched when it is needed.

```sh
git lfs install                       # once
git lfs track '*.psd'
git add .gitattributes picture.psd
git commit -m "A picture"
git push
```

It has to be on: `LFS_START_SERVER = true` under `[server]` in `app.ini`. The first page of a new server offers it.

Over SSH git fetches the files by HTTPS all the same, without asking for a password.

**Locks** keep two people from changing a file that can't be merged: `git lfs lock picture.psd`, `git lfs unlock picture.psd`. **Settings → LFS** lists files and locks, and finds notes whose file is missing.

Repositories that are [brought here](mirrors.md) bring their large files along when you tick *LFS*, and mirrors do so each time.

For administrators: `LFS_MAX_FILE_SIZE` limits one file, [a quota](limits.md#quota) all of somebody's, and [Storage](storage.md) says where they are kept.
