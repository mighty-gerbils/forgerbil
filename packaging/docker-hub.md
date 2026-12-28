# Forgerbil

**Your own home for git.** Repositories, issues, pull requests, reviews, releases, wikis, packages and Actions, in one container, on SQLite or PostgreSQL.

Forgerbil is Forgejo 17's server written anew in [Gerbil Scheme](https://cons.io): the same pages, API, data and commands. If you know Forgejo or Gitea, you know Forgerbil.

## Start it

```sh
docker run -d --name forgerbil --stop-timeout 60 \
  -p 127.0.0.1:3000:3000 -p 127.0.0.1:2222:2222 -v forge:/var/lib/gitea \
  --read-only --tmpfs /tmp --cap-drop all --security-opt no-new-privileges \
  gerbil/forgerbil
```

Open <http://localhost:3000>, fill in the first page, and push something. **Whoever comes first decides**, so do that before others can reach the server.

With Podman, the same words and `docker.io/gerbil/forgerbil`.

## Why this one

- **Security first.** A hole goes before a feature. We held 303 flaws published for Gitea, Forkejo and Forgejo against our own code, and repaired what we lacked.
- **Shut in by default.** No root, no capabilities, no writable system: the command above is all it needs.
- **Move in, and out again.** It uses Forgejo's own tables, repositories and `app.ini`. Stop Forgejo, start Forgerbil on the same data. Going back to Forgejo 17 works the same way.
- **Compared with the original.** Tests do the same things to both servers and compare pages, answers and database rows.
- **In daily use** by the people who make it.

## What's in it

- **Code:** git over HTTP and SSH, LFS, mirrors, protected branches, signed commits, code search
- **Working together:** issues, pull requests, reviews, projects, wikis, organisations and teams
- **Actions:** workflows run by Forgejo's own runner
- **Packages:** container images, npm, PyPI, Maven, Cargo, Debian, Alpine, RPM and more
- **Signing in:** passwords, second factors, security keys, LDAP, OpenID Connect, GitHub, Google and others
- **REST API:** Forgejo's own, so its tools work here too

## Tags

| Tag | |
|---|---|
| `latest` | the newest release |
| `VERSION` | exactly that release |

For x86-64 (`amd64`) and ARM64; Docker picks the right one.

## Good to know

- **Ports:** 3000 for the web, 2222 for git over SSH. Put a proxy with TLS in front before it faces the internet.
- **Data:** everything is in the volume at `/var/lib/gitea`. Back it up with `docker exec forgerbil forgerbil dump --type tar.zst --file - > forge.tar.zst`.
- **Settings:** in `app.ini`, or as `-e FORGEJO__section__KEY=value`.
- **Coming from Forgejo?** Read [Replacing a Forgejo](https://git.cons.io/mighty-gerbils/forgerbil#replacing-a-forgejo) first, and try it on a copy.
- **It is new.** Nobody from outside has examined the code yet. Federation isn't there.

The manual is in every server, under **Help**.

## Links

[Source](https://git.cons.io/mighty-gerbils/forgerbil) · [Releases](https://git.cons.io/mighty-gerbils/forgerbil/releases) · [Tell us what's wrong](https://git.cons.io/mighty-gerbils/forgerbil/issues)

Free software, GPL-3.0-or-later. Not made or endorsed by the Forgejo project.
