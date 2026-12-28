# Mail

Without mail the server works, but nobody can get back in after forgetting a password, and nobody hears of an issue unless they look.

## Sending

```ini
[mailer]
ENABLED = true
PROTOCOL = smtps
SMTP_ADDR = mail.example.org
SMTP_PORT = 465
FROM = "Our code" <code@example.org>
USER = code@example.org
PASSWD = `something long`

[service]
ENABLE_NOTIFY_MAIL = true
REGISTER_EMAIL_CONFIRM = true
```

`PROTOCOL` is `smtps` (port 465), `smtp+starttls` (587), `smtp` (25, unencrypted: for this machine only) or `sendmail`, a program on this machine. The container has no `sendmail`.

`ENABLE_NOTIFY_MAIL` sends mails about issues, pull requests, reviews and releases to who follows them.

**Try it** at **Site administration → Configuration**: the field for a test mail says what went wrong. A mail that couldn't be sent is tried again after one and after ten minutes.

## Taking answers

People can answer a mail about an issue, and the answer becomes a comment. For this the server reads a mailbox by IMAP:

```ini
[email.incoming]
ENABLED = true
REPLY_TO_ADDRESS = code+%{token}@example.org
HOST = mail.example.org
PORT = 993
USE_TLS = true
USERNAME = code@example.org
PASSWORD = `something long`
DELETE_HANDLED_MESSAGE = true
```

The mail server has to put `code+anything@example.org` into the mailbox `code@example.org`; most do. Give this a mailbox of its own: every unread mail in it is read. The token says who answers what, so a mail can't be forged without having received one. A new password makes the tokens in earlier mails worthless.

## Not there

`smtp+unix`, and certificates to sign in at the mail server.
