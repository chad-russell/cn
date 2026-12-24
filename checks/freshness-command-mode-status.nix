# Regression test for modules/freshness-checks.nix command mode:
# a stale inline checkCommand must make the generated script exit
# 1 and report STALE; a fresh one exits 0. A trailing `2>&1` on its
# own line used to swallow the status, so every inline check said OK.
{
  pkgs,
  lib,
  agenix,
}:
let
  testSystem = lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      agenix.nixosModules.default
      ../modules/freshness-checks.nix
      {
        # Inline bodies ending in a newline, like real checks.
        homelab.freshnessChecks.t-stale = {
          description = "regression: always stale";
          checkCommand = ''
            echo "stale on purpose"
            false
          '';
        };
        homelab.freshnessChecks.t-fresh = {
          description = "regression: always fresh";
          checkCommand = ''
            echo "fresh on purpose"
            true
          '';
        };
      }
    ];
  };
  checkScript =
    name:
    let
      e = testSystem.config.systemd.services."freshness-${name}".serviceConfig.ExecStart;
    in
    if builtins.isList e then lib.head e else e;
in
pkgs.runCommand "freshness-command-mode-status" { } ''
  rc=0
  msg="$(${checkScript "t-stale"} 2>&1)" || rc=$?
  echo "stale -> rc=$rc: $msg"
  [ "$rc" -eq 1 ] || { echo "FAIL: stale check exited $rc, expected 1" >&2; exit 1; }
  case "$msg" in
    *STALE*) ;;
    *) echo "FAIL: stale check did not report STALE" >&2; exit 1 ;;
  esac
  rc=0
  msg="$(${checkScript "t-fresh"} 2>&1)" || rc=$?
  echo "fresh -> rc=$rc: $msg"
  [ "$rc" -eq 0 ] || { echo "FAIL: fresh check exited $rc, expected 0" >&2; exit 1; }
  case "$msg" in
    *": OK — "*) ;;
    *) echo "FAIL: fresh check did not report OK" >&2; exit 1 ;;
  esac
  touch "$out"
''
