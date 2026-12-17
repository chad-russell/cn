# ── gateway: Hetzner Cloud Reverse Proxy ───────────────────────────
#
# Public VPS at 178.156.171.212 (Hetzner Cloud x86_64)
# Caddy terminates TLS for *.crussell.io and reverse-proxies to backends
# over the Nebula overlay (native NixOS Caddy, Let's Encrypt HTTP-01).
# Nebula lighthouse + relay: 10.10.0.2, UDP 4242
#
# Install with nixos-anywhere (preserves the existing public IP):
#   nix run .#install -- gateway

{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./disk-config.nix
    ./caddy.nix
    ./forgejo.nix
    # Nightly bounded `forgejo dump` (retain 3) into dump-temp/, pulled to
    # bees by forgejo-dump-pull.timer — replaces the built-in dump timer.
    ./forgejo-dump-bounded.nix
    ./fleet-watch.nix
    ../../modules/base-server.nix
    ../../modules/freshness-checks.nix
    ../../modules/beszel-agent.nix
    # NOTE: Do NOT import nebula-client.nix — this host IS a lighthouse.
    # Nebula is configured manually below with lighthouse/relay overrides.
  ];

  networking.hostName = "gateway";

  # ── Boot (Hetzner Cloud x86_64 uses legacy BIOS) ────────────────
  # GRUB device is auto-configured by disko (EF02 BIOS boot partition)
  boot.loader.grub.enable = true;

  boot.initrd.availableKernelModules = [
    "ahci"
    "xhci_pci"
    "virtio_pci"
    "virtio_scsi"
    "sd_mod"
    "sr_mod"
  ];

  # ── Hardware ─────────────────────────────────────────────────────
  # (enableRedistributableFirmware hoisted into modules/base-server.nix)

  # ── Networking ───────────────────────────────────────────────────
  # Hetzner Cloud: DHCP provides the public IPv4 address.
  # NixOS with systemd predictable naming renames eth0 → enp1s0.
  # Verified via journal: "eth0: Interface name change detected, renamed to enp1s0"
  # MAC matching (like bees) would also work: matchConfig.MACAddress = "96:00:04:54:03:9b";
  systemd.network.networks."40-wan" = {
    matchConfig.Name = "enp1s0";
    networkConfig.DHCP = "ipv4";
    dns = [
      "8.8.8.8"
      "1.1.1.1"
    ];
  };

  # ── SSH ──────────────────────────────────────────────────────────
  # Key-only auth comes from modules/base-server.nix; add the RSA key
  # from the thinkpad for redundancy on the public-facing host.
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDsHOYNAog8L5SAhKp551g4oJFSi/GB+Fg38mmBLhwbrCUSfVSFqKeaOuRlLCQVnTWPZYfyp6cTibHBeigky6fjKhQgKnUJgwPdHjxhSvk7m6zgGj71s45bFT918E1J8hysN2wrijoo6oJ1zSeX3FIWOcFZVR4MHxCdYCMr+4mJp8tb1oQRea6GxCFGCms7DoNii+gWL/K2KZTMHKZ6l9Nf5CXq/6+a9Pfog3XuRlpTxLlIVj8YMC8TeRki0m9mG4+gk4OtCzACL/ngY0OxRWN4IN0NhFZOO5FHwytMR9/yNiAzafzaIt2szd69nmPG3DrXSUN1nXZKR78kM5O1kIaEKNeWJjhTXuDF7DtMF61TlXDWmsFxQbF9TAWK7nXJMUzAgXY1vIkTiYV3uwBB9upyKmXD/M5U1cFDvY6sSnINHxaqXp7/IoEHsXzHKmR5yhGLVszMzMlINBTxrWEYbjzNJPEvWeLCt3EbU4LPVffc8MA+l9zujSDjMO78uC7k/Ek="
  ];
  users.users.crussell.openssh.authorizedKeys.keys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDsHOYNAog8L5SAhKp551g4oJFSi/GB+Fg38mmBLhwbrCUSfVSFqKeaOuRlLCQVnTWPZYfyp6cTibHBeigky6fjKhQgKnUJgwPdHjxhSvk7m6zgGj71s45bFT918E1J8hysN2wrijoo6oJ1zSeX3FIWOcFZVR4MHxCdYCMr+4mJp8tb1oQRea6GxCFGCms7DoNii+gWL/K2KZTMHKZ6l9Nf5CXq/6+a9Pfog3XuRlpTxLlIVj8YMC8TeRki0m9mG4+gk4OtCzACL/ngY0OxRWN4IN0NhFZOO5FHwytMR9/yNiAzafzaIt2szd69nmPG3DrXSUN1nXZKR78kM5O1kIaEKNeWJjhTXuDF7DtMF61TlXDWmsFxQbF9TAWK7nXJMUzAgXY1vIkTiYV3uwBB9upyKmXD/M5U1cFDvY6sSnINHxaqXp7/IoEHsXzHKmR5yhGLVszMzMlINBTxrWEYbjzNJPEvWeLCt3EbU4LPVffc8MA+l9zujSDjMO78uC7k/Ek="
  ];

  # ── Nebula: Lighthouse + Relay ──────────────────────────────────
  #
  # Public lighthouse/relay for the Nebula overlay mesh.
  # All LAN nodes use 10.10.0.2 as their public lighthouse endpoint.
  #
  # Certs must be placed at /etc/nebula/{ca.crt,host.crt,host.key}
  # after initial install (scp via public IP):
  #
  #   scp nebula/pki/ca.crt root@178.156.171.212:/etc/nebula/ca.crt
  #   scp nebula/pki/hetzner-lighthouse.crt root@178.156.171.212:/etc/nebula/host.crt
  #   age -d -i ~/.ssh/id_ed25519 nebula/pki/hetzner-lighthouse.key.age | \
  #     ssh root@178.156.171.212 'cat > /etc/nebula/host.key'
  #
  services.nebula.networks.homelab = {
    enable = true;

    ca = "/etc/nebula/ca.crt";
    cert = "/etc/nebula/host.crt";
    key = "/etc/nebula/host.key";

    isLighthouse = true;
    isRelay = true;

    # No upstream lighthouses — this IS the public lighthouse.
    # Nodes discover it via their staticHostMap entries for 10.10.0.2.
    lighthouses = [ ];
    relays = [ ];
    staticHostMap = { };

    listen.host = "0.0.0.0";
    listen.port = 4242;

    tun.disable = false;

    firewall.outbound = [
      {
        port = "any";
        proto = "any";
        host = "any";
      }
    ];
    # Overlay inbound: only SSH (:22 for deploys, forgejo-backup-pull, ci-log,
    # admin) and ICMP (gateway-watch) from the trusted inner mesh. Underlay
    # lighthouse/relay UDP 4242 is handled outside the overlay firewall.
    firewall.inbound = [
      {
        port = "any";
        proto = "icmp";
        group = "servers";
      }
      {
        port = "any";
        proto = "icmp";
        host = "thinkpad";
      }
      {
        port = "any";
        proto = "icmp";
        host = "phone";
      }
      {
        port = 22;
        proto = "tcp";
        group = "servers";
      }
      {
        port = 22;
        proto = "tcp";
        host = "thinkpad";
      }
      {
        port = 22;
        proto = "tcp";
        host = "phone";
      }
    ];

    settings = {
      punchy = {
        punch = true;
        respond = true;
      };
      logging = {
        level = "info";
        format = "text";
      };
      lighthouse.interval = 60;
      firewall.conntrack = {
        tcp_timeout = "12m";
        udp_timeout = "3m";
        default_timeout = "10m";
        max_connections = 100000;
      };
    };
  };

  # Nebula cert permissions
  systemd.tmpfiles.rules = [
    "Z /etc/nebula/ca.crt  0440 root nebula-homelab -"
    "Z /etc/nebula/host.crt 0440 root nebula-homelab -"
    "Z /etc/nebula/host.key 0440 root nebula-homelab -"
  ];

  # ── Firewall ─────────────────────────────────────────────────────
  # 80/443 for Caddy (TLS + HTTP-01 challenge); no more 8080 health endpoint
  # (that was nginx-only and nothing scraped it).
  networking.firewall.allowedTCPPorts = [
    22
    80
    443
  ];
  networking.firewall.allowedUDPPorts = [ 4242 ];

  # ── fail2ban: SSH brute-force protection ──────────────────────────
  # The gateway is the only publicly exposed host (port 22 open to the
  # internet). Observed 3,500+ failed SSH attempts in 24h from bot nets.
  # Bans after 5 failures with incremental backoff for repeat offenders.
  services.fail2ban = {
    enable = true;
    maxretry = 5;
    bantime = "1h";
    bantime-increment = {
      enable = true;
      multipliers = "1 2 4 8 16 32 64";
      overalljails = true;
    };
    jails.sshd = lib.mkForce ''
      enabled = true
      port = ssh
    '';
  };

  # ── Beszel monitoring agent ────────────────────────────────────
  # Connects out to the hub on bees over Nebula (beszel.internal.crussell.io
  # resolves to 10.10.0.6); no inbound port required.
  # (enabled by default in modules/beszel-agent.nix)

  # ── Monitoring: alert if any public cert isn't renewing ────────
  # Gateway provisions an individual HTTP-01 cert per virtualHost. If Let's
  # Encrypt renewal silently fails on any single host, that route breaks when
  # its cert expires. Probe every configured virtualHost against localhost.
  homelab.freshnessChecks.gateway-cert =
    let
      # Derive hostnames from Caddy's virtualHosts, keeping real domain names
      # (strip any scheme/port/wildcard-free non-domain keys if ever added).
      caddyHosts = builtins.sort builtins.lessThan (
        builtins.filter (h: builtins.match "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$" h != null) (
          builtins.attrNames config.services.caddy.virtualHosts
        )
      );
    in
    {
      description = "gateway public TLS certs";
      extraPath = [ pkgs.openssl ];
      checkCommand = ''
        hosts=(${lib.concatMapStringsSep " " lib.escapeShellArg caddyHosts})
        if [ "''${#hosts[@]}" -eq 0 ]; then
          echo "no Caddy virtualHosts configured to probe"
          exit 1
        fi
        now=$(date +%s)
        min_days=""
        min_host=""
        failures=()
        for host in "''${hosts[@]}"; do
          end=$(openssl s_client -connect localhost:443 -servername "$host" </dev/null 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
          end_ts=$([ -n "$end" ] && date -d "$end" +%s 2>/dev/null || true)
          if [ -z "$end_ts" ]; then
            failures+=("$host: unreadable")
            continue
          fi
          days=$(( (end_ts - now) / 86400 ))
          if [ -z "$min_days" ] || [ "$days" -lt "$min_days" ]; then
            min_days="$days"
            min_host="$host"
          fi
          if [ "$days" -le 14 ]; then
            failures+=("$host: ''${days}d")
          fi
        done
        if [ "''${#failures[@]}" -gt 0 ]; then
          printf -v fail_list '%s, ' "''${failures[@]}"
          echo "failing/expiring certs (''${#failures[@]}/''${#hosts[@]}): ''${fail_list%, }"
          exit 1
        fi
        echo "all ''${#hosts[@]} gateway certs valid (min ''${min_days}d: $min_host)"
      '';
    };

  # Alert if the public ingress stops serving (prolonged failure only —
  # native NixOS Caddy auto-restarts, so this fires on restart-limit exhaustion).
  systemd.services.caddy.onFailure = [ "alert-failure@caddy.service" ];

  # ── State version ───────────────────────────────────────────────
  system.stateVersion = "25.11";
}
