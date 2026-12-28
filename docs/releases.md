# Releases

A release is a tag with a title, a text and files.

## Making one

**Releases → New release**: name a tag that is there, or a new one and the branch it is made on. Drop files into the box to attach them; an attachment can also be an address elsewhere. **Save draft** keeps it to those who may write; *Mark as pre-release* leaves it out of what is *latest*.

```sh
git tag -a v1.2.0 -m "Search is faster" && git push origin v1.2.0
```

makes a tag, which appears under **Tags** and can become a release there.

From a script:

```sh
fj release create "Version 1.2" --tag v1.2.0 --attach tools.tar.gz
```

or by [the API](api.md#a-release-with-a-file).

## Addresses that stay

| | |
|---|---|
| `/ada/tools/releases/latest` | the page of the newest one |
| `/ada/tools/releases/download/v1.2.0/tools.tar.gz` | a file |
| `/ada/tools/archive/v1.2.0.tar.gz` | the source at that tag; also `.zip` |
| `/ada/tools/releases.rss`, `.atom` | a feed |

**Settings → Tags** keeps others from making or moving tags: see [Protecting branches and tags](repositories.md#protecting-branches-and-tags).
