#!/usr/bin/env bash
# scripts/podman-orphan-containers.sh — quadlet containers whose unit is gone.
#
# Removing a quadlet deletes its systemd unit but not its container: the
# container stays in podman's storage (stopped, restart=no) and podman's
# healthcheck timer for it keeps firing and failing. chex-mix-timer sat on
# bees like that for five days after its decommission (2026-12-16) because
# nothing looked for it.
#
# Usage (registered as a freshness check by modules/podman-auto-update.nix,
# which puts podman, systemctl, runuser and coreutils on PATH):
#   podman-orphan-containers.sh system          # rootful quadlets (run as root)
#   podman-orphan-containers.sh user <name>    # rootless quadlets of <name>;
#                                               # re-execs as that user when root
#
# Exit 0 = every systemd-managed container still has its unit; 1 = orphans,
# listed on stdout. Containers without a PODMAN_SYSTEMD_UNIT label (CI builds,
# ad-hoc runs) are not ours to judge and are skipped.
set -uo pipefail

scope="${1:-system}"

if [[ "$scope" == "system" && "$(id -u)" -ne 0 ]]; then
    echo "system scope must run as root: rootful containers live in root's storage" >&2
    exit 2
fi

# Rootless containers belong to the user; root cannot see them, so become
# the user. HOME and XDG_RUNTIME_DIR are what rootless podman and
# `systemctl --user` need; runuser passes neither through by itself.
if [[ "$scope" == "user" && "$(id -u)" -eq 0 ]]; then
    user="${2:?usage: $0 user <name>}"
    uid="$(id -u "$user")" || exit 2
    home="$(getent passwd "$user" | cut -d: -f6)"
    exec runuser -u "$user" -- env HOME="$home" XDG_RUNTIME_DIR="/run/user/$uid" "$BASH" "$(readlink -f "$0")" user-as-self
fi

systemctl_cmd=(systemctl)
case "$scope" in
    system | user | user-as-self) ;;
    *)
        echo "unknown scope '$scope' (expected system or user <name>)" >&2
        exit 2
        ;;
esac
[[ "$scope" == "user-as-self" ]] && systemctl_cmd=(systemctl --user)

unit_exists() {
    "${systemctl_cmd[@]}" cat "$1" >/dev/null 2>&1
}

orphans=()
checked=0
while read -r id; do
    [[ -n "$id" ]] || continue
    unit="$(podman inspect --format '{{index .Config.Labels "PODMAN_SYSTEMD_UNIT"}}' "$id" 2>/dev/null || true)"
    [[ -n "$unit" ]] || continue
    checked=$((checked + 1))
    unit_exists "$unit" && continue
    name="$(podman inspect --format '{{.Name}}' "$id" 2>/dev/null)"
    orphans+=("${name#/} ($unit)")
done < <(podman ps -a --no-trunc --format '{{.ID}}')

if ((${#orphans[@]} == 0)); then
    echo "all $checked systemd-managed containers still have their unit"
    exit 0
fi

echo "decommissioned units with containers left behind:"
printf '  %s\n' "${orphans[@]}"
echo "remove with: podman rm <name>"
exit 1
