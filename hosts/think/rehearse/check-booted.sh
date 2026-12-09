#!/usr/bin/env bash
# Run inside the freshly booted rehearsal system, over ssh as crussell
# (so: nothing here may need root). Prints what the first boot produced.
set -u

say() { printf '  %-28s %s\n' "$1" "$2"; }

say "host / kernel" "$(hostname) / $(uname -r)"
say "uid:gid" "$(id -u):$(id -g) ($(id -un):$(id -gn))"
say "groups" "$(id -Gn)"
say "home" "$HOME  (/var/home -> $(readlink /var/home))"
say "carried file" "$(cat "$HOME/Projects/demo/file.txt")"
say "root fs" "$(findmnt -n -o FSTYPE,OPTIONS / | sed -E 's|.*,subvol=([^,]+).*|\1 subvolume|')"
say "home fs" "$(findmnt -n -o OPTIONS /home | sed -E 's|.*,subvol=([^,]+).*|\1 subvolume|')"
say "Bluefin's /boot" "$(findmnt -n /boot > /dev/null && echo MOUNTED || echo 'not mounted (as intended)')"
say "boot loader" "$(bootctl status 2> /dev/null | sed -n '/Current Boot Loader/{n;p}' | sed 's/^ *Product: *//')"
say "system state" "$(systemctl is-system-running)"
failed=$(systemctl --failed --plain --no-legend 2> /dev/null | awk '{print $1}' | tr '\n' ' ')
say "failed units" "${failed:-none}"
for u in $failed; do
  echo "  --- $u"
  systemctl status "$u" --no-pager -n 12 2> /dev/null | sed 's/^/    /' | cut -c1-170
done
say "display manager" "$(systemctl is-active display-manager.service) ($(systemctl show -p Id --value display-manager.service))"
say "desktop session(s) GDM offers" "$(for d in $(echo "$XDG_DATA_DIRS" | tr ':' ' ') /run/current-system/sw/share; do ls "$d/wayland-sessions" 2> /dev/null; done | sort -u | tr '\n' ' ')"
say "agenix at boot" "$(cat /run/rehearsal-restic-password /run/rehearsal-restic-s3-credentials 2> /dev/null | tr '\n' ';')"
say "Bluefin password here" "$(tr '\n' ';' < /run/rehearsal-password 2> /dev/null)"
say "swap" "$(zramctl --output NAME,DISKSIZE,ALGORITHM --noheadings 2> /dev/null | head -1 | tr -s ' ') in use: $(swapon --show=NAME,SIZE --noheadings 2> /dev/null | tr -s ' ' | tr '\n' ' ')"
say "linger" "$(loginctl show-user crussell -p Linger --value 2> /dev/null)"
say "sudo without password" "$(sudo -n true 2> /dev/null && echo 'WORKS — unexpected' || echo 'refused (expected)')"
say "niri" "$(niri --version 2> /dev/null | head -1)"
say "xwayland-satellite" "$(command -v xwayland-satellite > /dev/null && echo present || echo MISSING)"
say "flatpak" "$(flatpak --version 2> /dev/null)"
say "bubblewrap / composefs" "$(bwrap --version 2> /dev/null) / $(command -v composefs-info > /dev/null && echo present || echo MISSING)"
say "distrobox" "$(distrobox --version 2> /dev/null)"
say "firewall" "$(systemctl is-active firewall.service)"
say "nebula" "$(systemctl is-enabled nebula@homelab.service 2> /dev/null || true) (disabled in the rehearsal)"
