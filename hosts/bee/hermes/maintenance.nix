# Keep the scheduled prune and the gateway's startup sweep on the same limits.
{ config, ... }:
let
  checkpoints = config.services.hermes-agent.settings.checkpoints;
in
{
  # ── Log rotation for Hermes' file logs (added 2026-09-01) ──────────
  # The Python processes hold their fds open, so copytruncate (copy then
  # zero the live file) instead of move-and-recreate. mcp-stderr.log has
  # NO built-in rotation; agent.log/gateway.log self-rotate at ~5 MB but
  # keep .1/.2/.3 tails. This caps the whole logs/ dir at ~1 week.
  services.logrotate.settings.hermes-logs = {
    files = [ "/var/lib/hermes/.hermes/logs/*.log" ];
    frequency = "weekly";
    rotate = 2;
    copytruncate = true;
    compress = true;
    notifempty = true;
    missingok = true;
    su = "crussell hermes";
  };

  # ── hermes-checkpoints-prune: daily checkpoint retention sweep ──────
  # The gateway's auto_prune sweep (checkpoints.auto_prune) runs at STARTUP
  # only (maybe_auto_prune_checkpoints is a startup hook, rate-limited 24h
  # via checkpoints/.last_prune). The gateway stays up for weeks between
  # deploys, so on a long-lived process nothing re-enforces retention — and
  # the in-checkpoint size cap cannot reclaim single-commit refs
  # (_drop_oldest_commit never drops below one commit per project), so the
  # only real reclaim path is this stale/orphan sweep. HML-4's "else a prune
  # cron" fallback: run the same prune the startup hook would run, daily.
  systemd.services.hermes-checkpoints-prune = {
    description = "Hermes checkpoint store retention prune (HML-4)";
    onFailure = [ "alert-failure@hermes-checkpoints-prune.service" ];
    environment = {
      HERMES_HOME = "/var/lib/hermes/.hermes";
      HOME = "/home/crussell";
    };
    serviceConfig = {
      Type = "oneshot";
      User = "crussell";
      Group = "hermes";
      # git gc over the shared pack — keep it off the foreground I/O path.
      Nice = 10;
      IOSchedulingClass = "idle";
      ExecStart =
        "/run/current-system/sw/bin/hermes checkpoints prune -f"
        + " --retention-days ${toString checkpoints.retention_days} --max-size-mb ${toString checkpoints.max_total_size_mb}";
      # The prune runs git ref expire + gc --prune=now against the live
      # gateway's store. Git's own ref/pack locking serializes the two
      # writers (the startup sweep runs this same code with agents live),
      # but bound it so a stuck gc can't hold a deploy restart.
      TimeoutStartSec = "10m";
    };
  };

  systemd.timers.hermes-checkpoints-prune = {
    description = "Daily Hermes checkpoint retention prune (HML-4)";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # 04:41 — after the 04:17 bubblebox window, before the 09:00 state
      # snapshot; deliberately staggered from both.
      OnCalendar = "*-*-* 04:41:00";
      RandomizedDelaySec = "10m";
      Persistent = true;
    };
  };
}
