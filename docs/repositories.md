# Repositories

## Making one

**＋ → New repository**. Three ways to fill it:

- **Empty**: push to it, as the page then says.
- **Initialize repository**: a first commit with a README, a licence, a `.gitignore` and a set of labels.
- **From a template**: a copy of the files of a repository that is marked as a template. A file `.forgejo/template` or `.gitea/template` there lists, one pattern a line, in which files names like `$REPO_NAME` are filled in.

**＋ → New migration** brings one here from elsewhere: see [Mirrors and moving here](mirrors.md).

If the administrator allows it, pushing to an address that doesn't exist yet makes the repository ([`ENABLE_PUSH_CREATE_USER`](settings.md#repositories)).

## Who sees it, and who may what

A **public** repository can be read by everybody who reaches the server, a **private** one by the owner and those they let in. Somebody who may not see a repository gets the same answer as if it didn't exist.

**Settings → Collaborators** lets people in:

| | |
|---|---|
| Read | look, clone, write issues and comments |
| Write | also push, merge, and look after issues |
| Administrator | also change the settings |

In an organisation [teams](organisations.md#teams) do this for many repositories at once.

**Deploy keys** (settings) are SSH keys for one repository, for machines. They only read unless you say otherwise.

## Looking at code

Files, branches, tags, the history, blame, a graph and the search are at the top of the code page. Useful to know:

- **Permalink** above a file is an address that goes on showing this version when the branch moves.
- Click a line's number to link to it, with Shift for several lines. Such a link in an issue of the same server shows the lines themselves.
- Markdown, Org, CSV and recorded terminals (`.cast`) are shown as what they mean; the button beside *Raw* shows the source.
- `…/archive/main.zip`, `.tar.gz` or `.bundle` is the whole tree as a file.

## Changing code in the browser

The pencil on a file edits it, **Add file** makes or uploads one. You commit to the branch itself or to a new one, from which a pull request can be opened at once. Who may not write gets a fork of their own for it.

## Protecting branches and tags

**Settings → Branches → Add new rule**. The name may be a pattern: `release/*`. A rule says:

- who may push, or that nobody may: then changes come in by pull requests only;
- who may merge, and how many approvals that takes;
- which checks have to be green ([Actions](actions.md), or statuses that other programs report);
- that a rejected review, or a branch behind its target, stops a merge;
- that commits are signed;
- files that nobody changes, or that may be changed without a review.

It holds for pushes, merges, the editor and the API alike, and for administrators only if *Enforce this rule for repository admins* is on.

**Settings → Tags** does the same for tags: only the named people and teams may make or delete those that fit the pattern, `v*` for example.

## Files that mean something

| file | what it does |
|---|---|
| `README.md` | shown below the files; from `docs/`, `.forgejo/`, `.gitea/` or `.github/` when there is none at the top |
| `CODEOWNERS`, also in `docs/`, `.gitea/` or `.forgejo/` | who is [asked for a review](pull-requests.md#who-is-asked) |
| `.forgejo/ISSUE_TEMPLATE/…` | [forms for issues](issues.md#templates) |
| `.forgejo/workflows/*.yaml` | [Actions](actions.md) |
| `.forgejo/FUNDING.yml` | the button *Donate* |
| `SECURITY.md` | how to [report a hole](private-reports.md) |
| `.editorconfig` | how wide a tab is, here and in the editor |

For templates and workflows `.gitea/` and `.github/` count as well as `.forgejo/`. A repository called `.profile` with a `README.md` in it is shown on the page of its owner.

## Funding

`.forgejo/FUNDING.yml` or `.github/FUNDING.yml` on the default branch makes the button *Donate*:

```yaml
liberapay: ada
custom: https://example.org/donate
```

## Giving it away, archiving, deleting

At the end of the settings. The new owner has to agree when you may not make repositories there. Old addresses lead to the new one, for git too. An **archived** repository can be read and cloned, but not changed. **Deleting takes issues, releases and attachments along, and there is no way back.**
