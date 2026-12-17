# ── bees: AMD Ryzen AI MAX+ 395 Production Server ──────────────────
#
# AMD Ryzen AI MAX+ 395 w/ Radeon 8060S, 16C/32T
# 128 GB RAM (shared with iGPU: 64 GB VRAM BIOS-reserved, ~62 GB visible to OS)
# 2 TB NVMe (Crucial P310), dual Intel E610 10GbE
# Active NIC: enp196s0f1 (second port; enp196s0f0 is unplugged)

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
    ./immich.nix
    ./nsfw-suite.nix
    ./caddy.nix
    # Kaneo PM (kaneo.crussell.io) — version-pinned quadlet stack +
    # containerized Postgres 16 + nightly pg_dump (docs/kaneo/README.md)
    ./kaneo.nix
    # preview CLI and bundled skill
    ../../modules/preview.nix
    {
      services.preview.enable = true;
    }
    # Paseo coding-agent daemon, CLI, and bundled web UI on 127.0.0.1:6767 +
    # 10.10.0.6:6767 (Nebula-only, relay off, no password)
    ../../modules/paseo.nix
    {
      services.paseo.enable = true;
    }
    # Nightly podman auto-update for system quadlets that set
    # AutoUpdate=registry (linkding, papra, excalidraw, sonarr, radarr,
    # prowlarr, qbittorrent); unlabeled quadlets are never touched
    ../../modules/podman-auto-update.nix
    {
      services.homelab-podman-auto-update = {
        enable = true;
        mode = "system";
      };
    }
    # Lane (Plane CE) retired 2026-09-08 (13 lane-* containers
    # decommissioned, archive on NAS); its kanban successor was retired
    # in turn 2026-11-06 with the hermes fresh-start wipe.
    ./llama-server.nix
    ./comfyui.nix
    ./backup.nix
    ./beszel.nix
    ./harmonia.nix
    ./e610-watchdog.nix
    ./gateway-watch.nix
    ./forgejo-runner.nix
    # Nightly rsync pull of gateway's Forgejo dumps into restic scope
    # (allowlisted in backup.nix) — gateway stays S3-secret-free.
    ./forgejo-backup-pull.nix
    ../../modules/wol-enable.nix
    # ── NFS mounts from NAS (shared option policy in lib/nfs-mount.nix) ──
    # Media library (Jellyfin/*arr stack — quadlets in hosts/bees/system-bubblebox/)
    (import ../../lib/nfs-mount.nix {
      device = "192.168.20.31:/pool/media";
      mountPoint = "/mnt/media";
    })
    # Immich photo library
    (import ../../lib/nfs-mount.nix {
      device = "192.168.20.31:/pool/photos";
      mountPoint = "/mnt/photos";
    })
    # Restic backup target (see modules/restic-backup.nix)
    (import ../../lib/nfs-mount.nix {
      device = "192.168.20.31:/pool/backups";
      mountPoint = "/mnt/backups";
    })
  ];

  networking.hostName = "bees";

  # Arm both E610 ports for WoL (target half of hosts/bee/wol-watch.nix).
  cn.wol-enable = {
    enable = true;
    interfaces = [
      "enp196s0f0"
      "enp196s0f1"
    ];
  };

  # ── Boot ─────────────────────────────────────────────────────────
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "nvme"
    "usbhid"
    "sd_mod"
    # Intel E610 10GbE NIC driver
    "ixgbe"
  ];
  boot.initrd.kernelModules = [ "ixgbe" ];
  boot.kernelModules = [ "kvm-amd" ];

  # Use latest kernel (linuxPackages_latest) — the default 6.12 LTS ixgbe
  # module doesn't recognize the Intel E610 (8086:57b0) NIC on this machine.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # ── Hardware ─────────────────────────────────────────────────────
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
  hardware.enableRedistributableFirmware = lib.mkForce true;
  hardware.enableAllFirmware = true;

  # ── nix-ld — run dynamically-linked foreign binaries (npm/bun globals) ─
  programs.nix-ld.enable = true;

  # ── User-scope bubblebox (per-host overlay) ──────────────────────
  # Inherits hosts/server-bubblebox/ (shared server packages, dotfiles, and GC
  # units) and adds bees-only durable state directories and rootless Podman
  # quadlets (`wankbank.container`).
  services.homelab-bubblebox.hostProfileDir = "bees/bubblebox";

  # ── System-scope bubblebox (kernel composefs + direct-exec + quadlets) ─
  # Runs `bubblebox --system` via per-host overlay `hosts/bees/system-bubblebox/`
  # (inherits shared static direct-exec binaries from `hosts/system-bubblebox/`
  # and manages bees rootful Podman quadlets: linkding, papra, excalidraw,
  # media stack, kaneo, zot, and immich).
  services.homelab-bubblebox.systemProfile = {
    enable = true;
    profileDir = "bees/system-bubblebox";
  };

  # ── Media stack UID/GID reservations ──────────────────────────────
  # Quadlets live in hosts/bees/system-bubblebox/quadlets/; keep the host
  # UID/GID reservations and shared `media` group (GID 2000 for NFS access)
  # pinned in NixOS so nothing can re-allocate them.
  users.groups.media = {
    gid = 2000;
  };
  users.users.crussell.extraGroups = [ "media" ];

  users.groups.jellyfin = {
    gid = 994;
  };
  users.users.jellyfin = {
    uid = 995;
    isSystemUser = true;
    group = "jellyfin";
    extraGroups = [ "media" ];
    home = "/var/lib/jellyfin";
    createHome = false;
  };
  users.users.sonarr = {
    uid = 274;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/sonarr";
    createHome = false;
  };
  users.users.radarr = {
    uid = 275;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/radarr";
    createHome = false;
  };
  users.users.prowlarr = {
    uid = 993;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/prowlarr";
    createHome = false;
  };
  users.users.qbittorrent = {
    uid = 992;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/qBittorrent";
    createHome = false;
  };

  # Papra's AUTH_SECRET stays in agenix because bees decrypts secrets with its
  # SSH host key, whereas bubblebox `[[secrets]]` only accepts native X25519
  # age identities. Consumed as EnvironmentFile=/run/agenix/papra-env by
  # hosts/bees/system-bubblebox/quadlets/papra.container.
  age.secrets.papra-env.file = ../../secrets/papra-env.age;

  # ── Cargo bin on PATH ─────────────────────────────────────────────
  programs.zsh.interactiveShellInit = ''
    path+=("$HOME/.cargo/bin")
  '';

  # ── Networking ───────────────────────────────────────────────────
  # Intel E610 dual-port 10GbE — active port is the second function
  # PCI slot: 0000:c4:00.1, MAC: 78:55:36:02:ce:bf
  #
  # Match by MAC address so the network comes up regardless of what
  # predictable name systemd-udevd assigns.
  systemd.network.networks."40-lan" = {
    matchConfig.MACAddress = "78:55:36:02:ce:bf";
    networkConfig.DHCP = "no";
    address = [ "192.168.20.41/24" ];
    routes = [ { Gateway = "192.168.20.1"; } ];
    dns = [
      "8.8.8.8"
      "1.1.1.1"
    ];
  };

  # ── Nebula ──────────────────────────────────────────────────────
  # Base client config lives in modules/nebula-client.nix. Override inbound
  # rules so the public-facing gateway (hetzner-lighthouse) can reach ONLY the
  # backends it proxies (Jellyfin :8096, Immich :2283, Kaneo :5173), :443
  # (L7-restricted in Caddyfile to beszel + nix-cache), and ICMP (fleet-watch).
  services.nebula.networks.homelab.firewall.inbound = [
    {
      port = "any";
      proto = "icmp";
      host = "any";
    }
    {
      port = "any";
      proto = "any";
      group = "servers";
    }
    {
      port = "any";
      proto = "any";
      host = "thinkpad";
    }
    {
      port = "any";
      proto = "any";
      host = "phone";
    }
    # Public ingress backends proxied from gateway (hosts/gateway/caddy.nix)
    {
      port = 8096;
      proto = "tcp";
      host = "hetzner-lighthouse";
    }
    {
      port = 2283;
      proto = "tcp";
      host = "hetzner-lighthouse";
    }
    {
      port = 5173;
      proto = "tcp";
      host = "hetzner-lighthouse";
    }
    # Gateway's beszel-agent + Harmonia Nix cache (all other internal hostnames
    # on :443 return 403 to @gateway.nebula@ in hosts/bees/caddy/Caddyfile)
    {
      port = 443;
      proto = "tcp";
      host = "hetzner-lighthouse";
    }
  ];

  # ── Firewall: disabled (router handles it) ───────────────────────
  networking.firewall.enable = false;

  # ── Podman (for Caddy + service containers) ─────────────────
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };

  # IP forwarding for published container ports. Netavark DNATs published
  # ports to the podman bridge, which requires forwarding; NixOS's default
  # renders net.ipv4.conf.all.forwarding=0 into 60-nixos.conf and re-applies
  # it on every switch. Older netavark flipped it to 1 at network setup —
  # nixpkgs 20260630 no longer does, so every published port (jellyfin 8096,
  # zot 5000, linkding 30080, …) went dark cross-host after the 2026-09-05
  # fleet bump (public jellyfin.crussell.io 502).
  boot.kernel.sysctl."net.ipv4.conf.all.forwarding" = true;

  # ── Monitoring ───────────────────────────────────────────────────
  # Alert if either internal wildcard cert stops renewing (Route53 DNS
  # challenge via Caddy in a container):
  #   - *.internal.crussell.io          (probed via linkding.internal.crussell.io)
  #   - *.preview.internal.crussell.io  (probed via probe.preview.internal.crussell.io;
  #     Caddy serves the preview wildcard on TLS SNI even without a matching HTTP route)
  homelab.freshnessChecks.bees-cert = {
    description = "bees internal TLS certs";
    extraPath = [ pkgs.openssl ];
    checkCommand = ''
      hosts=(
        linkding.internal.crussell.io
        probe.preview.internal.crussell.io
      )
      now=$(date +%s)
      summary=()
      failures=()
      for host in "''${hosts[@]}"; do
        end=$(openssl s_client -connect localhost:443 -servername "$host" </dev/null 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
        end_ts=$([ -n "$end" ] && date -d "$end" +%s 2>/dev/null || true)
        if [ -z "$end_ts" ]; then
          failures+=("$host: unreadable")
          continue
        fi
        days=$(( (end_ts - now) / 86400 ))
        summary+=("$host: ''${days}d")
        if [ "$days" -le 14 ]; then
          failures+=("$host: ''${days}d")
        fi
      done
      if [ "''${#failures[@]}" -gt 0 ]; then
        printf -v fail_list '%s, ' "''${failures[@]}"
        echo "failing/expiring certs: ''${fail_list%, }"
        exit 1
      fi
      printf -v summary_list '%s, ' "''${summary[@]}"
      echo "internal certs valid (''${summary_list%, })"
    '';
  };

  # Surface prolonged failures of the most critical services (they auto-restart,
  # so this only fires when the restart limit is exhausted).
  #
  # immich-server is a podman quadlet — its OnFailure → Discord alerting ships as
  # an [Unit] line in hosts/bees/system-bubblebox/quadlets/immich-server.container
  # (a `systemd.services.immich-server.*` override here would write a stub unit
  # that shadows the podman-system-generator output — same trap as caddy).

  # caddy is a podman quadlet — its unit comes from the podman-system-generator
  # at /run/systemd/generator/caddy.service, NOT from NixOS. Setting
  # `systemd.services.caddy.*` makes NixOS write a stub caddy.service (no
  # ExecStart) that shadows the generator output and breaks `systemctl restart`.
  # Ship a drop-in via systemd.packages so it layers on the generated unit
  # instead of replacing it.
  systemd.packages = [
    (pkgs.runCommand "caddy-on-failure-dropin" { } ''
      mkdir -p $out/etc/systemd/system/caddy.service.d
      cat > $out/etc/systemd/system/caddy.service.d/10-on-failure.conf <<'EOF'
      [Unit]
      OnFailure=alert-failure@caddy.service
      EOF
    '')
  ];

  # ── State version ───────────────────────────────────────────────
  system.stateVersion = "25.11";
}
