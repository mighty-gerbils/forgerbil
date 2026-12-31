# Pull requests

A pull request proposes commits, shows what they change, and is where they are talked about before they go in.

## Opening one

**From a branch.** Push it; git prints the address to open:

```sh
git switch -c faster-search
git commit -am "Search twice as fast"
git push -u origin faster-search
```

**From a fork**, when you may not write there: **Fork**, push to your copy, then **New pull request**. With *Allow edits from maintainers* the others can push to your branch too.

A title that begins with `WIP:` or `[WIP]` marks one that isn't ready: it can't be merged.

## Without a fork

Whoever can read a repository can open a pull request by pushing to `refs/for/` and the target branch. No fork and no branch is made:

```sh
git push origin HEAD:refs/for/main/faster-search \
  -o title="Search twice as fast" -o description="It keeps the last answer."
```

`faster-search` is the topic, a name you choose. Pushing to the same address again changes the same pull request. After a rebase or an amended commit add `-o force-push=true`. Without `title` and `description` the first commit's message is taken.

To make it short, once in a clone:

```sh
git config remote.origin.push HEAD:refs/for/main/faster-search
```

## Looking at somebody's

```sh
git fetch origin pull/7/head:pr-7 && git switch pr-7
```

Under **Files changed**, the **+** beside a line writes a remark on it. *Start review* collects remarks until you **Finish review**: with a comment, an approval, or a request for changes. *Add single comment* sends one at once. Files you have looked at can be ticked off.

## Who is asked

Ask somebody, or a team, under *Reviewers*. A file `CODEOWNERS` (in the root, `docs/`, `.gitea/` or `.forgejo/`) asks by itself:

```
# a regular expression for the whole path, then who
src/.*           @ada
docs/.*          @guild/writers
!docs/.*         @grace
```

A line that begins with `!` is for all files that don't fit it. The file on the default branch counts; its page says what is wrong with it.

## Merging

The box at the end says what is still missing: approvals, checks, conflicts, signatures. Then choose:

| | |
|---|---|
| Create merge commit | all commits, and one that joins them |
| Rebase then fast-forward | the commits on top of the branch, a straight line |
| Rebase then create merge commit | both |
| Create squash commit | one commit out of all |
| Fast-forward only | only if nothing has to be made |

The settings of the repository say which are offered. **Auto merge when all checks succeed** waits for you. A pull request made of commits that went in otherwise is marked as merged by hand, if the settings allow it.

**Update branch** brings what is new in the target into the pull request. When the branch it targets was merged itself, it is led to the next one. Leading a pull request to another branch makes its approvals stale: it has to be approved again.
