# ── think: restic offsite backup (S3) ───────────────────────────────
#
# Native systemd restic backup to S3 via modules/restic-backup.nix
# (excludes + manual ops notes in ./backup/). S3-only by design: the
# laptop roams, NFS-to-NAS is fragile off the home network
# (./backup/README.md).
{ config, ... }:

{
  imports = [ ../../modules/restic-backup.nix ];

  services.homelab-backup = {
    enable = true;
    enableNas = false;
    btrfsSnapshot.enable = true;
    paths = [ config.users.users.crussell.home ];
    # Interpolate so Nix copies only ./backup/excludes to the store and
    # preserves string context through restic-backup.nix's `toString`.
    excludeFile = "${./backup/excludes}";
  };
}
