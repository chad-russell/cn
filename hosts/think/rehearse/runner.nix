# Phase 2 of the think rehearsal (the script behind
# `nix run .#think-rehearsal`): boot the disk install.sh produced, under
# the same firmware and EFI variable store the installer VM registered
# systemd-boot in, then look at the result.
#
# Phase 1 — the installer VM itself — is the qemu-vm run script; this
# driver only sets up the work directory and runs it.
#
# THINK_REHEARSAL_REUSE_INSTALL=1 skips phase 1 and boots the disk a
# previous passing run left in the work directory (for iterating on
# phase 2 without reinstalling each time).
{ lib, pkgs, installer, vm }:

let
  efi = installer.config.virtualisation.efi;
  qemu =
    "${installer.config.virtualisation.qemu.package}/bin/qemu-system-x86_64";
  runInstallerVm = "${vm}/bin/run-${installer.config.system.name}-vm";

  # Ask QEMU's monitor for a PNG of the virtual screen.
  screendump = pkgs.writeText "screendump.py" ''
    import json, socket, sys

    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(sys.argv[1])
    f = sock.makefile("rw")

    def cmd(obj):
        f.write(json.dumps(obj) + "\n")
        f.flush()
        while True:
            line = f.readline()
            if not line:
                raise SystemExit("monitor closed")
            msg = json.loads(line)
            if "return" in msg or "error" in msg:
                return msg

    cmd({"execute": "qmp_capabilities"})
    print(cmd({"execute": "screendump", "arguments": {"filename": sys.argv[2], "format": "png"}}))
    sock.close()
  '';
  shot = "${pkgs.python3}/bin/python ${screendump}";
  # The number of `check` calls in assert-booted.sh, counted at build time.
  expectedChecks = lib.count (l: lib.hasPrefix "check " l)
    (lib.splitString "\n" (builtins.readFile ./assert-booted.sh));
in ''
  set -euo pipefail

  usage() {
    echo "usage: think-rehearsal [workdir]    (default: ./think-rehearsal)"
    exit 2
  }
  [ $# -le 1 ] || usage
  WD=''${1:-$PWD/think-rehearsal}
  mkdir -p "$WD"
  WD=$(readlink -f "$WD")

  if [ ! -w /dev/kvm ]; then
    echo "think-rehearsal: /dev/kvm is not writable — the rehearsal needs KVM." >&2
    exit 1
  fi

  # SSH on think is key-only; the fleet key on this host is the one in the
  # installed config's authorized_keys.
  SSH=(
    ${lib.getExe pkgs.openssh} -i "$HOME/.ssh/id_ed25519"
    -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
    -o ConnectTimeout=5 -o LogLevel=ERROR
  )

  rm -f "$WD"/*.png "$WD"/booted.log "$WD"/phase2-serial.log "$WD"/monitor.sock
  export REHEARSAL_DIR="$WD"
  export NIX_EFI_VARS="$WD/efi-vars.fd"

  REUSE=0
  if [ "''${THINK_REHEARSAL_REUSE_INSTALL:-}" = 1 ] && [ -s "$WD/laptop.img" ] \
    && [ -e "$WD/efi-vars.fd" ] && [ "$(cat "$WD/result" 2> /dev/null)" = PASS ]; then
    REUSE=1
  fi

  if [ "$REUSE" = 1 ]; then
    echo "==> phase 1: skipped — reusing the installed disk from a previous PASS in $WD"
  else
    # ── phase 1: the installer VM ──
    rm -f "$WD"/result "$WD"/verify.log "$WD"/efi-vars.fd "$WD"/laptop.img "$WD"/phase*.log "$WD"/bluefin-boot.*
    truncate -s 64G "$WD/laptop.img" # sparse: only what gets written is used
    echo "==> phase 1: installer VM — builds the fake ThinkPad disk, runs install.sh"
    echo "    serial console: $WD/phase1.log"
    timeout 45m ${runInstallerVm} > "$WD/phase1.log" 2>&1 || true

    case "$(cat "$WD/result" 2> /dev/null)" in
      PASS) echo "    install + offline checks: PASS" ;;
      *)
        echo "    FAILED — last output:" >&2
        tail -60 "$WD/phase1.log" >&2
        if [ -f "$WD/verify.log" ]; then
          echo "    --- verify-target.sh:" >&2
          cat "$WD/verify.log" >&2
        fi
        exit 1
        ;;
    esac
    sed 's/^/    /' "$WD/verify.log"
  fi

  # ── phase 2: boot what was installed ──
  PORT=$((20000 + RANDOM % 20000))
  SSH+=(-p "$PORT" crussell@127.0.0.1)
  echo
  echo "==> phase 2: booting the installed disk under OVMF (ssh on 127.0.0.1:$PORT)"
  ${qemu} \
    -name think-installed -machine accel=kvm -cpu max \
    -m 6144 -smp 6 -device virtio-rng-pci \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=${efi.firmware} \
    -drive if=pflash,format=raw,unit=1,file="$WD/efi-vars.fd" \
    -drive file="$WD/laptop.img",if=virtio,format=raw,cache=unsafe \
    -netdev user,id=net0,hostfwd=tcp:127.0.0.1:$PORT-:22 -device virtio-net-pci,netdev=net0 \
    -device virtio-vga -display none \
    -qmp unix:"$WD/monitor.sock",server,nowait \
    -serial file:"$WD/phase2-serial.log" &
  QEMU_PID=$!
  trap 'kill "$QEMU_PID" 2> /dev/null || true' EXIT
  sleep 3
  if ! kill -0 "$QEMU_PID" 2> /dev/null; then
    echo "    QEMU exited immediately — see its message above." >&2
    cat "$WD/phase2-serial.log" >&2 2> /dev/null || true
    exit 1
  fi
  ${shot} "$WD/monitor.sock" "$WD/01-bootloader.png" || true

  up=0
  for _ in $(seq 1 150); do
    if ! kill -0 "$QEMU_PID" 2> /dev/null; then break; fi
    if "''${SSH[@]}" true 2> /dev/null; then up=1; break; fi
    sleep 2
  done
  if [ "$up" != 1 ]; then
    echo "    never reached sshd — screenshot and logs are in $WD" >&2
    ${shot} "$WD/monitor.sock" "$WD/02-no-sshd.png" 2> /dev/null || true
    echo "    --- last serial console output:" >&2
    tail -60 "$WD/phase2-serial.log" >&2 || true
    exit 1
  fi
  echo "    sshd answered"

  # Give GDM time to come up on the virtual GPU, then look.
  for _ in $(seq 1 60); do
    [ "$("''${SSH[@]}" 'systemctl is-active display-manager' 2> /dev/null)" = active ] && break
    sleep 2
  done
  sleep 15
  ${shot} "$WD/monitor.sock" "$WD/03-gdm.png" || true

  echo
  echo "==> inside the installed system"
  "''${SSH[@]}" bash -s < ${./check-booted.sh} | tee "$WD/booted.log"
  echo
  echo "==> first-boot assertions"
  # pipefail is on, so the pipeline's status is ssh's: non-zero when an
  # assertion failed. (`|| status=1` keeps set -e from exiting early.)
  status=0
  "''${SSH[@]}" bash -s < ${
    ./assert-booted.sh
  } | tee "$WD/assert.log" || status=1
  echo
  echo "==> screenshots: $WD/01-bootloader.png (boot loader), $WD/03-gdm.png (display manager)"
  # Every check must actually have run. A script that stops early once
  # exited 0 and looked like a pass.
  ran=$(grep -c "^  ok " "$WD/assert.log" || true)
  if [ "$status" != 0 ] || [ "$ran" != ${toString expectedChecks} ]; then
    [ "$ran" != ${toString expectedChecks} ] && echo "FAIL: ${
      toString expectedChecks
    } checks exist, $ran passed — the rest did not run or failed" >&2
    exit 1
  fi
  if [ "$status" = 0 ]; then
    echo "PASS: install, boot and first-boot checks are all green (${
      toString expectedChecks
    } checks)"
  else
    echo "FAIL: a first-boot assertion did not hold (see above)" >&2
    exit 1
  fi
''
