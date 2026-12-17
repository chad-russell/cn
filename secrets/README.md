# Secrets

How secrets are stored, encrypted, and distributed in this repository. The rules are in the root [AGENTS.md](../AGENTS.md#secrets); `secrets/secrets.nix` is the per-file record, with a comment on each file's contents, ownership, and history — this page is the overview.

## Two Encrypted Stores

- `secrets/*.age` — server secrets, managed with **agenix** and decrypted on the host to `/run/agenix/<name>`.
- `nebula/pki/*.key.age` — Nebula private keys, encrypted with **age** to Chad's admin age + SSH keys plus each NixOS host's SSH ed25519 host key (`nebula/pki/secrets.nix`), decrypted at activation by agenix into `/run/agenix/nebula-host-key` (and `/run/agenix/nebula-lh-key` on `bee`); non-NixOS keys (`ca`, `phone`, `homeassistant`) are admin-only (see [nebula/README.md](../nebula/README.md)).

## Inventory

Every file is encrypted to the `crussell` admin age key **plus** the SSH ed25519 host key(s) of the exact host(s) that consume it (defined in `secrets/secrets.nix`). "Consumed by" is where the secret is referenced in Nix or bubblebox.

| File under `secrets/` | Holds | Consumed by |
| --- | --- | --- |
| `aws-env.age` | Route53 DNS-challenge credentials for bees's internal wildcard certs (`/run/agenix/aws-env`) | `hosts/bees/` (Caddy) |
| `beszel-agent-env.age` | `KEY` + `TOKEN` shared by every beszel-agent | `modules/beszel-agent.nix` (bees, bee, nas, gateway) |
| `cloudflare-lab-token.age` | `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` — scoped `glen` token for `crussell.dev` Workers/DO deploys + zone-level `Access: Apps and Policies (Edit)` (for public `*.crussell.dev` Access Bypass rules) | `modules/agent-secrets.nix` (`bee`, `bees`, `think`), `modules/ai-harnesses.nix` |
| `discord-infra-webhook.age` | Discord `#infra` webhook (`DISCORD_WEBHOOK_URL`) for all homelab, CI, backup, and liveness alerts | `modules/freshness-checks.nix` (all hosts), `hosts/gateway/fleet-watch.nix`, `.forgejo/workflows/` |
| `forgejo-cli-keys.age` | Forgejo CLI (`fj`) `keys.json` (`glen` Application token for `git.crussell.io` + `:2222` SSH alias, materialized to `~/.local/share/forgejo-cli/keys.json`) | `modules/agent-secrets.nix` (`bee`, `bees`, `think`) |
| `forgejo-runner-auth-bee.age` | Runner auth token for `bee` (`services.forgejo-runner`, raw token for UUID `f1515d10-...`) | `hosts/bee/forgejo-runner.nix` |
| `forgejo-runner-auth-bees.age` | Runner auth token for `bees` (`services.forgejo-runner`, raw token for UUID `b683cec3-...`) | `hosts/bees/forgejo-runner.nix` |
| `forgejo-token.age` | `FORGEJO_TOKEN` — the agent's API token | login shells (`modules/server-shell.nix`), `modules/agent-secrets.nix` (`bee`, `bees`, `think`) |
| `gloo-api-key.age` | `GLOO_API_KEY` — Gloo AI platform access for work sessions and the Hermes gateway | login shells, `modules/agent-secrets.nix` (`bee`, `bees`, `think`), `hosts/bee/` |
| `harmonia-signing-key.age` | Nix binary cache private signing key (`nix-cache.internal.crussell.io-1`) | `hosts/bees/harmonia.nix` |
| `hermes-bee-env-glen.age` | Hermes Agent gateway environment on bee | `hosts/bee/` |
| `hindsight-env.age` | `HINDSIGHT_API_LLM_API_KEY` + `HINDSIGHT_CP_ACCESS_KEY` | `hosts/bee/bubblebox/profile.toml` (bubblebox `[[secrets]]`) |
| `kaneo-env.age` | Kaneo `POSTGRES_PASSWORD` + `AUTH_SECRET` | `hosts/bees/kaneo.nix` |
| `monarch-session.age` | Monarch Money session (monarch-mcp-server token JSON; cookie expires after months — refresh with `monarch-login` + `monarch-session-encrypt`) | `modules/monarch.nix` (`bee`, `bees`, `think`) |
| `openrouter-api-key.age` | OpenRouter API key | login shells, `modules/agent-secrets.nix` (`bee`, `bees`, `think`), `hosts/bees/nsfw-suite.nix` |
| `papra-env.age` | Papra `AUTH_SECRET` | `hosts/bees/configuration.nix` (`hosts/bees/system-bubblebox/quadlets/papra.container`) |
| `proton-pass-env.age` | Proton Pass agent token + encryption key for bee | `hosts/bee/` |
| `restic-password-bee.age` | Restic repository password for `bee` | `hosts/bee/backup.nix` (`modules/restic-backup.nix`) |
| `restic-password-bees.age` | Restic repository password for `bees` | `hosts/bees/backup.nix` (`modules/restic-backup.nix`) |
| `restic-password-think.age` | Restic repository password for `think` | `hosts/think/backup.nix` (`modules/restic-backup.nix`) |
| `restic-s3-credentials.age` | S3 credentials shared by all backed-up machines (`bees`, `bee`, `think`) | `modules/restic-backup.nix`, `hosts/bees/` |
| `tastyquant-env.age` | TastyTrade credentials for tastyquant | `hosts/bee/tastyquant.nix` |
| `zai-api-key.age` | Z.AI API key | login shells, `modules/agent-secrets.nix` (`bee`, `bees`, `think`), `hosts/bee/tastyquant.nix` |

## Per-Host SSH Keys + Single Admin Key

Each secret in `secrets/secrets.nix` is encrypted to:

- **`crussell`** (`~/.config/age/key.txt`) — included on every secret so Chad only ever has to back up one key and can always re-encrypt (and so bubblebox user-level `[[secrets]]` on `bee` and `think` can decrypt as `crussell`).
- **Only the consuming host(s)' SSH ed25519 host key** (`/etc/ssh/ssh_host_ed25519_key.pub`) — `modules/common.nix` sets `age.identityPaths = [ "/etc/ssh/ssh_host_ed25519_key" ]`, so each host decrypts only its own secrets at activation. For example, `gateway` and `nas` can only decrypt `beszel-agent-env.age` and `discord-infra-webhook.age`.

### Reinstalling a Host

No manual `~/.config/age/key.txt` copy is needed on `nas`, `gateway`, or any other host for agenix:

1. After reinstalling the host, read its new `/etc/ssh/ssh_host_ed25519_key.pub`.
2. Paste the new public key into `secrets/secrets.nix` (and `nebula/pki/secrets.nix` for its Nebula host key) for that host.
3. Re-encrypt the `.age` files that list that host (decrypt with `~/.config/age/key.txt` and re-encrypt to every recipient in `secrets/secrets.nix` / `nebula/pki/secrets.nix`), commit, and deploy.

On `bee` and `think`, bubblebox user-level `[[secrets]]` still decrypts as `crussell` using `~/.config/age/key.txt`, so keep that file in `~crussell` on interactive hosts.

## Rotation Pointers

- **Forgejo agent token** (`forgejo-token.age`): mint a new one on the gateway — `forgejo admin user generate-access-token -u glen -t <name> --scopes ...`, run as the `forgejo` user with `FORGEJO_WORK_DIR=/var/lib/forgejo` — then re-encrypt the agenix file to all recipients in `secrets/secrets.nix`. Exact scopes are recorded in `secrets.nix`.
- **Beszel agent token** (`beszel-agent-env.age`): create a new token in the hub UI, re-encrypt the file to all recipients in `secrets/secrets.nix`, and redeploy all hosts (see [hosts/bees/README.md](../hosts/bees/README.md#beszel-resource-monitoring)).
- **Kaneo** keys have a per-service procedure in `secrets.nix` comments and in [docs/kaneo/README.md](../docs/kaneo/README.md).

## Adding a Secret

1. Register it in `secrets/secrets.nix` with `crussell` plus the consuming host key(s), and a comment saying what it holds, who owns the decrypted file, and which module consumes it.
2. Encrypt it to every recipient listed in `secrets/secrets.nix` as `secrets/<name>.age` (with agenix, or `age -r <key1> -r <key2> ...`).
3. Document it in the Inventory table above (`scripts/check-repo.sh` enforces parity across `secrets/*.age`, `secrets/secrets.nix`, and `secrets/README.md`).
4. Reference it from the consuming module with `age.secrets.<name> = { file = ../../secrets/<name>.age; ... }`.

## Not Managed Here

Gloo env files (`.env` / `.env.local`) are gitignored and backed by 1Password — NOT managed by Nix or agenix.

## Rules

1. Prefer encrypted `*.age` files for new secrets.
2. Do not add plaintext `*.env`, raw keys, tokens, or passwords.
3. If a plaintext secret-like file is already tracked, avoid expanding its usage; consider migrating it to agenix in a separate explicit change.
