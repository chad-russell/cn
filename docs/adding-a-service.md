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

Existing examples: `hosts/bees/system-bubblebox/quadlets/linkding.container` (managed by `bubblebox --system` via `hosts/bees/system-bubblebox/profile.toml`), `hosts/bees/services/papra.container`, `hosts/bees/caddy/caddy.container`.

1. Add a `.container` file under `hosts/bees/` or `hosts/bees/caddy/`.
2. Add an `environment.etc."containers/systemd/<name>.container"` entry in a Nix module.
3. Ensure data directories/volumes in activation scripts if needed.
4. Deploy `bees` and start/restart `<name>.service`.
5. Add Caddy route if externally reachable.

## Rootless Quadlet on bee

bee's services run as rootless quadlets in crussell's user units rather than system units. Prefer declaring simple user quadlets under `hosts/bee/bubblebox/` (`[[dirs]]` + `[[quadlets]]`, see `hosts/bee/bubblebox/profile.toml` for `filebrowser.container`), or copy `hosts/bee/tastyquant.nix` for home-dir deployment checkouts with custom timers, and keep to the [home directory layout](home-directory-layout.md). Operating notes are in [hosts/bee/README.md](../hosts/bee/README.md).

## Caddy Route Change

1. Edit `hosts/bees/caddy/Caddyfile` for site blocks (wildcards) or `hosts/bees/caddy/routes/` for individual internal routes. Public `*.crussell.io` routes live in `hosts/gateway/caddy.nix` instead — see [hosts/gateway/README.md](../hosts/gateway/README.md).
2. Deploy `bees` so Nix updates `/etc/caddy`.
3. **Restart the Caddy container.** A `caddy reload` inside it is not enough — see [Updating Caddy Routes](../hosts/bees/README.md#updating-caddy-routes).
4. Test with `curl -I https://<host>` from a network that can resolve/reach the domain.
