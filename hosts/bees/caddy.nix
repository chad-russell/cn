# ── Caddy Reverse Proxy (Native NixOS on bees) ────────────────────
#
# Native NixOS `services.caddy` built with `pkgs.caddy.withPlugins`
# (`github.com/caddy-dns/route53`) for Route53 DNS-01 wildcard TLS.
#
# Caddy terminates TLS for internal (*.internal.crussell.io and
# *.preview.internal.crussell.io) domains only (public *.crussell.io
# ingress lives on gateway). Routes point to localhost services or to
# other hosts over Nebula.
#
# Hash maintenance: `pkgs.caddy.withPlugins` vendors Go modules against
# nixpkgs's Caddy version. When weekly `update-flake.yml` bumps Caddy to a
# new release, replace `hash` below with `lib.fakeHash`, build once on bees
# to get the new hash, and update it here.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  fleet = import ../../lib/fleet.nix;

  caddyPkg = pkgs.caddy.withPlugins {
    plugins = [ "github.com/caddy-dns/route53@v1.6.3" ];
    hash = "sha256-3Y62ef07f3MjLjtdYSZqWCMNyPmOYeEW9tb9+PfrjVQ=";
  };

  routesDir = fleet.renderDir pkgs "caddy-routes" ./caddy/routes;

  # Render fleet placeholders (@<host>.nebula@) and point the Caddyfile's
  # import directives straight at the rendered store path so any edit to
  # Caddyfile or routes/*.caddy changes `services.caddy.configFile` and
  # triggers a zero-downtime `caddy reload` on switch.
  renderedCaddyfile = pkgs.writeText "Caddyfile" (
    builtins.replaceStrings [ "/etc/caddy/imports/routes" ] [ "${routesDir}" ] (
      fleet.render ./caddy/Caddyfile
    )
  );
in
{
  age.secrets.aws-env.file = ../../secrets/aws-env.age;

  services.caddy = {
    enable = true;
    package = caddyPkg;
    configFile = renderedCaddyfile;
    environmentFile = config.age.secrets.aws-env.path;
  };

  # Expose rendered routes at /etc/caddy/routes for inspection alongside
  # NixOS's /etc/caddy/caddy_config.
  environment.etc."caddy/routes".source = routesDir;

  # Alert Discord #infra if Caddy exhausts its restart limit.
  systemd.services.caddy = {
    startLimitIntervalSec = lib.mkForce 60;
    startLimitBurst = lib.mkForce 5;
    onFailure = [ "alert-failure@caddy.service" ];
  };

  # One-time cutover from the legacy Podman `systemd-caddy` quadlet:
  # 1. Remove any lingering `systemd-caddy` container before switch-to-configuration
  #    starts native `caddy.service`, ensuring :80/:443 are free.
  # 2. Seed `/var/lib/caddy/.local/share/caddy` from the legacy `caddy_data`
  #    Podman volume if native ACME certs do not exist yet (zero re-issuance wait).
  system.activationScripts.caddy-migrate-from-podman = lib.stringAfter [ "users" ] ''
    if ${pkgs.podman}/bin/podman container exists systemd-caddy 2>/dev/null; then
      echo "caddy-migrate: removing legacy systemd-caddy container"
      ${pkgs.podman}/bin/podman rm -f systemd-caddy || true
    fi
    LEGACY_DATA="/var/lib/containers/storage/volumes/caddy_data/_data/caddy"
    NATIVE_DATA="/var/lib/caddy/.local/share/caddy"
    if [ -d "$LEGACY_DATA/certificates" ] && [ ! -d "$NATIVE_DATA/certificates" ]; then
      echo "caddy-migrate: seeding native ACME state from legacy caddy_data volume"
      mkdir -p /var/lib/caddy/.local/share
      cp -a "$LEGACY_DATA" "$NATIVE_DATA"
      chown -R caddy:caddy /var/lib/caddy
    fi
  '';

  # bubblebox binary cache dir (served by the caddy route in
  # routes/internal/bubblebox.caddy; written by bubblebox-pkgs CI
  # (publish.yml, a local copy on the bees runner)).
  systemd.tmpfiles.settings."bubblebox-cache" = {
    "/var/lib/bubblebox-cache".d = {
      mode = "0755";
      user = "crussell";
      group = "users";
    };
  };
}
