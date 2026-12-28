# Signing in with Forgerbil

Other programs can let people in by their account here: a wiki, a chat, a CI server, a program of your own. Forgerbil is an OAuth2 and OpenID Connect provider.

## Tell the server about the program

**Settings → Applications → Create a new OAuth2 application**: a name, and the address the program is reached at after signing in (its *redirect URI*). For an organisation or the whole server it is under their settings, or **Site administration → Applications**.

You get a *client ID* and a *client secret*. The secret is shown once. Programs that can't keep one, on a phone or in a browser, untick *Confidential client* and use PKCE.

## Tell the program about the server

Most ask only for this, and find the rest there:

```
https://code.example.org/.well-known/openid-configuration
```

If not:

| | |
|---|---|
| authorization | `https://code.example.org/login/oauth/authorize` |
| token | `https://code.example.org/login/oauth/access_token` |
| who it is | `https://code.example.org/login/oauth/userinfo` |
| keys | `https://code.example.org/login/oauth/keys` |

Scopes are `openid`, `profile`, `email` and `groups`; the last tells the organisations and teams somebody is in, `guild` and `guild:makers`.

## What somebody sees

The first time they are asked whether the program may. **Settings → Applications** lists what they allowed and takes it back.

## Off

`ENABLED = false` under `[oauth2]`. Three programs are known from the start, so that git can sign in by the browser: `git-credential-oauth`, `git-credential-manager` and `tea`. `DEFAULT_APPLICATIONS =` with nothing after it takes them away.
