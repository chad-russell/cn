# `nix run .#think-stage -- <user@laptop>`: put the no-USB switch on the
# laptop, from a machine with a warm store (bee or bees). The laptop ends
# up with ~/.cache/think-switch holding ./kexec-bundle.nix and the NixOS
# system to install as a binary cache, on its own disk — which is why the
# installer needs no network, and why this is the slow step: 4-5G.
#
# Safe to run again: what already arrived is not sent twice.
{ lib, pkgs, bundle, thinkSystem }:

pkgs.writeShellScriptBin "think-stage" ''
  set -euo pipefail
  usage() {
    echo "usage: think-stage <user@host>    e.g. crussell@10.10.0.10" >&2
    exit 2
  }
  [ $# -eq 1 ] || usage
  target=$1
  sshOpts="-o IdentitiesOnly=yes -o ServerAliveInterval=10 -o ServerAliveCountMax=3"
  ssh=(ssh $sshOpts "$target")

  # ── is the laptop ready for a kexec? What can be checked without root ──
  "''${ssh[@]}" sh -s <<'EOF'
    fail() { echo "think-stage: $*" >&2; exit 1; }
    [ "$(cat /proc/sys/kernel/kexec_load_disabled 2> /dev/null || echo 1)" = 0 ] \
      || fail "kexec is disabled in the running kernel; reboot the laptop and try again"
    # The file lists every level with the current one in brackets:
    # "[none] integrity confidentiality".
    lockdown=$(sed -n 's/.*\[\([^]]*\)\].*/\1/p' /sys/kernel/security/lockdown 2> /dev/null)
    [ "$lockdown" = none ] || fail "kernel lockdown is '${
      "lockdown:-unknown"
    }': it would refuse the switch installer"
    [ -e /dev/disk/by-uuid/6B85-692E ] || fail "no disk with the expected ESP"
    [ -s "$HOME/.config/age/key.txt" ] \
      || fail "~/.config/age/key.txt is missing: agenix could not decrypt secrets at first boot"
    avail=$(df -BG --output=avail "$HOME" | tail -1 | tr -dc 0-9)
    # install.sh wants 30G free, and it checks after this has put its cache there.
    [ "$avail" -ge 35 ] || fail "only ''${avail}G free where home is; the switch needs 35G"
    echo "laptop: kernel $(uname -r), lockdown $lockdown, ''${avail}G free"
  EOF

  # ── here: the installer, and the system as a binary cache ──
  work=''${XDG_CACHE_HOME:-$HOME/.cache}/think-switch
  mkdir -p "$work/cache"
  ${lib.getExe pkgs.nix} copy \
    --to "file://$work/cache?compression=zstd&compression-level=3" ${thinkSystem}
  # A copy of the store's files is read-only: make it writable before
  # replacing it, and before adding to it below.
  chmod -R u+w "$work/bundle" 2> /dev/null || true
  rm -rf "$work/bundle"
  cp -a ${bundle}/. "$work/bundle/"
  chmod -R u+w "$work/bundle"
  # Nothing is appended to the installer's kernel command line.
  : > "$work/bundle/cmdline-extra"

  # ── there ──
  echo "==> pushing ~/.cache/think-switch to $target"
  ${lib.getExe pkgs.rsync} -a --partial --info=progress2 -e "ssh $sshOpts" \
    "$work/" "$target:.cache/think-switch/"

  # Every store path arrived? Then the bundle, which is a handful of files.
  want=$(find "$work/cache" -name '*.narinfo' | wc -l)
  got=$("''${ssh[@]}" "find ~/.cache/think-switch/cache -name '*.narinfo' | wc -l")
  [ "$got" = "$want" ] || {
    echo "think-stage: the laptop has $got of $want store paths. Run this again; it resumes." >&2
    exit 1
  }
  "''${ssh[@]}" 'for f in kexec-boot vmlinuz initrd.gz kexec cmdline-base; do
    [ -s ~/.cache/think-switch/bundle/$f ] || { echo "think-stage: bundle/$f did not arrive" >&2; exit 1; }
  done'
  echo
  echo "Staged on $target: $want store paths and the switch installer."
  echo "There, at the machine and on mains power:"
  echo "  sudo ~/.cache/think-switch/bundle/kexec-boot"
''
