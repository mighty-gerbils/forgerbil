# Your account

Everything here is under **Settings**, in the menu at your picture.

## A second factor

**Settings → Security**. With one, a password that was stolen isn't enough.

- **One-time codes**: *Enroll into two-factor authentication*, scan the picture with an app such as Aegis or a password manager, and type the code it shows. **Keep the recovery key** it shows: that lets you in once when the phone is gone.
- **Security keys**: *Add security key*. A key in a USB port, or the one that phone or computer have built in.

From then on git and scripts need an [access token](tokens.md) or an [SSH key](git.md#over-ssh) in place of the password.

Phone lost, and no recovery key? Only an administrator can help, with `forgerbil admin user reset-mfa --username ada`.

## GitHub, Google, Microsoft and others

If the server offers another service, its button is on the sign-in page.

- **You have an account here already**: press the button. When nobody here belongs to that account of the service yet, you are asked which one is yours: sign in with your password once. From then on both ways lead to it.
- **You are new**: the same page makes an account.

**Settings → Security → Linked accounts** lists them and takes one away. Is a service missing? [Administrators add it](sign-in-services.md).

## Password

A forgotten one: *Forgot password?* on the sign-in page, if the server sends mails; otherwise an administrator sets a new one. A new password ends all other sessions. It doesn't end access tokens and SSH keys: look through those too when you think somebody had your password.

## Addresses

More than one can be there; commits with any confirmed one are shown as yours. *Hide email address* puts one that leads nowhere into commits made in the browser.

## Notifications by mail

**Settings → Account**: all, only when you are named, or none.

## Who sees you

A profile can be public, only for people who are signed in, or private. A repository called `.profile` with a `README.md` is shown on your page.

**Blocked users** can't follow you, write in your repositories or name you.

## Other programs

**Settings → Applications** lists programs that may act for you, and takes the right away again.

## Leaving

**Settings → Account → Delete your account**. Repositories and packages have to be given away or deleted before.
