# hosts/server-bubblebox/ — shared headless server bubblebox profile

Declarative headless CLI tool profile shared by `bee` and `bees`.

The bubblebox engine (`pkgs/bubblebox`), rootless runtime dependencies (`bubblewrap`, `fuse3`, `composefs`, `util-linux`), setuid `fusermount3` wrapper (`programs.fuse.enable`), and `~/.local/bin` on `PATH` are installed declaratively by `modules/bubblebox-host.nix` (default-enabled on `bee` and `bees` via `modules/base-server.nix`).

Prompt, bootstrap, and systemd-unit tools (`git`, `vim`, `curl`, `fzf`, `oh-my-posh`, `zoxide`, `age`, `rg`, `fd`, `jq`, `uv`) stay host-native in Nix so login shells and background services never depend on FUSE mounts.

## First-Time Link (Reproducible Bootstrap)

Point `~/.config/bubblebox/profile.toml` at this profile and seed `~/.config/bubblebox/profile.lock` from the committed lockfile so bare `bubblebox apply` / `bubblebox plan` commands realize the pinned digests immediately:

```bash
mkdir -p ~/.config/bubblebox
ln -sfn ~/Code/cn/hosts/server-bubblebox/profile.toml ~/.config/bubblebox/profile.toml
cp ~/Code/cn/hosts/server-bubblebox/profile.lock ~/.config/bubblebox/profile.lock
```

## Common Commands

```bash
# Verify host runtime dependencies (bwrap, fusermount3, composefs, bubblebox-fuse)
bubblebox doctor

# Preview changes without modifying store or wrappers
bubblebox plan

# Realize the committed profile.lock reproducibly (pulls from signed bees cache)
bubblebox apply

# Refresh package digests against the bees cache and update profile.lock
# (bubblebox mirrors the updated lock next to the symlinked profile.toml)
bubblebox source update personal
bubblebox apply --refresh

# Reclaim unreferenced store objects (prune to 3 generations, then sweep)
bubblebox generations keep-last 3
bubblebox gc --apply
```

After running `apply --refresh`, review and commit `hosts/server-bubblebox/profile.lock`.
