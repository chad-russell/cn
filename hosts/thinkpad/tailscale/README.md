# Tailscale (on-demand)

`think` runs Tailscale as a native service: `services.tailscale` in
[`hosts/think/configuration.nix`](../../think/configuration.nix). It is
deliberately **on demand**: installed, but `tailscaled` is not enabled at
boot, so it costs nothing until it is started.

Nebula is the always-on overlay for reaching the homelab. Tailscale is for
ad-hoc access to other tailnet devices, which is occasional, so it is
started and stopped by hand.

```bash
sudo systemctl start tailscaled     # daemon up; does not log in by itself
sudo tailscale up                   # first time: prints a URL to open in a browser
sudo tailscale status
sudo systemctl stop tailscaled      # tunnel and routes torn down
```

Auth state lives in `/var/lib/tailscale`, so later `tailscale up` calls
reuse the login. As of 2026-12-10 that directory does not exist yet: the
service has not been started on NixOS, so the first use needs the browser
login. (Under Bluefin the state was in a podman volume, which is gone.)

## Changing preferences

Preferences are arguments to `tailscale up` (`--hostname=…`,
`--accept-routes`, `--exit-node=…`). Once the state holds a non-default
preference, Tailscale refuses a later `tailscale up` that does not re-mention
it ("changing settings via 'tailscale up' requires mentioning all non-default
flags"). So change preferences with `sudo tailscale up <all your flags>`, or
`sudo tailscale set --<flag>` for one, rather than by re-running a bare `up`.

## Routing

An exit node that takes the default route, or `--accept-routes`, can hijack
traffic to the Nebula overlay (`10.10.0.0/24`) and the home LAN
(`192.168.20.0/24`) while connected. Check `ip route` after connecting, and
enable those selectively.

## History

Until 2026-12-10 this was a rootful podman quadlet with a container-boot
image and its own setup script, matching the Nebula quadlet of the Bluefin
days. Both are in git history.
