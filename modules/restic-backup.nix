# ── Shared Restic Backup Configuration ──────────────────────────────
#
# Provides a `config.services.homelab-backup` option that each host
# uses to declare what to back up.  Creates up to two restic repos per host:
#
#   1. NAS  →  /mnt/backups/<hostname>        (local copy; optional via enableNas)
#   2. S3   →  s3:crussell-restic-backups/<hostname>   (us-east-2)
#
# Both run daily via systemd timers, with weekly 5% integrity checks and
# a built-in daily S3 snapshot freshness check (homelab.freshnessChecks).
# On failure, a notification is pushed to Discord #infra.
#
# Usage (per-host):
#
#   services.homelab-backup = {
#     enable = true;
#     paths = [ "/var/lib/important" ];
#     exclude = [ "*.tmp" ];
#   };

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.homelab-backup;
  hostname = config.networking.hostName;

  # ── Discord notification helper ─────────────────────────────────
  notifyScript = pkgs.writeShellScript "restic-discord-notify" ''
    STATUS=$1
    TARGET=$2
    shift 2
    MSG="$*"

    SEVERITY="info"
    if [ "$STATUS" = "FAILED" ]; then
      SEVERITY="error"
    fi

    ${config.homelab.notifyBin} --severity "$SEVERITY" \
      "Backup $STATUS on ${hostname}" \
      "$TARGET on ${hostname}: $MSG" >/dev/null 2>&1 || true
  '';

  # ── Shared restic options ───────────────────────────────────────
  resticPkg = pkgs.restic;

  # When btrfsSnapshot.enable is true, wrap `restic backup` so every
  # btrfs-backed path in cfg.paths is served from a fresh, atomic read-only
  # btrfs snapshot bind-mounted over its real path inside a private mount
  # namespace (`unshare --mount`). Non-backup subcommands (unlock, forget,
  # check, snapshots) exec the real restic directly.
  #
  # Why a wrapper instead of backupPrepareCommand: NixOS's restic module sets
  # PrivateTmp=true, which gives ExecStartPre and ExecStart separate mount
  # namespaces — mounts made in ExecStartPre vanish before ExecStart runs.
  # Binding inside one `unshare --mount` process keeps the host mount table
  # untouched, keeps /var/cache/restic-* writable, skips non-btrfs paths
  # (e.g. NFS /mnt/photos), and preserves exact paths so existing restic
  # parent snapshots and exclude patterns keep working unchanged.
  mkResticPackage =
    jobName:
    if !cfg.btrfsSnapshot.enable then
      resticPkg
    else
      pkgs.writeShellScriptBin "restic" ''
        set -euo pipefail

        if [ "''${1:-}" != "backup" ]; then
          exec ${resticPkg}/bin/restic "$@"
        fi

        export PATH="${
          lib.makeBinPath [
            pkgs.btrfs-progs
            pkgs.coreutils
            pkgs.util-linux
            pkgs.gnugrep
            pkgs.gnused
            pkgs.gawk
          ]
        }:$PATH"

        BACKUP_PATHS=(
          ${lib.concatMapStringsSep "\n          " lib.escapeShellArg cfg.paths}
        )

        JOB_TAG="${jobName}-$$"
        declare -A DEV_TOPMOUNTS=()
        declare -A SNAP_PATHS=()
        declare -a CREATED_SNAPS=()
        declare -a CREATED_SNAP_DIRS=()
        declare -a BIND_SPECS=()

        cleanup() {
          local snap dir top
          for snap in "''${CREATED_SNAPS[@]}"; do
            btrfs subvolume delete "$snap" >/dev/null 2>&1 || true
          done
          for dir in "''${CREATED_SNAP_DIRS[@]}"; do
            rmdir "$dir" >/dev/null 2>&1 || true
          done
          for top in "''${DEV_TOPMOUNTS[@]}"; do
            umount "$top" >/dev/null 2>&1 || true
            rmdir "$top" >/dev/null 2>&1 || true
          done
        }
        trap cleanup EXIT

        ensure_dev_top() {
          local dev="$1"
          if [ -z "''${DEV_TOPMOUNTS[$dev]+x}" ]; then
            local top
            top="$(mktemp -d "/run/restic-btrfs-top-${jobName}.XXXXXX")"
            mount -o subvolid=5 "$dev" "$top"
            DEV_TOPMOUNTS["$dev"]="$top"

            # Reap any stale ephemeral snapshots from a crashed/power-cut run
            # of this job whose PID is no longer alive.
            if [ -d "$top/.restic-snapshots" ]; then
              shopt -s nullglob
              for stale_dir in "$top/.restic-snapshots/${jobName}-"*; do
                [ -d "$stale_dir" ] || continue
                local stale_pid="''${stale_dir##*-}"
                if [[ "$stale_pid" =~ ^[0-9]+$ ]] && ! kill -0 "$stale_pid" 2>/dev/null; then
                  for stale_sub in "$stale_dir"/*; do
                    [ -d "$stale_sub" ] && btrfs subvolume delete "$stale_sub" >/dev/null 2>&1 || true
                  done
                  rmdir "$stale_dir" >/dev/null 2>&1 || true
                fi
              done
              shopt -u nullglob
            fi

            mkdir -p "$top/.restic-snapshots/$JOB_TAG"
            CREATED_SNAP_DIRS+=("$top/.restic-snapshots/$JOB_TAG")
          fi
        }

        ensure_snapshot() {
          local dev="$1" subvol="$2"
          local key="$dev|$subvol"
          if [ -z "''${SNAP_PATHS[$key]+x}" ]; then
            ensure_dev_top "$dev"
            local top="''${DEV_TOPMOUNTS[$dev]}"
            local safe_subvol="''${subvol//\//__}"
            local snap="$top/.restic-snapshots/$JOB_TAG/$safe_subvol"
            btrfs subvolume snapshot -r "$top/$subvol" "$snap" >/dev/null
            SNAP_PATHS["$key"]="$snap"
            CREATED_SNAPS+=("$snap")
          fi
        }

        # Discover btrfs subvolume for each existing backup path (shortest
        # paths first so any nested path binds cleanly after its parent).
        mapfile -t SORTED_PATHS < <(
          for p in "''${BACKUP_PATHS[@]}"; do
            printf '%d\t%s\n' "''${#p}" "$p"
          done | sort -n | cut -f2-
        )

        for p in "''${SORTED_PATHS[@]}"; do
          [ -e "$p" ] || continue
          fstype="$(findmnt -n -o FSTYPE -T "$p" 2>/dev/null || true)"
          [ "$fstype" = "btrfs" ] || continue

          target="$(findmnt -n -o TARGET -T "$p")"
          raw_source="$(findmnt -n -o SOURCE -T "$p")"
          opts="$(findmnt -n -o OPTIONS -T "$p")"

          dev="''${raw_source%%\[*}"
          subvol="$(printf '%s\n' "$opts" | tr ',' '\n' | sed -n 's/^subvol=//p' | head -n1)"
          subvol="''${subvol#/}"
          if [ -z "$dev" ] || [ -z "$subvol" ]; then
            echo "restic-btrfs: WARN: could not resolve device/subvol for $p (backing up live)" >&2
            continue
          fi

          ensure_snapshot "$dev" "$subvol"
          snap_root="''${SNAP_PATHS["$dev|$subvol"]}"

          if [ "$p" = "$target" ]; then
            snap_src="$snap_root"
          elif [ "$target" = "/" ]; then
            snap_src="$snap_root$p"
          else
            rel="''${p#"$target"}"
            snap_src="$snap_root$rel"
          fi

          if [ -e "$snap_src" ]; then
            BIND_SPECS+=("$snap_src"$'\t'"$p")
          fi
        done

        echo "restic-btrfs: snapshotted ''${#CREATED_SNAPS[@]} subvolume(s), binding ''${#BIND_SPECS[@]} path(s) in private mount namespace"

        # Bind-mount snapshots onto the real paths inside an isolated mount
        # namespace so restic sees exact original paths (preserving parent
        # snapshots and excludes) while the host mount table stays untouched.
        spec_file="$(mktemp)"
        trap 'rm -f "$spec_file"; cleanup' EXIT
        if [ "''${#BIND_SPECS[@]}" -gt 0 ]; then
          printf '%s\n' "''${BIND_SPECS[@]}" > "$spec_file"
        fi

        unshare --mount -- ${pkgs.bash}/bin/bash -euo pipefail -c '
          spec_file="$1"
          shift
          ${pkgs.util-linux}/bin/mount --make-rprivate /
          while IFS=$'"'"'\t'"'"' read -r src dst; do
            [ -n "$src" ] || continue
            ${pkgs.util-linux}/bin/mount --bind "$src" "$dst"
          done < "$spec_file"
          exec ${resticPkg}/bin/restic "$@"
        ' _ "$spec_file" "$@"
      '';

  makeBackupJob =
    {
      name,
      repo,
      passwordFile,
      environmentFile,
      retention,
    }:
    let
      jobName = "homelab-${name}";
    in
    {
      "${jobName}" = {
        package = mkResticPackage jobName;
        repository = repo;
        inherit passwordFile;
        environmentFile = lib.mkIf (environmentFile != null) environmentFile;

        paths = cfg.paths;
        exclude = cfg.exclude;

        initialize = true;

        pruneOpts = retention;

        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };

        extraBackupArgs = [
          "--cleanup-cache"
          "--one-file-system"
        ]
        # Ephemeral btrfs snapshots get a fresh anonymous device ID on each
        # run; --ignore-inode lets restic match parent snapshots by mtime+size
        # instead of re-reading every unchanged file from disk.
        ++ lib.optional cfg.btrfsSnapshot.enable "--ignore-inode"
        ++ lib.optional (cfg.excludeFile != null) "--exclude-file=${toString cfg.excludeFile}";

        backupPrepareCommand = ''
          echo "Starting ${name} backup for ${hostname} at $(date)"
        '';

        backupCleanupCommand = ''
          echo "Finished ${name} backup for ${hostname} at $(date)"
        '';
      };
    };

  # ── Weekly integrity check job ─────────────────────────────────
  # restic strongly recommends periodic `check` to detect repo/index
  # corruption before you need to restore.  --read-data-subset=5% reads
  # a random 5% of packs each run (≈20 weeks to cycle the whole repo on
  # a weekly timer), keeping S3 GET costs negligible.
  makeCheckJob =
    {
      name,
      repo,
      passwordFile,
      environmentFile ? null,
      requires ? [ ],
    }:
    let
      jobName = "homelab-${name}";
    in
    {
      "restic-checks-${jobName}" = {
        description = "Restic weekly integrity check (${name})";
        path = [ resticPkg ];
        serviceConfig = {
          Type = "oneshot";
        }
        // (lib.optionalAttrs (environmentFile != null) {
          EnvironmentFile = environmentFile;
        });
        environment = {
          RESTIC_REPOSITORY = repo;
          RESTIC_PASSWORD_FILE = passwordFile;
        };
        inherit requires;
        after = requires;
        onFailure = [ "restic-alert-failure@${name}-check.service" ];
        script = ''
          echo "Starting restic check (${name}) on ${hostname} at $(date)"
          ${resticPkg}/bin/restic check --read-data-subset=5%
        '';
      };
    };

in
{
  imports = [ ./freshness-checks.nix ];

  options.services.homelab-backup = {
    enable = lib.mkEnableOption "homelab restic backup (NAS + S3)";

    enableNas = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Also back up to the local NAS repo (/mnt/backups/<hostname>). Disable on roaming hosts (e.g. think).";
    };

    paths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Paths to back up.";
    };

    exclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Patterns to exclude from backups.";
    };

    excludeFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Optional exclude file passed via restic --exclude-file=<path>.";
    };

    enableFreshnessCheck = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Register a daily homelab.freshnessChecks.<hostname>-restic check verifying a fresh S3 snapshot (<36h).";
    };

    s3Bucket = lib.mkOption {
      type = lib.types.str;
      default = "crussell-restic-backups";
      description = "S3 bucket name for offsite backups.";
    };

    s3Region = lib.mkOption {
      type = lib.types.str;
      default = "us-east-2";
      description = "AWS region for the S3 bucket.";
    };

    nasMountPoint = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/backups";
      description = "Local mount point for NAS backup target.";
    };

    btrfsSnapshot.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Snapshot btrfs subvolumes read-only before `restic backup` and
        bind-mount each btrfs-backed path over its real path inside an isolated
        `unshare --mount` namespace. Makes live SQLite/WAL backups
        crash-consistent while preserving exact snapshot paths and parent-cache
        deduplication.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.paths != [ ];
        message = "homelab-backup: at least one path must be specified";
      }
    ];

    # ── Restic backup jobs ────────────────────────────────────────
    services.restic.backups =
      let
        nasRetention = [ "--keep-daily 30" ];
        s3Retention = [
          "--keep-daily 30"
          "--keep-monthly 12"
        ];
      in
      (lib.optionalAttrs cfg.enableNas (makeBackupJob {
        name = "nas";
        repo = "${cfg.nasMountPoint}/${hostname}";
        passwordFile = config.age.secrets.restic-password.path;
        environmentFile = null;
        retention = nasRetention;
      }))
      // (makeBackupJob {
        name = "s3";
        repo = "s3:https://s3.${cfg.s3Region}.amazonaws.com/${cfg.s3Bucket}/${hostname}";
        passwordFile = config.age.secrets.restic-password.path;
        environmentFile = config.age.secrets.restic-s3-credentials.path;
        retention = s3Retention;
      });

    # ── Decrypt secrets via agenix ────────────────────────────────
    age.secrets = {
      restic-password = {
        file = ../secrets/restic-password-${hostname}.age;
        mode = "0400";
        owner = "root";
        group = "root";
      };
      restic-s3-credentials = {
        file = ../secrets/restic-s3-credentials.age;
        mode = "0400";
        owner = "root";
        group = "root";
      };
    };

    # ── Discord notifications on failure ──────────────────────────
    systemd.services =
      let
        nasRequires = [ "mnt-backups.automount" ];
        nasRepo = "${cfg.nasMountPoint}/${hostname}";
        s3Repo = "s3:https://s3.${cfg.s3Region}.amazonaws.com/${cfg.s3Bucket}/${hostname}";
        resticPwd = config.age.secrets.restic-password.path;
        s3Creds = config.age.secrets.restic-s3-credentials.path;
      in
      (lib.optionalAttrs cfg.enableNas {
        "restic-backups-homelab-nas" = {
          requires = nasRequires;
          after = nasRequires;
          onFailure = [ "restic-alert-failure@nas.service" ];
        };
      })
      // {
        "restic-backups-homelab-s3" = {
          onFailure = [ "restic-alert-failure@s3.service" ];
        };
        "restic-alert-failure@" = {
          description = "Send Discord alert on restic backup failure";
          serviceConfig.Type = "oneshot";
          script = ''
            TARGET=$1
            ${notifyScript} "FAILED" "$TARGET" "Check journalctl for details"
          '';
          scriptArgs = "%i";
        };
      }
      // (lib.optionalAttrs cfg.enableNas (makeCheckJob {
        name = "nas";
        repo = nasRepo;
        passwordFile = resticPwd;
        requires = nasRequires;
      }))
      // (makeCheckJob {
        name = "s3";
        repo = s3Repo;
        passwordFile = resticPwd;
        environmentFile = s3Creds;
      });

    # ── Weekly check timers ───────────────────────────────────────
    systemd.timers =
      (lib.optionalAttrs cfg.enableNas {
        "restic-checks-homelab-nas" = {
          description = "Weekly restic integrity check (NAS)";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "weekly";
            Persistent = true;
            RandomizedDelaySec = "2h";
          };
        };
      })
      // {
        "restic-checks-homelab-s3" = {
          description = "Weekly restic integrity check (S3)";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "weekly";
            Persistent = true;
            RandomizedDelaySec = "2h";
          };
        };
      };

    # ── Output-layer monitoring: a fresh S3 snapshot must appear daily ──
    # Catches "restic job silently stopped running" (job failure itself is
    # already covered by restic-alert-failure@ above).
    homelab.freshnessChecks = lib.mkIf cfg.enableFreshnessCheck {
      "${hostname}-restic" = {
        description = "${hostname} restic S3 backup";
        environmentFile = config.age.secrets.restic-s3-credentials.path;
        extraPath = [
          resticPkg
          pkgs.jq
        ];
        checkCommand = ''
          export RESTIC_REPOSITORY="s3:https://s3.${cfg.s3Region}.amazonaws.com/${cfg.s3Bucket}/${hostname}"
          export RESTIC_PASSWORD_FILE="${config.age.secrets.restic-password.path}"
          # `--no-cache` is required, not an optimization: this unit runs with
          # neither HOME nor XDG_CACHE_HOME set, and restic refuses to open a
          # repository when it cannot locate a cache directory ("unable to
          # locate cache directory: neither $XDG_CACHE_HOME nor $HOME are
          # defined"). That made `snapshots` fail every night on bees and bee
          # from 2026-12-11 — the day after the NixOS 26.11 upgrade, whose
          # nixpkgs carries restic 0.20.0 — and the `2>/dev/null` below turned
          # it into the misleading "no snapshots in S3 repo": the alert fired
          # nightly while S3 backups were in fact healthy, and the real reason
          # never reached the alert. Listing snapshots is cheap cache-less.
          t="$(restic snapshots --no-cache --json 2>/dev/null | jq -r 'sort_by(.time) | last | .time // empty')"
          if [ -z "$t" ]; then
            # Re-run with stderr visible so the alert says WHY (auth, network,
            # repo gone, genuinely empty repo) instead of guessing.
            why="$(restic snapshots --no-cache --json 2>&1 >/dev/null | head -c 300 | tr '\n' ' ')"
            if [ -n "$why" ]; then
              echo "restic could not list S3 snapshots: $why"
            else
              echo "no snapshots in S3 repo (repo reachable, snapshot list empty)"
            fi
            exit 1
          fi
          ageh=$(( ($(date +%s) - $(date -d "$t" +%s)) / 3600 ))
          echo "newest snapshot is ''${ageh}h old"
          [ "''${ageh}" -lt 36 ]
        '';
      };
    };
  };
}
