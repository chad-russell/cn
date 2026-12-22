# modules/ — shared NixOS modules

Shared NixOS modules. Each host's `configuration.nix` lists what it imports; services that belong to a single host are defined in that host's own modules (see its README). The root [AGENTS.md](../AGENTS.md) holds the rules and the change workflow.

- `common.nix` — universal NixOS defaults shared across hosts: timezone, locale, nix settings/GC, `nix.channel.enable = false`, `age.identityPaths`, `programs.ssh.systemd-ssh-proxy.enable = false`, `zramSwap` (imported by `base-server.nix`)
- `base-server.nix` — server baseline: imports `common.nix`, `server-shell.nix`, `nebula-hosts.nix`, `bubblebox-host.nix`; user, key-only SSH, networkd, packages, NFS client
- `bubblebox-host.nix` — Nix-packaged `bubblebox` engine (`pkgs/bubblebox`), rootless runtime deps (`bubblewrap`, `fuse3`, `composefs`, `util-linux`), `programs.fuse.enable`, `~/.local/bin` on `PATH`, wrapper re-pointing, (with `serverProfile = true` on `bee`/`bees`) automatic switch/boot apply + daily drift/update checks for `hosts/server-bubblebox/`, and opt-in `systemProfile` (`bubblebox --system` kernel composefs mounts + direct-exec `/usr/local/bin` exports + optional per-host rootful quadlets, enabled on `bee` via `hosts/system-bubblebox/` and `bees` via `hosts/bees/system-bubblebox/`)
- `server-shell.nix` — shared zsh/CLI setup and default `EDITOR`/`VISUAL` for servers
- `nebula-client.nix` — shared Nebula client defaults (lighthouse IPs from `lib/host-meta.nix`, declarative certs from `nebula/pki/`, and agenix-decrypted host private keys)
- `nebula-hosts.nix` — `/etc/hosts` entries for overlay names, generated from `lib/host-meta.nix` (imported by `base-server.nix`)
- `podman-auto-update.nix` — unified nightly `podman auto-update` for quadlets with `AutoUpdate=registry` (`mode = "system"` or `"user"`), weekly dangling-image prune, and a daily `podman-orphan-containers` freshness check (`scripts/podman-orphan-containers.sh`) for containers whose quadlet unit was removed
- `restic-backup.nix` — shared restic backup job builder (optional NAS + S3, optional `excludeFile`, optional `btrfsSnapshot.enable` for crash-consistent read-only btrfs snapshot backups via private mount namespace, weekly integrity checks, automatic daily S3 freshness check)
- `agent-backups.nix` — shared server restic backup paths and excludes for coding-agent state (Paseo) on `bee` and `bees`
- `btrfs-snapshots.nix` — daily read-only Btrfs snapshot & prune timer (supports static `device` or dynamic `mountPoint` resolution via `findmnt` for multi-disk RAID arrays, with `alert-failure@` integration)
- `freshness-checks.nix` — periodic health checks (including default fleet `root-space`, `reboot-required` (≥30 days up on a kernel that is no longer the configured one) and `nebula-certs`), `homelab-notify` Discord `#infra` helper, and system/user `alert-failure@` alerting templates
- `liveness-watch.nix` — shared periodic ICMP ping and/or HTTP(S) liveness watcher with 3-strike alerting, 30-minute re-alerts, and recovery notices via `homelab-notify` (used by `hosts/gateway/fleet-watch.nix` and `hosts/bees/gateway-watch.nix`)
- `beszel-agent.nix` — Beszel agent (default-on for importers; imported by bees, bee, nas, gateway)
- `agent-secrets.nix` — shared user-readable agenix env files (`zai-api-key`, `gloo-api-key`, `openrouter-api-key`, `forgejo-token`) with `/etc/zshenv` export plus `forgejo-cli-keys` (`~/.local/share/forgejo-cli/keys.json`) for `bee`, `bees`, and `think`
- `agent-skills.nix` — links skills bundled with Nix-packaged tools (`homelab.agentSkills.fromNix`, e.g. `modules/preview.nix`) into `~/.agents/skills` and `~/.claude/skills`, and sweeps retired links; our own skills are vendored in the bubblebox profiles ([docs/agent-skills.md](../docs/agent-skills.md))
- `monarch.nix` — read-only Monarch Money CLI (`pkgs/monarch`: `monarch`, `monarch-login`, `monarch-session-encrypt`) plus the shared session secret `monarch-session` for `bee`, `bees`, and `think` (imported by `ai-harnesses.nix`)
- `ai-harnesses.nix` — shared agent harness CLIs (`codex`, `claude-code`, OpenCode 2.x, `cursor-cli`, `antigravity-cli`, `forgejo-cli`, `publish-artifact`, plus Numtide cache) for `bee`, `bees`, and `think`
- `opencode.nix` — OpenCode system config (`/etc/opencode/opencode.json`, the highest-precedence config file): the two Gloo providers, generated from `lib/models.nix` so OpenCode and Hermes share one catalog (imported by `ai-harnesses.nix`)
- `preview.nix` — `preview` CLI and bundled agent skill for `bee` and `bees`
- `paseo.nix` — `paseo` CLI and `paseo.service` lingering user service (`paseo-server` on `127.0.0.1:6767` + `<nebula-ip>:6767`, Nebula-only, relay off, CORS configured for `https://paseo.internal.crussell.io`): bundled web UI on `bees`, headless peer daemons on `bee` and `think`
- `wol-enable.nix` — Wake-on-LAN enablement (shared)
- `fzf-history-widget.zsh` — shared fzf Ctrl+R widget for zsh
