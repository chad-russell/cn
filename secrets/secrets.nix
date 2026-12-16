let
  # Admin age public key for crussell (private key at ~/.config/age/key.txt).
  # Included on every secret so Chad only needs to back up one key and can
  # always re-encrypt (and so bubblebox user-level [[secrets]] on bee/think
  # can decrypt as crussell).
  crussell = "age1uhmefj4e0jhf4nza9efsdz9qa8fq08sf04c3jh268cf3uhmlypfqh60u2v";

  # Per-host SSH ed25519 host keys (/etc/ssh/ssh_host_ed25519_key.pub).
  # Agenix decrypts at activation using age.identityPaths in modules/common.nix.
  bees = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILiN7IE2yEINWrltfMGz1B+kOoWWl+FW2I3MhMM/DfQ+";
  bee = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFUAyWK8i2SMBhJu5kExb6qPlRfvlbkCDNqCNFjq+8JT";
  nas = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEvjvNRDD37aeBUuZ+h+lZLUyTQN6AGO13aSnW2tC/Sf";
  gateway = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAk49Sp8/Tb9lZLmDlGNAvkb5CbTmy3gVYzwzCa+Nwee";
  think = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJUtTb6/GyfdYoZw/PxgRBYBk50By4+vPmJcYWV31/Qa";

  # Interactive coding/agent hosts (bee, bees, think)
  agentHosts = [
    crussell
    bees
    bee
    think
  ];
in
{
  "aws-env.age".publicKeys = [
    crussell
    bees
  ];
  # ── OpenRouter API key (opencode) ─────────────────────────────
  "openrouter-api-key.age".publicKeys = agentHosts;

  # ── Hindsight agent-memory server on bee ───────────────────────
  # HINDSIGHT_API_LLM_API_KEY (openrouter-api-key value, renamed for
  # the container — deepseek-v4.1-flash per-token since 2026-09-22,
  # after the coding-plan experiment starved interactive quota) +
  # HINDSIGHT_CP_ACCESS_KEY (UI gate). Deployed 0400
  # owner=crussell so the rootless user quadlet can read it
  # (hosts/bee/bubblebox/profile.toml, bubblebox [[secrets]]).
  "hindsight-env.age".publicKeys = [
    crussell
    bee
  ];

  # ── Z.AI API key (opencode) ───────────────────
  "zai-api-key.age".publicKeys = agentHosts;

  # ── tastyquant (bee) — trades.internal.crussell.io ─────────────
  # TT_SECRET, TT_REFRESH, TASTYTRADE_PRODUCTION, MARKETDATA_APP_KEY.
  # Materialized as ~/tastyquant/.env + .env.production by
  # hosts/bee/tastyquant.nix (owner=crussell for the user units).
  "tastyquant-env.age".publicKeys = [
    crussell
    bee
  ];

  # ── Restic backup secrets ──────────────────────────────────────
  # S3 credentials (shared by all backed-up machines: bees, bee, think)
  "restic-s3-credentials.age".publicKeys = agentHosts;
  # Per-machine restic repo passwords
  "restic-password-bees.age".publicKeys = [
    crussell
    bees
  ];
  "restic-password-bee.age".publicKeys = [
    crussell
    bee
  ];
  "restic-password-think.age".publicKeys = [
    crussell
    think
  ];

  # ── Gloo AI platform direct access ──────────────────────────────
  # GLOO_API_KEY for direct-to-platform work sessions (opencode on bees,
  # login shells via the age-decrypt zshenv pattern) AND for the Hermes
  # gateway's gloo provider (same value folded into
  # hermes-bee-env-glen.age at the 2026-09-06 single-brain collapse).
  "gloo-api-key.age".publicKeys = agentHosts;

  # ── Discord webhook for homelab alerts (#infra) ──────────────────
  # One line: DISCORD_WEBHOOK_URL=https://discord.com/api/webhooks/<id>/<token>
  # Shared across every NixOS host (modules/freshness-checks.nix) for
  # service failure alerts, freshness checks, restic backup alerts,
  # bubblebox drift/update checks, SMART alerts, CI/deploy notifications,
  # and the off-box gateway liveness watch (hosts/gateway/fleet-watch.nix).
  "discord-infra-webhook.age".publicKeys = [
    crussell
    bees
    bee
    nas
    gateway
    think
  ];

  # ── Beszel monitoring ──────────────────────────────────────────
  # Env file (KEY=<hub public key>, TOKEN=<universal token>) shared by
  # every beszel-agent. Created after first booting the hub.
  "beszel-agent-env.age".publicKeys = [
    crussell
    bees
    bee
    nas
    gateway
  ];

  # ── Cloudflare Workers/DO rapid-prototyping token (glen, crussell.dev) ──
  # CLOUDFLARE_API_TOKEN + CLOUDFLARE_ACCOUNT_ID scoped strictly to Account
  # Workers Scripts (Write) + Account Settings (Read) and Zone crussell.dev
  # Workers Routes (Write), DNS (Write), Zone (Read), and Access: Apps and
  # Policies (Edit) so agents can create/manage zone-level Access Bypass
  # rules for public `*.crussell.dev` apps. Consumed by
  # modules/agent-secrets.nix on bee, bees, and think for stock
  # `wrangler deploy` / `wrangler delete` and Cloudflare Access API calls.
  "cloudflare-lab-token.age".publicKeys = agentHosts;

  # ── Proton Pass agent token for bee ("Glen" vault) ───────────────
  # PROTON_PASS_PERSONAL_ACCESS_TOKEN (hermes-bee agent, 6m expiry — renew via
  # pass-cli agent renew) + PROTON_PASS_ENCRYPTION_KEY (env key provider for
  # headless pass-cli). Deployed 0440 group=hermes so agent shells (user
  # crussell) can source it directly without sudo.
  "proton-pass-env.age".publicKeys = [
    crussell
    bee
  ];

  # ── Monarch Money session (read-only `monarch` CLI) ─────────────
  # The monarch-mcp-server token JSON (auth_mode=cookie, cookies, device_uuid)
  # from `monarch-login`. Decrypted on bee, bees, and think by
  # modules/monarch.nix (owner crussell, 0400). Cookies expire after a few
  # months: re-login and re-encrypt with `monarch-session-encrypt`.
  "monarch-session.age".publicKeys = agentHosts;

  # ── Forgejo CLI credentials (fj, git.crussell.io) ──────────────
  # JSON credential store (`hosts."git.crussell.io"` Application token for
  # `glen` + `aliases."git.crussell.io:2222" = "git.crussell.io"`). Used by
  # `fj` (`forgejo-cli`) to authenticate against `git.crussell.io`. Deployed to
  # /run/agenix/forgejo-cli-keys (owner=crussell 0400) and materialized as
  # ~/.local/share/forgejo-cli/keys.json (0600) by modules/agent-secrets.nix
  # on bee, bees, and think.
  "forgejo-cli-keys.age".publicKeys = agentHosts;

  # ── Forgejo Actions runner auth tokens (services.forgejo-runner) ─
  # Raw runner auth token (no TOKEN= prefix) extracted from the existing
  # .runner state file so NixOS 26.11's services.forgejo-runner reconnects
  # with the existing runner UUIDs without re-registration. Consumed via
  # systemd LoadCredential (secrets.server.connections.default.token_url).
  "forgejo-runner-auth-bee.age".publicKeys = [
    crussell
    bee
  ];
  "forgejo-runner-auth-bees.age".publicKeys = [
    crussell
    bees
  ];

  # ── Forgejo API token (tea, git.crussell.io) ───────────────────
  # FORGEJO_TOKEN (single line) — scoped write:repository, write:issue,
  # read:issue, write:user, read:user. Exported to login shells by the
  # zshenv cache (modules/server-shell.nix) and agent harnesses via
  # modules/agent-secrets.nix.
  "forgejo-token.age".publicKeys = agentHosts;

  # ── Harmonia Nix binary cache signing key (bees) ───────────────
  # Nix binary cache private signing key for nix-cache.internal.crussell.io-1
  # (public key in modules/common.nix). Consumed by hosts/bees/harmonia.nix
  # via systemd LoadCredential (root-owned 0400 works with DynamicUser).
  "harmonia-signing-key.age".publicKeys = [
    crussell
    bees
  ];

  # ── Hermes Agent gateway on bee (single brain: Glen, all lanes) ─
  # 2026-09-06 single-brain collapse: the gloo work profile/bot was
  # retired; the default gateway serves personal + work lanes with one
  # bot (hermes-glen). This env carries its token plus GLOO_API_KEY
  # (work provider). Historical name kept to avoid re-encrypting.
  "hermes-bee-env-glen.age".publicKeys = [
    crussell
    bee
  ];

  # ── Kaneo (kaneo.app) on bees — kaneo.crussell.io ────────────────
  # kaneo-env: POSTGRES_PASSWORD + AUTH_SECRET for the Kaneo stack
  # (both openssl rand -hex 32; the same file feeds kaneo.container and
  # kaneo-postgres.container). Encrypted at creation time (2026-11-12)
  # by an agent session using `age -r <crussell key>` — no plaintext
  # ever committed; values generated fresh for this install (valid:
  # postgres volume not yet initialized). Rotating later requires
  # regenerating both the file and the postgres volume; see
  # docs/kaneo/README.md § Secrets.
  "kaneo-env.age".publicKeys = [
    crussell
    bees
  ];

  # ── Papra document manager on bees — papra.internal.crussell.io ──
  # AUTH_SECRET migrated from the imperative /var/lib/papra/auth.env
  # (preserving the live value so existing sessions remain valid).
  # Consumed as rootful EnvironmentFile=/run/agenix/papra-env by
  # hosts/bees/system-bubblebox/quadlets/papra.container (age.secrets.papra-env
  # declared in hosts/bees/configuration.nix).
  "papra-env.age".publicKeys = [
    crussell
    bees
  ];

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
