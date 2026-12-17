# ── nas: NFS Exports ───────────────────────────────────────────────
#
# NFSv4 exports scoped to their exact LAN consumers (sourced from
# lib/host-meta.nix) instead of the entire LAN subnet.

{ ... }:

let
  hostMeta = import ../../lib/host-meta.nix;
  bees = hostMeta.bees.lan;
  bee = hostMeta.bee.lan;
in
{
  services.nfs.server = {
    enable = true;
    exports = ''
      /pool/media        ${bees}(rw,no_subtree_check,no_root_squash,fsid=1)
      /pool/photos       ${bees}(rw,no_subtree_check,no_root_squash,fsid=2)
      /pool/backups      ${bees}(rw,no_subtree_check,no_root_squash,fsid=3) ${bee}(rw,no_subtree_check,no_root_squash,fsid=3)
      /pool/surveillance ${bees}(rw,no_subtree_check,root_squash,fsid=4)
    '';
  };

  # Open NFS ports in firewall
  networking.firewall.allowedTCPPorts = [ 2049 ];
}
