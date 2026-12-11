# think — ThinkPad T14 Gen 6 (NixOS + bubblebox)

NixOS system configuration and bubblebox user layer for `think` (Intel Core Ultra 7 258V, Lunar Lake). Replaced the Bluefin host image in December 2026; NixOS is the only OS on the laptop.

| | |
|---|---|
| Evaluates & builds | every PR (`nix flake check` builds `.#nixosConfigurations.think`) |
| Deployable | no — no `deployUser` in `lib/host-meta.nix`; apply changes on the laptop |
| Boot | systemd-boot on the 600M EFI partition (`/boot/efi`), 6 generations kept |
| Session | GDM + GNOME only |
| Nebula | native `nebula@homelab`, `10.10.0.10` |
| Tailscale | native `services.tailscale`, on demand (disabled at boot) |
| Backup | `restic-backups-think.timer` (daily S3) + `restic-backups-think-check.timer` (weekly) |
| Coding agents | local CLIs via `modules/ai-harnesses.nix` (`codex`, `claude-code`, `opencode`, `antigravity-cli`, `cursor-cli`, `cloudflared`) + `/run/agenix/*` secrets; T3 Code desktop via self-updating AppImage |
| User layer | [`bubblebox/`](bubblebox/profile.toml) (tools, dotfiles, dconf defaults, user units, Flatpaks) + [`Justfile`](Justfile) (`cjust`) |
| Reinstall | not scripted (see [Reinstall](#reinstall)) |

## Applying changes

**OS layer** — at the laptop (passworded sudo, not from an agent shell):

```bash
cd ~/Code/cn && git pull && sudo nixos-rebuild switch --flake .#think
```

CI builds on `bees` warm closures for the laptop: `modules/common.nix` configures `bees`'s signed Harmonia binary cache (`https://nix-cache.internal.crussell.io`) on every non-`bees` host, so `nixos-rebuild` fetches pre-built store paths over Nebula (and falls through cleanly via `connect-timeout = 5` when away from Nebula). Roll back with `sudo nixos-rebuild switch --rollback` or by picking an older generation in systemd-boot.

**User layer** — via `cjust` (defined in `bubblebox/files/.zshrc`, pointing at `hosts/think/Justfile`):

```bash
cjust                    # fuzzy recipe chooser (just --choose)
cjust setup              # first run: install pinned bubblebox engine + doctor + apply + fj
cjust bubblebox-apply    # realize the committed profile + lock (tools, dotfiles, units, flatpaks)
cjust bubblebox-upgrade  # pull new CI builds, apply, update bubblebox/profile.lock
cjust bubblebox-plan     # dry-run (add --refresh to preview an upgrade)
cjust status             # NixOS generation + bubblebox state
cjust -l                 # list all recipes
```

## Ownership boundary

One owner per layer, enforced by `serverHome = false` in `flake.nix` (omits `home-manager` on `think` so NixOS and bubblebox never compete over user config):

| NixOS owns (`hosts/think/*.nix`) | bubblebox owns (`hosts/think/bubblebox/`) |
|---|---|
| kernel, boot, firmware, kernel params | CLI tools + devshells (`packages`) |
| networking, firewall, Nebula, Tailscale | host-native dotfiles (`[[files]]`), dconf defaults layer |
| restic S3 backup (`backup.nix`) | systemd user units (`[[units]]`) |
| GDM, GNOME, portals, audio, Flatpak daemon | per-user Flatpak app set (`[flatpak]`) |
| podman, bubblebox runtime deps (`bwrap`, `fuse3`, `composefs`), `nix-ld`, `appimage-run` | pinned bubblebox engine in `~/.local/bin` (`cjust bubblebox-install`) |
| coding-agent CLIs + `/run/agenix/*` & `/etc/zshenv` secrets (`modules/ai-harnesses.nix`, `modules/agent-secrets.nix`) | T3 Code & PhysCAD AppImage launchers (`~/.local/bin/{t3code,physcad}`) |

`services.t3code-nix.enable = false` in `configuration.nix` opts out of the headless server unit (`t3code-nix.service`) while still inheriting the shared coding-agent CLIs, Numtide cache, and agenix provider secrets (`ZHIPU_API_KEY`, `OPENROUTER_API_KEY`, `GLOO_API_KEY`, `FORGEJO_TOKEN`).

## User layer (`bubblebox/` & `cjust`)

- **Consumer model:** the bubblebox engine is a pinned Forgejo release (`bubblebox_version` in `Justfile`); packages are built, signed, and published to `https://bubblebox.internal.crussell.io` by `bubblebox-pkgs` CI. `cjust bubblebox-apply` symlinks `~/.config/bubblebox/profile.toml` in place to `hosts/think/bubblebox/profile.toml` and mirrors `bubblebox/profile.lock` next to it (commit `profile.lock` alongside profile edits).
- **Daily drift/update check:** `thinkpad-bubblebox-check.timer` runs read-only `bubblebox plan --json` (drift) and `plan --refresh` (new CI builds), plus dconf divergence and unit-enablement checks. Sends one ntfy alert (`homelab-alerts`) per distinct state; silent when healthy or away from home. Never mutates the machine.
- **Dotfiles (`bubblebox/files/` + `[[files]]`):** content-addressed blobs symlinked into `$HOME` by `bubblebox apply`. Declarative — edit under `bubblebox/files/` and re-run `cjust bubblebox-apply`. No secrets here (use agenix).
- **GNOME settings (dconf defaults):** declared in `bubblebox/files/.config/dconf/bubblebox.d/00-thinkpad` and compiled into a file-db layered *under* the user-db via `DCONF_PROFILE` (`20-dconf.conf`). Changes made in Settings still win; `dconf reset <key>` falls back to the repo value. Helpers: `dconf-bubblebox status`, `dconf-bubblebox adopt`, `dconf-bubblebox accept <key>`.
- **Flatpak apps (`[flatpak]`):** managed per-user (`~/.local/share/flatpak`). `cjust bubblebox-apply` installs missing apps and heals manual removals; unmanaged apps are left alone. Update with `flatpak update --user`.
- **Self-updating AppImages (PhysCAD, T3 Code):** binaries stay out of the bubblebox store and update in-place via `electron-updater`; repo-managed launchers (`~/.local/bin/{physcad,t3code}`) bootstrap missing payloads (manifest-verified sha512 + size) and exec `appimage-run` on NixOS.
  - **PhysCAD** (`cjust physcad*`): payload at `~/.local/opt/physcad/PhysCAD-*-x86_64.AppImage`. Set `linuxIntegration.off = true` in `~/.config/PhysCAD/physcad-settings.json` to suppress its duplicate menu entry; MIME registration + 512px icons live in `bubblebox/files/`.
  - **T3 Code** (`cjust t3code*`): version-free payload at `~/.local/opt/t3code/T3-Code-x86_64.AppImage` (do not move — `~/.t3/bin/t3` embeds this path). The launcher loads `/run/agenix/*` tokens for desktop-menu launches (where `/etc/zshenv` has not run) and exports `T3CODE_DESKTOP_LAUNCHER_PATH` so the app's hidden `t3code://` URL handler points at the launcher. `x-scheme-handler/t3code` is pre-declared in `mimeapps.list`.
- **Explicit state roots:** `~/Code` (work), `~/.var/app/` (Flatpak state), `~/.local/share/bubblebox/` (content store & per-tool persist dirs), `/run/user/$UID/bubblebox/` (ephemeral FUSE mounts).

## On-demand VPNs

### Tailscale

Configured via `services.tailscale` in `configuration.nix` with `wantedBy = lib.mkForce []` — installed, not started at boot. Nebula is the always-on homelab overlay; Tailscale is for ad-hoc access to other tailnets:

```bash
sudo systemctl start tailscaled     # daemon up; does not log in by itself
sudo tailscale up                   # first time prints a browser login URL
sudo tailscale status
sudo systemctl stop tailscaled      # tears down tunnel and routes
```

- Auth state persists in `/var/lib/tailscale` once logged in.
- Changing preferences after initial login requires passing all non-default flags to `tailscale up`, or modifying one flag with `sudo tailscale set --<flag>`.
- **Routing caveat:** `--exit-node` or `--accept-routes` can hijack traffic to Nebula (`10.10.0.0/24`) and home LAN (`192.168.20.0/24`). Check `ip route` after connecting.

### Wycliffe GlobalProtect VPN

On-demand rootful podman container (`gpclient` with CAS/SSO browser auth):

```bash
cd ~/Code/cn/hosts/think/wycliffe-vpn
./connect.sh
```

See [`wycliffe-vpn/README.md`](wycliffe-vpn/README.md) for auth flow, routing caveats, and image updates.

## Backups

`backup.nix` configures native S3-only restic backups of `/home/crussell` (daily backup + prune `--keep-daily 30 --keep-monthly 12`, weekly 5% integrity check, ntfy alerts on `homelab-backups`). Excludes live in [`backup/excludes`](backup/excludes); manual snapshot/restore commands live in [`backup/README.md`](backup/README.md).

## Boot & disk layout

`systemd-boot` lives on the 600M EFI partition (`nvme0n1p1`, mounted at `/boot/efi`), alongside kernels and initrds (~55M per generation, `configurationLimit = 6`). To inspect EFI boot entries without installing `efibootmgr`:

```bash
nix build --no-link --print-out-paths nixpkgs#efibootmgr
/nix/store/<path>/bin/efibootmgr -v
```

`disk-config.nix` **describes** the disk (pinned by UUID); it does not partition or format anything:

```text
nvme0n1p1  600M  vfat   ESP → /boot/efi   systemd-boot + kernels/initrds
nvme0n1p2  2G    ext4   unused (legacy Bluefin /boot)
nvme0n1p3  475G  btrfs
  home       →  /home       (carried over in place; uid/gid pinned at 1000/1000)
  nixos-root →  /
  nixos-nix  →  /nix
  nixos-var  →  /var
```

`/var/home → /home` is kept as a tmpfiles symlink in `configuration.nix` so carried-over paths (bubblebox symlinks, `.gitconfig`, `10-bubblebox.conf`, `.desktop` files) keep resolving.

### State outside `/nix/store`

NixOS does not manage these; a rebuild leaves them alone, and a reinstall must recreate or restore them:

| Path | What | On a reinstall |
|---|---|---|
| `/etc/nebula/{ca.crt,host.crt,host.key}` | Nebula identity (`modules/nebula-client.nix` only reads them) | copy from `nebula/pki/thinkpad.crt` and `thinkpad.key.age` |
| `~/.config/age/key.txt` | fleet age identity (required by agenix at activation) | copy from `bees`; see `secrets/README.md` |
| `/etc/NetworkManager/system-connections` | Wi-Fi profiles and secrets | rejoin networks or restore |
| `/etc/ssh/ssh_host_*_key` | SSH host keys | regenerate; update `known_hosts` elsewhere |
| `/var/lib/bluetooth` | Bluetooth pairings | pair again |

## Disk space

All four btrfs subvolumes share the 475G partition (`nix.gc` runs weekly, keeping 15 system generations). To inspect real per-subvolume usage (accounting for shared extents without enabling qgroups):

```bash
sudo btrfs subvolume list /
sudo mkdir /tmp/btrfs-top && sudo mount -o subvol=/ /dev/nvme0n1p3 /tmp/btrfs-top
sudo btrfs filesystem du -s /tmp/btrfs-top/*/
sudo umount /tmp/btrfs-top && sudo rmdir /tmp/btrfs-top
```

## Operational notes

- **AppImages & foreign binaries:** `programs.appimage` (`appimage-run`) runs type-2 AppImages in a bwrap FHS env while keeping `$APPIMAGE` pointed at the real file so `electron-updater` still works. `programs.nix-ld` carries the same FHS library set plus `fuse` (libfuse 2) so payloads run outside `appimage-run` (e.g., `~/.t3/bin/t3`) also load.
- **Icon cache trap:** never leave a stale `icon-theme.cache` in `~/.local/share/icons/hicolor` — GTK trusts it until the directory mtime advances and hides newly added icons (like T3 Code or PhysCAD). Delete the cache file or re-run `gtk-update-icon-cache` after changes.
- **GTK CSS hazard:** a user `~/.config/gtk-{3,4}.0/gtk.css` overrides all dconf theming and can make the GNOME dark-mode toggle appear broken; delete it when retiring any tool that writes it.
- **Slack on Wayland (optional):** `flatpak override --user --env=ELECTRON_OZONE_PLATFORM_HINT=auto com.slack.Slack`.
- **Legacy keyring note:** if an Electron app loses credentials from pre-NixOS `oo7` storage (`~/.local/share/keyrings/v1/login.keyring`), extract via `oo7-cli -k ~/.local/share/keyrings/v1/login.keyring -s <pw> lookup --secret-only application=<app> xdg:schema=chrome_libsecret_os_crypt_password_v2` and store into `gnome-keyring` via `secret-tool store`.
- **Open items:** optional `bees` remote builder for `think` (the Harmonia binary substituter at `https://nix-cache.internal.crussell.io` is already live); deeper NixOS↔bubblebox integration.

## Reinstall

**Not scripted** (`nix run .#install` refuses `think`). Outline from a NixOS live USB:

1. Back up first; note the hand-placed state outside the backup (table above).
2. Create partitions/subvolumes matching [Boot & disk layout](#boot--disk-layout) and mount them; update UUIDs in `disk-config.nix` if filesystems were recreated.
3. Place the fleet age identity at `/mnt/home/crussell/.config/age/key.txt` before first boot (agenix needs it at activation for `backup.nix` and `modules/agent-secrets.nix`).
4. Run `nixos-install --flake <repo>#think`, then place `/etc/nebula/{ca.crt,host.crt,host.key}` before rebooting.
5. Restore `/home/crussell` from restic (`backup/README.md`) and run `cjust setup`.

## Files

```text
hosts/think/
├── configuration.nix    # core OS: boot, hardware, network, Nebula, Tailscale, user, ssh, host packages
├── desktop.nix          # GDM + GNOME, PipeWire, Wayland utilities, fonts, Flatpak daemon
├── backup.nix           # native restic → S3 systemd units + ntfy failure alerts
├── disk-config.nix      # disk/subvolume description (UUID-pinned)
├── Justfile             # `cjust` task runner (setup, bubblebox, AppImages, zen-memlimit, ssh, status, llama)
├── backup/              # restic excludes file + manual backup/restore runbook
├── bubblebox/           # declarative user profile (profile.toml, profile.lock, files/, units/, fj.toml)
└── wycliffe-vpn/        # on-demand GlobalProtect rootful podman script + README
```
