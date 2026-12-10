{ config, lib, pkgs, unstable, llm-agents, ... }:

let
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  # Resolve harnesses from the host profile, including Cursor's nixpkgs build.
  t3code = agents.t3code.override { providerPackages = [ ]; };
  t3Port = "3773";
  # numtide ships OpenCode 2.x as `opencode2` (the `opencode` package stays on
  # 1.x, which T3 Code flags as "Limited support"). T3 looks up `opencode` on
  # PATH, and 2.x converts the shared database on first run, so 1.x and 2.x
  # must not coexist: expose 2.x under the plain name instead.
  opencode = pkgs.runCommand "opencode-${agents.opencode2.version}" { } ''
    mkdir -p $out/bin
    ln -s ${agents.opencode2}/bin/opencode2 $out/bin/opencode
  '';
in {
  imports = [ ./agent-secrets.nix ];

  # Manage the T3 Code CLIs for bee and bees together. T3 Code inherits
  # the system profile over SSH.
  environment.systemPackages = [
    agents.codex
    agents.claude-code
    opencode
    agents.antigravity-cli
    unstable.cursor-cli
    t3code
    pkgs.cloudflared
  ];

  # Keep the user manager running at boot without an SSH session.
  users.users.crussell.linger = true;
  systemd.user.services.t3code-nix = {
    description = "T3 Code server (Nix)";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "crussell";
    environment.PATH =
      lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin";
    serviceConfig = {
      WorkingDirectory = "%h";
      # Provider + Forgejo tokens for harnesses spawned by T3 Code (OpenCode's
      # {env:GLOO_API_KEY}, etc.). Boot-started user units don't source
      # /etc/zshenv, so load the four shared agenix env files directly.
      EnvironmentFile = [
        config.age.secrets.zai-api-key.path
        config.age.secrets.gloo-api-key.path
        config.age.secrets.openrouter-api-key.path
        config.age.secrets.forgejo-token.path
      ];
      # Let an existing SSH-managed server finish before taking over its
      # port and ~/.t3 data. A busy port skips startup without a retry loop.
      ExecCondition = pkgs.writeShellScript "t3code-port-available" ''
        listeners=$(${pkgs.iproute2}/bin/ss -Hlt 'sport = :${t3Port}') || exit 255
        if [ -n "$listeners" ]; then
          echo "T3 Code port ${t3Port} is in use. Leaving the existing listener running."
          exit 1
        fi
      '';
      ExecStart = "${t3code}/bin/t3 --mode desktop --no-browser "
        + "--host 127.0.0.1 --port ${t3Port} --base-dir %h/.t3";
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
