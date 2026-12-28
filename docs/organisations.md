# Organisations and teams

An organisation owns repositories in place of a person: `code.example.org/guild/tools`. Make one with **＋ → New organization**.

It is **public**, **limited** (only for who is signed in) or **private** (only for its members). Those who may not see it get the same answer as if it weren't there.

## Teams

What members may do is said by teams. **Owners** is there from the start and may do everything; leave at least one person in it.

**New team** asks for:

- **which repositories**: all of them, or those you name;
- **what they may do**: administrator access, or for each part (code, issues, pull requests, releases, wiki, projects, packages, Actions) nothing, reading or writing;
- whether they may make repositories.

So a team can look after issues without being able to push. `@guild/makers` in a text sends all of a team a message, and a whole team can be asked for a review.

People join when an owner adds them, or by a mail if the server [sends mails](mail.md): the link in it is good for 14 days.

## Its page

A repository `.profile` in the organisation, with a `README.md`, is what visitors see first. Labels, webhooks, secrets, runners, projects and packages of an organisation are there for all its repositories.
