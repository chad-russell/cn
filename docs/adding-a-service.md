# Adding or Updating a Service

How to add a service to a host, or change an existing one. Each host's modules and containers are inventoried in its README — start from [Where to Look](../AGENTS.md#where-to-look).

## Addresses

Never hard-code a Nebula IP or the registry address. In Nix code, use `fleet = import ../../lib/fleet.nix;` and `fleet.hosts.<host>.nebula` / `fleet.registry`. In a quadlet or Caddy route file, write `@<host>.nebula@` or `@registry@` and install it with `text = fleet.render ./x.container;` (a directory: `fleet.renderDir pkgs "<name>" ./dir`). An unknown host in a placeholder fails the build.

## Preferred: native NixOS module

1. Add a `hosts/<host>/<service>.nix` module or edit the host config.
2. Import it from `hosts/<host>/configuration.nix`.
3. Open firewall ports declaratively with `networking.firewall.allowedTCPPorts` / `allowedUDPPorts` if needed.
4. Deploy with `nix run .#deploy -- <host>`.
5. Verify with `systemctl status`, `journalctl`, `podman compose logs`, and HTTP checks.

## System Podman Quadlet on bees

Existing examples: `hosts/bees/system-bubblebox/quadlets/{linkding,papra,excalidraw,jellyfin,kaneo,zot,immich-server}.container` (managed by `bubblebox --system` via `hosts/bees/system-bubblebox/profile.toml`, with `[vars]` for `@<host>.nebula@` and `restart_triggers` for config/network reloads), and `hosts/bees/caddy/caddy.container` (NixOS-managed with its own image-build + restart activation script in `hosts/bees/caddy.nix`).

1. Add the `.container` (and optional `.network` / `.volume`) file under `hosts/bees/system-bubblebox/quadlets/`.
2. Declare it under `[[quadlets]]` in `hosts/bees/system-bubblebox/profile.toml` (with `restart_triggers = [...]` if it depends on a bind-mounted config file or network, e.g. `zot.container` watching `zot/config.json`, or `kaneo.container` watching `quadlet:kaneo.network`).
3. Ensure data directories/volumes via `[[dirs]]` in `profile.toml`, or `systemd.tmpfiles.rules` in a Nix module when specific UID/GID ownership is required (e.g. Immich's `991:993`).
4. Deploy `bees` — `bubblebox-system-apply.service` reconciles the quadlet, runs `daemon-reload`, and restarts changed units automatically.
5. Add a Caddy route if externally reachable.

**Quadlet reload traps:**
- **Never declare a bare `systemd.services.<quadlet>`** for a Podman quadlet — NixOS writes an `ExecStart`-less stub in `/etc/systemd/system/<quadlet>.service` that shadows `/run/systemd/generator/<quadlet>.service` and breaks the unit.
- **Do not rely on `systemd.services.<quadlet> = { overrideStrategy = "asDropin"; restartTriggers = [ ... ]; };`** — NixOS's `switch-to-configuration-ng` skips every unit whose `FragmentPath` is not under `/etc/systemd/system`, so drop-in `X-Restart-Triggers` on generator-created quadlet units are silently ignored. Put `[Unit]` settings like `OnFailure=` directly in the `.container` file, and use `bubblebox` `restart_triggers` for config/network/secret-triggered restarts.

## Rootless Quadlet on bee

bee's services run as rootless quadlets in crussell's user units rather than system units. Declare them under `hosts/bee/bubblebox/` (`[[dirs]]` + `[[quadlets]]`, see `hosts/bee/bubblebox/profile.toml` for `comfylab.container`, `hindsight.container`, and `tastyquant.container`), and keep to the [home directory layout](home-directory-layout.md). Operating notes are in [hosts/bee/README.md](../hosts/bee/README.md).

## Caddy Route Change

1. Edit `hosts/bees/caddy/Caddyfile` for site blocks (wildcards) or `hosts/bees/caddy/routes/` for individual internal routes. Public `*.crussell.io` routes live in `hosts/gateway/caddy.nix` instead — see [hosts/gateway/README.md](../hosts/gateway/README.md).
2. Deploy `bees` so Nix updates `/etc/caddy`.
3. **Restart the Caddy container.** A `caddy reload` inside it is not enough — see [Updating Caddy Routes](../hosts/bees/README.md#updating-caddy-routes).
4. Test with `curl -I https://<host>` from a network that can resolve/reach the domain.
