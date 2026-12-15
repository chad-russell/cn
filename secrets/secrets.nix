let
  # Age public key for crussell (private key at ~/.config/age/key.txt)
  crussell = "age1uhmefj4e0jhf4nza9efsdz9qa8fq08sf04c3jh268cf3uhmlypfqh60u2v";
in
{
  "aws-env.age".publicKeys = [ crussell ];
  # ── OpenRouter API key (opencode) ─────────────────────────────
  "openrouter-api-key.age".publicKeys = [ crussell ];

  # ── Hindsight agent-memory server on bee ───────────────────────
  # HINDSIGHT_API_LLM_API_KEY (openrouter-api-key value, renamed for
  # the container — deepseek-v4.1-flash per-token since 2026-09-22,
  # after the coding-plan experiment starved interactive quota) +
  # HINDSIGHT_CP_ACCESS_KEY (UI gate). Deployed 0400
  # owner=crussell so the rootless user quadlet can read it
  # (hosts/bee/bubblebox/profile.toml, bubblebox [[secrets]]).
  "hindsight-env.age".publicKeys = [ crussell ];

  # ── Z.AI API key (opencode) ───────────────────
  "zai-api-key.age".publicKeys = [ crussell ];

  # ── tastyquant (bee) — trades.internal.crussell.io ─────────────
  # TT_SECRET, TT_REFRESH, TASTYTRADE_PRODUCTION, MARKETDATA_APP_KEY.
  # Materialized as ~/tastyquant/.env + .env.production by
  # hosts/bee/tastyquant.nix (owner=crussell for the user units).
  "tastyquant-env.age".publicKeys = [ crussell ];

  # ── Restic backup secrets ──────────────────────────────────────
  # S3 credentials (shared by all machines)
  "restic-s3-credentials.age".publicKeys = [ crussell ];
  # Per-machine restic repo passwords
  "restic-password-bees.age".publicKeys = [ crussell ];
  "restic-password-bee.age".publicKeys = [ crussell ];
  "restic-password-think.age".publicKeys = [ crussell ];

  # ── Gloo AI platform direct access ──────────────────────────────
  # GLOO_API_KEY for direct-to-platform work sessions (opencode on bees,
  # login shells via the age-decrypt zshenv pattern) AND for the Hermes
  # gateway's gloo provider (same value folded into
  # hermes-bee-env-glen.age at the 2026-09-06 single-brain collapse).
  "gloo-api-key.age".publicKeys = [ crussell ];

  # ── Discord webhook for bees-watch (see hosts/gateway/bees-watch.nix) ──
  # One line: DISCORD_WEBHOOK_URL=https://discord.com/api/webhooks/<id>/<token>
  # Webhook "bees-watch alerts" in the #infra channel (created by
  # hermes-glen 2026-09-09). Deliberate exception to the "no secrets on
  # the VPS" invariant — see the bees-watch.nix header for rationale.
  "discord-infra-webhook.age".publicKeys = [ crussell ];

  # ── Beszel monitoring ──────────────────────────────────────────
  # Env file (KEY=<hub public key>, TOKEN=<universal token>) shared by
  # every beszel-agent. Created after first booting the hub.
  "beszel-agent-env.age".publicKeys = [ crussell ];

  # ── Cloudflare Workers/DO rapid-prototyping token (glen, crussell.dev) ──
  # CLOUDFLARE_API_TOKEN + CLOUDFLARE_ACCOUNT_ID scoped strictly to Account
  # Workers Scripts (Write) + Account Settings (Read) and Zone crussell.dev
  # Workers Routes (Write), DNS (Write), Zone (Read). Explicitly NO Zero
  # Trust / Access permissions. Consumed by modules/agent-secrets.nix on
  # bee, bees, and think for stock `wrangler deploy` / `wrangler delete`.
  "cloudflare-lab-token.age".publicKeys = [ crussell ];

  # ── Proton Pass agent token for bee ("Glen" vault) ───────────────
  # PROTON_PASS_PERSONAL_ACCESS_TOKEN (hermes-bee agent, 6m expiry — renew via
  # pass-cli agent renew) + PROTON_PASS_ENCRYPTION_KEY (env key provider for
  # headless pass-cli). Deployed 0440 group=hermes so agent shells (user
  # crussell) can source it directly without sudo.
  "proton-pass-env.age".publicKeys = [ crussell ];

  # ── Monarch Money session (read-only `monarch` CLI) ─────────────
  # The monarch-mcp-server token JSON (auth_mode=cookie, cookies, device_uuid)
  # from `monarch-login`. Decrypted on bee, bees, and think by
  # modules/monarch.nix (owner crussell, 0400). Cookies expire after a few
  # months: re-login and re-encrypt with `monarch-session-encrypt`.
  "monarch-session.age".publicKeys = [ crussell ];

  # ── Forgejo CLI credentials (fj, git.crussell.io) ──────────────
  # JSON credential store (`hosts."git.crussell.io"` Application token for
  # `glen` + `aliases."git.crussell.io:2222" = "git.crussell.io"`). Required
  # by T3 Code's Forgejo source-control provider (`fj` + keys.json) to
  # recognize `git.crussell.io` as Forgejo and browse/sync PRs. Deployed to
  # /run/agenix/forgejo-cli-keys (owner=crussell 0400) and materialized as
  # ~/.local/share/forgejo-cli/keys.json (0600) by modules/agent-secrets.nix
  # on bee, bees, and think.
  "forgejo-cli-keys.age".publicKeys = [ crussell ];

  # ── Forgejo Actions runner auth tokens (services.forgejo-runner) ─
  # Raw runner auth token (no TOKEN= prefix) extracted from the existing
  # .runner state file so NixOS 26.11's services.forgejo-runner reconnects
  # with the existing runner UUIDs without re-registration. Consumed via
  # systemd LoadCredential (secrets.server.connections.default.token_url).
  "forgejo-runner-auth-bee.age".publicKeys = [ crussell ];
  "forgejo-runner-auth-bees.age".publicKeys = [ crussell ];

  # ── Forgejo API token (tea, git.crussell.io) ───────────────────
  # FORGEJO_TOKEN (single line) — scoped write:repository, write:issue,
  # read:issue, write:user, read:user. Exported to login shells by the
  # zshenv cache (modules/server-shell.nix) and to dsh-web via
  # EnvironmentFile (modules/dsh.nix).
  "forgejo-token.age".publicKeys = [ crussell ];

  # ── Harmonia Nix binary cache signing key (bees) ───────────────
  # Nix binary cache private signing key for nix-cache.internal.crussell.io-1
  # (public key in modules/common.nix). Consumed by hosts/bees/harmonia.nix
  # via systemd LoadCredential (root-owned 0400 works with DynamicUser).
  "harmonia-signing-key.age".publicKeys = [ crussell ];

  # ── Hermes Agent gateway on bee (single brain: Glen, all lanes) ─
  # 2026-09-06 single-brain collapse: the gloo work profile/bot was
  # retired; the default gateway serves personal + work lanes with one
  # bot (hermes-glen). This env carries its token plus GLOO_API_KEY
  # (work provider). Historical name kept to avoid re-encrypting.
  "hermes-bee-env-glen.age".publicKeys = [ crussell ];

  # ── Central logging: OpenObserve (bees) + RustFS (nas) ──────────
  # openobserve-env: ZO_ROOT_USER_EMAIL / ZO_ROOT_USER_PASSWORD (UI
  # login AND OTLP basic auth for every Vector shipper — consumed on
  # all four NixOS hosts via modules/vector-log-shipper.nix and by the
  # bees quadlet in hosts/bees/openobserve.nix) plus
  # ZO_S3_ACCESS_KEY / ZO_S3_SECRET_KEY. The S3 values DUPLICATE
  # rustfs-env.age below — rotate both files together.
  # PASSWORD POLICY (boot-enforced, 2026-09-25 lesson): OpenObserve
  # rejects weak ZO_ROOT_USER_PASSWORD at startup (8-128 chars,
  # lower+upper+digit+special) — the failure surfaces as the misleading
  # panic "backend job init failed: channel closed". Generated values
  # must guarantee all four character classes.
  "openobserve-env.age".publicKeys = [ crussell ];

  # rustfs-env: RUSTFS_ACCESS_KEY / RUSTFS_SECRET_KEY for the shared
  # nas instance (hosts/nas/rustfs.nix). Values mirrored as ZO_S3_* in
  # openobserve-env.age.
  "rustfs-env.age".publicKeys = [ crussell ];

  # ── Kaneo (kaneo.app) on bees — kaneo.crussell.io ────────────────
  # kaneo-env: POSTGRES_PASSWORD + AUTH_SECRET for the Kaneo stack
  # (both openssl rand -hex 32; the same file feeds kaneo.container and
  # kaneo-postgres.container). Encrypted at creation time (2026-11-12)
  # by an agent session using `age -r <crussell key>` — no plaintext
  # ever committed; values generated fresh for this install (valid:
  # postgres volume not yet initialized). Rotating later requires
  # regenerating both the file and the postgres volume; see
  # docs/kaneo/README.md § Secrets.
  "kaneo-env.age".publicKeys = [ crussell ];

  # ── Chex Mix Timer on bees — chex-mix-timer.crussell.io ─────────
  # chex-mix-timer-env: VAPID_PUBLIC_KEY + VAPID_PRIVATE_KEY (P-256
  # pair, base64url: 65-byte uncompressed point + RAW 32-byte scalar) that
  # sign the app's Web Push messages. Consumed by
  # chex-mix-timer-backend.container.
  #
  # History: the k4-era pair died with k4. The first relaunch pair
  # (2026-12-03 20:27) was INVALID — the "private key" was sliced off the
  # tail of a PKCS#8 DER export, which on current Node ends with the
  # PUBLIC key, so every push was rejected 403 for the ~hour it was live.
  # Replaced the same night by a pair generated with the app's
  # `scripts/vapid-keys.mjs`, which proves the pair before writing it.
  #
  # Rotating: `node scripts/vapid-keys.mjs ./env` → `age -r <crussell
  # key>` → this file. Verify the DECRYPTED result before deploying:
  #   age -d -i ~/.config/age/key.txt secrets/chex-mix-timer-env.age >/tmp/e
  #   node scripts/vapid-keys.mjs --verify /tmp/e
  # Deploys do not restart quadlet units by themselves; the
  # chex-mix-timer-secret-sync oneshot restarts the backend on the next
  # switch or boot if it is not running on this file (hosts/bees/
  # chex-mix-timer.nix).
  "chex-mix-timer-env.age".publicKeys = [ crussell ];

  # ── Papra document manager on bees — papra.internal.crussell.io ──
  # AUTH_SECRET migrated from the imperative /var/lib/papra/auth.env
  # (preserving the live value so existing sessions remain valid).
  # Consumed as rootful EnvironmentFile=/run/agenix/papra-env by
  # hosts/bees/services/papra.container (declared in hosts/bees/services.nix).
  "papra-env.age".publicKeys = [ crussell ];

  # ── Hermes WebUI on bee ─────────────────────────────────────────
  # HERMES_WEBUI_PASSWORD for the web login gate at
  # https://hermes.internal.crussell.io (routed by bees Caddy to bee).
  # Retired 2026-09-01: hermes webui (desktop + Discord are the only surfaces).
  # "hermes-webui-env.age".publicKeys = [ crussell ];

  # ── Hermes Agent CLI/TUI/Desktop on thinkpad (retired 2026-09-08, HML-9) ──
  # Was OPENAI_API_KEY=<Z.AI coding key> for a local thinkpad agent install;
  # thinkpad is desktop-only now (talks to bee over SSH, no local provider
  # keys). No NixOS host consumed it. If a local agent ever returns, re-add
  # here + re-create the .age file; the thinkpad .zshenv decrypt loop and
  # hermes-desktop wrapper pick it back up unchanged.
}
