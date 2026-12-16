# hosts/system-bubblebox/ — system-scope bubblebox pilot (`bubblebox --system`)

Declarative system-scope bubblebox profile enabled on `bee` (directly via `services.homelab-bubblebox.systemProfile.enable = true` in `hosts/bee/configuration.nix`) and `bees` (inherited by per-host overlay `hosts/bees/system-bubblebox/profile.toml` via `profileDir = "bees/system-bubblebox"` in `hosts/bees/configuration.nix`; wired by `modules/bubblebox-host.nix`).

Unlike the rootless user profile (`hosts/server-bubblebox/`, which uses userspace FUSE mounts under `/run/user/$UID/bubblebox` and `bwrap` wrapper scripts in `~/.local/bin`), `--system` scope uses:

- **Kernel-native composefs mounts (`mount.composefs`)** at `/run/bubblebox/<pkg>` (backed by `/var/lib/bubblebox/store` + `/var/lib/bubblebox/descriptors`, zero FUSE daemon processes, shared kernel page cache, `erofs` + `overlay` kernel modules).
- **Direct-exec fast path (`sandbox = "direct"`):** `/usr/local/bin/<pkg>` is a direct symlink to `/run/bubblebox/<pkg>/usr/bin/<pkg>` — 0 ms `bwrap` / wrapper fork overhead and safe in `DynamicUser` / `NoNewPrivileges` units.
- **Offline boot mount unit (`bubblebox-mount.service`):** Runs `bubblebox --system mount --all` after `local-fs.target` and before `multi-user.target` so `/usr/local/bin/*` symlinks are live immediately on boot with zero network dependency.

## Verified Static Binaries

Only empirically audited, truly statically linked ELF binaries (`PT_INTERP = none`, `DT_NEEDED = none`) are marked `sandbox = "direct"`. Because they have zero dynamic linker or glibc/libz dependencies, they execute directly on any NixOS host even without `programs.nix-ld.enable`.

| Package | Binary | ELF Linking | Direct-Exec Status |
| --- | --- | --- | --- |
| `fzf` | `/usr/bin/fzf` | Static Go (`none` / `none`) | Verified on `bees` |
| `oh-my-posh` | `/usr/bin/oh-my-posh` | Static Go (`none` / `none`) | Verified on `bees` |
| `restic` | `/usr/bin/restic` | Static Go (`none` / `none`) | Verified on `bees` |
| `sops` | `/usr/bin/sops` | Static Go (`none` / `none`) | Verified on `bees` |
| `yq` | `/usr/bin/yq` | Static Go (`none` / `none`) | Verified on `bees` |

Dynamically linked packages (`rg`, `fd`, `age`, `age-keygen`, `gh`, `zoxide`, `bat`, `eza` linked to `/lib64/ld-linux-x86-64.so.2`, and `jq` linked to an in-image `/nix/store/...` interpreter) intentionally remain in user scope (`hosts/server-bubblebox/`) or host-native Nix (`modules/base-server.nix`).

### Direct-Exec Latency Benchmark (`bees`, 25 runs per tool)

| Tool | Direct-Exec (median / p95) | `bubblebox run` bwrap (median / p95) | Saved | Speedup |
| --- | --- | --- | --- | --- |
| `fzf --version` | 1.08 ms / 1.24 ms | 6.18 ms / 7.33 ms | 5.10 ms | 5.70× |
| `oh-my-posh version` | 2.21 ms / 2.96 ms | 7.98 ms / 9.11 ms | 5.77 ms | 3.61× |
| `yq --version` | 2.61 ms / 3.16 ms | 8.88 ms / 9.81 ms | 6.27 ms | 3.40× |
| `restic version` | 4.78 ms / 5.11 ms | 11.36 ms / 13.63 ms | 6.58 ms | 2.38× |
| `sops --version` | 123.86 ms / 137.25 ms | 138.60 ms / 148.94 ms | 14.75 ms | 1.12× |

## PATH & Non-Conflict Design

- `modules/bubblebox-host.nix` appends `/usr/local/bin` to system `PATH` **after** `/run/wrappers/bin`, `$HOME/.local/bin`, and `/run/current-system/sw/bin`, so setuid wrappers, user-scope overrides, and NixOS system packages are never shadowed.
- `modules/restic-backup.nix` invokes `${pkgs.restic}/bin/restic` by store path, so `/usr/local/bin/restic` never interferes with scheduled NixOS backup jobs while making `restic` available interactively for `root` and `crussell`.
- `[[files]]` entries in `profile.toml` root at `/etc` in `--system` scope, symlinking `files/bubblebox/entrypoints/<pkg>.toml` to `/etc/bubblebox/entrypoints/<pkg>.toml`.

## Automated Host Lifecycle (`modules/bubblebox-host.nix`)

1. **Store-pinned profile (`/etc/bubblebox/profile.toml`):** Installed via `environment.etc` pointing at the NixOS-bundled `hosts/system-bubblebox/profile.toml`.
2. **Offline boot mounts (`bubblebox-mount.service`):** Runs `bubblebox --system mount --all` (`After=local-fs.target`, `Before=multi-user.target`) with `erofs` and `overlay` kernel modules preloaded.
3. **Convergence on switch & boot (`bubblebox-system-apply.service`):** Triggered non-blockingly on `nixos-rebuild switch` and at `multi-user.target`. Runs `bubblebox --system apply`, reconciles direct-exec symlinks (and stale wrapper engine paths) in `/usr/local/bin`, and runs `bubblebox --system mount --all` so upgraded descriptors remount immediately.
4. **Daily drift & update check (`bubblebox-system-check.timer`):** Runs read-only `bubblebox --system check --json` daily with fingerprint-deduplicated Discord `#infra` alerting (`alert-failure@` on unit error).

## Updating & Refreshing the Profile

```bash
# Refresh package digests against the signed bees cache and update hosts/system-bubblebox/profile.lock
sudo bubblebox --system source update personal
sudo bubblebox --system --profile ~/Code/cn/hosts/system-bubblebox/profile.toml apply --refresh

# Review and commit hosts/system-bubblebox/profile.lock, then open a PR
git -C ~/Code/cn diff hosts/system-bubblebox/profile.lock
```

## Common Commands

```bash
# Inspect system-scope drift against the deployed profile + lock
sudo bubblebox --system plan

# Manually run boot mount, convergence, or daily drift/update check
sudo systemctl start bubblebox-mount.service
sudo systemctl start bubblebox-system-apply.service
sudo systemctl start bubblebox-system-check.service

# Verify kernel composefs mounts and direct-exec symlinks
findmnt -t overlay /run/bubblebox/* 2>/dev/null || mount | grep /run/bubblebox
ls -l /usr/local/bin/{fzf,oh-my-posh,restic,sops,yq}
```
