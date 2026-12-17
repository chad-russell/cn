let
  # Admin age public key for crussell (private key at ~/.config/age/key.txt),
  # matching secrets/secrets.nix so one admin age key can decrypt everything.
  crussell = "age1uhmefj4e0jhf4nza9efsdz9qa8fq08sf04c3jh268cf3uhmlypfqh60u2v";

  # Admin SSH ed25519 public key — decrypt with: age -d -i ~/.ssh/id_ed25519 <file>.age
  crussellSsh = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOpNEpdHo8X0L9rgsJ+8fuXA4DodZftJaCd3Q6eCrVsw crussell@fedora";

  # Per-host SSH ed25519 host keys (/etc/ssh/ssh_host_ed25519_key.pub), kept in
  # sync with secrets/secrets.nix. Agenix decrypts each host's Nebula private
  # key at activation via modules/common.nix's age.identityPaths.
  bees = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILiN7IE2yEINWrltfMGz1B+kOoWWl+FW2I3MhMM/DfQ+";
  bee = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFUAyWK8i2SMBhJu5kExb6qPlRfvlbkCDNqCNFjq+8JT";
  nas = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEvjvNRDD37aeBUuZ+h+lZLUyTQN6AGO13aSnW2tC/Sf";
  gateway = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAk49Sp8/Tb9lZLmDlGNAvkb5CbTmy3gVYzwzCa+Nwee";
  think = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJUtTb6/GyfdYoZw/PxgRBYBk50By4+vPmJcYWV31/Qa";

  adminOnly = [
    crussell
    crussellSsh
  ];
in
{
  "ca.key.age".publicKeys = adminOnly;
  "bee-host.key.age".publicKeys = adminOnly ++ [ bee ];
  "bees.key.age".publicKeys = adminOnly ++ [ bees ];
  "crussell-lh-local.key.age".publicKeys = adminOnly ++ [ bee ];
  "hetzner-lighthouse.key.age".publicKeys = adminOnly ++ [ gateway ];
  "nas.key.age".publicKeys = adminOnly ++ [ nas ];
  "phone.key.age".publicKeys = adminOnly;
  "thinkpad.key.age".publicKeys = adminOnly ++ [ think ];
  "homeassistant.key.age".publicKeys = adminOnly;
}
