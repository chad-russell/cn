# modules/ — shared NixOS modules

Shared NixOS modules. Each host's `configuration.nix` lists what it imports; services that belong to a single host are defined in that host's own modules (see its README). The root [AGENTS.md](../AGENTS.md) holds the rules and the change workflow.

- `base-server.nix` — server baseline: user, SSH, networkd, packages, GC, NFS client; sets `age.identityPaths`
- `server-shell.nix`, `server-home.nix` — shared zsh/CLI setup; Home-manager config for crussell on all servers
- `nebula-client.nix` — shared Nebula client defaults (used by servers)
- `nebula-hosts.nix` — `/etc/hosts` entries for overlay names, generated from `lib/host-meta.nix` (imported by `base-server.nix`)
- `restic-backup.nix` — shared restic backup job builder
- `btrfs-snapshots.nix` — Btrfs snapshot management
- `freshness-checks.nix` — periodic health checks with ntfy alerting
- `beszel-agent.nix` — Beszel agent (default-on for importers; imported by bees, bee, nas, gateway)
- `vector-log-shipper.nix` — journald→OpenObserve Vector agent (default-on for importers)
- `agent-secrets.nix` — shared user-readable agenix env files (`zai-api-key`, `gloo-api-key`, `openrouter-api-key`, `forgejo-token`) and `/etc/zshenv` export for `bee`, `bees`, and `think`
- `ai-harnesses.nix` — shared agent harness CLIs (`codex`, `claude-code`, OpenCode 2.x, `cursor-cli`, `antigravity-cli`, `cloudflared`, plus Numtide cache) for `bee`, `bees`, and `think`, and the `t3code-nix` user service (enabled on servers, disabled on `think`)
- `dsh.nix` — DeepSeek Harness (dsh) web UI on bee
- `sweatshop-sandbox-host.nix` — sweatshop sandbox host: rootless podman API over TCP on Nebula
- `wol-enable.nix` — Wake-on-LAN enablement (shared)
- `fzf-history-widget.zsh` — shared fzf Ctrl+R widget for zsh
