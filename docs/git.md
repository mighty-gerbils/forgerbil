# git over HTTP and SSH

The button **Code** on a repository's page shows both addresses.

## Over HTTPS

```sh
git clone https://code.example.org/ada/tools.git
```

Public repositories need no name. For everything else git asks for one, and a password: yours, or better an [access token](tokens.md) with the scope `write:repository`. **With a second factor only a token works.**

So that git asks once only, let it keep the token:

```sh
git config --global credential.helper store        # in a file, readable by you
git config --global credential.helper libsecret    # in the desktop's keyring, where git has that helper
```

Signing in by the browser instead works with [git-credential-oauth](https://github.com/hickford/git-credential-oauth) and Git Credential Manager: the server knows both, unless the administrator took them away.

## Over SSH

Make a key if you have none, and show its public half:

```sh
ssh-keygen -t ed25519
cat ~/.ssh/id_ed25519.pub
```

Paste that line at **Settings → SSH / GPG keys → Add key**. Then:

```sh
ssh -T git@code.example.org                       # greets you by name
git clone git@code.example.org:ada/tools.git
```

On another port than 22 the address looks like `ssh://git@code.example.org:2222/ada/tools.git`. The button *Code* knows which it is.

You can *verify* a key there: then commits signed with it are shown as yours.

## Signed commits

Tell git to sign with your SSH key, and add the same key on the same page as one for signing:

```sh
git config --global gpg.format ssh
git config --global user.signingkey ~/.ssh/id_ed25519.pub
git config --global commit.gpgsign true
```

GPG keys work as well. A commit is shown as *verified* only when its address is a confirmed one of the key's owner.

## Large files

See [Git LFS](large-files.md).

## When it doesn't work

| git says | why |
|---|---|
| `Authentication failed` | a wrong password, or a second factor is on: use a token |
| `repository not found` | it isn't there, or you may not see it: the server doesn't tell which |
| `protected branch` | a [rule](repositories.md#protecting-branches-and-tags): open a [pull request](pull-requests.md) |
| `Permission denied (publickey)` | the server doesn't know the key: `ssh -v` shows which one is offered |
