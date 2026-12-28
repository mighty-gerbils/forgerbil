# Issues

An issue is something to be done, or to be talked about. Everybody who can read a repository can write one, unless the owner switched them off.

## Writing

Text is Markdown, with a preview. Beyond the usual:

| write | get |
|---|---|
| `#12`, `ada/tools#12` | a link to an issue or pull request, which then says that it was mentioned |
| `@ada`, `@guild/makers` | a link, and a message to that person or team |
| `1a2b3c4d5e` | a link to a commit |
| `- [ ] test it` | a box to tick; the list shows how many are done |
| `:tada:` | an emoji |

Code in a fence with its language gets colours; `mermaid` draws a diagram, `math` a formula. Files are attached by dropping them into the text.

## Sorting

- **Labels** say what kind it is. A repository begins with a set of them, or an organisation has them for all of its repositories. With a `/` in its name, `priority/high`, a label can be made *exclusive*: an issue has one of that kind at most.
- **Milestones** collect what belongs to one date or version, and show how far it is.
- **Assignees** do it. **Due date** and **dependencies** (what has to be closed first) are in the column at the side, and so is a **stopwatch**.
- **[Projects](projects.md)** show issues as cards on a board.

## Finding

The box over the list searches titles, texts and comments, any part of a word. It understands:

| | |
|---|---|
| `is:open`, `is:closed`, `is:all` | |
| `author:ada`, `assignee:ada`, `review:ada`, `mentions:ada` | whose |
| `modified:>2026-12-01` | changed since; `<` before |
| `sort:updated:desc` | or `created`, `comments`, `deadline` |
| `"two words"` | exactly this |

**Issues** in the menu at the top lists yours over all repositories.

## Closing by a commit

`closes #12` in a commit's message, or in the text of a pull request, closes the issue when it reaches the default branch. So do `close`, `closed`, `fix`, `fixes`, `fixed`, `resolve`, `resolves` and `resolved`.

## Templates

Files in `.forgejo/ISSUE_TEMPLATE/` on the default branch are offered to who opens an issue. A `.md` file is a text to begin with:

```markdown
---
name: Something is broken
about: What happened, and what should have
labels: [bug]
---
### What I did
```

A `.yaml` file is a form:

```yaml
name: Something is broken
about: What happened, and what should have
body:
  - type: input
    id: version
    attributes:
      label: Version
    validations:
      required: true
  - type: textarea
    id: what
    attributes:
      label: What happened
```

There are `markdown`, `textarea`, `input`, `dropdown` and `checkboxes`. `config.yaml` beside them, with `blank_issues_enabled: false`, takes the empty issue away. A template for pull requests is `.forgejo/pull_request_template.md`. When a file has a mistake in it, its page says so.

## Notifications

You hear of an issue when you wrote in it, are assigned or named, or **watch** the repository. The bell at the top lists what is new; mails come too if the server sends any, and **Settings → Account** says which you want. **Subscribe** or **Unsubscribe** at the side changes it for one issue.
