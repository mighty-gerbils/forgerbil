# git over SSH

Forgerbil starts an SSH server of its own, OpenSSH's `sshd` with settings made for it, that does nothing but git. The one you use to get into the machine isn't touched. The container and the packages have all it needs; with the plain program install OpenSSH and put the folder where only root can write.

```ini
[server]
START_SSH_SERVER = true
SSH_DOMAIN = code.example.org
SSH_PORT = 2222                    ; what addresses on the pages say
SSH_LISTEN_PORT = 2222             ; where it really listens
```

It says `git over SSH at port 2222` when it starts. People [add their public key](git.md#over-ssh) in their settings.

## On port 22

Addresses without a number (`git@code.example.org:ada/tools.git`) need port 22. Move the machine's own `sshd` elsewhere first, then lead 22 here:

- a container: `-p 22:2222`, and `SSH_PORT = 22`;
- a package: the service runs without the right to low ports, so let the firewall lead 22 to 2222: `nft add rule ip nat prerouting tcp dport 22 redirect to :2222`.

## The user in the address

`BUILTIN_SSH_SERVER_USER`, or else `RUN_USER`, or else the user the server runs as. It has to be a user of the system: `git`, `gitea`, `forgejo` and `gogs` are in the image, `forgerbil` comes with a package.

## The server's own keys

They are made at the first start, in `ssh/` of the data folder, or are the ones Forgejo had. Keep them when you move: otherwise everybody's git warns of an attacker.

## Off

`DISABLE_SSH = true` under `[server]`. Pages then show addresses for HTTPS only.

## Not there

Certificates, the proxy protocol, and a machine's own `sshd` that calls `forgejo serv`.
