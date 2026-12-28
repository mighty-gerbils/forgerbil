# Private reports of holes

A flaw that others could use shouldn't be told in an issue, where everybody reads it. **Security**, a tab of each repository, takes private reports.

## Reporting one

**Security → Report a vulnerability**, on the repository's page: a title, how bad it is, which versions, and what somebody could do with it. Only you and the administrators of the repository see it, and nobody hears of it by feeds, webhooks, search or the API. Mails say that there is something new, never what.

Is there no such button? Then the repository doesn't take reports, or you aren't signed in. The same page shows its `SECURITY.md`, which says where to write instead.

Forgerbil's own is at [git.cons.io](https://git.cons.io/mighty-gerbils/forgerbil).

## Taking reports

They are off at first. An administrator of the repository presses **Allow private reports** on that page, and is told of new ones. Then:

1. **Accept** or **Close** it, and talk with whoever wrote it.
2. Repair the hole, and release that.
3. **Publish an advisory**: what everybody will see is written anew, nothing of the report shows by itself. Naming the reporter is your choice; ask them first.

**New advisory** begins one without a report. A `SECURITY.md` in the repository tells people what you expect.

Forgejo hasn't got this. There is no API for it, a report takes no attachments, and one can't be deleted by itself. Somebody can send ten a day.
