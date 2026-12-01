{ pkgs, unstable, llm-agents, ... }:

let agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
in {
  # Manage the T3 Code CLIs for bee and bees together. T3 Code inherits
  # the system profile over SSH.
  environment.systemPackages = [
    agents.codex
    agents.claude-code
    agents.opencode
    agents.antigravity-cli
    unstable.cursor-cli
  ];

  # Use Numtide's signed builds for the pinned harness packages.
  nix.settings = {
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys =
      [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };
}
