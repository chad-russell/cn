# ── think: ThinkPad laptop (Intel Core Ultra 7 258V, Lunar Lake) ─────
#
# NixOS successor to the Bluefin (bootc) host image think ran until
# 2026-12-09. Its Containerfile is in git history (hosts/thinkpad/
# host-image/, removed 2026-12-10); README.md maps each of its steps to
# where it landed here and in desktop.nix/backup.nix.
#
# STATUS: the laptop's only OS since 2026-12-10 (Bluefin removed from
# the disk the day after the switch). `nix flake check` evaluates and
# builds this toplevel on every PR, but nothing deploys it: think has
# no `deployUser` in lib/host-meta.nix (so the deploy/install apps
# refuse it) and .forgejo/workflows/deploy.yml hardcodes the server
# host list. It is applied on the laptop with `nixos-rebuild`.
#
# OWNERSHIP BOUNDARY — one owner per thing:
#   NixOS (this dir)  kernel, boot, firmware, networking, Nebula,
#                     Tailscale, backup, display manager + GNOME,
#                     podman, the flatpak daemon, bubblebox's runtime deps,
#                     coding-agent CLIs + agenix secrets
#   bubblebox         tools + devshells, dotfiles, the dconf defaults
#   (./bubblebox/)    layer, user units, the Flatpak app set
# That is why mkHost gets `serverHome = false` for this host: it omits
# home-manager on think so bubblebox remains the sole owner of the user
# layer (dotfiles, dconf, user units, per-user Flatpaks).

{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/ai-harnesses.nix
    ../../modules/nebula-hosts.nix
    ../../modules/nebula-client.nix
    ./backup.nix
    ./desktop.nix
    ./disk-config.nix
  ];

  # Shared agent CLIs (codex, claude-code, opencode 2.x, antigravity-cli,
  # cursor-cli, cloudflared) + agent-secrets (/run/agenix/* + /etc/zshenv)
  # come from modules/ai-harnesses.nix; T3 Code itself stays the self-updating
  # desktop AppImage managed by bubblebox (~/.local/bin/t3code).
  services.t3code-nix.enable = false;

  networking.hostName = "think";

  # ── Boot ─────────────────────────────────────────────────────────
  boot.loader.systemd-boot = {
    enable = true;
    # Kernels and initrds live on the ESP itself — no XBOOTLDR. One
    # generation is ~55M (14M kernel + 41M initrd) on the 600M ESP, so
    # six fit with room to spare (Fedora's loader used to share it; it
    # was removed on 2026-12-10). The 2G ext4 partition that was
    # Bluefin's /boot is never mounted, let alone written. Older system
    # generations still exist in the store (nix.gc keeps 15);
    # `nixos-rebuild --rollback` re-adds a pruned boot entry when
    # selected.
    configurationLimit = 6;
  };
  # NixOS defaults the ESP to /boot; here /boot is a plain directory and
  # the ESP is the 600M vfat partition, mounted at /boot/efi.
  boot.loader.efi.efiSysMountPoint = "/boot/efi";
  boot.loader.efi.canTouchEfiVariables = true;

  # Lunar Lake (xe) graphics, USB-C/DP tunnels and audio get fixes in
  # every kernel release; Fedora ran 7.3 on this machine. Relax to
  # `pkgs.linuxPackages` once stable's LTS is proven on the hardware.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Dell P3225QE over USB-C/DP flapped DP-1 every ~3s (the tunnel cycling
  # in and out of runtime suspend, dropping HPD). Carried over from the
  # Bluefin image (its Containerfile, step 3.5).
  boot.kernelParams = [ "usbcore.autosuspend=-1" ];

  boot.initrd.availableKernelModules =
    [ "xhci_pci" "nvme" "thunderbolt" "usbhid" "sd_mod" ];
  boot.initrd.kernelModules = [ ];

  # ── Hardware ─────────────────────────────────────────────────────
  hardware.enableRedistributableFirmware = true;
  hardware.cpu.intel.updateMicrocode = true;
  hardware.graphics = {
    enable = true;
    # 32-bit userspace for Wine/Proton (Bottles, Steam via Flatpak).
    enable32Bit = true;
  };
  hardware.bluetooth.enable = true;

  services.fwupd.enable = true;
  services.fstrim.enable = true;

  # zram only, as on the Silverblue install (8G zram0, no swap file).
  # memoryMax is BYTES: `8 * 1024` here once asked for an 8 KiB device,
  # which fails swap setup on every boot (caught by the rehearsal's boot).
  zramSwap = {
    enable = true;
    memoryMax = 8 * 1024 * 1024 * 1024;
  };

  # ── Networking ───────────────────────────────────────────────────
  networking.networkmanager.enable = true;

  # A roaming laptop sits on networks the home router doesn't guard, so
  # unlike the servers (firewall off) this host filters: SSH only, plus
  # whatever Tailscale/Nebula open themselves. Overlay peers are trusted
  # on their own interface.
  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ 22 ];
    trustedInterfaces = [ "nebula0" ];
    # Tailscale routes over its own interface.
    checkReversePath = "loose";
  };

  # ── Nebula ───────────────────────────────────────────────────────
  # Defaults come from modules/nebula-client.nix: dual
  # lighthouses, Hetzner relay, roaming client — the same shape as the
  # rootful-quadlet config think had on Bluefin. Certs are NOT managed by
  # the module — place ca.crt / host.crt / host.key in /etc/nebula/
  # (README.md, "Disk layout").
  services.nebula.networks.homelab.tun.device = "nebula0";

  # ── Tailscale: installed, on demand ──────────────────────────────
  # Same posture as the old quadlet (not started at boot):
  #   sudo systemctl start tailscaled
  services.tailscale.enable = true;
  systemd.services.tailscaled.wantedBy = lib.mkForce [ ];

  # ── User ─────────────────────────────────────────────────────────
  users.users.crussell = {
    isNormalUser = true;
    # Same numbers the account has on the Silverblue install: the `home`
    # btrfs subvolume is carried over in place, so file ownership must
    # not shift. The usergroup likewise (Fedora default; NixOS would
    # otherwise put the account in `users`).
    uid = 1000;
    group = "crussell";
    extraGroups = [ "wheel" "networkmanager" ];
    shell = pkgs.zsh;
    # The fleet key (same one in modules/base-server.nix); it is also the
    # key bee/bees use to reach this host over the overlay.
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOpNEpdHo8X0L9rgsJ+8fuXA4DodZftJaCd3Q6eCrVsw crussell@fedora"
    ];
    # bubblebox user units (drift check, dconf compile) run without a login.
    linger = true;
  };
  users.groups.crussell.gid = 1000;

  # The Silverblue install kept $HOME at /var/home/crussell (ostree
  # layout: /home -> var/home). Carried-over home content embeds that
  # spelling in absolute paths — bubblebox store symlinks, the dconf
  # layer, .desktop files, Flatpak app data — so keep it resolving while
  # the `home` subvolume is reused (README.md, "Carrying home over").
  # Remove once nothing references the old path.
  #
  # /usr/bin/flatpak is deliberately not kept as well. The Flatpak exports
  # that named it were generated files, and were regenerated on 2026-12-09
  # (README.md, "After the switch"), so nothing here references that path.
  systemd.tmpfiles.rules = [ "L+ /var/home - - - - /home" ];

  # ── SSH: key-only, no root login ─────────────────────────────────
  # Parity with the Bluefin image's sshd drop-in (key-only auth). sudo stays
  # passworded here, unlike the servers: this is a laptop that leaves
  # the house.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
  # Same as bee (hosts/bee/configuration.nix): the generated ssh_config
  # include trips OpenSSH's permission check inside user namespaces.
  programs.ssh.systemd-ssh-proxy.enable = false;

  # ── Time / Locale ────────────────────────────────────────────────
  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  # ── Podman + distrobox/toolbox (image step 1) ─────────────────────
  virtualisation.podman.enable = true;

  # Login shell (image step 3.1); its config is bubblebox's .zshrc.
  programs.zsh.enable = true;

  # ── Host-resident tools ──────────────────────────────────────────
  # Only what must exist before/under any bubblebox sandbox. Everything
  # else stays a bubblebox package (./bubblebox/profile.toml).
  environment.systemPackages = with pkgs; [
    distrobox
    toolbox
    # cjust (hosts/think/Justfile) — `just`+`fzf` back the task menu,
    # python3 reads profile.toml (tomllib).
    just
    fzf
    python3
    git
    vim
    # npm-managed dev CLIs (railway, agent-browser)
    nodejs_22
    # host scripts + system units (jq/curl/wget/rsync/bc)
    curl
    wget
    rsync
    jq
    bc
    # bubblebox runtime — README "Requirements". The engine itself stays a
    # pinned release that `cjust bubblebox-install` puts in ~/.local/bin.
    bubblewrap
    fuse3
    composefs
    util-linux
    # A linker, which rustc cannot bring itself. The Rust toolchain here is
    # the official one: rustup's, in ~/.cargo, first on PATH and kept
    # current by `rustup update`. It runs on the host, where NixOS ships no
    # C compiler, so `cargo build` stopped at "linker `cc` not found".
    # Anything else that compiles C on the host (pip, node-gyp, cgo) needs
    # the same. Projects that want a whole sandboxed toolchain declare one
    # instead (bubblebox.toml with base = "rust-dev").
    gcc
  ];

  # ── Foreign binaries ─────────────────────────────────────────────
  # nix-ld: dynamically linked prebuilt binaries. The bubblebox engine's
  # release build is one — this is exactly how it already runs on bee,
  # where the nightly package CI uses the plain release binaries.
  #
  # nix-ld's library set is the same FHS set appimage-run uses (glib,
  # gtk3, nss, X11/xcb, alsa, mesa, ...), so prebuilt desktop binaries
  # that run OUTSIDE appimage-run still load: chiefly the `t3` CLI shim
  # T3 Code writes to ~/.t3/bin, which execs the AppImage directly
  # through a FUSE mount, and any other Electron/AppImage payload run by
  # hand. Without it every one of them dies on libglib-2.0.so.0.
  programs.nix-ld = {
    enable = true;
    # + fuse (libfuse.so.2): the type-2 runtime's own mount path, which
    # the `t3` shim uses (`--appimage-mount`); image step 1.5 shipped it.
    libraries = let a = pkgs.appimageTools.defaultFhsEnvArgs;
    in a.multiPkgs pkgs ++ a.targetPkgs pkgs ++ [ pkgs.fuse ];
  };
  # type-2 AppImages (PhysCAD, T3 Code). Their bubblebox launchers exec
  # `appimage-run` on NixOS (extract once, run in a bwrap FHS env), which
  # keeps $APPIMAGE pointing at the real file so electron-updater still
  # updates in place. binfmt also lets a bare `./Foo.AppImage` run.
  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  # ── Nix ──────────────────────────────────────────────────────────
  # Same policy as modules/base-server.nix.
  nix.settings.trusted-users = [ "root" "crussell" ];
  nix.settings.auto-optimise-store = true;
  # Flakes only. With channels on, NIX_PATH carries
  # /nix/var/nix/profiles/per-user/root/channels, which nobody populates,
  # so every `nix-shell -p` warns. Off, NIX_PATH is just
  # nixpkgs=flake:nixpkgs — the system's own pinned nixpkgs.
  nix.channel.enable = false;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    persistent = true;
    randomizedDelaySec = "10m";
  };
  systemd.services.nix-gc.preStart = ''
    ${config.nix.package.out}/bin/nix-env --delete-generations +15 -p /nix/var/nix/profiles/system
  '';

  # ── State version ────────────────────────────────────────────────
  system.stateVersion = "26.05";
}
