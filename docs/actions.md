# Actions

Actions are jobs that run when something happens in a repository: tests at a push, a package at a tag, a clean-up at night. They are written as for Forgejo and look like GitHub's. A program on another machine, the [runner](runners.md), does the work: without one jobs wait.

## A first workflow

Switch on *Actions* in the repository's settings, if the tab isn't there. Then save this as `.forgejo/workflows/test.yaml`:

```yaml
on: [push, pull_request]
jobs:
  test:
    runs-on: docker
    steps:
      - uses: actions/checkout@v4
      - run: make test
```

`runs-on` names a label that a runner has. Push, and look under **Actions**. The commit gets a mark: green, red or yellow.

`uses: actions/checkout@v4` is fetched from where the administrator says, by default `https://data.forgejo.org`. A whole address works anywhere: `uses: https://code.example.org/ada/my-action@v1`.

Workflows are read from `.forgejo/workflows`; if that folder isn't there, from `.gitea/workflows`, and then `.github/workflows`.

## When it runs

```yaml
on:
  push:
    branches: [main, 'release/**']
    paths: ['src/**']
  pull_request:
  schedule:
    - cron: '30 4 * * *'
  workflow_dispatch:
    inputs:
      version:
        required: true
```

- `schedule` counts on the default branch only, in UTC unless it names a time zone (`CRON_TZ=Europe/Oslo 30 4 * * *`).
- `workflow_dispatch` gives a button **Run workflow**, and can be started by the API.
- `[skip ci]` in a commit's message starts nothing.

## What a job knows

| | |
|---|---|
| `${{ github.sha }}`, `${{ github.ref_name }}` … | what happened; `forgejo.` is the same |
| `${{ secrets.NAME }}` | from **Settings → Actions → Secrets** of the repository, its owner or organisation |
| `${{ vars.NAME }}` | from **Variables** beside them |
| `${{ secrets.GITHUB_TOKEN }}` | a token for this repository that ends with the job; `FORGEJO_TOKEN` is another name for it |

Secrets are shown nowhere after they were saved, and are taken out of logs.

## Several at once

```yaml
jobs:
  test:
    strategy:
      matrix:
        version: ['20', '22']
    runs-on: docker
    steps:
      - run: echo ${{ matrix.version }}
  publish:
    needs: test
    if: github.ref_name == 'main'
    runs-on: docker
    steps:
      - run: ./publish.sh
```

Reusable workflows (`uses:` for a whole job), `concurrency`, services and artifacts work as with Forgejo.

## Pull requests from strangers

What somebody proposes from a fork is run only after a person who may write here has looked at it and pressed the button. Such a job gets no secrets, and its token can only read public things. `pull_request_target` runs what is in the *target* branch, with secrets: never let it run code of the pull request.

## A badge

```markdown
![tests](https://code.example.org/ada/tools/actions/workflows/test.yaml/badge.svg)
```
