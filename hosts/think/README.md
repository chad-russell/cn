# think — NixOS config for the ThinkPad T14 Gen 6

NixOS successor to the bootc host image in [`../thinkpad/host-image/`](../host-image/README.md).
Status: **skeleton** — built by CI, not installed, not a deploy target.

| | |
|---|---|
| Evaluates and builds | every PR (`nix flake check` builds this toplevel like the servers') |
| Installed | no |
| Deployable | no — no `deployUser` in `lib/host-meta.nix`, so `nix run .#deploy` / `.#install` refuse it and `deploy.yml` (hardcoded host list) never contacts it |
| User layer | unchanged for now: [`../thinkpad/bubblebox/`](../thinkpad/README.md) stays the dotfile/tool/unit owner |

## Why this shape

The base OS and the app layer are separate decisions. NixOS replaces bootc
for the base (a switch is a `nixos-rebuild`, not an image build + reboot);
bubblebox and Flatpak keep delivering apps unmodified and sandboxed. The
boundary, enforced by `serverHome = false` in `flake.nix`:

| NixOS owns (`hosts/think/`) | bubblebox owns (`../thinkpad/bubblebox/`) |
|---|---|
| kernel, boot, firmware, kernel params | tools + devshells (`packages`) |
| networking, firewall, Nebula, Tailscale | dotfiles (`[[files]]`), dconf defaults layer |
| restic backup | user units (`[[units]]`) |
| GDM, niri, GNOME, portals, audio | the Flatpak app set (`[flatpak]`) |
| podman, flatpak daemon, bubblebox runtime deps | the bubblebox engine (pinned release in `~/.local/bin`) |

One owner per file. That is also why this host gets no home-manager user:
`modules/server-home.nix` writes `~/.zshrc` and friends, which bubblebox
already manages.

## Ported from the image

| Containerfile / unit | Where |
|---|---|
| step 1: distrobox, zsh, just, fzf, nodejs/npm | `configuration.nix` |
| step 1.5: FUSE 2 for type-2 AppImages | `programs.appimage` (FHS view instead) + nix-ld |
| step 2: niri, xwayland-satellite, bibata cursors, adw-gtk3, Wayland utilities (grim, slurp, wl-clipboard, wf-recorder, …) | `desktop.nix` |
| step 2: portals (gnome + gtk), geoclue, upower, power profiles | niri + GNOME modules |
| step 3.1: zsh as login shell | `configuration.nix` |
| step 3.5: `usbcore.autosuspend=-1` karg | `boot.kernelParams` |
| step 3.7: Nebula overlay names in `/etc/hosts` | `modules/nebula-hosts.nix` |
| step 3.9: nebula quadlet | `modules/nebula-client.nix` (native service) |
| step 3.9: tailscale quadlet (on demand) | `services.tailscale`, not started at boot |
| step 3.9: restic quadlets + timers + ntfy unit | `backup.nix` |
| sshd key-only drop-in, user linger | `configuration.nix` |

Not ported on purpose: SELinux (none on NixOS), the sudoers grant for
`bootc upgrade`, the insecure-registry drop-in, and the `/etc/hosts`
codegen glue — all bootc-era.

## Not ported yet

- **Desktop shell.** Ambxst + axctl (pinned release binaries) and ShojiWM
  (source build at a pinned commit, Containerfile steps 2.5 / 2.8) need
  derivations. Until then: GNOME is the fallback session and `niri` is
  stock. Follow-up PRs.
- **bees as remote builder / substituter** for the laptop.
- **NixOS↔bubblebox integration** (module, Nix-built packages). Deliberately
  deferred until the switch has been daily-driven.

## Disk layout

`disk-config.nix` DESCRIBES the existing disk; it creates nothing.

```
nvme0n1p1  600M  vfat   ESP        → /boot/efi   (boot loader only)
nvme0n1p2  2G    ext4   XBOOTLDR   → /boot       (kernels + initrds)
nvme0n1p3  475G  btrfs
  root         ostree deployment root   (Bluefin)
  var          Bluefin /var
  home       → /home      carried over in place
  nixos-root → /
  nixos-nix  → /nix
  nixos-var  → /var
```

**Carrying home over.** The `home` subvolume is mounted as `/home`
without reformatting, so nothing is restored: Flatpak app data
(`~/.var/app`, ~40G: browser profiles, logins, Bottles prefixes), the
bubblebox store and wrappers, `~/.ssh`, `~/.config`, `~/Code` all stay
byte-identical. Two consequences are pinned in `configuration.nix`:

- uid/gid stay 1000/1000 with the `crussell` usergroup (file ownership).
- `/var/home → /home` keeps resolving: Silverblue kept `$HOME` at
  `/var/home/crussell`, and carried-over files embed that spelling in
  absolute paths (bubblebox store symlinks, the dconf layer,
  `.desktop` files).

Nothing is formatted, so Bluefin's own boot entry remains as the
fallback until you delete `root` / `var`.

## Install outline (when you're at the machine)

Do this from a NixOS live USB with physical access, not over SSH: the
config has never booted on this hardware, and a laptop that fails to
boot away from home is a paperweight.

1. **Backups first.** Confirm the latest snapshot is good *and* that it
   includes Flatpak app data — see `../thinkpad/backup/excludes` (the
   `.var` exclusion must be gone before any wipe).
2. Fetch the flake on the live system and create the subvolumes:
   ```
   mount -o subvol=/ /dev/nvme0n1p3 /mnt
   btrfs subvolume create /mnt/{nixos-root,nixos-nix,nixos-var}
   umount /mnt
   ```
3. Mount exactly what `disk-config.nix` declares, then install:
   ```
   mount -o subvol=nixos-root /dev/nvme0n1p3 /mnt
   mkdir -p /mnt/{nix,var,home,boot,boot/efi}
   mount -o subvol=nixos-nix  /dev/nvme0n1p3 /mnt/nix
   mount -o subvol=nixos-var  /dev/nvme0n1p3 /mnt/var
   mount -o subvol=home       /dev/nvme0n1p3 /mnt/home
   mount /dev/nvme0n1p2 /mnt/boot
   mount /dev/nvme0n1p1 /mnt/boot/efi
   nixos-install --flake <cn>#think
   ```
4. Before rebooting, seed what NixOS doesn't manage (chroot into `/mnt`):
   - Nebula certs in `/etc/nebula/`: `ca.crt` from `nebula/pki/`, the
     host cert from `nebula/pki/thinkpad.crt`, the key via
     `age -d -i ~/.ssh/id_ed25519 nebula/pki/thinkpad.key.age`.
   - A password for `crussell` (`passwd`) — sudo is passworded here, and
     the account is created without one (SSH key login works regardless).
5. First boot: NixOS's systemd-boot installs into the ESP under its own
   path and firmware entry; Fedora's GRUB files are untouched, so Bluefin
   stays bootable from the firmware boot menu. Note that `/boot` is
   SHARED — Bluefin keeps its kernels and boot entries there too, so watch
   the 2G budget before deleting anything.

## Cutover checklist (user layer, `../thinkpad/bubblebox/`)

To do on the new OS, once it boots and reaches the overlay:

- `cjust setup` (installs the pinned engine under nix-ld, applies the
  committed lock: tools, dotfiles, units, Flatpaks).
- Retire the bootc-era units: `thinkpad-image-update.*` and
  `thinkpad-image-health.service` (they probe `bootc` and the image
  version stamp).
- `dconf-bubblebox-compile.service` calls `/usr/bin/mkdir` and
  `/usr/bin/sh`, which NixOS does not have — use `mkdir` / `/bin/sh`.
- `ambxst.service` execs `/usr/bin/ambxst` — repoint once packaged.
- `Exec=/usr/bin/flatpak run …` in the Zen autostart entry and the
  `zen-browser` wrapper: NixOS has no `/usr/bin/flatpak`. Bare `flatpak
  run` works on both OSes.
- Flatpaks installed outside the declared `[flatpak]` list today (the
  `ai.storyteller.*` bundles, `io.tangencylabs.solidcraft`) are not
  reinstalled by `bubblebox apply` — declare or drop them.

## Files

```
think/
├── configuration.nix   # core: boot, hardware, network, user, ssh, packages
├── desktop.nix         # GDM, niri + GNOME, portals, audio, utilities, flatpak
├── backup.nix          # restic → S3 (native port of the quadlet flow)
└── disk-config.nix     # the existing disk + the three nixos-* subvolumes
```
