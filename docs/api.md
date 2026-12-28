# The API

`https://code.example.org/api/v1` does by JSON what the pages do. It is Forgejo 17's API, so programs written for Forgejo, and most of those for Gitea, work. **`/api/swagger` on your server lists every address** and lets you try them; `/swagger.v1.json` is the same for programs.

## From the shell

[`fj`](https://codeberg.org/forgejo-contrib/forgejo-cli) and [`fjerb`](https://git.cons.io/mighty-gerbils/fjerbil) do the usual things without any JSON:

```sh
fj --host code.example.org auth add-token            # asks for an access token
fj whoami
fj repo create tools
fj issue create "It is slow" --body "Very."
fj pr create "Faster" --base main --head faster-search
```

## With curl

```sh
api=https://code.example.org/api/v1
curl -H "Authorization: token TOKEN" $api/user
curl -H "Authorization: token TOKEN" -H "Content-Type: application/json" \
  -d '{"title": "It is slow", "body": "Very."}' $api/repos/ada/tools/issues
```

`Authorization: Bearer TOKEN` is the same. Name and password work too (`curl --user ada`), and with one-time codes the code goes into the header `X-Forgejo-OTP`. What a token may do is said by its [scopes](tokens.md#scopes). A page's cookie is no use here.

## Lists

`?page=2&limit=50`: 30 at once if you say nothing, 50 at most. `X-Total-Count` says how many there are, `Link` where the next page is.

## Answers

| | |
|---|---|
| 200, 201, 204 | done; 204 has no text |
| 401 | no token, or a wrong one |
| 403 | the token or the person may not |
| 404 | it isn't there, or you may not know that it is |
| 409 | it exists already, or changed meanwhile |
| 422 | something in the request is wrong; `message` says what |

## A release with a file

```sh
id=$(curl -s -H "Authorization: token TOKEN" -H "Content-Type: application/json" \
  -d '{"tag_name": "v1.2.0", "name": "Version 1.2"}' $api/repos/ada/tools/releases | jq .id)
curl -H "Authorization: token TOKEN" -F attachment=@tools.tar.gz "$api/repos/ada/tools/releases/$id/assets?name=tools.tar.gz"
```

## Other things for programs

- [Webhooks](webhooks.md) tell a program what happens, so it needn't ask.
- [Signing in with Forgerbil](sign-in-provider.md): OAuth2 and OpenID Connect.
- `/metrics` for Prometheus, when `[metrics] ENABLED = true`; set a `TOKEN` there.
- `/api/healthz` answers 200 while all is well.
- Feeds: `.rss` or `.atom` after a person's, an organisation's or a repository's address.
