# Wikis

Each repository has a wiki, unless its owner took it away in the settings. Who can write to the repository can write there; the settings can open it to everybody who is signed in.

Pages are Markdown. A page `_Sidebar` is shown beside all the others, `_Footer` below them. `[[Another page]]` links to one.

It is a git repository of its own, beside the other:

```sh
git clone https://code.example.org/ada/tools.wiki.git
```

A page is a file, its name with `-` for each blank: `First-steps.md`. Pushing changes the pages.

If your wiki is elsewhere, the repository's settings have a place for its address.
