# ── gateway: Public Ingress (Caddy) ─────────────────────────────────
#
# Terminates TLS for all *.crussell.io public hostnames and reverse-proxies
# to backends over the Nebula overlay. TLS is auto-provisioned by Caddy via
# Let's Encrypt HTTP-01 (Caddy answers the challenge on :80 and serves the
# HTTP→HTTPS redirect) — NO Route53 DNS challenge, NO secrets on this
# public VPS. Ports 80 and 443 are opened in configuration.nix.
#
# Internal (*.internal.crussell.io) traffic bypasses the gateway entirely:
# public DNS resolves *.internal.crussell.io to bees (10.10.0.6), where
# bees's own Caddy terminates TLS via the Route53 DNS challenge wildcard.
#
# This replaced the old nginx TCP-passthrough → bees design, which made
# bees a single point of failure for all public routes (the 2026-06-13
# outage was caused by bees's Caddy being down after a power-outage reboot).
# Now each backend is reached independently over Nebula from the gateway.

{
  config,
  lib,
  pkgs,
  ...
}:

{
  services.caddy = {
    enable = true;
    # ACME account email. Caddy auto-provisions a cert per hostname via
    # HTTP-01; no environmentFile / Route53 credentials required here.
    email = "chaddouglasrussell@gmail.com";

    virtualHosts."homeassistant.crussell.io".extraConfig = ''
      # Home Assistant has `use_x_forwarded_for: true` with a `trusted_proxies`
      # list. Only bees (10.10.0.6) is trusted there, so an X-Forwarded-For from
      # gateway (10.10.0.2) makes HA return 400. Strip the XFF header so HA
      # treats gateway as a direct (accepted) client.
      # Preferred long-term fix: add 10.10.0.2 to HA trusted_proxies in
      # configuration.yaml, then remove this header_up override to restore
      # real client IPs in HA.
      reverse_proxy 10.10.0.51:8123 {
        header_up -X-Forwarded-For
      }
    '';

    virtualHosts."jellyfin.crussell.io".extraConfig = ''
      reverse_proxy 10.10.0.6:8096
    '';

    virtualHosts."photos.crussell.io".extraConfig = ''
      reverse_proxy 10.10.0.6:2283
    '';

    virtualHosts."datenight.crussell.io".extraConfig = ''
      reverse_proxy 10.10.0.6:7890
    '';

    # chex-mix-timer.crussell.io — holiday Chex Mix party timer (PWA;
    # nginx frontend quadlet on bees, all-interfaces PublishPort 8732 —
    # see hosts/bees/chex-mix-timer.nix). Public, no auth: the backend's
    # only job is scheduling each visitor's own Web Push alert.
    virtualHosts."chex-mix-timer.crussell.io".extraConfig = ''
      reverse_proxy 10.10.0.6:8732
    '';

    # kaneo.crussell.io — Kaneo PM quadlet on bees (all-interfaces
    # PublishPort 5173). No basic_auth: Kaneo's own login is the gate.
    # Registration is open for first boot only — the owner creates the
    # admin account, then closes registration in the admin UI (or via a
    # follow-up DISABLE_REGISTRATION=true env in kaneo.container).
    # WebSockets (live board updates) pass through plain reverse_proxy.
    virtualHosts."kaneo.crussell.io".extraConfig = ''
      reverse_proxy 10.10.0.6:5173
    '';

    # glen.crussell.io — Google OAuth consent branding for the "Glen" app
    # (personal-use, unverified). Google (Aug 2026) requires a homepage +
    # privacy policy URL on an authorized domain to publish an OAuth app.
    # This is a static site, nothing dynamic, no data collected.
    virtualHosts."glen.crussell.io".extraConfig = ''
      root * /srv/glen-site
      file_server
    '';

    # noms.crussell.io — Noms food planner (Next app on bees, behind app
    # login; /design/ keeps the static design-review picker).
    virtualHosts."noms.crussell.io".extraConfig = ''
      handle /design/* {
        uri strip_prefix /design
        root * /srv/noms
        file_server
      }
      handle {
        reverse_proxy 10.10.0.6:3097
      }
    '';

    # purlinens-preview.crussell.io — Pürlin customer-site rebuild preview
    # (Next.js + Payload app on bee, crussell user unit purlinens.service,
    # port 3002; see ~/purlinens on bee). Preview only — not customer-facing.
    virtualHosts."purlinens-preview.crussell.io".extraConfig = ''
      reverse_proxy 10.10.0.12:3002
    '';

    # git.crussell.io — Forgejo on the gateway itself (loopback HTTP;
    # git-over-SSH uses Forgejo's built-in ssh server on :2222 directly).
    virtualHosts."git.crussell.io".extraConfig = ''
      reverse_proxy 127.0.0.1:3000
    '';
  };
}
