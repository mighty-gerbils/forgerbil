# Forgerbil's manual

Forgerbil keeps git repositories and what belongs to them: issues, pull requests, reviews, releases, wikis, packages and automatic jobs. It is [Forgejo](https://forgejo.org) 17.0.4's server written anew in Gerbil Scheme, with the same pages, data, API and commands.

This manual comes with every server, under **Help** in the menu (`/-/help`), and as a site of its own (`make doc`).

## I want to …

| | |
|---|---|
| set up a server | [Installing it](../README.md#installing-it), then [Settings](settings.md) |
| start the container with the machine | [A container as a service](service.md) |
| begin using one | [First steps](first-steps.md) |
| run Forgerbil where a Forgejo runs now | [Replacing a Forgejo](../README.md#replacing-a-forgejo) |
| look something up for a script | [The API](api.md), [The command line](../README.md#the-command-line) |
| let people sign in with GitHub, Google, Microsoft or a directory | [Signing in with another service](sign-in-services.md) |
| run jobs when somebody pushes | [Actions](actions.md) for writers, [Runners](runners.md) for administrators |
| make a backup | [Backups](backup.md) |
| know what isn't there | [What differs from Forgejo](differences.md) |

## The addresses here

`https://code.example.org/` stands for the server. The help in a server shows its own address there. `ada` is a person, `guild` an organisation, `ada/tools` a repository.

## Which version

The number in a page's footer, 17.0.4, is the version of Forgejo whose pages, API and tables these are. Forgerbil's own is what `forgerbil --version` says.

## Something is wrong

Is it a bug, or missing here? [Tell us](https://git.cons.io/mighty-gerbils/forgerbil/issues). A hole that others could use belongs in a [private report](private-reports.md), not in an issue.
