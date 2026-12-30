# State directory ownership and config cleanup after upstream activation.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Provider -> model ids Nix declares, for the activation step below. Only
  # providers that declare a non-empty `models` mapping: the others (e.g.
  # zai-coding) rely on what Hermes lists itself and must never be pruned.
  declaredModels = pkgs.writeText "hermes-declared-models.json" (
    builtins.toJSON (
      lib.mapAttrs (_: provider: lib.attrNames provider.models) (
        lib.filterAttrs (
          _: provider: (provider.models or { }) != { }
        ) config.services.hermes-agent.settings.providers
      )
    )
  );
  # Same interpreter as the module's own config.yaml merge.
  prunePython = pkgs.python3.withPackages (ps: [ ps.ruamel-yaml ]);
in
{
  # ── HERMES_HOME must not be group-writable ───────────────────────
  # Hermes' control plane finds the running gateway through a socket in
  # HERMES_HOME, and refuses to use it while another user could write to
  # the directory (and so swap the socket): hermes_cli/
  # gateway_runtime_discovery.py, home_mode_unsafe. Everything that drives
  # the gateway from outside its own unit goes through it — `hermes chat`,
  # the `hermes gateway attach` that Hermes Desktop's SSH connection runs,
  # and, since v1.0, `hermes serve` itself: a standalone serve no longer
  # runs chat turns, it relays every client /api/ws socket to the gateway
  # over that control socket.
  #
  # The check forgives a group-write bit only when the group is the owner's
  # private group. Ours is `hermes`, and crussell's primary group is `users`
  # (the rootless-podman newuidmap fix), so the module's 2770 can never
  # pass. Until 2026-12-11 nothing external could reach the gateway: SSH
  # attach died with unsafe_control_permissions, and Remote machine got as
  # far as HTTP before `hermes serve` closed every WebSocket with 4513,
  # "gateway unavailable ... (no running gateway (unsafe_control_
  # permissions))" — from the moment v1.0 was deployed, so the mobile
  # clients too.
  #
  # Dropping group-write is safe here: crussell owns the directory, is the
  # only member of `hermes`, and runs every Hermes unit (the group sharing
  # is a leftover from a separate `hermes` user). The setgid bit stays, so
  # new files keep group hermes.
  #
  # It takes two declarations, because the hermes-agent module enforces
  # 2770 itself: a tmpfiles rule for HERMES_HOME, and a `chmod 2770` in its
  # `hermes-agent-setup` activation on every switch.
  #   - At boot, tmpfiles: NixOS writes `systemd.tmpfiles.rules` into
  #     00-nixos.conf, one line per rule and in list order — an order
  #     property on a list element does not move it (checked in the built
  #     file). So the rule below ships in its own file, named to sort
  #     before 00-nixos.conf: when two files name a path, systemd-tmpfiles
  #     applies the lexicographically earliest file and ignores the other
  #     ("Duplicate line for path", a notice, exit 0 — measured on systemd
  #     262, both name orders).
  #   - On a switch, activation: a switch does not re-run systemd-tmpfiles
  #     (bees's setup unit last started at boot, across many deploys), so
  #     without the script below every deploy would leave 2770 in place
  #     until the next reboot.
  # Clearing the bit by hand on 2026-12-11 flipped `hermes serve`'s relay
  # from unavailable to ready on its own (it re-dials every ≤30 s); neither
  # unit restarted.
  environment.etc."tmpfiles.d/00-hermes-home.conf".text = ''
    d /var/lib/hermes/.hermes 2750 crussell hermes - -
  '';

  system.activationScripts.hermes-home-not-group-writable =
    lib.stringAfter [ "hermes-agent-setup" ]
      ''
        chmod 2750 /var/lib/hermes/.hermes
      '';

  # ── providers.<name>.models is exactly what Nix declares ─────────
  # The hermes-agent module deep-merges our settings into config.yaml on
  # every switch and never deletes a key (its nix/configMergeScript.nix
  # keeps "user-added keys"). That is right for hand-made settings, but it
  # also kept every model that was ever declared: on 2026-12-22 the live
  # file listed 46 gloo models against the 24 in lib/models.nix, among them
  # gemini-2.5-pro and mistral-large-3, which Gloo had deprecated and was
  # silently redirecting to other models. (The OpenCode providers had
  # drifted the same way; see lib/models.nix.) Runs right after the module's
  # merge and drops what Nix no longer declares. Hermes caches config on the
  # file's signature, so no unit needs restarting afterwards. See
  # hermes-prune-models.py and checks.x86_64-linux.hermes-prune-models.
  system.activationScripts.hermes-prune-models = lib.stringAfter [ "hermes-agent-setup" ] ''
    ${prunePython}/bin/python ${../hermes-prune-models.py} ${declaredModels} /var/lib/hermes/.hermes/config.yaml
  '';
}
