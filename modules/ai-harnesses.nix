{ lib, pkgs, unstable, llm-agents, ... }:

let
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  # Resolve harnesses from the host profile, including Cursor's nixpkgs build.
  t3code = agents.t3code.override { providerPackages = [ ]; };
in {
  # Manage the T3 Code CLIs for bee and bees together. T3 Code inherits
  # the system profile over SSH.
  environment.systemPackages = [
    agents.codex
    agents.claude-code
    agents.opencode
    agents.antigravity-cli
    unstable.cursor-cli
    t3code
    pkgs.cloudflared
  ];

  # Opt in after linking with `t3 connect link` and stopping the SSH-managed
  # server. Both launchers use the same ~/.t3 data and must take turns.
  systemd.user.services.t3code-nix = {
    description = "T3 Code server (Nix)";
    unitConfig.ConditionUser = "crussell";
    environment.PATH =
      lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin";
    serviceConfig = {
      WorkingDirectory = "%h";
      ExecStart = "${t3code}/bin/t3 --mode desktop --no-browser "
        + "--host 127.0.0.1 --port 3773 --base-dir %h/.t3";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  # Use Numtide's signed builds for the pinned harness packages.
  nix.settings = {
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys =
      [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };
}
