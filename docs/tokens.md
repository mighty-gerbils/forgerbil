# Access tokens

A token stands for you in scripts, in git and in programs. It can do less than your password, and can be taken away by itself.

**Settings → Applications → Generate new token**: a name, which repositories, and what it may do. It is shown once.

## Scopes

For each area nothing, `read:` or `write:`; writing includes reading.

| scope | for |
|---|---|
| `repository` | code, branches, releases, settings of repositories; git over HTTPS |
| `issue` | issues, pull requests' comments, labels, milestones |
| `package` | the [registries](packages.md) |
| `organization` | organisations and teams |
| `user` | your own account, keys, followers |
| `notification` | your notifications |
| `admin` | the whole server, for administrators |
| `misc`, `activitypub` | small things: rendering Markdown, templates |

*Public only* keeps a token to what everybody can see. One for *specific repositories* changes just those, and reads public ones.

Give a script no more than it needs: `write:repository` is enough for pushing.

## Using one

```sh
curl -H "Authorization: token TOKEN" https://code.example.org/api/v1/user     # the API
git clone https://ada:TOKEN@code.example.org/ada/tools.git                    # git, for once: it stays in .git/config
podman login code.example.org                                                # packages: TOKEN is the password
```

A token in an address ends up in files and logs. Better let git ask for it and [keep it](git.md#over-https).

An administrator can make one from the shell:

```sh
forgerbil admin user generate-access-token --username ada --token-name backup --scopes read:repository --raw
```

Got out? Delete it on the same page: it stops working at once.
