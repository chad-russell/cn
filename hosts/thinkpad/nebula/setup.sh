#!/usr/bin/env bash
# One-shot first-time setup for the Nebula container:
#   1. build the image            (image/build.sh)
#   2. seed the config volume     (seed.sh)
#
# Bluefin only. The Quadlet SHIPPED in the Bluefin host image
# (nebula.container, enabled at boot). On NixOS, Nebula is native:
# `nebula@homelab` (hosts/think/configuration.nix).
# Re-run this after editing config.yaml (seed) or the container image (build);
# then `sudo systemctl restart nebula`.
#
# Idempotent — safe to re-run.
set -euo pipefail
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> [1/2] Building image..."
"$SELF_DIR/image/build.sh"

echo
echo "==> [2/2] Seeding config volume..."
"$SELF_DIR/seed.sh"

