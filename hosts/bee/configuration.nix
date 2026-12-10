# ── bee: Beelink Mini PC ───────────────────────────────────────────
#
# NixOS install on Crucial P3 Plus 1TB NVMe, 32GB RAM.
# General-purpose server — services to be added incrementally.

{ config, lib, pkgs, unstable, ... }:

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
    # ./searxng.nix      # retired 2026-09-03 — every upstream engine except
    #                      # bing had flagged this IP (google 403, ddg/startpage
    #                      # CAPTCHA, brave rate-limit, yahoo flaky-then-dead,
    #                      # qwant/mojeek denied), leaving Bing-only results.
    #                      # Hermes web_search now uses the built-in keyless
    #                      # ring (exa/parallel/firecrawl/keenable MCP free
    #                      # tiers) — see web-search-scrape skill.
    # ./hermes-webui.nix  # retired 2026-09-01 — desktop + Discord are the
    #                      # only chat surfaces now; webui state dir was 210 MB
    # ./hermes-gloo.nix  # removed 2026-09-06 (single-brain collapse — work
    #                      # lane folded into the default glen gateway)
    # ./trades-site.nix  # removed 2026-10-23 — v1 ~/tasty_options stack
    #                      # superseded by tastyquant (./tastyquant.nix,
    #                      # trades.internal.crussell.io)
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

  boot.initrd.availableKernelModules =
    [ "xhci_pci" "ahci" "nvme" "usbhid" "sd_mod" ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];

  # ── Hardware ─────────────────────────────────────────────────────
  hardware.cpu.amd.updateMicrocode =
    lib.mkDefault config.hardware.enableRedistributableFirmware;

  # ── Networking ───────────────────────────────────────────────────
  systemd.network.networks."40-enp1s0" = {
    matchConfig.Name = "enp1s0";
    networkConfig.DHCP = "no";
    address = [ "192.168.20.105/24" ];
    routes = [{ Gateway = "192.168.20.1"; }];
    dns = [ "8.8.8.8" "1.1.1.1" ];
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

    firewall.outbound = [{
      port = "any";
      proto = "any";
      host = "any";
    }];
    firewall.inbound = [{
      port = "any";
      proto = "any";
      host = "any";
    }];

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
  virtualisation.podman = { enable = true; };

  # IP forwarding for published container ports (netavark DNAT) — see the
  # matching comment in hosts/bees/configuration.nix (2026-09-05: fleet bump
  # left forwarding=0 and killed all cross-host access to published ports).
  boot.kernel.sysctl."net.ipv4.conf.all.forwarding" = true;

  # ── nix-ld — run dynamically-linked foreign binaries (npm/bun globals) ─
  programs.nix-ld.enable = true;

  # ── Dev tools ───────────────────────────────────────────────────
  environment.systemPackages = [
    pkgs.git
    pkgs.github-cli
    # System python3 for the hermes desktop app's SSH remote bootstrap. The
    # hermes-agent module ships its own venv Python (private, used by the
    # `hermes` binary's nix-store shebang), but the desktop's SSH lifecycle
    # invokes bare `python3` directly when probing/spawning the remote backend,
    # so a system python3 must be on the SSH login shell's PATH.
    pkgs.python3
    # Proton Pass CLI (from nixos-unstable — not in 25.11; needs ≥2.3 for
    # `agent` mode). Agent-scoped access to the "Glen" Proton Pass vault:
    # viewer PAT with audit logging (agent monitor), see proton-pass skill.
    unstable.proton-pass-cli
    # Chromium for Hermes' browser toolset. NixOS chromium bundles all shared
    # libs; upstream's packaged browser download fails on NixOS (missing
    # libglib etc.). settings.browser.executable_path in ./hermes.nix points
    # at this binary.
    pkgs.chromium
    # Node.js for agent-browser's .js launcher shim (the native Rust binary
    # is self-contained, but Hermes calls agent-browser via node_modules/.bin).
    pkgs.nodejs_22
    # AWS CLI v2 — GitHub OIDC → IAM role migration for storyhub-worker
    # (infra/storyhub-worker terraform, SSO login for deploy access).
    # SSO config lives in ~/.aws (cli cache + sso cache present).
    pkgs.awscli2
    # Vercel CLI — storyhub deploy management (login token lands in
    # ~/.vercel/auth.json; enables REST/MCP deploy visibility).
    # nixpkgs 26.05 removed nodePackages and never exposed `vercel` at the
    # top level — use `npx vercel` (nodejs_22 above provides npx) until a
    # nixpkgs package returns.
    # pkgs.nodePackages.vercel
    # composefs tools (mkcomposefs + composefs-info) — the bubblebox engine's
    # store/descriptor primitives, needed by the nightly pkgs CI below.
    pkgs.composefs
  ];

  # ── bubblebox-pkgs nightly CI ────────────────────────────────────
  # The DESIGN-ecosystem.md §3.3 quality bar: every package in
  # ~/src/bubblebox-pkgs gets lint + build + smoke-run + footprint gate
  # nightly, in a fully ISOLATED bubblebox store (never publishes, never
  # touches real host state). Moved here from thinkpad (2026-08-26) — CI
  # belongs on an always-on server, not the laptop.
  #
  # Non-nix pieces this unit depends on (imperative, refreshed by hand):
  #   ~/.local/share/bubblebox-ci/bin/{bubblebox,bubblebox-fuse}
  #     plain release builds (FHS binaries — run under nix-ld above);
  #     re-copy from a bee container build (~/Code/bubblebox
  #     target-bookworm/release/ — see the bubblebox wiki Build-and-Run)
  #     after engine changes.
  #   ~/src/bubblebox-pkgs
  #     git clone of chad/bubblebox-pkgs (origin on git.crussell.io);
  #     nightly.sh `git pull --ff-only` keeps it current — push commits
  #     before expecting the CI to see them.
  # NOTE: non-login PATHs lack /run/wrappers/bin (setuid fusermount3) —
  #   the engine resolves the wrapper itself since bubblebox 8d59009 and
  #   pkgs tools/nightly.sh prepends it; don't strip that hardening.
  # Linger keeps crussell's user manager (and thus this timer) alive without
  # an SSH session.
  users.users.crussell.linger = true;

  systemd.user.services."bubblebox-pkgs-nightly" = {
    description =
      "bubblebox-pkgs nightly verification (isolated store; never publishes)";
    # Skip cleanly instead of failing every night if the imperative pieces
    # move (pre-stage host, engine not yet copied, etc).
    unitConfig.ConditionPathExists = [
      "%h/src/bubblebox-pkgs/tools/nightly.sh"
      "%h/.local/share/bubblebox-ci/bin/bubblebox"
    ];
    # Everything the engine + script shell out to, pinned here rather than
    # trusting the user-manager PATH (whose default is systemd's compiled-in
    # /usr/bin:/bin fallback — no bash, no coreutils on NixOS).
    path = [
      pkgs.bash
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gawk
      pkgs.gnused
      pkgs.findutils
      pkgs.gnutar
      pkgs.composefs
      pkgs.podman
      pkgs.git
      # git pulls origin over ssh (ssh://git@git.crussell.io:2222); without ssh
      # on PATH the nightly's `git pull --ff-only` fails silently (stderr is
      # discarded) and the run verifies a stale checkout.
      pkgs.openssh
      pkgs.python3
      pkgs.bubblewrap
      pkgs.fuse3
      pkgs.util-linux
    ];
    environment = {
      PKGS_REPO = "%h/src/bubblebox-pkgs";
      ENGINE_BIN = "%h/.local/share/bubblebox-ci/bin/bubblebox";
      BUBBLEBOX_FUSE_BIN = "%h/.local/share/bubblebox-ci/bin/bubblebox-fuse";
      RUN_HOME = "%h/.local/state/bubblebox-nightly";
    };
    serviceConfig = {
      Type = "oneshot";
      # A cold full verify (26 pkgs incl. podman builds + cargo) takes ~1h.
      TimeoutStartSec = "2h";
      Nice = 10;
      IOSchedulingClass = "idle";
      ExecStart = "%h/src/bubblebox-pkgs/tools/nightly.sh";
    };
  };

  systemd.user.timers."bubblebox-pkgs-nightly" = {
    description = "Nightly bubblebox-pkgs verification run";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 04:17:00";
      RandomizedDelaySec = "30m";
      Persistent = true;
    };
  };

  # ── Beszel monitoring agent ────────────────────────────────────
  # (enabled by default in modules/beszel-agent.nix)

  # (Firewall disabled — no per-service port openings needed)

  # ── State version ───────────────────────────────────────────────
  system.stateVersion = "25.11";
}
