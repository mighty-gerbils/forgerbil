# Webhooks

A webhook tells another program what happened here, with an HTTP request.

**Settings → Webhooks → Add webhook**, for a repository, an organisation or yourself; administrators can make some for the whole server. Choose the kind: Forgejo, Gitea or Gogs send the whole event as JSON; Slack, Discord, Telegram, Matrix, Microsoft Teams, DingTalk, Feishu, WeCom and Packagist get a message in their own form; for SourceHut a build is asked for.

Then choose which events, and for which branches. Below, each delivery is listed with what was sent and what came back. **Test delivery** sends one now, and one that failed can be sent again.

## Is it really from here?

Give a *secret*. Each request then has the header `X-Forgejo-Signature`: the HMAC-SHA256 of the body with that secret, in hexadecimal.

```python
import hashlib, hmac
def genuine(secret: bytes, body: bytes, header: str) -> bool:
    return hmac.compare_digest(hmac.new(secret, body, hashlib.sha256).hexdigest(), header)
```

`X-Forgejo-Event` names the event. The same is there under the names that GitHub and Gitea use.

## It doesn't arrive

The delivery says why. Mostly the address is in your own network: only public ones are asked, unless an administrator allows more:

```ini
[webhook]
ALLOWED_HOST_LIST = external, 10.0.0.0/8, ci.internal.example
```

`external` is the public internet, `private` your own networks, `loopback` this machine. An answer is waited for five seconds (`DELIVER_TIMEOUT`).
