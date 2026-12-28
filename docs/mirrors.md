# Mirrors and moving here

## Bringing a repository here

**＋ → New migration**, and choose where it is now.

- **Any git server** gives the code, its branches and tags, and the wiki.
- **GitHub, GitLab, Forgejo, Gitea, Gogs, GitBucket, OneDev, Codebase, Pagure and Bitbucket** also give issues, pull requests, labels, milestones and releases. That needs an access token of the other service in most cases, and always to read what is private.

Comments keep the name of who wrote them there. They are linked to an account here only if it signs in by that same service.

It goes on by itself when you leave the page.

## Pulling from another server

Tick *This repository will be a mirror* on the same page. The copy here then can't be written to and follows the original: every eight hours, or as often as its settings say, ten minutes at the least. **Synchronize now** in the settings does it at once.

Only a new repository can become one. To end it, use *Convert to regular repository* in the settings.

## Pushing to another server

In the settings under *Mirror settings*, **Add push mirror**: an address, a name and a token of the other server, or SSH. With SSH a key is made; give its public half to the other server as a deploy key that may write.

*Sync when commits are pushed* sends every push on at once. All branches and tags go, unless you name some in the *branch filter* (`main, release/*`). **What the other server has besides is deleted there.**

## For administrators

Only public addresses are asked. For servers in your own network set `ALLOW_LOCALNETWORKS = true` under `[migrations]`, or name them in `ALLOWED_DOMAINS`. `DISABLE_MIGRATIONS` under `[repository]` and `ENABLED` under `[mirror]` switch all of this off.
