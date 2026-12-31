# What differs from Forgejo

Forgerbil does what Forgejo 17.0.4 does, and is compared with it page by page, answer by answer and row by row. This page has what you may notice. [The whole list](../AGENTS.md#not-there-yet-and-what-differs) has everything we know of.

## Not there

- **Federation** (following and starring between servers).
- **Signing in** with Twitter, Apple or PAM. Forgejo has no Apple either.
- **MySQL.**
- The commands `dump-repo`, `restore-repo`, `migrate-storage` and `cert`. Forgejo's own `restore-repo` can make a private repository public: look at it right after.
- A pull request from a fork that is brought from another server gets no branch here: it is named `owner:branch`. One brought by version 0.3.2 or earlier, or by Forgejo, still has a branch `owner/branch` here that its author moves: close it or delete that branch.
- **TLS, certificates and compression**: [a proxy's work](proxy.md). So are limits on how often somebody may ask.
- **A place below a path**, `https://example.org/code/`: it needs [an address of its own](proxy.md#a-name-of-its-own).
- A log in files; it goes to standard output.
- `forgejo serv` for a machine's own `sshd`: Forgerbil [has one of its own](ssh.md).

`forgerbil check` says which of your settings are concerned.

## Stricter

Where Forgejo's way and the safe way differ, we take the safe one:

- Somebody who may not see a repository, organisation or issue isn't told in any way that it exists.
- A new password ends all other sessions.
- Codes of a second factor are counted when they are wrong, and good only once.
- What a job runs for somebody's fork gets no secrets, whoever started it.
- A token for some repositories changes nothing in others.
- Requests to other servers go only to addresses that were looked up and checked, one redirect at a time.
- Texts, files and lists from strangers have limits in size and time.
- Mistakes that Forgejo answers with an error 500 are said, and nothing is changed.

## Besides

- [Private reports of holes](private-reports.md), and advisories.
- This manual in the server itself.
- `forgerbil check`; dumps that say what they lack; a dump while the server runs.
- The program starts anywhere without a container: one file, and the pages beside it.

## The same

Tables, folders, `app.ini`, addresses, the API, webhooks' contents, headers called `X-Forgejo-…`, and the names in `.forgejo/`. So [going back to Forgejo](../README.md#going-back) is possible at any time.
