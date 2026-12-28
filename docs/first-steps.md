# First steps

From an account to a first push, in about five minutes.

## 1. An account

**Register** at the top right, if the server lets people do so. Otherwise an administrator makes the account, or you sign in with a service whose button is on the sign-in page. The first account of a new server is its administrator.

Then switch on a [second factor](account.md#a-second-factor): it takes a minute, and a stolen password is worth nothing after that.

## 2. A repository

**＋ → New repository**: a name, and whether others can see it. If you have code already, leave *Initialize repository* off.

The empty repository shows the commands to run. They are these:

```sh
cd my-project
git init -b main
git add README.md
git commit -m "first commit"
git remote add origin https://code.example.org/ada/tools.git
git push -u origin main
```

git asks for your name and a password. With a second factor the password doesn't work there: use an [access token](tokens.md) in its place, or [SSH](git.md#over-ssh).

## 3. Work with others

- [Issues](issues.md) say what is to be done.
- [Pull requests](pull-requests.md) propose a change, to be looked at before it goes in.
- **Settings → Collaborators** lets somebody else write to the repository. For a group of people make an [organisation](organisations.md).

## 4. From the shell

[`fj`](https://codeberg.org/forgejo-contrib/forgejo-cli), Forgejo's command line, works with this server as it is, and so does [`fjerb`](https://git.cons.io/mighty-gerbils/fjerbil), the same in Gerbil. See [The API](api.md#from-the-shell).
