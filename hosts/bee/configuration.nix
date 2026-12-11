# ── bee: Beelink Mini PC ───────────────────────────────────────────
#
# NixOS install on Crucial P3 Plus 1TB NVMe, 32GB RAM.
# General-purpose server — services to be added incrementally.

{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ../../modules/base-server.nix
    ../../modules/ai-harnesses.nix
    ../../modules/freshness-checks.nix
    ./disk-config.nix
    ../../modules/nebula-client.nix
    ../../modules/dsh.nix
    # Hermes Agent gateway + hermes-serve API (pinned to v1.0.0 in flake.nix)
    ./hermes.nix
    # filebrowser — nix-managed rootless quadlet (10.10.0.12:8093, D-017;
    # replaces the manual container 2026-09-19). Buzz stack removed same
    # day (D-014): buzz.nix, glen-buzz.nix, buzz-acp.nix deleted.
    ./filebrowser.nix
    # Static artifact host (artifacts.internal.crussell.io) — dsh skills
    # `artifacts` + `design` publish into ~/artifacts; this serves them
    ./artifacts.nix
    # Hindsight agent-memory server (hindsight.internal.crussell.io) —
    # API+MCP :8888, UI :9999, rootless quadlet; coding agents connect here.
    ./hindsight.nix
    # Renamed sweatshop successor (https://sweatshop.internal.crussell.io).
    # Old app retired; repo retained as chad/sweatshop-legacy.
    ./sweatshop.nix
    # Nightly podman auto-update for rootless quadlets that set
    # AutoUpdate=registry (hindsight, filebrowser)
    ../../modules/podman-auto-update.nix
    {
      services.homelab-podman-auto-update = {
        enable = true;
        mode = "user";
      };
    }
    {
      # DeepSeek Harness web UI — loopback on bee, exposed at
      # https://dsh.internal.crussell.io via bees Caddy (route in
      # hosts/bees/caddy/routes/internal/services.caddy).
      services.dsh.enable = true;
    }
    ../../modules/beszel-agent.nix
    # Journald → OpenObserve shipper (central logs on bees)
    ../../modules/vector-log-shipper.nix
    ./tastyquant.nix
    # comfylab (https://comfylab.internal.crussell.io) — mobile ComfyUI
    # front-end, rootless quadlet on 10.10.0.12:3350 (CI-built zot image).
    ./comfylab.nix
    # Rootless podman API on Nebula :8750 for sweatshop sandboxes
    ../../modules/sweatshop-sandbox-host.nix
    {
      homelab.sweatshopSandboxHost.enable = true;
    }
    # sagent + preview CLIs and sagent serve user unit on 10.10.0.12:7474
    ../../modules/sagent.nix
    {
      services.sagent.enable = true;
    }
    # forgery CLI (server runs on bees:7475)
    ../../modules/forgery.nix
    {
      services.forgery = {
        enable = true;
        server.enable = false;
      };
    }
    # quadview CLI and quadview serve user unit on 10.10.0.12:7476
    ../../modules/quadview.nix
    { services.quadview.enable = true; }
    ./forgejo-runner.nix # Actions runner for git.crussell.io (Forgejo on gateway)
    ./backup.nix
    ./tailscale.nix
    ./wol-watch.nix
    # ── NFS mount from NAS (shared option policy in lib/nfs-mount.nix) ──
    # Restic backup target (see modules/restic-backup.nix)
    (import ../../lib/nfs-mount.nix {
      device = "192.168.20.31:/pool/backups";
      mountPoint = "/mnt/backups";
    })
  ];

  networking.hostName = "bee";

  # ── Boot ─────────────────────────────────────────────────────────
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "nvme"
    "usbhid"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];

  # ── Hardware ─────────────────────────────────────────────────────
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;

  # ── Networking ───────────────────────────────────────────────────
  systemd.network.networks."40-enp1s0" = {
    matchConfig.Name = "enp1s0";
    networkConfig.DHCP = "no";
    address = [ "192.168.20.105/24" ];
    routes = [ { Gateway = "192.168.20.1"; } ];
    dns = [
      "8.8.8.8"
      "1.1.1.1"
    ];
  };

  # ── Nebula ──────────────────────────────────────────────────────
  # (homelab client defaults + enable live in modules/nebula-client.nix)

  # ── Nebula: Local lighthouse (10.10.0.1) ───────────────────────
  #
  # Runs a second nebula instance as the local lighthouse on port 4243.
  # Uses tun.disabled = true (discovery only).
  # Certs live in /etc/nebula-lh/.

  services.nebula.networks.lighthouse = {
    enable = true;

    ca = "/etc/nebula-lh/ca.crt";
    cert = "/etc/nebula-lh/host.crt";
    key = "/etc/nebula-lh/host.key";

    isLighthouse = true;

    listen.host = "0.0.0.0";
    listen.port = 4243;

    tun.disable = true;

    firewall.outbound = [
      {
        port = "any";
        proto = "any";
        host = "any";
      }
    ];
    firewall.inbound = [
      {
        port = "any";
        proto = "any";
        host = "any";
      }
    ];

    settings = {
      logging = {
        level = "info";
        format = "text";
      };
      punchy = {
        punch = true;
        respond = true;
      };
      firewall.conntrack = {
        tcp_timeout = "120h";
        udp_timeout = "3m";
        default_timeout = "10m";
        max_connections = 100000;
      };
    };
  };

  # Ensure lighthouse cert permissions
  systemd.tmpfiles.rules = [
    "Z /etc/nebula-lh/ca.crt  0440 root nebula-lighthouse -"
    "Z /etc/nebula-lh/host.crt 0440 root nebula-lighthouse -"
    "Z /etc/nebula-lh/host.key 0440 root nebula-lighthouse -"
  ];

  # ── Firewall: disabled (router handles it) ───────────────────────
  networking.firewall.enable = false;

  # ── Podman ──────────────────────────────────────────────────
  virtualisation.podman = {
    enable = true;
  };

  # zot (bees, Nebula-only) serves plain HTTP — mark it insecure once here
  # for comfylab, sweatshop, and tastyquant rootless quadlet pulls and
  # podman auto-update (replaces deprecated registries.insecure).
  virtualisation.containers.registries.settings.registry = [
    {
      location = "10.10.0.6:5000";
      insecure = true;
    }
  ];

  # IP forwarding for published container ports (netavark DNAT) — see the
  # matching comment in hosts/bees/configuration.nix (2026-09-05: fleet bump
  # left forwarding=0 and killed all cross-host access to published ports).
  boot.kernel.sysctl."net.ipv4.conf.all.forwarding" = true;

  # ── nix-ld — run dynamically-linked foreign binaries (npm/bun globals) ─
  programs.nix-ld.enable = true;

  # ── Dev tools ───────────────────────────────────────────────────
  # git lives in modules/base-server.nix; gh lives in hosts/server-bubblebox
  # (mcp-github in ./hermes.nix calls ${pkgs.gh}/bin/gh directly, and
  # modules/forgery.nix puts pkgs.gh in its own unit extraPath).
  environment.systemPackages = [
    # System python3 for the hermes desktop app's SSH remote bootstrap. The
    # hermes-agent module ships its own venv Python (private, used by the
    # `hermes` binary's nix-store shebang), but the desktop's SSH lifecycle
    # invokes bare `python3` directly when probing/spawning the remote backend,
    # so a system python3 must be on the SSH login shell's PATH.
    pkgs.python3
    # Proton Pass CLI (26.11 ships 2.7.1 with `agent` mode). Agent-scoped
    # access to the "Glen" Proton Pass vault: viewer PAT with audit logging
    # (agent monitor), see proton-pass skill.
    pkgs.proton-pass-cli
    # Chromium for Hermes' browser toolset. NixOS chromium bundles all shared
    # libs; upstream's packaged browser download fails on NixOS (missing
    # libglib etc.). settings.browser.executable_path in ./hermes.nix points
    # at this binary.
    pkgs.chromium
    # Node.js for agent-browser's .js launcher shim (the native Rust binary
    # is self-contained, but Hermes calls agent-browser via node_modules/.bin).
    pkgs.nodejs_22
    # Vercel CLI — storyhub deploy management (login token lands in
    # ~/.vercel/auth.json; enables REST/MCP deploy visibility).
    # nixpkgs 26.05 removed nodePackages and never exposed `vercel` at the
    # top level — use `npx vercel` (nodejs_22 above provides npx) until a
    # nixpkgs package returns.
    # pkgs.nodePackages.vercel
  ];

  # Keep crussell's user manager alive for rootless quadlets, user timers, and
  # Hermes' `systemd-run --user --scope` dispatch. (The legacy
  # bubblebox-pkgs-nightly user timer was retired once chad/bubblebox-pkgs
  # moved nightly verification to .forgejo/workflows/nightly.yml on bees.)
  users.users.crussell.linger = true;

  # ── Beszel monitoring agent ────────────────────────────────────
  # (enabled by default in modules/beszel-agent.nix)

  # (Firewall disabled — no per-service port openings needed)

  # ── State version ───────────────────────────────────────────────
  system.stateVersion = "25.11";
}
