# ThinkPad -- atomic workstation repo

> **The base OS is now NixOS** ([`../think/`](../think/README.md), switched
> 2026-12-09). Bluefin stays installed and bootable as the fallback, so the
> Bluefin tooling here is kept for rollback, not deleted.
>
> - **Still live:** `bubblebox/` (the user layer: tools, dotfiles, units,
>   Flatpaks, dconf defaults) and the `Justfile` `cjust bubblebox-*` /
>   setup recipes. `wycliffe-vpn/` (a plain rootful podman script) still
>   works where podman does.
> - **Legacy (Bluefin only):** `host-image/` (bootc image, its CI and zot
>   registry builds), the `nebula/` quadlet (now native `nebula@homelab`),
>   the `backup/` quadlets (now `restic-backups-think`), the `tailscale/`
>   quadlet (now `services.tailscale`, on demand), and the image/bootc
>   `cjust` recipes (`image-*`, `hosts-sync`, `status`'s bootc half).

This repo holds machine-specific infrastructure for a Fedora-based atomic (bootc)
host.

## Main projects here

```text
.
|-- host-image/     # minimal bootc host image
|-- nebula/         # Nebula VPN container/service
|-- backup/         # restic S3 backup (units in host-image/; image build + seeding here)
|-- wycliffe-vpn/   # on-demand GlobalProtect wrapper

--- bubblebox/      # declarative host profile (packages + dotfiles + units)
    |-- profile.toml   # desired package set + [[files]] + [[units]] declarations
    |-- files/         # host-native dotfiles, mirroring $HOME (managed by `bubblebox apply`)
    --- units/         # systemd user units (managed by `bubblebox apply`)
```

## Guiding principle

Keep the host small and explicit.

- host OS changes belong in `host-image/`
- apps and dev tools should prefer bubblebox sandboxes, Flatpaks, or other
  isolated models over being layered onto the host
- persistent mutable state should live in obvious, named locations
- the rare dotfile that must live host-native (e.g. oh-my-posh, which runs on
  every prompt render and so can't pay a per-invocation sandbox spawn) is
  tracked under `bubblebox/files/` and symlinked into `$HOME` by `bubblebox
  apply` (declared via `[[files]]` in `bubblebox/profile.toml`)

## Task runner: `cjust`

`cjust` is the single entry point for setting up and maintaining this machine.
It's a thin wrapper (defined in `bubblebox/files/.zshrc`) around the task runner
`just`, pointing at `hosts/thinkpad/Justfile`. `just` and `fzf` are baked into
the host image so it works before any sandbox is set up.

```bash
cjust                  # fuzzy recipe chooser (just --choose)
cjust setup              # first run: install pinned engine + doctor + apply
cjust bubblebox-apply    # apply the committed profile + lock (tools, dotfiles, units)
cjust bubblebox-upgrade  # pull whatever CI last published, apply, update the lock
cjust bubblebox-plan     # dry-run (add --refresh to preview an upgrade)
cjust status           # show host-image / bootc / bubblebox state
cjust -l               # list all recipes
```

Dotfiles and systemd user units are declared in `bubblebox/profile.toml` (the
`[[files]]` and `[[units]]` sections) and realized by `cjust bubblebox-apply`.
The profile is applied **in place**: `~/.config/bubblebox/profile.toml` is a
symlink to `bubblebox/profile.toml` here, and the engine mirrors the realized
lock to `bubblebox/profile.lock` -- commit it alongside profile edits (the
`flake.lock` analog).

`thinkpad-bubblebox-check.timer` runs daily: a read-only `bubblebox plan`
for **drift** (live state != committed profile/lock) and `plan --refresh` for
**updates** (CI published newer builds). One ntfy ping (homelab-alerts) per
distinct state, silent when healthy or away from home; it never applies.

**GNOME settings (dconf)** are declared in
`bubblebox/files/.config/dconf/bubblebox.d/00-thinkpad` (a plain dconf
keyfile of curated preferences). It is compiled into a database layered
*under* your personal one via `DCONF_PROFILE` (environment.d), so declared
values are **defaults**: changing something in Settings still works and wins,
`dconf reset <key>` falls back to the repo value, and removing a key from the
keyfile removes the default. `dconf-bubblebox status` shows declared keys
your personal db overrides (the daily check pings when one diverges);
`dconf-bubblebox adopt` clears redundant personal copies so the declared
layer shows through (backup first; run once after the first login with the
profile); `dconf-bubblebox accept <key>` drops one override. To declare a new
setting: change it in Settings, `dconf dump /that/path/`, copy the key into the
keyfile, `cjust bubblebox-apply`.

**The rest of the user layer is declared too**: `.gitconfig`,
`mimeapps.list`, `monitors.xml`, GTK `settings.ini` (non-GNOME sessions),
the caelestia `shell.json`, login autostart (real `.desktop` files), and the
user flatpak overrides -- all `[[files]]`, all content-identical to what the
machine had. `~/.config/containers/containers.conf` is NOT declared: its
`compose_providers` path (`~/.local/bin/podman-compose`) doesn't exist -- dead
config, safe to delete. The dev-project quadlets under
`~/.config/containers/systemd/` stay symlinked by their per-project
`install.sh` recipes (repo-tracked sources).

**Flatpak apps** are declared in `bubblebox/profile.toml` `[flatpak]` (the
per-user installation). `cjust bubblebox-apply` installs missing apps and
re-installs any you removed by hand; dropping an app from the list
uninstalls it. Apps installed some other way are reported as "unmanaged" by
`cjust bubblebox-plan` and left alone. Updates are still `flatpak update`.
`cjust flatpak-migrate-to-user` is the one-time move off the old system
installation (removes a system copy only once the user copy exists; app data
in `~/.var/app` is shared and untouched).

**PhysCAD** has no Flathub build, so it's the AppImage flow — and the app
**updates itself**: electron-updater polls `https://physcad.io/updates/`
(the feed baked into its `resources/app-update.yml`) and installs by
swapping the version-named AppImage at `~/.local/opt/physcad/`. Nothing here
races it. What *is* repo-managed is the **launcher** (`bubblebox/files/
.local/bin/physcad`, a `[[files]]` symlink at `~/.local/bin/physcad`):

- resolves the newest `PhysCAD-*-x86_64.AppImage` in that dir at launch, so
  the menu entry (`physcad.desktop`, also a `[[files]]`) points at a stable
  path and survives every self-update (electron-updater writes a new
  version-named file beside the old one);
- when the payload is **missing** (fresh host, hand-deleted, restore that
  skipped `~/.local/opt`) it shows a notification, fetches the feed,
  downloads the x86_64 AppImage, verifies it against the feed's own base64
  sha512 + size, installs it, and starts the app — the "reminder to
  download" is a self-healing launch, not a dead menu entry.

```bash
cjust physcad           # download-if-missing + launch (same as the menu)
cjust physcad-install   # just the download/verify, no launch
cjust physcad-status    # installed vs published (the app updates itself)
```

First time on a fresh host: `cjust bubblebox-apply` (links the launcher +
desktop entry) then `cjust physcad-install` — or just launch it from the app
grid. FUSE2 for the AppImage mount path is baked into the host image
(`fuse-libs` **and** `fuse`, which owns the setuid `fusermount`); if mounting
ever fails anyway, the launcher retries once with
`--appimage-extract-and-run` (slower, still correct, still self-updating).

PhysCAD also self-registers a **duplicate** menu entry on first launch
(`physcad-appimage.desktop`, `Exec=` the version-named AppImage, plus a
`*.physcad` MIME package and icons). That duplicate is disabled by setting
`linuxIntegration.off = true` in `~/.config/PhysCAD/physcad-settings.json`
(the app's own supported switch — it then removes its entry and never
re-registers); the MIME registration + document icon live here instead, and
the app never touches our entry (it only edits files carrying its
`X-PhysCAD-AppImage=true` marker).

**T3 Code** — the desktop control-surface app for coding agents
(github.com/pingdotgg/t3code; launched from this host, agent processes
execute on the linked environments like bee over SSH) — has no Flathub
build either, so it's the same AppImage flow with the same shape as
PhysCAD, plus three T3-specific twists:

- the app **updates itself**: electron-updater with the GitHub provider
  (the feed baked into the AppImage's `resources/app-update.yml` is the
  same `releases/latest/download/latest-linux.yml` manifest the
  launcher bootstraps from). The in-app sidebar **Update** button
  updates the desktop app itself (plus servers and providers) and
  relaunches — no updater of ours runs alongside it (two writers on the
  same file would race).
- upstream publishes a **version-free asset name**
  (`T3-Code-x86_64.AppImage`), and electron-updater installs updates by
  deleting `$APPIMAGE` and writing the download beside it under the
  downloaded name — which lands on the **same path**. So the payload
  lives forever at `~/.local/opt/t3code/T3-Code-x86_64.AppImage`, and
  the repo-managed launcher (`bubblebox/files/.local/bin/t3code`, a
  `[[files]]` symlink at `~/.local/bin/t3code`) only bootstraps the
  download when missing (resolves the manifest, verifies its base64
  sha512 + size), resolves the newest file at launch (a legacy
  version-named file — e.g. a hand-migrated manual download — is the
  fallback), and retries on FUSE mount failure.
- T3 Code has its **own** desktop integrations, app-managed and left
  alone: a hidden `t3code://` URL-handler entry at
  `~/.local/share/applications/com.t3tools.T3Code.desktop` (ours is the
  visible `t3code.desktop` — different name — and owns the window
  identity; the app's entry deliberately omits `StartupWMClass`), a `t3`
  CLI shim at `~/.t3/bin/t3` that **embeds the AppImage's path** (don't
  move the payload), hicolor icons keyed by its app id, and an
  every-start `xdg-mime default com.t3tools.T3Code.desktop
  x-scheme-handler/t3code` write — that key is **pre-declared** in the
  repo's `mimeapps.list` so the write is a no-op; if xdg-mime ever
  reformats the file anyway, re-sync the live copy into the repo once
  and the daily drift check goes quiet. The launcher exports
  `T3CODE_DESKTOP_LAUNCHER_PATH` (the upstream hook distro packages
  use), so the hidden URL entry points at the launcher — a stable path
  that survives every self-update — instead of the app-written helper.

Our side (the repo): the launcher, the visible menu entry
(`t3code.desktop`, field values mirrored from upstream's own desktop
file, `StartupWMClass=com.t3tools.T3Code`), and the 512px icon
(byte-identical to the official .deb's largest hicolor icon).

```bash
cjust t3code          # download-if-missing + launch (same as the menu)
cjust t3code-install  # just the download/verify, no launch
cjust t3code-status   # installed vs published (the app updates itself)
```

First time on a fresh host: `cjust bubblebox-apply` (links the launcher +
desktop entry + icon) then `cjust t3code-install` — or just launch it
from the app grid. FUSE2 rides the same host-image setup as PhysCAD.
To migrate the old manually-downloaded AppImage without re-downloading:
move it to `~/.local/opt/t3code/T3-Code-x86_64.AppImage` (exact name —
`cjust t3code-install` then verifies it against the feed and replaces it
if it isn't the latest), and delete the old copy wherever it lived.

## Current architecture

### `host-image/`
A minimal bootc-managed host image. It is intentionally small: host-level
choices that truly belong in the base OS (convenience packages, disabling
SELinux, adding `distrobox` -- the base image's `toolbox` stays -- the niri
compositor stack; `nodejs` stays for the npm-managed dev CLIs --
railway, agent-browser). See
`host-image/README.md`.

The image is built **on bees** and published to bees's zot registry
(`10.10.0.6:5000/cn/thinkpad-host:stable`, Nebula-only): merging an image PR
promotes the exact image CI built and verified for it (no rebuild), and the
daily `thinkpad-image-build.timer` rebuilds for Fedora updates (on-demand:
`cjust image-rebuild`). See `host-image/README.md`. `cjust image-upgrade`
pulls only the changed layers and stages the new deployment; it goes live on
the next reboot. The bubblebox timer `thinkpad-image-update.timer` automates
the routine path (daily stage + ntfy lag alert; see
`bubblebox/files/.local/bin/thinkpad-image-update`), and
`thinkpad-image-health.service` gates every boot -- it asserts the booted
image's load-bearing artifacts (session, shell, version stamp) and pings
ntfy if one is missing. Recovery stays manual by design:
`bootc rollback` + reboot. Local `./build.sh`
remains as the break-glass path. See `hosts/bees/thinkpad-registry.nix` for
the registry + build service.

### `nebula/`
Rootful Podman/Quadlet-based Nebula VPN setup. The Quadlet ships in the host
image (`host-image/quadlets/`); this dir keeps the container image build and
one-time secret seeding (`setup.sh`).

### Nebula overlay hostnames

Every NixOS host resolves overlay names (`bees`, `bee`, `nas`, ...) through
`modules/nebula-hosts.nix` <- `lib/host-meta.nix`. The thinkpad gets the same
entries by baking the rendered fragment into the **host image**
(`host-image/Containerfile` step 3.7 -> `/usr/etc/hosts`): ostree 3-way merges
image defaults into the live `/etc/hosts` on every upgrade, so `ping bees`
works and future `host-meta.nix` edits flow in automatically -- as long as the
live `/etc/hosts` is never hand-edited (a modified copy stops tracking the
image).

```bash
# after editing lib/host-meta.nix (anywhere the flake runs):
nix run .#render-thinkpad-hosts   # regenerate hosts/thinkpad/host-image/nebula-hosts
# `nix flake check` fails if the committed fragment is stale.

# on the thinkpad, before the next image upgrade + reboot (sudo):
cjust hosts-sync                  # append the same fragment to /etc/hosts now
```

`hosts-sync` is idempotent and appends the exact bytes the image will later
ship, so the eventual ostree merge stays clean.

### `wycliffe-vpn/`
On-demand Wycliffe GlobalProtect container workflow. See
`wycliffe-vpn/README.md`.

### ShojiWM (the second compositor; 2026-11)
The Hyprland + MangoWM trial concluded; both were **removed** (image
Containerfile + bubblebox `[[files]]` + the `hyprland/` kit — git history
keeps the runbook). Umbriel + DMS held the second-session slot next and were
**retired 2026-11** in turn. The role now belongs to **ShojiWM**
(github.com/bea4dev/ShojiWM — Smithay-based, TypeScript-configured, with
xwayland-satellite built in): source-built into the host image at a pinned
commit (Containerfile step 2.8), so the **GDM entry is ShojiWM**
(`DesktopNames=ShojiWM`, `Exec=/usr/bin/shoji_wm --tty`). Its shell is
**shoji-bar-4** (github.com/bea4dev/shoji-bar-4) — a user-side Rust build
cloned to `~/.config/shoji-bar-4` and built there with the rust-dev bubblebox
devshell; ShojiWM's config launches it if the binary is present, so nothing
shell-shaped ships in the image. Compositor behavior is user-scope TS/TSX at
`bubblebox/files/.config/shojiwm` (repo-managed like nvim's dir), seeded from
the image's `/usr/share/shojiwm/default-config` on first setup;
`node_modules/shoji_wm` inside it is a symlink to `/usr/lib/shojiwm/packages/
shoji_wm`, and `Super+Shift+R` hot-reloads. ScreenCast portals in that
session come from the compositor's own backend
(`.config/xdg-desktop-portal/shojiwm-portals.conf`).

### `bubblebox/`
The host's **bubblebox profile** (`profile.toml`) -- the desired set of bubblebox
tools to install, the source registry it resolves them from, **plus** the
host-resident dotfiles (`[[files]]`) and systemd user units (`[[units]]`). This
is the `flake.nix` analog: a declarative input list that `bubblebox apply`
realizes into a pinned generation (`profile.lock`). Alongside the profile live
`files/` (the dotfile sources, mirroring `$HOME`) and `units/` (the systemd unit
sources). It's the host-specific bubblebox config, so it lives here alongside
the rest of the host config.

bubblebox itself spans three repos / concerns:

| concern | location | holds |
|---|---|---|
| **engine** | `~/Code/bubblebox` | the Rust CLI + FUSE server (`bubblebox build/run/apply/...`) |
| **packages** | `~/Code/bubblebox-pkgs` | per-tool `Containerfile` + `entrypoint.toml` (the nixpkgs-analog source) |
| **profile** | this dir (`bubblebox/profile.toml`) | the host's desired package set + source registration + `[[files]]` / `[[units]]` |

A **package** is an OCI image (a `Containerfile`); an **entrypoint** is how
bubblebox runs it (which binary to exec, what to compose in, binds/env) --
authored alongside the Containerfile because the package author knows what the
tool needs. **Config / dotfiles** are a separate concern: every tool reads its
personal config from the host `$HOME` via `writable_home` (e.g. aws reads
`~/.aws/config`, vicinae reads `~/.config/vicinae/`, nvim reads
`~/.config/nvim`), tracked under `bubblebox/files/` and declared in `[[files]]`
(see [Host-resident dotfiles](#host-resident-dotfiles-bubbleboxfiles--files)
below). Runtime state that's regenerable (nvim's plugin tree + undo history,
zoxide's db) is isolated to bubblebox-owned dirs via `/persist` binds.

The laptop is a pure bubblebox **consumer**: the engine is a pinned Forgejo
release (`bubblebox_version` in the Justfile, installed by `cjust
bubblebox-install`), and packages are built, signed, and published to the bees
cache by bubblebox-pkgs CI -- nothing builds locally by default.
`cjust bubblebox-apply` pulls the locked packages and generates wrappers at
`~/.local/bin/<tool>`; each tool auto-mounts on first invocation (rootless
FUSE), then `nvim` / `aws` / `wezterm` / etc. work transparently.

Current tools (defined in `~/Code/bubblebox-pkgs/`):

- `age` -- `age` from Fedora; standalone ad-hoc encryption (notably `age -d
  -i ~/.ssh/id_ed25519 nebula/pki/*.key.age` per repo convention). Not
  composed into `sops` -- sops uses age as a Go library.
- `age-keygen` -- a "virtual entrypoint" over the `age` package: its
  `entrypoint.toml` sets `package = "age"` + `binary = "age-keygen"`, so
  bubblebox execs `/usr/bin/age-keygen` from the age image rather than
  duplicating the build (no Containerfile of its own).
- `aws` -- AWS CLI v2; config + credentials both live at the default `~/.aws/`
  (personal dotfiles + machine-local runtime state, reached via writable_home).
- `bat`, `dust`, `eza`, `rg`, `fd`, `tokei`, `htop` -- CLI tools, Rust ones
  built via `cargo install` against a distroless runtime.
- `sops` -- Mozilla SOPS, built from Go source (not packaged in Fedora) via
  `go install` against a distroless/static runtime. Edit mode (`sops
  file.yaml`) needs an editor override; see `sops/entrypoint.toml`.
- `nvim` -- neovim; config lives in dotfiles (`~/.config/nvim`), plugin trees +
  undo history isolated to `/persist` (bound from `$BUBBLEBOX_DATA_DIR/nvim`).
- `wezterm`, `ghostty` -- GUI terminals; spawn the host shell via
  `systemd-run --user` so the shell inside the terminal has full host access
  (PATH, `/dev/fuse`, host tools, etc.).
- `vicinae` -- launcher daemon; bubblebox wrapper with GPU + D-Bus access via
  its entrypoint. Fallback launcher -- the primary desktop shell is our
  niri-caelestia-shell fork, which ships in the host image (see
  `host-image/README.md`).
- `yazi`, `zoxide` -- file manager and `cd` replacement.

(AI coding agents are not bubblebox tools -- see the note where the hermes
section used to be.)

Typical workflow:

```bash
cjust bubblebox-apply          # realize the committed lock (idempotent)
cjust bubblebox-upgrade        # take new CI builds; commit profile.lock after
nvim ~/any/file                # wrapper at ~/.local/bin/nvim -> bubblebox run nvim
```

To add a new bubblebox tool: drop a `<name>/` subdir with a `Containerfile`
(and, if it needs binds/env, an `entrypoint.toml`) in `~/Code/bubblebox-pkgs/`,
open a PR (CI verifies it; dispatch `publish.yml` after merge to push it to the
cache), then add the name to `bubblebox/profile.toml`'s `packages` list and run
`cjust bubblebox-upgrade`. To try a Containerfile before the PR, `cjust
bubblebox-build <name>` builds it locally.

(AI coding agents are not bubblebox tools -- the agent control surface on
this host is the T3 Code desktop app (the declarative AppImage flow above;
agents themselves execute on the linked hosts -- bee over SSH -- not
locally), and the dsh web UI on bee remains the browser surface. opencode
was retired 2026-09-02; the hermes desktop + dsh CLI were removed from
this host 2026-10-16.)
### Host-resident dotfiles (`bubblebox/files/` + `[[files]]`)

Host-native user dotfiles -- the small exception to "everything lives in a
sandbox." A tool's personal config (e.g. `~/.aws/config`,
`~/.config/vicinae/`, `~/.config/nvim`) lives under `bubblebox/files/`
(mirroring `$HOME`-relative layout) and is declared in the `[[files]]` section
of `bubblebox/profile.toml`. `bubblebox apply` hashes each file's content into
the content-addressed store and symlinks `$HOME/<dst>` -> the store blob, so the
checkout is the single source of truth. A few things are inherently
host-resident regardless:

- **oh-my-posh** -- renders the prompt on every command, can't pay a
  per-invocation sandbox spawn

This is declarative, not live-edit: change the source file under
`bubblebox/files/` and re-run `cjust bubblebox-apply` to re-link. No
templating, no secrets, no dotfiles manager. (For `kind = "dir"` entries like
`.config/nvim`, `bubblebox apply` walks the tree into per-file store symlinks;
user-owned files inside managed dirs are never touched.)

```bash
# set up / refresh all host-native dotfiles (idempotent, part of the profile)
cjust bubblebox-apply
```

To add another host-native dotfile: drop it under `bubblebox/files/` at its
`$HOME`-relative path, add a `[[files]]` entry (with `dst = "<path>"`) to
`bubblebox/profile.toml`, and re-run `cjust bubblebox-apply`. Secrets stay on
the existing rails (agenix/age, see the repo-wide `AGENTS.md`) -- don't add them
here.

#### COSMIC desktop settings -- `bubblebox/files/.config/cosmic/`

The entire COSMIC settings tree is vendored under
`bubblebox/files/.config/cosmic/` and managed via **copy**, not bubblebox
symlinks -- COSMIC dislikes symlinks for its config tree, so this is a permanent
exception. `cjust cosmic-backup` copies the live `~/.config/cosmic` into the
repo tree for git tracking, and `cjust cosmic-restore` copies it back. It
covers the compositor (`com.system76.CosmicComp`), panels + dock, themes
(dark/light), applets (time, audio, battery), terminal, files, app
library/list, and shortcuts.

`cosmic-config` persists each key as a **plain-text, RON-like file** under
`<app>/v1/<key>`, which makes the tree:

- **git-friendly** -- every change is a readable diff.
- **LLM-editable** -- an agent can read a key, edit it, and the live setting
  updates on cosmic's next config reload (or session restart).
- **portable** -- no `/home/` paths, UUIDs, or machine IDs; the wallpaper
  points at a path shipped with COSMIC itself.

Notes:

- Settings for a **newly installed** COSMIC app are captured by re-running
  `cjust cosmic-backup` (it copies the whole live tree into the repo). If an
  app starts emitting runtime **state** rather than settings, add its subdir
  to a `.gitignore` under `bubblebox/files/.config/cosmic/`.
- On a fresh machine, `cjust cosmic-restore` copies the repo tree over
  `~/.config/cosmic` (after removing any pre-existing dir or stale symlink),
  so replication is one command.
- COSMIC reads most keys on the fly; a few (compositor bindings, themes) need
  a session restart to fully apply after an edit.

### Systemd user units (`bubblebox/units/` + `[[units]]`)

Systemd units, mostly **user** services, now declared in the `[[units]]` section
of `bubblebox/profile.toml` with sources under `bubblebox/units/`. `bubblebox
apply` symlinks each unit into `~/.config/systemd/user/`, daemon-reloads, and
enables lingering; units with `enable = true` in the profile are also started.
Current units:

- `vicinae.service` -- starts the bubblebox-wrapped vicinae launcher daemon
  (`vicinae server --replace`), bound to `graphical-session.target` so it
  auto-starts under any compositor (niri, COSMIC, ...) -- replacing niri's
  `spawn-at-startup`. The `Mod+Space { spawn "vicinae" "toggle"; }` client
  keybind in niri is unaffected (it's an IPC client, not the daemon).

```bash
cjust bubblebox-apply
# then enable/start a specific unit (if not auto-enabled via `enable = true`):
systemctl --user enable --now vicinae
```

Adding a unit: drop `<name>.service` in `bubblebox/units/`, add a `[[units]]`
entry (`name = "<name>"`, optionally `enable = true`) to
`bubblebox/profile.toml`, and re-run `cjust bubblebox-apply`.

## State philosophy

Prefer explicit state roots over accidental host drift.

Examples:

- `~/Code` for deliberate work
- `~/.var/app/` for Flatpak state
- bubblebox storage: `~/.local/share/bubblebox/` (descriptors, content store,
  per-tool persistent state like nvim's plugins/parsers) and
  `/run/user/$UID/bubblebox/` (FUSE mountpoints, ephemeral per-session)

## Notes

- `host-image/` ships the desktop stack: niri (compositor) + our
  niri-caelestia-shell fork (desktop shell, built at a pinned commit), plus
  the small set of host-resident tools (just, fzf, nodejs/npm for the
  npm-managed dev CLIs).
- Dev tools live in bubblebox sandboxes, not on the host image.
- The T3 Code desktop app runs here as the agent control surface (see the
  T3 Code section above); agent processes themselves run on the linked
  environments (bee over SSH), not locally. (opencode was retired
  2026-09-02; the hermes desktop and dsh CLI were removed 2026-10-16 --
  the dsh web UI on bee remains the browser surface.)
