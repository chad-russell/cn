# Kaneo (kaneo.crussell.io) — Runbook

Kaneo is the open-source project management tool ([usekaneo/kaneo](https://github.com/usekaneo/kaneo)).
This is the operator runbook for the bees deployment.

## Overview

- **URL:** <https://kaneo.crussell.io> — public, terminated by the
  gateway's Caddy (HTTP-01 TLS) and reverse-proxied over Nebula to bees.
  Public DNS comes free from the existing `*.crussell.io` wildcard.
- **No basic_auth** on the Caddy route: Kaneo's own login is the gate.
- Upstream docs: <https://kaneo.app/docs> (install, env vars, upgrades,
  backups, troubleshooting).

## Stack

| Piece | Unit | Detail |
| --- | --- | --- |
| App (web + API) | `kaneo.service` | quadlet, `ghcr.io/usekaneo/kaneo` (version pinned in `kaneo.container`), publishes `5173:5173` (all interfaces — house pattern so gateway Caddy can reach it over Nebula) |
| Database | `kaneo-postgres.service` | quadlet, `docker.io/library/postgres:16-alpine`, named volume `kaneo_postgres_data`, `pg_isready` healthcheck + `Notify=healthy`, **no published port** |
| Network | `kaneo.network` | bridge; container DNS names `kaneo`, `kaneo-postgres` |

Source files: `hosts/bees/system-bubblebox/profile.toml` (installs the
quadlets + `/var/lib/kaneo/db-dumps`),
`hosts/bees/system-bubblebox/quadlets/kaneo.container`,
`hosts/bees/system-bubblebox/quadlets/kaneo-postgres.container`,
`hosts/bees/system-bubblebox/quadlets/kaneo.network`,
`hosts/bees/kaneo.nix` (owns `age.secrets.kaneo-env` + dump/freshness blocks),
gateway route in `hosts/gateway/caddy.nix`.

The app unit is `Requires=`/`After=` `kaneo-postgres.service`, which is
`Notify=healthy`, so first-boot DB migrations never race a booting
database.

`kaneo.service` runs its DB migrations itself on start; there is no
separate migrate unit.

### State on disk

- `/var/lib/containers/storage/volumes/kaneo_postgres_data/_data` — the
  Postgres data dir (named podman volume, excluded from restic because live
  Postgres files are crash-inconsistent; logical dumps below are backed up
  instead).
- `/var/lib/kaneo/db-dumps/` — nightly logical dumps (restic-covered).
  `/var/lib/kaneo` is otherwise just dumps + any future local config.

## Secrets

`secrets/kaneo-env.age` → `/run/agenix/kaneo-env` on bees, consumed by
both containers via `EnvironmentFile=`:

```text
POSTGRES_PASSWORD=<openssl rand -hex 32>
AUTH_SECRET=<openssl rand -hex 32>
```

- `AUTH_SECRET` must be ≥ 32 chars; changing it signs everyone out.
- `POSTGRES_PASSWORD` only takes effect on the **first** init of the
  `kaneo_postgres_data` volume — a later changed value will not match
  the database. Generate fresh values only for a new install.
- Non-secret env lives in `kaneo.container` (`KANEO_CLIENT_URL`,
  `DISABLE_REGISTRATION=true`, `POSTGRES_HOST/DB/USER`, `TRUSTED_PROXIES`,
  `TZ`; `KANEO_API_URL` is deliberately unset — the bundled image derives it
  from the client URL).

The committed `kaneo-env.age` was generated and age-encrypted at
creation time (2026-11-12) with fresh random values — no placeholder
step is needed. To rotate: generate new values (`openssl rand -hex 32`
twice), `rm secrets/kaneo-env.age`, `age -r <recipient> -o
secrets/kaneo-env.age` (recipient = the crussell age public key in
`secrets/secrets.nix`), then redeploy; note `AUTH_SECRET` rotation
signs everyone out and `POSTGRES_PASSWORD` only takes effect before
the volume's first init.

## First boot checklist

1. Secret `secrets/kaneo-env.age` is already real (age-encrypted at
   creation) — nothing to do.
2. Deploy both hosts: `~/Code/cn/scripts/deploy.sh gateway bees`
   (gateway gets the route, bees gets the quadlets).
3. From bees, confirm the API is up:
   ```bash
   curl http://10.10.0.6:5173/api/health
   systemctl status kaneo kaneo-postgres
   ```
4. Visit <https://kaneo.crussell.io> and create the first account —
   that account is the instance admin. (For a fresh install with an empty
   DB, temporarily remove `DISABLE_REGISTRATION=true` in
   `hosts/bees/system-bubblebox/quadlets/kaneo.container`, create the admin account, then
   re-enable it.)
5. **Confirm registration is locked** — `DISABLE_REGISTRATION=true` is
   set in `hosts/bees/system-bubblebox/quadlets/kaneo.container` so only invited accounts can
   sign up.
6. Next night, check the dump + freshness check:
   ```bash
   ls -lt /var/lib/kaneo/db-dumps/ | head
   systemctl list-timers kaneo-db-dump
   ```

## Backups

- **Nightly logical dump:** `kaneo-db-dump.service` / `.timer`
  (`OnCalendar=daily`, `Persistent=true`, `RandomizedDelaySec=1h`) runs
  `podman exec kaneo-postgres pg_dump -U kaneo kaneo | gzip` into
  `/var/lib/kaneo/db-dumps/kaneo-pgdump-*.sql.gz`, keeping the newest
  14. Failures alert via `alert-failure@kaneo-db-dump.service`.
- **Freshness check:** `homelab.freshnessChecks.kaneo-db` alerts on
  Discord `#infra` if the newest dump is older than 36 h (or missing).
- **Restic:** `/var/lib/kaneo` is in the bees backup paths
  (`hosts/bees/backup.nix`). The live `kaneo_postgres_data` volume is
  explicitly excluded. [Stage a logical dump](../recovery.md#restore-into-a-private-directory)
  and test it with `gzip -t` before import.
- On replacement `bees`, preserve any existing database and keep `kaneo.service`
  and the dump timer stopped. Start **only** `kaneo-postgres.service` with the
  original environment and a fresh volume. Confirm the `kaneo` database is
  empty. Import a trusted dump as root in Bash:

  ```bash
  set -euo pipefail
  read -rp 'Staged Kaneo SQL gzip path: ' dump
  gzip -t "$dump"
  gzip -dc "$dump" | podman exec -i kaneo-postgres psql -X -v ON_ERROR_STOP=1 -U kaneo -d kaneo
  podman exec kaneo-postgres psql -X -U kaneo -d kaneo -c '\dt'
  ```

  On failure keep the app stopped and retry in a fresh database. On success
  verify expected tables, start `kaneo.service` (runs migrations), check login
  and an existing project, then resume the timer.

## Upgrades

The image is **version-pinned** (the tag in `hosts/bees/system-bubblebox/quadlets/kaneo.container`) and
has no `AutoUpdate=registry` label, so the nightly podman auto-update
(`modules/podman-auto-update.nix`) never touches this stack.

To upgrade: check the [upstream release notes](https://github.com/usekaneo/kaneo/releases)
and [upgrade guide](https://kaneo.app/docs/core/operations/upgrades),
bump the tag in `hosts/bees/system-bubblebox/quadlets/kaneo.container`, deploy bees, then
`systemctl restart kaneo` (migrations run on start). Postgres stays on
16-alpine unless upstream says otherwise
([16→18 guide](https://kaneo.app/docs/core/operations/postgresql-18)).

## Troubleshooting

```bash
# on bees
systemctl status kaneo kaneo-postgres
journalctl -u kaneo -f            # app + API logs
journalctl -u kaneo-postgres -f
podman logs kaneo --tail=100
podman logs kaneo-postgres --tail=100
curl http://10.10.0.6:5173/api/health   # expect 200
podman exec kaneo-postgres pg_isready -U kaneo -d kaneo
podman volume inspect kaneo_postgres_data

# on gateway (502/504 → backend unreachable over Nebula)
journalctl -u caddy -f
curl -s http://10.10.0.6:5173/api/health  # from gateway, same path Caddy uses
```

Common cases:

- **502 at the URL but health OK from bees** → gateway can't reach
  `10.10.0.6:5173` (Nebula down, or the all-interfaces `PublishPort=`
  was changed to a loopback bind).
- **App crash-loops with an AUTH/DB error** → `/run/agenix/kaneo-env`
  is missing or stale on the host, or `POSTGRES_PASSWORD` was rotated
  after the volume's first init (only valid pre-first-init).
- **Migrations failed on first boot** → `journalctl -u kaneo-postgres`;
  once the DB is healthy, `systemctl restart kaneo` retries them.
- **Dump timer never fires** → `systemctl list-timers kaneo-db-dump`;
  failures land in Discord `#infra`.
