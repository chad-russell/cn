#!/usr/bin/env bash
# Phase 2 assertions, run over ssh as crussell in the booted rehearsal
# system. Prints one line per check and exits non-zero if any failed —
# this is what makes `nix run .#think-rehearsal` red or green, so that a
# failed unit on first boot cannot pass as a print-out.
# check-booted.sh is the human-readable report; this is the gate.
set -u

status=0
total=0
check() { # check <description> <shell test>
  total=$((total + 1))
  # A subshell on purpose: an `exit` inside a test must not end the whole
  # script. That once stopped the run after 16 of 19 checks — with status 0.
  if (eval "$2") > /dev/null 2>&1; then
    echo "  ok    $1"
  else
    echo "  FAIL  $1" >&2
    status=1
  fi
}

check "no failed units" 'test -z "$(systemctl --failed --plain --no-legend)"'
check "system state is running" 'test "$(systemctl is-system-running)" = running'
check "display manager is up" 'test "$(systemctl is-active display-manager.service)" = active'
check "booted through systemd-boot" 'bootctl status 2>/dev/null | grep -q "systemd-boot"'
check "uid:gid is 1000:1000" 'test "$(id -u):$(id -g)" = 1000:1000'
check "legacy /var/home resolves to /home" 'test "$(readlink /var/home)" = /home'
check "home content carried over unchanged" 'test "$(cat "$HOME/Projects/demo/file.txt")" = "carried over, unchanged"'
# The kernel reports a btrfs subvolume with a leading slash: subvol=/nixos-root.
check "root is on the nixos-root subvolume" 'findmnt -n -o OPTIONS / | grep -qE "(^|,)subvol=/nixos-root(,|$)"'
check "home is the carried subvolume" 'findmnt -n -o OPTIONS /home | grep -qE "(^|,)subvol=/home(,|$)"'
check "Bluefin's /boot is not mounted" '! findmnt -n /boot > /dev/null'
check "agenix decrypted the restic password at boot" 'grep -q "^restic-password: rehearsal-" /run/rehearsal-restic-password'
check "agenix decrypted the S3 credentials at boot" 'grep -q "^restic-s3-credentials: rehearsal-" /run/rehearsal-restic-s3-credentials'
check "zram swap is in use" 'swapon --show=NAME --noheadings | grep -q zram0'
check "sudo needs a password" '! sudo -n true'
check "linger is on for crussell" 'test "$(loginctl show-user crussell -p Linger --value)" = yes'
check "gnome-shell, flatpak, bwrap, composefs, distrobox on PATH" \
  'command -v gnome-shell flatpak bwrap composefs-info distrobox > /dev/null'
# Where GDM looks for sessions: the session packages' share dirs, plus the
# system profile.
check "the GNOME session is registered with the display manager" \
  'f=1; for d in $(printf "%s\n" $(echo "$XDG_DATA_DIRS" | tr ":" " ") /run/current-system/sw/share | sort -u); do [ -e "$d/wayland-sessions/gnome.desktop" ] && f=0; done; [ "$f" = 0 ]'
check "GNOME is the only session" \
  'n=0; for d in $(printf "%s\n" $(echo "$XDG_DATA_DIRS" | tr ":" " ") /run/current-system/sw/share | sort -u); do [ -d "$d/wayland-sessions" ] && n=$((n + $(ls "$d/wayland-sessions" | grep -c "\.desktop$"))); done; [ "$n" = 1 ]'
check "firewall is active" 'test "$(systemctl is-active firewall.service)" = active'
# PAM was asked on this boot, with the password Bluefin had and with a
# wrong one (rehearsal-password.service).
check "crussell's Bluefin password still logs in, and a wrong one does not" \
  'grep -q "^accepted" /run/rehearsal-password && grep -q "^wrong password refused" /run/rehearsal-password'

# The runner compares this with the number of `check` calls in this file: a
# run that stops early must never look like a pass.
echo "ran $total checks"
exit $status
