# Runners

[Actions](actions.md) are run by Forgejo's own runner, [`forgejo-runner`](https://code.forgejo.org/forgejo/runner), on a machine that has podman or docker. **Not on the server's own machine**: a job is a program somebody else wrote.

## One of them

1. **Site administration → Actions → Runners → Create new runner** gives it a name and shows a UUID and a token. (Under the settings of a repository, person or organisation it works for them only.)
2. On its machine write what the page shows into the runner's configuration, `config.yaml`:

   ```yaml
   server:
     connections:
       forgerbil:
         url: https://code.example.org/
         uuid: UUID
         token: TOKEN
   runner:
     labels:
       - docker:docker://node:lts
   ```

3. `forgejo-runner daemon --config config.yaml`. In the list it becomes *Idle*.

A label is what `runs-on` names, and after the colon in what the job runs: `docker://IMAGE`, `lxc://…`, or `host` for the machine itself, which shuts nothing off.

The older way, with a token for registering, works too:

```sh
forgerbil actions generate-runner-token          # on the server
forgejo-runner register --no-interactive --instance https://code.example.org --token TOKEN --name one --labels docker:docker://node:lts
```

For scripts that set up both sides there is [`forgejo-cli actions register`](../README.md#runners-for-actions).

## Settings

Under `[actions]` in `app.ini`:

| setting | usual | |
|---|---|---|
| `ENABLED` | `true` | |
| `DEFAULT_ACTIONS_URL` | `https://data.forgejo.org` | where `uses: actions/checkout@v4` is taken from; `github`, or `self` for this server |
| `LOG_RETENTION_DAYS` | `365` | |
| `ARTIFACT_RETENTION_DAYS` | `90` | |
| `ZOMBIE_TASK_TIMEOUT` | `10m` | a job whose runner is silent this long has failed |
| `ENDLESS_TASK_TIMEOUT` | `3h` | the longest a job may take |

## Safety

- Who can start a job can do on the runner what the runner lets jobs do. A runner for the whole server serves everybody who may have a repository on it.
- For strangers use one that is new for each job (*ephemeral*).
- Jobs from forks [wait for somebody's yes](actions.md#pull-requests-from-strangers) and get no secrets.
