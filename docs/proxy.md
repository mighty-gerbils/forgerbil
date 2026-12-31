# A proxy with TLS in front

Forgerbil speaks plain HTTP, on this machine only. Before others reach it put a reverse proxy in front. That does TLS, limits how often somebody may ask, and compresses answers.

First tell the server its address, in `app.ini`:

```ini
[server]
ROOT_URL = https://code.example.org/
```

## Caddy

It gets the certificate by itself:

```caddy
code.example.org {
	reverse_proxy 127.0.0.1:3000
}
```

## nginx

```nginx
server {
    listen 443 ssl;
    server_name code.example.org;
    ssl_certificate     /etc/letsencrypt/live/code.example.org/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/code.example.org/privkey.pem;

    client_max_body_size 0;            # pushes and packages may be large
    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $host;
        proxy_request_buffering off;   # a push goes through as it comes
        proxy_read_timeout 1h;
    }
}
```

## What to look out for

- **The header `Host` has to go through** as the visitor sent it. Otherwise forms are refused as coming from another site.
- **Size and time.** A large clone may take an hour; the server allows that.
- **`/v2/`** belongs to the server too: container images go there.
- **git over SSH** doesn't go through an HTTP proxy: it has [a port of its own](ssh.md).
- Limit how often one address may try `/user/login`, and the API. Forgerbil counts wrong passwords and codes for an account, not visits.

## Scrapers

A forge has a page for every file at every commit, and a list of issues for every choice of labels: millions of pages, and scrapers ask for all of them, from thousands of addresses at once, so a limit for each address doesn't help. When pages become slow, look at the proxy's log first. This nginx rule answers 403 to visitors who aren't signed in, for just these two kinds; everything else stays open. In the part `http` (a file in `conf.d`):

```nginx
map $args $forge_labels { default 0; "~*(^|&)labels=[^&]*(,|%2C)" 1; "~*(^|&)labels=[^&]+&(.*&)?labels=[^&]" 1; }
map $http_cookie $forge_visitor { default 1; "~(^|;\s*)(session|persistent|i_like_gitea|gitea_incredible)=[^;]" 0; }
map $http_authorization $forge_nobody { default 0; "" 1; }
map "$forge_labels$forge_visitor$forge_nobody$uri" $forge_refused {
    default 0;
    "~^111/[^/]+/[^/]+/(issues|pulls)/?$" 1;
    "~^[01]11/[^/]+/[^/]+/(blame|commits|src)/commit/" 1;
}
```

And in `location /` of the server:

```nginx
if ($forge_refused) { return 403; }
```

The cookies are named in `app.ini` (`[session] COOKIE_NAME`, `[security] COOKIE_REMEMBER_NAME`): put yours in the second line when they have other names. Who invents such a cookie gets past, and so does a crawler that keeps cookies and starts a sign-in with another service; so far scrapers don't.\n\nIt also refuses a person who isn\'t signed in and follows a link to a file at one commit, the kind people paste into issues and chats. Forgerbil\'s own proxy, Squeakeasy, can ask such a visitor\'s browser for a short calculation instead (`browser_check`) and then let it in.

## A name of its own

The server has to be at the top of an address, `https://code.example.org/`. Below a path of another site, `https://example.org/code/`, it doesn't work: give it a name of its own.

## When the proxy knows who somebody is

A proxy that signs people in can name them in a header:

```ini
[service]
ENABLE_REVERSE_PROXY_AUTHENTICATION = true
ENABLE_REVERSE_PROXY_AUTO_REGISTRATION = true

[security]
REVERSE_PROXY_TRUSTED_PROXIES = 127.0.0.0/8, ::1/128
```

The header is `X-WEBAUTH-USER`. It counts only from the addresses named there. **The proxy has to take it away from what visitors send**, or anybody can be whom they like.

## Asking outside by a proxy

If the server itself reaches the internet only by a proxy:

```ini
[proxy]
PROXY_ENABLED = true
PROXY_URL = http://proxy.internal.example:3128
```

Mirrors, webhooks and sign-in services then go by it. An address the proxy can't reach isn't tried directly.
