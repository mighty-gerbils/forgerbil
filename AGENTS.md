# Forgerbil: Forgejo in Gerbil Scheme

A port of Forgejo 17.0.4's server to Gerbil, for one container on Alpine with SQLite. GPL-3.0-or-later, like Forgejo.

## Decided with Drew (2026-12-22)

1. **Pages:** Forgejo's own templates, styles and scripts, unchanged. `src/template/` runs Go's templates.
2. **Data:** Forgejo 17's own tables and repository folders. Either server can be started on the same volume, not both at once.
3. **Order:** first the core (sign-in, repositories, code, git over HTTP and SSH, issues, pull requests), then the REST API, then the rest.

TLS, rate limits and a firewall are the proxy's work (Squeakeasy), not this server's.

## What is where

- `src/template/`: `parse` (a template's text), `value` (Go's values, printing, comparing), `escape` (html/template's escaping by context: a **security boundary**, keep it function by function like Go's), `render`.
- `src/server/`: `settings` (app.ini), `locale`, `db`, `git` (runs git), `password`, `helpers` (what templates call), `model` (users, repositories, **who may do what**), `web` (request, session, page), `sanitize` (someone else's HTML: a **security boundary**), `markup` (Markdown), `repo` (code pages, git over HTTP), `commits` (history, a commit, its raw diff, the lines around a hunk), `diff` (git's diff as the pages want it; the words changed come from `:std/text/diff`), `issues` (labels, milestones, lists of issues and pull requests), `issue-view` (the page of one), `pulls` (what a pull request has besides: branches, commits, files, reviews), `issue-write` (every change to an issue in the database, with its counts, comments, references, notifications and feed; its callers check rights first and hold the transaction), `issue-forms` (what is sent to `issues`, `pulls`, `comments`, `markup`: **who may**, and the answers the pages' scripts expect), `issue-sets` (labels and milestones), `pushes` (what follows a push, in one thread after the answer: feed, tags, issues named in commits, pull requests looked at again), `merges` (the comparison page, opening, merging, updating, retargeting, cleaning up: git's objects are made in the bare repository, no checkout, then the branch moves), `reviews` (remarks on lines, sending a review, settling a conversation, asking for a review, dropping one, files seen; where a remark's line is by now is `place-now` in `pulls`), `multipart` (forms sent in parts: whole, or read as they come with `multipart-for-each`), `api` (what every address of `/api/v1` shares: who asks, by token or password and **never by the pages' cookie**, what the token may do, errors, pages of a list: a **security boundary**), `api-objects` (users, repositories, issues … as JSON, fields in Forgejo's order), `api-read` (the addresses that can be read), `api-write` (issues, comments, labels, milestones), `api-pulls` (pull requests, merging, reviews), `api-code` (files, branches, tags), `api-releases` (releases and their files): what changes something is defined by `define-repo-change!`, which asks for somebody signed in, a token that reaches that far and a repository that isn't archived; **rights come from `call-mode`, never from `mode-of` or `may-write?`, which don't know the token**. The changes themselves are the pages' own functions, `code-write` (files, branches and tags changed in the bare repository, with an index of its own in /tmp), `releases` (publishing, withdrawing, files kept in `<data>/attachments`, `/attachments/<uuid>` and `releases/download/…`: **who may have a file** is decided in `send-file`), `release-pages` (pages of releases and tags, their feeds, forms and uploads: a form can only take in one's own uploads that belong to nothing yet), `archives` (`/archive/…`: git writes a .zip, .tar.gz or .bundle into the answer, nothing is kept), `activity` (dashboard), `language`, `page`, `main` (addresses).
- `define-raw-form!` in `issue-forms` is for a form that is read as it comes (uploads); `stream!` in `web` for an answer written as it is made: it cuts the connection when that fails; `as-caller!` in `api` lets a token or password load files (`raw`, `media`, `archive`, `releases/download`), never a page.
- `data/`: emoji, language colours and names of vendored files, made from Forgejo's and go-enry's sources.
- `Containerfile`, `tools/image.sh`: the image. The pages come out of Forgejo's own image.

## Working on it

Everything is built in a container; the tree of Gerbil in it is `$GERBIL_TREE` (staging 75ae94d72 with `:std/text/diff`, PR 1638 as first sent, built for musl).

- `tools/dev.sh [compare's arguments]`: compiles, starts on a **copy** of the reference's data (localhost:3018), compares.
- `tools/image.sh` builds the program and the image (2 minutes); `tools/serve.sh image` starts it on a fresh copy. Before calling anything done, run every test on the image, not only the dev server: a library it lacks shows only there.
- `tools/gx.sh '<command>'` runs in the build container, one at a time; `tools/run.sh '<command>'` for what builds nothing.
- The reference is real Forgejo 17.0.4: container `forgerbil-ref`, localhost:3017, user `drew`, password `reference-Pass1` (test data only). Its files are never opened by the port.
- Forgejo's source is in `~/.cache/forgerbil-scratch/forgejo-17`. Scratch files go in that folder's parent, not in /tmp.

## Tests

`tools/lanes.sh` runs all of the below on the image, side by side, each on its own servers (100 seconds; it says what to expect). One at a time, by hand:

- `test/pages/compare.py [-v] [-q] [-m] [path …]`: each page piece by piece against the reference (`-m`: the Markdown samples, repository drew/markdown; `-d`: commits and diffs, repository drew/diffs, made by `test/data/make-diffs.sh`; `-i`: issues and pull requests, repository drew/talk, made by `test/data/make-issues.py`; `-v -u`: what differs when signed in). Not `-d` and `-i` at once: both change how drew sees diffs.
- `tools/ref-copy.sh`, then `test/pages/writes.py`: does the same things to a copy of the reference (localhost:3019) and to a fresh port, and compares answers, database rows and pages. A new form gets its steps there and its refusals in `refusals.sh`.
- `test/pages/pull-writes.py`: the same for `git push` and pull requests, after `tools/ref-copy.sh` and a fresh port (`robin/talk`, the fork it uses, comes from `test/data/make-fork.py`). Ids of commits made by the servers are shown as what the commits hold. About a minute: it waits for both servers' queues.
- `test/pages/review-writes.py`: the same for reviews, after `tools/ref-copy.sh` and a fresh port.
- `test/pages/refusals.sh`: what must not work. `test/git/http.sh`: clone and push. Not these two at once: the first locks accounts. `http.sh` pushes to drew/sample: not beside `compare.py` either.
- `test/data/make-tokens.py` (once, on the reference), then a fresh port and `test/pages/api.py`: 971 answers of the API beside Forgejo's; what differs on purpose is in its `MEANT`, with why. `test/pages/api-refusals.py`: what the API must not do; alone, on a fresh port (it locks accounts and changes the copy's database).
- `test/pages/api-writes.py`, `test/pages/api-pull-writes.py`: writes.py for the API's changes, each after `tools/ref-copy.sh` and a fresh port; `test/pages/api-code-writes.py`, the same for files, branches, tags and releases, needs drew/empty and drew/hollow (`test/data/make-empty.py`, once, on the reference). `test/pages/api-write-refusals.py`: 1,407 things the API must refuse, and that the tables stay as they were; it checks that every changing address is tried. `test/git/tokens.sh`: access tokens for git. These two alone, each on a fresh port.
- `test/data/make-releases.py` (once, on the reference: drew/shelf), then `compare.py -r`: pages of releases and tags, feeds, archives. `test/pages/release-writes.py`: writes.py for their forms, after `tools/ref-copy.sh` and a fresh port; `test/pages/release-refusals.py`: what they must not do, also a private repository, tokens and NULs in addresses; alone, on a fresh port.
- `test/pages/injection.py`: the hostile READMEs. `tools/measure.py`: speed and memory beside Forgejo.
- `test/template/`: 2,291 cases against real Go (`compare.ss`), and every template compiles (`check-all.ss`).
- `FORGERBIL_MISSING=1` (on in dev) logs each field a page asked for and didn't get.

## Not there yet (2026-12-22)

Every address but `/`, sign-in, a repository's home, `src`, `raw`, `media`, `commits`, `commit`, `blob_excerpt`, `issues` (all but what is listed below), `pulls` (all but what is listed below), `compare`, `labels`, `milestones`, `milestone`, `markup`, `assets`, `avatars`, `attachments`, `releases`, `tags`, `archive`, `api/v1` (what is listed below) and git over HTTP is a 404, though Forgejo's pages link to them. Also missing:
for issues: attachments (a text with files can't be deleted), dependencies, time tracking, projects, templates, changing or deleting what was reported; for pull requests: files with a remark, asking a team for a review, letting maintainers edit, marking as merged by hand (also by itself), merging later, a REBASE_TEMPLATE, pushes by maintainers to a fork's branch; code colours (Chroma), e-mail addresses as links in commit messages, push hooks, rights by an organisation's teams (members have only what the public has), second factors, "remember me", languages other than English, LFS, signature checks.
The API has: version, settings, user, users (search, one, their repositories), repositories (search, one), branches, tags, commits, contents, raw, languages: to read; labels, milestones, issues, comments, reactions, pins, locks, deadlines, who follows an issue, pull requests (opening, changing, merging, updating, reviews, asking for one), files (one or several in a commit), branches, tags, releases and their files: to read and to change. Every other address is a 404. Not ported there and said so (501): `updated_at`, `allow_maintainer_edit`, asking teams, merging later or by hand, a file that belongs into LFS. Not there: `diffpatch`. Also not there: the summary-card image of a release, signatures of tags (none is shown).
Known differences in the API: rights are never said to be more than the token has; a private head or parent repository isn't named to who can't read it; a list's total doesn't count private repositories they can't see; signatures of commits are given, never called verified; `q=` finds as the pages' search does; a body has to be JSON, its fields of the right type; a token for some repositories can't write in others (Forgejo lets it open issues and comment there), and nothing changes in an archived repository; a pending review is its writer's alone (Forgejo shows it to administrators); a locked or blocked user can't review; a change with one wrong part changes nothing; where Forgejo answers 500 (an unknown milestone or assignee, too many pins) it is a 4xx; an unknown `state` is refused; a label stays archived unless `is_archived` is sent; who only reads can't set a date or milestone when opening (left out, as Forgejo does with labels).
Known differences in the API for code: a repository with protected branches or tags takes no files, branches, tags or published releases (403), since the rules aren't checked yet; Forgejo's 500s are 4xx (a file, branch or target that isn't there 404, a name that isn't one or an unknown operation 422, another release's tag 409); a path with `..` is refused; a new address for a release's external file is kept (Forgejo only answers as if); a file for a release is at most `attachment.MAX_SIZE` (413), and ALLOWED_TYPES looks at the name's ending only.
Known differences in releases: an archive is made each time, not kept, so it is always "complete"; addresses are looked at before anything changes (Forgejo makes the release and then says the address is wrong), and a target that isn't there is told (500 in Forgejo); after a wrong form the page keeps what was typed, the branches and the upload box; an upload can be taken in by its uploader only, a file changed by a form of its own release only; no releases, tags or deleting tags where branches or tags are protected.
Known difference in a first push: of several branches, none called `master` or `main`, the first by the alphabet becomes the repository's home, in Forgejo the first one sent.
Known differences in issues: a search finds any part of the title, text and comments, Forgejo's index whole words only; a repository with protected branches shows no merge form.
Known differences in pull requests: a second one for the same two branches, or of a branch into itself, is refused (Forgejo's page only doesn't offer it); Forgejo fails to rebase when the branch moved a moment before.
Known differences in reviews: a remark on a line or file that isn't there is refused (Forgejo keeps it); a visitor's is sent to sign in (Forgejo crashes); Forgejo often fails to mark remarks as outdated after a push ("ResolveCurrentLine failed" in its log), the port does mark them; a locked conversation takes no reviews from who can't write.
Known differences in Markdown: `compare.py -m` shows them; ids of footnotes are numbers, not names.
Known differences in commits: no colours, no table for a CSV file, no graph; a file shown alone stops at 20,000 lines; words are compared for 2 seconds a page at most, then whole lines are marked; `limit` is 200 at most; `files=` is a name taken literally, and an unknown one shows nothing (Forgejo shows the whole commit).

## Rules

- What any Gerbil program could use isn't ours: make it an `:std` module and open a pull request to mighty-gerbils/gerbil (its branch v0.19-staging), one each.
- A page asks for something we don't have yet: say so (`unported`, or a refusal), never pretend. Pushing to a repository with protected branches is refused, since the rules aren't checked yet.
- An account with a second factor can't sign in here yet: a password alone is never enough for it.
- A request may take an hour (a big push or clone), a silent connection a minute: `hour` in `main`.
- What nobody read of a request is read and dropped before the answer (`drop-rest` in `main`): closing on who still sends loses the answer.
- No text with a NUL gets past `main` (addresses), `form` or the API (`no-nul?`): neither SQLite nor git takes one.
- A query to SQLite blocks the whole server: keep them short. So does checking a password (0.2 s): `right-password?` in `web` knows a right one again for five minutes, by a keyed hash.
- Speed: measure first (`tools/profile.sh <path>` says where the time goes). What helped, in order: git started by `gxexec` instead of a fork of the server (15 ms → 1 ms each), a page written as bytes into one typed buffer, prepared statements kept. Types (`(s : :string)`, `=> T`) belong on the loops over characters and bytes, where they remove the checks. `(:- x T)` and `(declare (not safe))` are promises nobody checks: never on anything that came from a request.

## Traps in Gerbil

- `[x . (f y)]` is a list of three; use `cons`. `with` patterns are written `[a b]`. Sorting is `(list-sort less? list)`.
- Don't define `values`, `void`, `with` or `commit-id`-like names a struct already makes.
- A Reader's `read` waits until it has its minimum: 0 returns what there is, and 0 bytes at the end.
- `string-contains` in an `if` isn't narrowed to a number by the type checker: use `text-at`.
- A module with C in it needs its library on its own line in `build.ss` (`-ld-options`) to load under gxi.
