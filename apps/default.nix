# Nix supplies the fleet-specific parts. The .sh.in files use ordinary Bash syntax.
{
  pkgs,
  lib,
  deployable,
  deployCleanup,
}:
let
  # Bash case bodies, generated from hostMeta so the deploy/install
  # scripts never drift from lib/host-meta.nix.
  deployCase = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (n: h: "          ${n}) TARGET=\"${h.deployUser}@${h.nebula}\" ;;") deployable
  );
  installIpCase = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (n: h: "          ${n}) IP=\"\${IP:-${h.lan}}\" ;;") deployable
  );
  installUserCase = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (n: h: "          ${n}) SSH_USER=\"${h.installUser}\" ;;") deployable
  );
  availableHosts = lib.concatStringsSep " " (lib.attrNames deployable);

  mkApp =
    name: substitutions:
    let
      script = builtins.replaceStrings (map (key: "@${key}@") (
        builtins.attrNames substitutions
      )) (builtins.attrValues substitutions) (builtins.readFile ./${name}.sh.in);
    in
    {
      type = "app";
      program = "${pkgs.writeShellScriptBin name script}/bin/${name}";
    };
in
{
  # The EXIT trap must succeed even with nothing to clean. A false failure here
  # skips the bees switch and verification after successful remote deploys.
  deploy = mkApp "deploy" { inherit availableHosts deployCase deployCleanup; };
  # Destructive: the explicit wipe confirmation is mandatory.
  install = mkApp "install" { inherit availableHosts installIpCase installUserCase; };
}
