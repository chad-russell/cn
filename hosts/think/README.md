# think — NixOS config for the ThinkPad T14 Gen 6

The NixOS config `think` runs. It replaced the Bluefin (bootc) host image
the laptop ran until 2026-12-09; the image's sources, its CI job and
nightly build, and the laptop-side update timer were removed from the repo
on 2026-12-10 (git history has them).
Status: **installed 2026-12-09** with
[`install.sh`](install.sh) (see "The switch"); running
`nixos-system-think` 26.05. Built by CI, not a deploy target.

| | |
|---|---|
| Evaluates and builds | every PR (`nix flake check` builds this toplevel like the servers') |
| Installed | yes, 2026-12-09, beside Bluefin (still bootable from the firmware menu) |
| Deployable | no — no `deployUser` in `lib/host-meta.nix`, so `nix run .#deploy` / `.#install` refuse it and `deploy.yml` (hardcoded host list) never contacts it. Apply changes on the laptop (below) |
| Session | GNOME only |
| Nebula | native `nebula@homelab`, `10.10.0.10` |
| Backup | `restic-backups-think.timer` (+ weekly `restic-backups-think-check.timer`) |
| User layer | unchanged for now: [`../thinkpad/bubblebox/`](../thinkpad/README.md) stays the dotfile/tool/unit owner |
| Switch | done with [`install.sh`](install.sh): installed beside Bluefin, formatted nothing. Rehearsed end to end with `nix run .#think-rehearsal` |

## Applying changes

At the laptop (sudo asks for a password, so not from an agent shell):

```bash
cd ~/Code/cn && git pull && sudo nixos-rebuild switch --flake .#think
```

Building `.#think` on bees first does not help: the laptop has no remote
builder or substituter yet (see "Not ported yet"), so it builds what it
needs itself. Roll back with `sudo nixos-rebuild switch --rollback` or by
picking an older generation in systemd-boot.

## After the switch

Fixes made after the first boot, and what is still open:

- **`/var/home → /home`** is kept (tmpfiles) for carried-over absolute
  paths. The bubblebox engine ≤ 0.4.2 bound `/var/home` into its
  sandboxes, which broke every `writable_home` tool (ghostty and others:
  `bwrap: Can't mount on symlink destination /var/home`). Fixed in
  bubblebox 0.4.3 (chad/bubblebox#14, tag `v0.4.3`), which is the
  `bubblebox_version` pinned in [`../thinkpad/Justfile`](../thinkpad/Justfile).
- **Keyring: Bluefin used oo7, NixOS GNOME runs gnome-keyring.** Secrets
  stored after Bluefin's oo7 migration live in
  `~/.local/share/keyrings/v1/login.keyring`, a format gnome-keyring
  never reads; it only sees the older `login.keyring` beside it. Electron
  apps whose safe-storage key was only in v1 generate a fresh key on
  first launch and lose what they encrypted — T3 Code renamed its saved
  remote connections to `connection-catalog.json.<hash>.undecryptable`
  and then tried to re-pair over SSH. Recovery: read the old key with
  `oo7-cli -k ~/.local/share/keyrings/v1/login.keyring -s <login
  password> lookup --secret-only application=<app>
  xdg:schema=chrome_libsecret_os_crypt_password_v2`, store it with
  `secret-tool store` under the same attributes, and restore the
  `.undecryptable` file. Do it from a script — pasting a `read -s`
  line into zsh eats the next pasted line as the password.
- **Flatpak launchers.** Flatpak writes each app's launcher when it
  deploys the app, naming the `flatpak` binary by the path it has at
  that moment. The 41 apps last deployed on Bluefin said
  `/usr/bin/flatpak`, which does not exist here, and GNOME's desktop
  database refuses a launcher whose program is missing. So those apps
  were missing from GNOME's list, D-Bus activation failed
  (Sushi/NautilusPreviewer), and the menu entries were dead. Fixed by
  deploying them again on 2026-12-09, which rewrites the launchers the
  way flatpak is built to write them on NixOS (`flatpak`, found on the
  `PATH`; nixpkgs patches it for exactly that), with no download since
  the apps were current:

  ```
  flatpak install --user --reinstall --noninteractive --assumeyes <app-id>
  ```

  Apps installed from a single-file bundle have no remote to install
  from again; for those six, the one token was edited in place, in
  flatpak's stored copy and in the exported one. There is no
  `/usr/bin/flatpak` compatibility symlink, on purpose: it would keep
  wrong files loadable instead of correcting them, and unlike
  `/var/home` these files are generated, and generated correctly from
  now on.
- **AppImages** (t3code, physcad): the bubblebox launchers hash with
  coreutils (no `openssl` on a stock NixOS `PATH`) and exec
  `appimage-run` when `/etc/NIXOS` exists. nix-ld carries
  appimageTools' FHS library set plus `fuse` (libfuse 2), so payloads run
  outside `appimage-run` — chiefly the `~/.t3/bin/t3` shim — still load.
- **Channels off** (`nix.channel.enable = false`): `NIX_PATH` is just the
  system's flake nixpkgs, so `nix-shell -p` stops warning about root's
  missing channels.
- **A launcher from before the profile.**
  `~/.local/share/applications/com.slack.Slack.desktop` was a hand-made
  Slack override from October (it added a Wayland flag). It sat in the
  directory GNOME reads first, so it shadowed Flatpak's own launcher.
  Removed. Slack native on Wayland, if wanted, is
  `flatpak override --user --env=ELECTRON_OZONE_PLATFORM_HINT=auto
  com.slack.Slack`.
- **Icons.** An icon cache left in `~/.local/share/icons/hicolor` on
  2026-12-08 hid T3 Code's icon; deleting it was the fix (the note in
  `../thinkpad/bubblebox/profile.toml` says how that happens).
  PhysCAD's icon sat in a `1024x1024` folder, a size no icon theme
  lists, so it was never found by name; it now lives in `512x512`
  (`profile.toml`).
- **Leftovers:** `~/.local/bin/buzz` is a dangling symlink to a retired
  tool (safe to delete). The niri/Ambxst/ShojiWM user-layer pieces are
  inert under GNOME (see "Not ported yet"). `~/.cache/think-switch` (the
  switch installer, 0.6G) is already gone (checked 2026-12-10).
- **Bootc tooling is out of the repo (2026-12-10):** the `host-image/`
  sources, the `thinkpad-image` CI job and nightly build on bees, the
  `image-*` and `hosts-sync` `cjust` recipes, and the bubblebox
  `thinkpad-image-update` timer and `thinkpad-image-health` gate. The
  timer unit was still enabled on this machine until
  `cjust bubblebox-apply` took the removal; Bluefin itself is untouched
  and still boots.

## Disk space

One 475G btrfs volume holds everything: Bluefin (its deployments and the
ostree repo), NixOS (`/nix`, `/var`, `/`), and `home`, which both share.
On 2026-12-10 it was **91% full: 423G used, 47G free**, a day after the
switch.

What was measured, as `crussell` (no sudo):

| Where | Size | What it is |
|---|---|---|
| `~/.local/share/Trash` | 53G | the trash. Not in the backup |
| `~/.local/share/containers` | 48G | podman storage. Not in the backup |
| `~/.var/app` | 40G | Flatpak app data; Steam is 22G, Bottles 5.5G |
| `~/.local/share/flatpak` | 20G | Flatpak deployments |
| `~/.npm` | 11G | npm cache |
| `~/.cache` | 10G | tool caches (playwright, uv, pnpm, appimage-run, …) |
| `~/.local/share/bubblebox` | 9.6G | the bubblebox content store (7G) and pnpm |
| `/nix/store` | 13G | all of NixOS; `nix.gc` runs weekly |

That is roughly 215G under `home` and 13G in the store. The other ~190G
is outside what a non-root user can read: most likely Bluefin's ostree
deployments and repo in the `root` and `var` subvolumes, and the
`home-pre-nixos` snapshot. **That has not been measured.** NixOS is not
what fills this disk: the store is 13G and garbage-collected, and the
biggest single item is the trash.

To see where the rest is, at the laptop (sudo):

```bash
sudo btrfs subvolume list /
sudo mount -o subvol=/ /dev/nvme0n1p3 /mnt
sudo btrfs filesystem du -s /mnt/*/     # total and exclusive per subvolume
```

`btrfs filesystem du` accounts for shared extents, which `du` across a
snapshot does not. Do not enable qgroups just for this; they cost write
performance and need a long rescan.

What can be reclaimed without sudo, largest first: empty the trash
(53G), `podman system prune` for unused images (the 48G store has not
been itemised; check `podman system df` first), `flatpak uninstall
--unused`, `npm cache clean --force`. Steam and Bottles are app data, so
they are a call to make by hand.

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

The Containerfile itself is in git history (`hosts/thinkpad/host-image/`,
removed 2026-12-10). Each of its steps landed somewhere in `hosts/think/`
or was left behind on purpose:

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
  can be dropped from the profile.
- **bees as remote builder / substituter** for the laptop.
- **NixOS↔bubblebox integration** (module, Nix-built packages). Deliberately
  deferred until the switch has been daily-driven.

## Disk layout

`disk-config.nix` DESCRIBES the disk; `install.sh` is what added to it.
Nothing was formatted.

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

Done 2026-12-09; kept as the record of how, and for a reinstall.
`install.sh` does the whole thing. It is rehearsed against a disk image
with this ThinkPad's partition layout and UUIDs (below), and it refuses
to run on a disk it does not recognise.

Do it at the machine, with physical access — not over SSH: a laptop that
will not boot away from home is a brick until you get there. The config
has booted on this hardware since 2026-12-09, so for a reinstall that is
a precaution, not an unknown.

There are two ways to run it. Both leave Bluefin bootable.

- **Without a USB stick.** A RAM-only installer is put on the laptop
  beforehand and `kexec` reboots into it: no live system, no network on
  the day, one command to type. The rehearsal mirrors this route step
  for step.
- **With a USB stick.** Nothing is staged; the live system downloads
  the store from cache.nixos.org.

**Before you go** (on Bluefin; needs sudo):

1. Backups. `cjust backup` once, so the restic excludes include
   `~/.var/app` (#175), then `sudo systemctl start restic-backup.service`
   and let it finish. Then `sudo systemctl start restic-check.service`
   once: the weekly check had been failing on an ordering cycle (#177),
   so the repo has not been verified in months.
2. For the USB route: a NixOS live USB. Write the installer ISO
   (MediaWriter is installed). 26.05 is what the config targets; a newer
   one works too — the ISO only supplies `nixos-install`, the system
   comes from the flake. It needs internet — Wi-Fi, or a phone over USB.
3. For the kexec route: put the installer on the laptop. From bee or
   bees, where the store is warm, with the laptop awake and on Nebula:

   ```bash
   nix run .#think-stage -- crussell@10.10.0.10
   ```

   It first checks that the laptop can kexec at all. Then it puts two
   things in `~/.cache/think-switch` there: the installer
   (`think-kexec`) and the NixOS system to install, as a store cache on
   the laptop's own disk — which is why the install needs no network.
   5G in all: a couple of minutes on the home LAN, around 45 minutes
   over the relay (it measured 1.8 MB/s). Safe to run again; what already
   arrived is not sent twice.

### Without a USB stick

At the machine, on mains power:

```bash
sudo ~/.cache/think-switch/bundle/kexec-boot
```

One password prompt, sudo's. The laptop shuts down cleanly and boots
the installer from memory — the screen may stay dark throughout — which
runs `install.sh`, verifies, and reboots into NixOS. A few minutes.
Loading the kernel writes nothing to the disk, so a power cut before
the install starts costs nothing.

Nobody is there to type a password, so the installer sets none. It
carries `crussell`'s password hash over from Bluefin's `/etc/shadow`
instead: the same password keeps working, which is what unlocks the
carried-over GNOME keyring.

If the install fails, the installer says so and stops, and its log is
in `~/.cache/think-switch/install.log` — read it after booting Bluefin
(hold the power button). Running `kexec-boot` again picks up from an
interrupted run: `install.sh` removes its own partial work first.

If the screen stays dark for more than a quarter of an hour, the
hand-over did not work on this machine: hold the power button. Bluefin
comes back.

**If the laptop comes back up in Bluefin.** NixOS may still be
installed. The installer puts its loader first in the firmware's boot
order, writing EFI variables from inside the kexec'd system. That worked
under OVMF (the rehearsal asserts it), but a laptop's own firmware may
refuse EFI variable writes after a kexec. The installer checks, and says
so before it reboots. It goes by the boot order, not by an entry named
"Linux Boot Manager" existing: this ThinkPad still carries such entries,
from an earlier install on another disk. The fix, from Bluefin (which
has `efibootmgr`):

```bash
sudo efibootmgr -c -d /dev/nvme0n1 -p 1 -L "Linux Boot Manager" -l '\EFI\SYSTEM\SYSTEMD-BOOTX64.EFI'
```

After a good first boot, `rm -rf ~/.cache/think-switch` frees the
installer's 0.6G. (The store cache is deleted by the installer itself.)

### With a USB stick


**On the day** (as root on the live USB). The repo is on the disk
already, in `home`, so there is nothing to clone: mount `home`
read-only and run the script from there.

```bash
mkdir /tmp/h && mount -o subvol=home,ro /dev/nvme0n1p3 /tmp/h
bash /tmp/h/crussell/Code/cn/hosts/think/install.sh
umount /tmp/h
```

The script installs from that same checkout. It checks that the checkout
carries the very script you are running, so it cannot silently install
from something older. To use another checkout or a URL, pass
`FLAKE=<path>` in front of the command. `DISK=/dev/nvme0n1` is the
default.

So this route is: write the stick, boot it, paste those three lines,
and type one password.

It downloads ~11G of store, then asks for root's password (from
`nixos-install`). `crussell`'s is not asked for: the script keeps the
one Bluefin has (below). Only if it cannot find that would it ask —
and then it has to be **the same password as on Fedora**, because the
carried-over GNOME keyring (`~/.local/share/keyrings/login.keyring`:
saved browser and app secrets) unlocks with it at login.

**What the script does**, in order:

- Checks that it is the right disk (partition UUIDs), that it is not
  running from it, and that 30G are free. If an earlier run did not
  finish, it removes what that run left (never a completed install).
- Snapshots `home` → `home-pre-nixos` (copy-on-write, instant).
- Creates `nixos-root`, `nixos-nix`, `nixos-var` and mounts the target
  exactly as `disk-config.nix` describes.
- Copies over what lives outside `/home` on Bluefin: the NetworkManager
  profiles with their secrets (all twelve networks), the SSH host keys
  (so bee and bees never see a changed key), Bluetooth pairings, and the
  Nebula certs from the old podman volume.
- Refuses to continue without the agenix identity in `home`: a secret
  that cannot be decrypted stops the first boot.
- Keeps `crussell`'s password: the hash from the newest Bluefin
  `/etc/shadow` goes into the new system as it is (the rehearsal stages
  a yescrypt hash, Fedora's scheme, and checks it still logs in).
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

A VM stands in for the running Bluefin. It builds a stand-in for the
ThinkPad's disk — same partitions, same filesystem UUIDs,
Bluefin-shaped contents including three ostree deployments whose `/etc`
differ, and the store cache staged in `home` — and interrupts one
install on purpose. Then it runs the bundle's `kexec-boot`: the same
hand-over the laptop makes. The switch installer (`kexec.nix`) takes
over in RAM, recovers from the interrupted run, installs from the staged
cache with no network, and asserts the result offline. The runner then
boots the disk under OVMF with the EFI variables the install registered,
logs in over ssh with the fleet key, saves screenshots of the boot
loader and the display manager into the work directory, and runs the
first-boot assertions.

The system it installs is the real config with three substitutions
(`rehearse/system.nix`): throwaway restic secrets encrypted to a
throwaway age key, so agenix is exercised for real; Nebula off, so a VM
can never come up on the real overlay; and `crussell`'s password is a
known one, hashed with yescrypt as Fedora does — so the booted system
can be asked whether that password still logs in, and a wrong one does
not.

What a pass proves: the kexec hand-over, an install with no network from
the staged store, the install script, the disk layout, systemd-boot
landing on an ESP that already holds Fedora's loader, a firmware boot
entry written from the kexec'd installer, carried-over state (the
password included), agenix at first boot, and the display manager
starting. What it cannot prove: anything about the real hardware
(kernel, Wi-Fi firmware, GPU, audio) or the laptop's own firmware. That
stays first-boot-on-the-laptop territory.

`nix flake check` evaluates the VM and the bundle and lints the scripts
(`bash -n` and shellcheck at warning level); it does not run them.

## Cutover checklist (user layer, `../thinkpad/bubblebox/`)

The first two items were done at the 2026-12-09 switch.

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
├── kexec.nix            # the switch installer: a RAM-only NixOS that runs install.sh
├── kexec-bundle.nix     # it, as kernel + initrd + a static kexec + kexec-boot (no USB needed)
├── stage.nix            # nix run .#think-stage: put the bundle and the store cache on the laptop
└── rehearse/            # nix run .#think-rehearsal: Bluefin stand-in → kexec → installer, then boot it
```
