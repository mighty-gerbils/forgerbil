# Security

A forge holds what people build and the keys to publish it. So here a hole goes before a feature, and where Forgejo's way and the safe way differ, we take the safe one and [write down the difference](../AGENTS.md#not-there-yet-and-what-differs).

## How to report a hole in Forgerbil

Not as an issue: everybody reads those. Sign in at git.cons.io, open [Forgerbil's page Security](https://git.cons.io/mighty-gerbils/forgerbil/security) and choose "Report a vulnerability". Only you and the administrators of the repository see what you write. We answer there, and when the repair is out we publish an advisory, with your name if you like. The page is there.

Your own repositories have the same page. An administrator of the repository switches the reports on there; they are off to begin with.

## What we do before each release

1. **Others' holes are looked for in our code.** Forgerbil does what Forgejo does, so it can make the same mistakes. `tools/advisories.py` lists every flaw published for Gitea, Forkejo and Forgejo that nobody has held against our code yet; each is read, tried on our own code by hand, and repaired where we lack something. [`data/advisories.txt`](../data/advisories.txt) has all that were looked at: 328 on 2026-12-30. One, GHSA-8qw8, has no details published, so nobody can say.
2. **What must not work is tried.** The scripts `test/pages/*-refusals.py` do what an attacker would: more than 6,000 tries, on SQLite and on PostgreSQL. A hole that is closed gets a try that fails without the repair, where a script can reach it.
3. **What must work is compared with Forgejo**, answers and database rows, so that a repair doesn't break something else unseen.

Each release's notes say what that release closed. v0.3.3 closed holes in approvals (stale ones and ones given before a pull request was led to another branch no longer count), in Actions (runs of strangers wait for approval again when trust is taken back), in accounts (a closed one can't switch itself on again; linking another service goes by a checked address), and in visibility (a repository or issue made private stops being served as public at once).

## How it is built

- **Rights are asked in one place.** What somebody may do in a repository is decided by one function, with their teams and the limits of their token in it. What somebody can't see is the same as what isn't there.
- **Strangers' data is limited**: size, number, depth and time, for archives, packages, workflows, Markdown and patterns. One text can't hold up the server.
- **Requests to other servers** (webhooks, mirrors, migrations): the name is looked up, all its addresses are checked, and the connection goes to exactly those. A redirect is checked anew or refused.
- **Programs are started without a shell**, their arguments one by one. Strangers' HTML goes through a list of what is allowed.
- **Second factors** can't be guessed or used twice, a new password ends all sessions, and a deactivated account stays out by every way in.
- **The container** needs no root, no capabilities and no writable system; the packages' service is shut in the same way.

## What we don't promise

- Nobody from outside has examined this code yet. It is new, and few servers run it.
- What Forkejo knows and hasn't published yet, we can't know either.
- Some things stay as Forgejo has them: a changed password doesn't end access tokens and SSH keys; a mirror over SSH trusts the first key it sees of the other server.

## Your part

- Put a proxy with TLS in front, and open the server to others only after the first page is filled in.
- Keep `DISABLE_GIT_HOOKS = true`: who may write a git hook may do on the machine what the server may.
- Let runners for Actions run on another machine, in containers.
- Take new releases soon.
