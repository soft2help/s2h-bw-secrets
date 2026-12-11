# s2h-bw-secrets

Keep the `.env` files of your projects in Bitwarden, and check that what is
deployed is what you think it is. A few shell functions and a small container:
Docker is the only thing you need on the machine.

## The problem

`.env` files end up copied between laptops, pasted into chats or forgotten on a
server. And once a deploy caches them, you rotate a key and have no idea whether
production is still running the old one.

## Quickstart

```bash
git clone https://github.com/soft2help/s2h-bw-secrets
source s2h-bw-secrets/bw-secrets.sh

# Bitwarden: Settings > Security > Keys > API key
export BW_CLIENTID=... BW_CLIENTSECRET=...
read -rs BW_PASSWORD && export BW_PASSWORD

cd my-project
bw_push_secrets development     # uploads .env and .env.development
bw_get_secrets development      # on another machine
```

The vault item is named after the folder unless you pass a name as the second
argument. To keep items in an organization, also set `BW_ORG_ID` and
`BW_COLLECTION_ID`.

## Commands

| Command | What it does |
|---|---|
| `bw_push_secrets [env] [item]` | Uploads `.env` and `.env.<env>` as attachments of a secure note |
| `bw_get_secrets [env] [item]` | Downloads them to the current folder, mode 600 |
| `bw_get_all_secrets <item> [dir]` | Downloads every `.env*` attachment |
| `bw_verify_secrets <item> <env> <container> [ssh]` | Compares a running container with the vault |

Attachments need a Bitwarden plan that includes them.

## Checking for drift

```bash
bw_verify_secrets my-project production my-project-web deploy@server
```

```
Vault vs container my-project-web-1:
  ok       DATABASE_URL
  DIFFERS  API_KEY
  not set  DEBUG
1 match, 1 differ, 1 not set in the container
```

Only key names are printed, and the exit code is 1 if anything differs.

## Dropping a deploy cache

Define `bw_after_push` and it runs after every successful push:

```bash
bw_after_push() { # environment item
  [ "$2:$1" = "my-project:production" ] &&
    ssh deploy@server 'rm -f ~/.deploy-secrets/my-project.env.production'
}
```

There is a GitHub Actions example with that cache in
[`examples/github-actions.yml`](examples/github-actions.yml).

## Why it is built this way

- **A container, with the CLI version pinned.** Newer releases of the Bitwarden
  CLI broke headless unlock for me. A pinned image means it works the same on
  every machine.
- **Upload before delete.** Replacing an attachment never leaves the item empty
  if the upload fails.
- **Retries on unlock.** Several API-key logins in a row can return an empty
  session.
- **Secrets passed by name** to `docker run`, so values stay out of the process
  list.

## Limits

- Your master password has to be in the environment. Read it with `read -rs` or
  from your system keychain instead of writing it in a profile file.
- `.env` values spanning several lines are not compared by `bw_verify_secrets`.

## Más

Lo cuento en castellano en [soft2help.net](https://soft2help.net/resources/project/s2h-docs-bitwarden).

MIT. Made at [Soft2Help](https://soft2help.net).
