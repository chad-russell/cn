{ pkgs, llm-agents, ... }:

let agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
in {
  # T3 Code inherits the system profile over SSH. The Cursor CLI comes
  # from base-server.nix.
  environment.systemPackages =
    [ agents.codex agents.claude-code agents.opencode agents.antigravity-cli ];

  # Use Numtide's signed builds for the pinned harness packages.
  nix.settings = {
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys =
      [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };
}
