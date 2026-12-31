# Signing in with another service

People can use an account they have elsewhere: GitHub, Google, Microsoft, your company's own sign-in, or a directory (LDAP). One account here can have several.

> The ways to Google, GitHub and Microsoft are written after Forgejo's and tried with stand-ins that answer as these services do, not with the services themselves. If one of them balks, the server's log says why: [tell us](https://git.cons.io/mighty-gerbils/forgerbil/issues).

Each takes three steps:

1. Tell the other service about this server. It asks for the address to come back to: `https://code.example.org/user/oauth2/NAME/callback`, where `NAME` is the name you choose in step 2. It has to be the same letter by letter, capitals too.
2. Tell this server about the other: **Site administration → Authentication sources → Add authentication source**, type *OAuth2*, with the ID and the secret that you got. Or the commands below.
3. Sign out and try the new button on the sign-in page.

`ROOT_URL` in [`app.ini`](settings.md#the-address) has to be the address people use.

## GitHub

At GitHub: **Settings → Developer settings → OAuth Apps → New OAuth App**. *Homepage URL* is `https://code.example.org`, *Authorization callback URL* `https://code.example.org/user/oauth2/github/callback`. Then **Generate a new client secret**.

```sh
forgerbil admin auth add-oauth --name github --provider github --key CLIENT-ID --secret CLIENT-SECRET
```

## Google

In the [Google Cloud console](https://console.cloud.google.com/): a project, its consent screen, then **Credentials → Create credentials → OAuth client ID**, type *Web application*, with the *authorized redirect URI* `https://code.example.org/user/oauth2/google/callback`.

```sh
forgerbil admin auth add-oauth --name google --provider openidConnect --key CLIENT-ID --secret CLIENT-SECRET \
  --auto-discover-url https://accounts.google.com/.well-known/openid-configuration --scopes email --scopes profile
```

## Microsoft

In the [Entra admin center](https://entra.microsoft.com/): **App registrations → New registration**, with a *redirect URI* of the type *Web*: `https://code.example.org/user/oauth2/microsoft/callback`. Then a secret under **Certificates & secrets**; copy its *value*, not its ID. `TENANT` is the *directory (tenant) ID* on the overview.

```sh
forgerbil admin auth add-oauth --name microsoft --provider openidConnect --key APPLICATION-ID --secret SECRET \
  --auto-discover-url https://login.microsoftonline.com/TENANT/v2.0/.well-known/openid-configuration --scopes email --scopes profile
```

With your tenant's ID only people of your organisation get in.

## Any OpenID Connect

Keycloak, Authentik, Authelia, Zitadel, Okta, another Forgejo or Forgerbil: whatever has a page `/.well-known/openid-configuration`.

```sh
forgerbil admin auth add-oauth --name company --provider openidConnect --key ID --secret SECRET \
  --auto-discover-url https://login.example.org/.well-known/openid-configuration --scopes email --scopes profile
```

**Groups.** If the service says in a claim which groups somebody is in, teams can follow it, and so can administrators:

```sh
forgerbil admin auth update-oauth --id 1 --group-claim-name groups --admin-group forge-admins \
  --group-team-map '{"developers": {"guild": ["makers"]}}' --group-team-map-removal
```

`--required-claim-name` and `--required-claim-value` let in only those who have it.

## The others

`gitlab`, `gitea`, `bitbucket`, `discord`, `dropbox`, `facebook`, `mastodon`, `nextcloud`, `yandex`, and the older ways to Microsoft and Google (`azureadv2`, `microsoftonline`, `gplus`). For a GitLab, Gitea, Nextcloud or Mastodon of your own give its addresses with `--use-custom-urls true`.

**Apple isn't there**: it wants a secret that is signed anew every six months, and Forgejo has no way for that either. An OpenID Connect service of your own in between can do it. Twitter isn't there.

## What happens the first time

Somebody comes from the service, and no account here belongs to them yet. They are asked: sign in to the account you have, or make a new one. Under `[oauth2_client]`:

| setting | usual | |
|---|---|---|
| `ENABLE_AUTO_REGISTRATION` | `false` | make the account without asking |
| `USERNAME` | `nickname` | its name: or `email` (what is before the `@`), `userid`, `preferred_username` |
| `ACCOUNT_LINKING` | `login` | an account with that name or address is there already: `login` asks for its password, `auto` joins them by the address only, when the service says it has checked it and it is the account's confirmed, first one here (for GitHub the primary, verified one of the list counts, Bitbucket's is always checked, OpenID Connect, Google, Discord and GitLab have to say so; a GitLab of your own that doesn't confirm addresses says so all the same); otherwise it asks. **`auto` trusts the service with every account here**; `disabled` refuses |
| `UPDATE_AVATAR` | `false` | take their picture each time |

To let in nobody but those who come this way: `ALLOW_ONLY_EXTERNAL_REGISTRATION = true` under `[service]`, and `ENABLE_INTERNAL_SIGNIN = false` to take the password form away.

A second factor here is asked for all the same, unless the source says *Skip local 2FA*.

## LDAP

A directory such as OpenLDAP, FreeIPA or Active Directory. People type its name and password into the usual form.

```sh
forgerbil admin auth add-ldap --name staff --security-protocol ldaps --host ldap.example.org --port 636 \
  --bind-dn cn=reader,dc=example,dc=org --bind-password SECRET --user-search-base ou=people,dc=example,dc=org \
  --user-filter '(&(objectClass=person)(uid=%s))' --email-attribute mail --username-attribute uid
```

`%s` is what they typed. For Active Directory the filter is `(&(objectCategory=Person)(sAMAccountName=%s))` and the name's attribute `sAMAccountName`. `--synchronize-users` looks every night who is new or gone; it switches off who is gone and switches on again only those it switched off itself, never one an administrator did (also not those switched off before version 0.3.3). `add-ldap-simple` is for a directory where people may look themselves up, without a reader's password. (Tried with a directory made up for the tests, not with one of these.)

## Others still

- **SMTP**: a mail server's name and password, `add-smtp`.
- **OpenID 2**, the old kind with an address as a name: `ENABLE_OPENID_SIGNIN = true` under `[openid]`.
- **A proxy that knows people**: see [A proxy](proxy.md#when-the-proxy-knows-who-somebody-is).
- PAM isn't there.

All options of the commands are under [The command line](../README.md#signing-in-from-elsewhere).
