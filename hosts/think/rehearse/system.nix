# What the rehearsal changes about the real think config. Applied with
# extendModules, so hosts/think/*.nix itself is untouched.
#
#  - The restic secrets become throwaway ones, encrypted to a throwaway
#    age key that fake-laptop.sh plants in the fake /home — so agenix is
#    exercised for real, at install time and on first boot.
#  - Nebula is off: a rehearsal VM must never come up on the real
#    overlay with a stand-in certificate.
{ lib, pkgs, rehearsal, ... }: {
  age.secrets.restic-password.file =
    lib.mkForce (rehearsal.secret "restic-password");
  age.secrets.restic-s3-credentials.file =
    lib.mkForce (rehearsal.secret "restic-s3-credentials");
  age.secrets.zai-api-key.file = lib.mkForce (rehearsal.secret "zai-api-key");
  age.secrets.gloo-api-key.file = lib.mkForce (rehearsal.secret "gloo-api-key");
  age.secrets.openrouter-api-key.file =
    lib.mkForce (rehearsal.secret "openrouter-api-key");
  age.secrets.forgejo-token.file =
    lib.mkForce (rehearsal.secret "forgejo-token");

  services.nebula.networks.homelab.enable = lib.mkForce false;

  # Be bootable and legible in a VM. The laptop's initrd needs nvme; a VM
  # needs virtio, and without the disk driver stage 1 cannot even start.
  boot.initrd.availableKernelModules =
    lib.mkAfter [ "virtio_pci" "virtio_blk" "virtio_net" ];
  # Kernel and boot messages on the serial console -> phase2-serial.log.
  boot.kernelParams = lib.mkAfter [ "console=ttyS0,115200" ];

  # Proof that agenix decrypted the restic secrets on this boot. The
  # secrets themselves are root-only and the rehearsal logs in as
  # crussell; the content is a throwaway, so copying it out loses nothing.
  systemd.services.rehearsal-report = {
    description =
      "Rehearsal: report whether agenix installed the restic secrets";
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      for s in restic-password restic-s3-credentials; do
        f="/run/agenix/$s"
        if [ -s "$f" ]; then
          echo "$s: $(head -n1 "$f")" > "/run/rehearsal-$s"
        else
          echo "$s: MISSING" > "/run/rehearsal-$s"
        fi
        chmod 644 "/run/rehearsal-$s"
      done
    '';
  };

  # Proof that crussell's Bluefin password still works here, on this
  # first boot: PAM is asked — with the password, then with a wrong one.
  # Run as root, because /etc/shadow is root-only; only the verdicts are
  # copied out.
  systemd.services.rehearsal-password = {
    description = "Rehearsal: is crussell's carried-over password accepted?";
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.pamtester ];
    script = ''
      {
        if printf '%s\n' rehearsal | pamtester login crussell authenticate > /dev/null 2>&1; then
          echo accepted
        else
          echo REFUSED
        fi
        if printf '%s\n' not-the-password | pamtester login crussell authenticate > /dev/null 2>&1; then
          echo "WRONG PASSWORD ACCEPTED"
        else
          echo "wrong password refused"
        fi
      } > /run/rehearsal-password
      chmod 644 /run/rehearsal-password
    '';
  };
}
