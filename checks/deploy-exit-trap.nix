# The deploy app's EXIT trap in all four states (nothing to clean,
# log dir only, out-link only, both): it must exit 0 and remove
# exactly what the run created. See deployCleanup.
{ pkgs, deployCleanup }:
pkgs.runCommand "deploy-exit-trap" { } ''
  scratch="$(mktemp -d)"
  for state in nothing log out both; do
    LOG_DIR=""; OUT_LINK=""
    case "$state" in
      log | both) LOG_DIR="$scratch/log"; mkdir -p "$LOG_DIR" ;;
      out | both) OUT_LINK="$scratch/out"; : >"$OUT_LINK" ;;
    esac
    LOG_DIR="$LOG_DIR" OUT_LINK="$OUT_LINK" ${pkgs.bash}/bin/bash -c '
      set -euo pipefail
      ${deployCleanup}
      trap cleanup EXIT
      echo deployed
    ' || {
      echo "deploy EXIT trap exited non-zero in state: $state" >&2
      exit 1
    }
    if [ -e "$scratch/log" ] || [ -e "$scratch/out" ]; then
      echo "deploy EXIT trap left files behind in state: $state" >&2
      exit 1
    fi
  done
  rmdir "$scratch"
  touch "$out"
''
