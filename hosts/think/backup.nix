# ── think: restic offsite backup (S3) ───────────────────────────────
#
# Native port of the rootful-quadlet flow (../thinkpad/backup/ +
# ../thinkpad/host-image/{quadlets,systemd}/restic-*): same repo, same
# retention, same schedule, same excludes file, same ntfy topic. Only
# the runtime changes — a systemd service instead of a podman container,
# so it no longer depends on a locally built image and a seeded
# /etc/restic-backup.
#
# S3-only by design: the laptop roams, NFS-to-NAS is fragile off the
# home network (../thinkpad/backup/README.md).
{ config, lib, pkgs, ... }:

let
  # Change together with ../thinkpad/backup/README.md and the two
  # .container files that still serve the Silverblue install.
  repo = "s3:https://s3.us-east-2.amazonaws.com/crussell-restic-backups/think";
  ntfyUrl = "https://ntfy.internal.crussell.io/homelab-backups";
  home = config.users.users.crussell.home;

  # ONE excludes file stays the source of truth. The quadlet binds home
  # at /data and anchors its location-specific patterns there; restic
  # matches an anchored pattern only as the literal path prefix of the
  # backup target, so the native job needs the real path instead.
  # (Verified 2026-12-09 against restic 0.18.1 with a throwaway repo:
  # /data/<x> excludes under a /data target, and silently matches
  # nothing under any other target.)
  excludes = pkgs.runCommand "restic-excludes-think" { } ''
    ${lib.getExe pkgs.gnused} 's|^/data/|${home}/|' ${
      ../thinkpad/backup/excludes
    } > $out
  '';
in {
  # The fleet age identity, already in the carried-over home (same key
  # the quadlet flow's seed.sh decrypts with). Every secrets/*.age file
  # is encrypted to this one recipient, so no re-encryption is needed.
  age.identityPaths = [ "${home}/.config/age/key.txt" ];

  age.secrets.restic-password = {
    file = ../../secrets/restic-password-think.age;
  };
  age.secrets.restic-s3-credentials = {
    file = ../../secrets/restic-s3-credentials.age;
  };

  services.restic.backups.think = {
    repository = repo;
    passwordFile = config.age.secrets.restic-password.path;
    environmentFile = config.age.secrets.restic-s3-credentials.path;

    paths = [ home ];
    extraBackupArgs = [
      "--one-file-system"
      "--cleanup-cache"
      "--exclude-file=${toString excludes}"
    ];
    initialize = true;

    pruneOpts = [ "--keep-daily 30" "--keep-monthly 12" ];

    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  # ── Weekly integrity check ───────────────────────────────────────
  # 5% read per run: ≈20 weeks to cycle the repo, negligible S3 GETs.
  # Upstream's `runCheck` would chain it into the DAILY run instead, so
  # this is its own unit — same shape as modules/restic-backup.nix
  # (which can't be reused as-is: it hardwires a NAS repo too).
  systemd.services."restic-backups-think-check" = {
    description = "Restic weekly integrity check (think, S3)";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = config.age.secrets.restic-s3-credentials.path;
    };
    environment = {
      RESTIC_REPOSITORY = repo;
      RESTIC_PASSWORD_FILE = config.age.secrets.restic-password.path;
    };
    script = ''
      ${lib.getExe pkgs.restic} check --no-cache --read-data-subset=5%
    '';
  };

  systemd.timers."restic-backups-think-check" = {
    description = "Weekly restic integrity check (think, S3)";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "2h";
    };
  };

  # ── ntfy on failure ──────────────────────────────────────────────
  # Same template name and payload as the image's unit, so alerts look
  # identical whichever OS took them. A notification failure never
  # cascades.
  systemd.services = {
    "restic-backups-think".onFailure = [ "restic-ntfy-failure@%n.service" ];
    "restic-backups-think-check".onFailure =
      [ "restic-ntfy-failure@%n.service" ];

    "restic-ntfy-failure@" = {
      description = "Send ntfy notification on restic failure (%i)";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = let
          curl = lib.getExe pkgs.curl;
          sh = lib.getExe pkgs.bash;
        in ''${sh} -c '${curl} -fsS -H "Title: Restic FAILED on think"''
        + " -H \"Tags: rotating_light\" -H \"Priority: high\""
        + " -d \"%i failed on think - check: journalctl -u %i\""
        + " ${ntfyUrl} || true'";
      };
    };
  };
}
