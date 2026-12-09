# think — NixOS config for the ThinkPad T14 Gen 6

NixOS successor to the bootc host image in [`../thinkpad/host-image/`](../host-image/README.md).
Status: **not installed yet**. Built by CI, not a deploy target; the
switch itself is [`install.sh`](install.sh) (see "The switch").

| | |
|---|---|
| Evaluates and builds | every PR (`nix flake check` builds this toplevel like the servers') |
| Installed | no |
| Deployable | no — no `deployUser` in `lib/host-meta.nix`, so `nix run .#deploy` / `.#install` refuse it and `deploy.yml` (hardcoded host list) never contacts it |
| User layer | unchanged for now: [`../thinkpad/bubblebox/`](../thinkpad/README.md) stays the dotfile/tool/unit owner |
| Switch | [`install.sh`](install.sh): installs beside Bluefin and formats nothing. Rehearsed end to end with `nix run .#think-rehearsal` |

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
| GDM, GNOME, portals, audio | the Flatpak app set (`[flatpak]`) |
| podman, flatpak daemon, bubblebox runtime deps | the bubblebox engine (pinned release in `~/.local/bin`) |

One owner per file. That is also why this host gets no home-manager user:
`modules/server-home.nix` writes `~/.zshrc` and friends, which bubblebox
already manages.

## Ported from the image

| Containerfile / unit | Where |
|---|---|
| step 1: distrobox, zsh, just, fzf, nodejs/npm | `configuration.nix` |
| step 1.5: FUSE 2 for type-2 AppImages | `programs.appimage` (FHS view instead) + nix-ld |
| step 2: bibata cursors, adw-gtk3, Wayland utilities (grim, slurp, wl-clipboard, wf-recorder, …) | `desktop.nix` |
| step 2: niri, xwayland-satellite, the niri shell | not ported — GNOME is the only session |
| step 2: portals, geoclue, upower, power profiles | the GNOME module |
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

- **Nothing of the old compositor stack.** GNOME is the only session
  (decided 2026-12-09). niri, Ambxst and ShojiWM were not ported. Their
  user-layer pieces (`~/.config/niri`, the `ambxst` unit, …) are still
  declared in `../thinkpad/bubblebox/`; they are inert under GNOME and
  can be dropped from the profile after the switch.
- **bees as remote builder / substituter** for the laptop.
- **NixOS↔bubblebox integration** (module, Nix-built packages). Deliberately
  deferred until the switch has been daily-driven.

## Disk layout

`disk-config.nix` DESCRIBES the disk; `install.sh` is what adds to it.
Nothing is formatted.

```
nvme0n1p1  600M  vfat   ESP → /boot/efi   Fedora's loader, untouched
                                  + systemd-boot and the NixOS kernels
                                  (~57M per generation; 586M was free)
nvme0n1p2  2G    ext4   Bluefin's /boot — not mounted by NixOS, untouched
nvme0n1p3  475G  btrfs
  root          ostree deployment root      (Bluefin)
  var           Bluefin /var
  home       →  /home      carried over in place
  home-pre-nixos            copy-on-write snapshot of home, taken first
  nixos-root →  /
  nixos-nix  →  /nix
  nixos-var  →  /var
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

## The switch

`install.sh` does the whole thing. It is rehearsed against a disk image
with this ThinkPad's partition layout and UUIDs (below), and it refuses
to run on a disk it does not recognise.

Do it at the machine, from a NixOS live USB with physical access — not
over SSH. The config has never booted on this hardware, and a laptop
that will not boot away from home is a brick until you get there.

**Before you go** (on Bluefin; needs sudo):

1. Backups. `cjust backup` once, so the restic excludes include
   `~/.var/app` (#175), then `sudo systemctl start restic-backup.service`
   and let it finish. Then `sudo systemctl start restic-check.service`
   once: the weekly check had been failing on an ordering cycle (#177),
   so the repo has not been verified in months.
2. A NixOS live USB: write the installer ISO (MediaWriter is
   installed). 26.05 is what the config targets; a newer one works too —
   the ISO only supplies `nixos-install`, the system comes from the
   flake. It needs internet — Wi-Fi, or a phone over USB.

**On the day** (as root on the live USB):

```bash
# The repo. Its key is on the disk being installed, in home:
mkdir /tmp/h && mount -o subvol=home,ro /dev/nvme0n1p3 /tmp/h
GIT_SSH_COMMAND='ssh -i /tmp/h/crussell/.ssh/id_ed25519 -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new' \
  git clone git+ssh://git@git.crussell.io:2222/chad/cn.git /tmp/cn
umount /tmp/h

FLAKE=/tmp/cn /tmp/cn/hosts/think/install.sh     # DISK=/dev/nvme0n1 is the default
```

It downloads ~11G of store, then asks for two passwords: root (from
`nixos-install`) and `crussell`.

**Use the same password for `crussell` as on Fedora.** The carried-over
GNOME keyring (`~/.local/share/keyrings/login.keyring`: saved browser
and app secrets) unlocks with it at login.

**What the script does**, in order:

- Checks that it is the right disk (partition UUIDs), that it is not
  running from it, that 30G are free, and that it has not run before.
- Snapshots `home` → `home-pre-nixos` (copy-on-write, instant).
- Creates `nixos-root`, `nixos-nix`, `nixos-var` and mounts the target
  exactly as `disk-config.nix` describes.
- Copies over what lives outside `/home` on Bluefin: the NetworkManager
  profiles with their secrets (all twelve networks), the SSH host keys
  (so bee and bees never see a changed key), Bluetooth pairings, and the
  Nebula certs from the old podman volume.
- Refuses to continue without the agenix identity in `home`: a secret
  that cannot be decrypted stops the first boot.
- Runs `nixos-install`, then checks that a boot entry was written.

If it is interrupted, or refuses, run it again: it removes its own
partial work first. (It will not touch an install that completed.)

Bluefin keeps several ostree deployments, each with its own `/etc`. The
script takes the copy of each file with the newest modification time,
which is the one from the deployment you actually booted last; their
names do not order them.

**First boot.** systemd-boot is now first in the firmware boot order.
Fedora's loader is untouched, so Bluefin stays in the firmware boot menu
(F12 on a ThinkPad) as the way back. One thing to know: `bootctl` also
replaces the *fallback* loader at `EFI/BOOT/BOOTX64.EFI`, the path a
firmware uses only when no entry matches. Fedora's real entry,
`EFI/fedora`, is not affected.

**Going back.** Pick Fedora in the firmware menu: Bluefin's kernel,
`/boot` and `/etc` were never modified. To drop NixOS for good, boot
Bluefin and remove what was added:

```bash
sudo mount -o subvol=/ /dev/nvme0n1p3 /mnt
sudo btrfs subvolume delete /mnt/nixos-{root,nix,var} /mnt/home-pre-nixos
sudo efibootmgr | grep -i 'Linux Boot Manager'     # then: efibootmgr -b XXXX -B
```

Keep `home-pre-nixos` until the new system has been daily-driven.

## Rehearsal

```
nix run .#think-rehearsal [workdir]     # needs KVM (bee has it); a few minutes
```

Builds a stand-in for the ThinkPad's disk — same partitions, same
filesystem UUIDs, Bluefin-shaped contents including two ostree
deployments whose `/etc` differ — and runs `install.sh` against it in a
plain installer VM that sees the host's `/nix/store`. It then asserts
the result offline, boots the disk under OVMF with the EFI variables the
install registered, logs in over ssh with the fleet key, and saves
screenshots of the boot loader and the display manager into the work
directory.

The system it installs is the real config with two substitutions
(`rehearse/system.nix`): throwaway restic secrets encrypted to a
throwaway age key, so agenix is exercised for real; and Nebula off, so a
VM can never come up on the real overlay.

What a pass proves: the install script, the disk layout, systemd-boot
landing on an ESP that already holds Fedora's loader, carried-over
state, agenix at first boot, and the display manager starting. What it
cannot prove: anything about the real hardware (kernel, Wi-Fi firmware,
GPU, audio). That stays first-boot-on-the-laptop territory.

`nix flake check` builds the VM and lints the scripts (`bash -n` and
shellcheck at warning level); it does not run them.

## Cutover checklist (user layer, `../thinkpad/bubblebox/`)

Most of the user layer needs nothing: `home` carries the bubblebox
wrappers, the dotfile symlinks and the Flatpaks over as they are. What
remains, in order:

- **Before the switch, on Bluefin**, apply the two merged PRs that make
  the carried-over layer behave on NixOS and make it complete: #180 (a
  `PATH` that includes NixOS's programs, no `/usr/bin/…` paths, the
  bootc-era scripts stay quiet) and #179 (Steam, Gradia and Popcorn move
  into the per-user Flatpak installation, i.e. into `home`):

  ```
  cd ~/Code/cn && git pull
  cjust bubblebox-apply            # no sudo
  cjust flatpak-migrate-to-user    # sudo: drops the system copies
  ```
- **On first NixOS login:** the same password as on Fedora, so the
  carried-over GNOME keyring unlocks. Then open a terminal and check a
  carried tool (`rg --version`) and `flatpak list`.
- **When you trust it:** drop the niri/Ambxst/ShojiWM pieces from the
  profile (`ambxst` unit, `~/.config/niri`, `~/.config/shojiwm`, the
  `wl-party` and `vicinae` bits if unused), and the hand-installed
  `ambxst`, `axctl`, `matugen` in `~/.local/bin`.
- `ai.storyteller.artcraft-launcher` was a system Flatpak from a bundle,
  so it is not carried; reinstall it from its bundle if it is wanted.

## Files

```
think/
├── configuration.nix    # core: boot, hardware, network, user, ssh, packages
├── desktop.nix          # GDM + GNOME (the only session), portals, audio, utilities, flatpak
├── backup.nix           # restic → S3 (native port of the quadlet flow)
├── disk-config.nix      # the existing disk + the three nixos-* subvolumes
├── install.sh           # the switch: installs beside Bluefin, formats nothing
└── rehearse/            # nix run .#think-rehearsal: install onto a stand-in disk, then boot it
```
