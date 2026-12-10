# think — NixOS config for the ThinkPad T14 Gen 6

The NixOS config `think` runs, and since 2026-12-10 it is the laptop's
only OS. It replaced the Bluefin (bootc) host image on 2026-12-09; the
image's tooling went out of the repo the same day, and Bluefin itself
went off the disk the day after (git history has both).

| | |
|---|---|
| Evaluates and builds | every PR (`nix flake check` builds this toplevel like the servers') |
| Installed | yes, since 2026-12-09; Bluefin removed 2026-12-10 |
| Deployable | no — no `deployUser` in `lib/host-meta.nix`, so `nix run .#deploy` / `.#install` refuse it and `deploy.yml` (hardcoded host list) never contacts it. Apply changes on the laptop (below) |
| Boot | systemd-boot on the 600M EFI partition; one OS entry in the firmware |
| Session | GNOME only |
| Nebula | native `nebula@homelab`, `10.10.0.10` |
| Backup | `restic-backups-think.timer` (+ weekly `restic-backups-think-check.timer`) |
| User layer | [`../thinkpad/bubblebox/`](../thinkpad/README.md) stays the dotfile/tool/unit owner |
| Reinstall | not scripted (see "Reinstall") |

## Applying changes

At the laptop (sudo asks for a password, so not from an agent shell):

```bash
cd ~/Code/cn && git pull && sudo nixos-rebuild switch --flake .#think
```

Building `.#think` on bees first does not help: the laptop has no remote
builder or substituter yet (see "Open items"), so it builds what it needs
itself. Roll back with `sudo nixos-rebuild switch --rollback` or by
picking an older generation in systemd-boot.

There is no other OS to fall back to. If NixOS will not boot, the ways
back are an older generation in the boot menu, or a NixOS live USB.

## Boot

systemd-boot lives on the EFI partition (`nvme0n1p1`, 600M, mounted at
`/boot/efi`), and so do the kernels and initrds: about 55M per
generation, six kept (`configurationLimit`). It was 56M used of 599M on
2026-12-10.

The firmware has one OS entry for this disk: "Linux Boot Manager"
(`Boot0008`), which boots `\EFI\systemd\systemd-bootx64.efi` and is first
in the boot order. The fallback path, `EFI/BOOT/BOOTX64.EFI`, is
systemd-boot as well. Fedora's loader, its entries, and stale entries
from earlier installs on other disks were removed on 2026-12-10.

`efibootmgr` is not installed. It reads fine without sudo once fetched:

```bash
nix build --no-link --print-out-paths nixpkgs#efibootmgr   # prints the store path
/nix/store/<that path>/bin/efibootmgr -v
```

## Disk layout

`disk-config.nix` DESCRIBES the disk; it creates nothing. The
subvolumes were made by hand and are pinned by filesystem UUID.

```
nvme0n1p1  600M  vfat   ESP → /boot/efi   systemd-boot + the NixOS kernels
nvme0n1p2  2G    ext4   unused: Bluefin's /boot until 2026-12-10
nvme0n1p3  475G  btrfs
  home       →  /home
  nixos-root →  /
  nixos-nix  →  /nix
  nixos-var  →  /var
```

**Carrying home over.** `home` is the subvolume Bluefin already had,
mounted as `/home` without reformatting, so nothing was restored:
Flatpak app data (`~/.var/app`, ~40G: browser profiles, logins, Bottles
prefixes), the bubblebox store and wrappers, `~/.ssh`, `~/.config`,
`~/Code` all stayed byte-identical. Two consequences are pinned in
`configuration.nix`:

- uid/gid stay 1000/1000 with the `crussell` usergroup (file ownership).
- `/var/home → /home` keeps resolving (a tmpfiles symlink): Silverblue
  kept `$HOME` at `/var/home/crussell`, and carried-over files embed
  that spelling in absolute paths (bubblebox store symlinks, the dconf
  layer, `.desktop` files).

**State that lives outside `/nix/store`.** NixOS does not manage or
replace these; a rebuild leaves them alone, and a reinstall has to put
them back:

| Where | What | On a reinstall |
|---|---|---|
| `/etc/nebula/{ca.crt,host.crt,host.key}` | the Nebula identity. `modules/nebula-client.nix` reads them and manages nothing | copy from `nebula/pki/thinkpad.crt` and `thinkpad.key.age` |
| `~/.config/age/key.txt` | the fleet age identity, in `home`; agenix cannot decrypt anything without it | copy it from bees; `secrets/README.md` has the command |
| `/etc/NetworkManager/system-connections` | 12 profiles with their Wi-Fi secrets, carried over from Bluefin | rejoin each network, or restore |
| `/etc/ssh/ssh_host_*_key` | host keys, carried over so bee and bees never see a changed key | regenerate; update `known_hosts` elsewhere |
| `/var/lib/bluetooth` | pairings | pair again |

## Disk space

One 475G btrfs volume holds everything: **160G used, 292G free (36%)**
on 2026-12-10, after the cleanup below.

| Where | Size | What it is |
|---|---|---|
| `/home/crussell/.var/app` | 40G | Flatpak app data; Steam is 22G, Bottles 5.5G |
| `~/.local/share/flatpak` | 20G | Flatpak deployments |
| `~/.npm` | 11G | npm cache |
| `/nix/store` | 11G | all of NixOS; `nix.gc` runs weekly |
| `~/.cache` | 10G | tool caches (playwright, uv, pnpm, appimage-run, …) |
| `~/.local/share/bubblebox` | 9.6G | the bubblebox content store (7G) and pnpm |

The day after the switch the disk was 91% full (423G used). Three things
fixed it, and the first two are worth remembering:

- **A snapshot keeps deleted data alive.** The install took a
  copy-on-write snapshot of `home` (`home-pre-nixos`) as its rollback.
  While it existed, deleting from `home` freed nothing: emptying the
  trash (50G of 53G) and pruning 10G of old podman images left free
  space at 45G. The snapshot held 97.5 GiB of its own plus everything
  deleted since. Removing it took free space from 45G to 152G.
- **Bluefin was 140 GiB.** Its `var` subvolume (129 GiB, nearly all of
  it the root podman store holding Bluefin's own images) and `root`
  subvolume (11 GiB, the deployments) held nothing personal; a look
  inside before deleting found no podman volumes and no VM images.
  Removing both took free space to 292G.
- **Bluefin's podman store could not be reused.** Bluefin and NixOS give
  `crussell` different subordinate UID ranges, so container layers
  written under Bluefin (owned by UID 524288 and up) are unusable here
  (NixOS maps 100000–165535). The rootless store was reset on 2026-12-10.

What is still large under `home` now frees normally when deleted: the
npm cache, unused Flatpak runtimes, `~/.cache`. Steam and Bottles are
app data, so they are a call to make by hand.

To see where space is per subvolume, at the laptop (sudo). `/mnt` does
not exist on NixOS, so mount the top level under `/tmp`:

```bash
sudo btrfs subvolume list /
sudo mkdir /tmp/btrfs-top && sudo mount -o subvol=/ /dev/nvme0n1p3 /tmp/btrfs-top
sudo btrfs filesystem du -s /tmp/btrfs-top/*/   # total and exclusive per subvolume
sudo umount /tmp/btrfs-top && sudo rmdir /tmp/btrfs-top
```

The *exclusive* column is what deleting a subvolume frees.
`btrfs filesystem du` accounts for shared extents, which `du` across a
snapshot does not. Do not enable qgroups just for this; they cost write
performance and need a long rescan.

## Why this shape

The base OS and the app layer are separate decisions. NixOS replaces
bootc for the base (a change is a `nixos-rebuild`, not an image build +
reboot); bubblebox and Flatpak keep delivering apps unmodified and
sandboxed. The boundary, enforced by `serverHome = false` in
`flake.nix`:

| NixOS owns (`hosts/think/`) | bubblebox owns (`../thinkpad/bubblebox/`) |
|---|---|
| kernel, boot, firmware, kernel params | tools + devshells (`packages`) |
| networking, firewall, Nebula, Tailscale | dotfiles (`[[files]]`), dconf defaults layer |
| restic backup | user units (`[[units]]`) |
| GDM, GNOME, portals, audio | the Flatpak app set (`[flatpak]`) |
| podman, flatpak daemon, bubblebox runtime deps | the bubblebox engine (pinned release in `~/.local/bin`) |
| coding-agent CLIs + agenix secrets (`modules/ai-harnesses.nix`, `agent-secrets.nix`) | T3 Code desktop AppImage launcher (`~/.local/bin/t3code`) |

One owner per file. That is also why this host gets no home-manager user:
`modules/server-home.nix` writes `~/.zshrc` and friends, which bubblebox
already manages.

## Ported from the image

The Bluefin Containerfile is in git history (`hosts/thinkpad/host-image/`,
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

## Open items

- **Nothing of the old compositor stack.** GNOME is the only session
  (decided 2026-12-09). niri, Ambxst and ShojiWM were not ported. Their
  user-layer pieces (`~/.config/niri`, the `ambxst` unit, `vicinae`, the
  `wl-party` bits) are still declared in `../thinkpad/bubblebox/`; they
  are inert under GNOME and can be dropped from the profile, together
  with the hand-installed `ambxst`, `axctl`, `matugen` in `~/.local/bin`.
- **bees as remote builder / substituter** for the laptop.
- **NixOS↔bubblebox integration** (module, Nix-built packages).
- Small leftovers: `~/.local/bin/buzz` is a dangling symlink to a
  retired tool (safe to delete). `ai.storyteller.artcraft-launcher` was a
  system Flatpak on Bluefin, so it was not carried; reinstall it from
  its bundle if it is wanted. Tailscale has never been started on NixOS,
  so its first use needs the browser login.

## Reinstall

**Not scripted.** `nix run .#install` refuses this host (it uses
nixos-anywhere and a disko layout, and `disk-config.nix` only
describes a disk), and the script that did the 2026-12-09 install is in
git history (`hosts/think/install.sh`, removed 2026-12-10: it could
only install beside Bluefin). What follows is an outline, not a
procedure anyone has run.

From a NixOS live USB, at the machine:

1. Back up first, and know what the backup lacks: the hand-placed state
   in the table under "Disk layout" (Nebula certs, NetworkManager
   profiles, SSH host keys, Bluetooth pairings).
2. Make the partitions and subvolumes as in "Disk layout" and mount
   them where `disk-config.nix` says. If the filesystems are recreated,
   their UUIDs change: update `disk-config.nix`, which pins them.
3. Put the age identity at `/mnt/home/crussell/.config/age/key.txt`
   before the first boot. `backup.nix` and `modules/agent-secrets.nix`
   read their secrets with it; without it agenix fails at activation.
4. `nixos-install --flake <a checkout of this repo>#think`, then place
   the Nebula certs in `/etc/nebula/` in the target before rebooting.
5. Restore `home` from restic.

## History: the switch (2026-12-09)

The install was done by `hosts/think/install.sh`: it added the three
`nixos-*` subvolumes beside Bluefin's, carried `home` over in place,
copied the network profiles, SSH host keys and Bluetooth pairings out
of Bluefin, kept `crussell`'s password hash, and formatted nothing. It
ran through a RAM-only installer that was `kexec`'d into, with the
store staged on the laptop's own disk so the install needed no network,
and it was rehearsed end to end in a VM first (PRs #178, #182, #183).
The script, the installer, the staging app (`think-stage`) and the
rehearsal (`think-rehearsal`) were removed from the flake on
2026-12-10, since none of them could run without Bluefin on the disk.

## Files

```
think/
├── configuration.nix    # core: boot, hardware, network, user, ssh, packages
├── desktop.nix          # GDM + GNOME (the only session), portals, audio, utilities, flatpak
├── backup.nix           # restic → S3 (a systemd service, not a container)
└── disk-config.nix      # the disk: ESP, the unused 2G partition, four btrfs subvolumes
```
