# modules/ — shared NixOS modules

Shared NixOS modules. Each host's `configuration.nix` lists what it imports; services that belong to a single host are defined in that host's own modules (see its README). The root [AGENTS.md](../AGENTS.md) holds the rules and the change workflow.

- `common.nix` — universal NixOS defaults shared across hosts: timezone, locale, nix settings/GC, `nix.channel.enable = false`, `age.identityPaths`, `programs.ssh.systemd-ssh-proxy.enable = false`, `zramSwap` (imported by `base-server.nix`)
- `base-server.nix` — server baseline: imports `common.nix`, `server-shell.nix`, `nebula-hosts.nix`, `bubblebox-host.nix`; user, key-only SSH, networkd, packages, NFS client
- `bubblebox-host.nix` — Nix-packaged `bubblebox` engine (`pkgs/bubblebox`), rootless runtime deps (`bubblewrap`, `fuse3`, `composefs`, `util-linux`), `programs.fuse.enable`, `~/.local/bin` on `PATH`, wrapper re-pointing, (with `serverProfile = true` on `bee`/`bees`) automatic switch/boot apply + daily drift/update checks for `hosts/server-bubblebox/`, and opt-in `systemProfile` (`bubblebox --system` kernel composefs mounts + direct-exec `/usr/local/bin` exports + optional per-host rootful quadlets, enabled on `bee` via `hosts/system-bubblebox/` and `bees` via `hosts/bees/system-bubblebox/`)
- `server-shell.nix` — shared zsh/CLI setup and default `EDITOR`/`VISUAL` for servers
- `nebula-client.nix` — shared Nebula client defaults (reads lighthouse IPs from `lib/host-meta.nix`)
- `nebula-hosts.nix` — `/etc/hosts` entries for overlay names, generated from `lib/host-meta.nix` (imported by `base-server.nix`)
- `podman-auto-update.nix` — unified nightly `podman auto-update` for quadlets with `AutoUpdate=registry` (`mode = "system"` or `"user"`)
- `quadlet-reload.nix` — automatic `systemctl daemon-reload` + `try-restart` on NixOS switch for NixOS-declared system Podman quadlets (`/etc/containers/systemd/*.{container,network,volume}`) and optional `extraWatchFiles` (enabled on `bees` and `nas`; seeds markers without restarting on first rollout/boot)
- `restic-backup.nix` — shared restic backup job builder (optional NAS + S3, optional `excludeFile`, weekly integrity checks, automatic daily S3 freshness check)
- `agent-backups.nix` — shared server restic backup paths, excludes, and `~/.orca` tmpfiles rule for coding-agent state (T3 Code, `sagent`, Orca, Paseo) on `bee` and `bees`
- `btrfs-snapshots.nix` — Btrfs snapshot management
- `freshness-checks.nix` — periodic health checks + system and user `ntfy-failure@` alerting templates
- `beszel-agent.nix` — Beszel agent (default-on for importers; imported by bees, bee, nas, gateway)
- `vector-log-shipper.nix` — journald→OpenObserve Vector agent (default-on for importers)
- `agent-secrets.nix` — shared user-readable agenix env files (`zai-api-key`, `gloo-api-key`, `openrouter-api-key`, `forgejo-token`) with `/etc/zshenv` export plus `forgejo-cli-keys` (`~/.local/share/forgejo-cli/keys.json`) for `bee`, `bees`, and `think`
- `agent-skills.nix` — links skills bundled with Nix-packaged tools (`homelab.agentSkills.fromNix`, set by tool modules via `lib/mk-toolkit-service.nix`) into `~/.agents/skills` and `~/.claude/skills`, and sweeps retired links; our own skills are vendored in the bubblebox profiles ([docs/agent-skills.md](../docs/agent-skills.md))
- `monarch.nix` — read-only Monarch Money CLI (`pkgs/monarch`: `monarch`, `monarch-login`, `monarch-session-encrypt`) plus the shared session secret `monarch-session` for `bee`, `bees`, and `think` (imported by `ai-harnesses.nix`)
- `ai-harnesses.nix` — shared agent harness CLIs (`codex`, `claude-code`, OpenCode 2.x, `cursor-cli`, `antigravity-cli`, `forgejo-cli`, `publish-artifact`, plus Numtide cache) for `bee`, `bees`, and `think`, and the `t3code-nix` user service (enabled on servers, disabled on `think`)
- `dsh.nix` — DeepSeek Harness (dsh) web UI on bee
- `sagent.nix` — `sagent` + `preview` CLIs and `sagent.service` lingering user service (`sagent serve` on `<nebula-ip>:7474`) for `bee` and `bees`
- `paseo.nix` — `paseo` CLI and `paseo.service` lingering user service (`paseo-server` on `127.0.0.1:6767` + `<nebula-ip>:6767`, Nebula-only, relay off, CORS configured for `https://paseo.internal.crussell.io`): bundled web UI on `bees`, headless peer daemons on `bee` and `think`
- `forgery.nix` — `forgery` CLI (`bee`, `bees`) and optional `forgery.service` lingering user service (`forgery serve` on `10.10.0.6:7475` on `bees`)
- `quadview.nix` — `quadview` CLI and `quadview.service` lingering user service (`quadview serve` on `<nebula-ip>:7476`; `bees` runs as the unified multi-host hub aggregating `bee` as an API-only peer)
- `wol-enable.nix` — Wake-on-LAN enablement (shared)
- `fzf-history-widget.zsh` — shared fzf Ctrl+R widget for zsh
