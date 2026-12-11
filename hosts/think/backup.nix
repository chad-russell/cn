# ── think: restic offsite backup (S3) ───────────────────────────────
#
# Native systemd restic backup to S3 via modules/restic-backup.nix
# (excludes + manual ops notes in ./backup/). S3-only by design: the
# laptop roams, NFS-to-NAS is fragile off the home network
# (./backup/README.md).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  home = config.users.users.crussell.home;

  # ONE excludes file stays the source of truth. Its location-specific
  # patterns are anchored at /data/<x>, the path home had when a
  # container ran the backup; restic matches an anchored pattern only
  # as the literal path prefix of the backup target, so the native job
  # needs the real path instead.
  # (Verified 2026-12-09 against restic 0.18.1 with a throwaway repo:
  # /data/<x> excludes under a /data target, and silently matches
  # nothing under any other target.)
  excludes = pkgs.runCommand "restic-excludes-think" { } ''
    ${lib.getExe pkgs.gnused} 's|^/data/|${home}/|' ${./backup/excludes} > $out
  '';
in
{
  imports = [ ../../modules/restic-backup.nix ];

  services.homelab-backup = {
    enable = true;
    enableNas = false;
    paths = [ home ];
    excludeFile = excludes;
  };
}
