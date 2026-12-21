{
  config,
  lib,
  pkgs,
  llm-agents,
  ...
}:

let
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};

  # Add the installer alias without rebuilding Numtide's cached package.
  cursor = pkgs.symlinkJoin {
    name = "cursor-agent-${agents.cursor-agent.version}";
    paths = [ agents.cursor-agent ];
    postBuild = ''
      ln -s "${agents.cursor-agent}/bin/cursor-agent" "$out/bin/agent"
    '';
  };

  # numtide ships OpenCode 2.x as `opencode2` (the `opencode` package stays on
  # 1.x). 2.x converts the shared database on first run, so 1.x and 2.x must
  # not coexist: expose 2.x under the plain `opencode` name instead.
  opencode = pkgs.runCommand "opencode-${agents.opencode2.version}" { } ''
    mkdir -p $out/bin
    ln -s ${agents.opencode2}/bin/opencode2 $out/bin/opencode
  '';

  # On hosts that opt out of global /etc/zshenv secret exports (e.g. think),
  # inject provider + Forgejo tokens per-process from bubblebox's tmpfs secrets
  # directory (falling back to /run/agenix during rollout) only into coding
  # harness CLIs, leaving every other shell and app environment clean.
  loadAgentSecretsHook = ''
    _bb_sec_dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bubblebox/secrets"
    for _bb_pair in \
      "ZHIPU_API_KEY:zai-api-key" \
      "OPENROUTER_API_KEY:openrouter-api-key" \
      "GLOO_API_KEY:gloo-api-key" \
      "FORGEJO_TOKEN:forgejo-token" \
      "CLOUDFLARE_API_TOKEN:cloudflare-lab-token" \
      "CLOUDFLARE_ACCOUNT_ID:cloudflare-lab-token"; do
      _bb_var="''${_bb_pair%%:*}"
      _bb_file="''${_bb_pair#*:}"
      eval "_bb_cur=\''${''${_bb_var}:-}"
      if [ -z "$_bb_cur" ]; then
        if [ -r "$_bb_sec_dir/$_bb_file" ]; then
          set -a; . "$_bb_sec_dir/$_bb_file"; set +a
        elif [ -r "/run/agenix/$_bb_file" ]; then
          set -a; . "/run/agenix/$_bb_file"; set +a
        fi
      fi
    done
    unset _bb_sec_dir _bb_pair _bb_var _bb_file _bb_cur
  '';

  wrapWithAgentSecrets =
    pkg:
    if config.homelab.agentSecrets.exportToZshenv then
      pkg
    else
      pkgs.symlinkJoin {
        name = "${pkg.name}-with-agent-secrets";
        paths = [ pkg ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          for bin in "$out"/bin/*; do
            [ -e "$bin" ] || continue
            wrapProgram "$bin" --run ${lib.escapeShellArg loadAgentSecretsHook}
          done
        '';
      };
in
{
  # Agent skills: our own are vendored in the bubblebox profiles
  # (hosts/bubblebox-shared/files/agent-skills/); agent-skills.nix links the
  # ones bundled with Nix-packaged tools and sweeps retired links.
  imports = [
    ./agent-secrets.nix
    ./agent-skills.nix
    # OpenCode's Gloo providers, generated from lib/models.nix.
    ./opencode.nix
    # Read-only Monarch Money CLI + shared session secret.
    ./monarch.nix
  ];

  config = {
    # Shared coding-agent CLIs across bee, bees, and think so every NixOS host
    # tracks the same pinned harness versions. `forgejo-cli` (`fj`) is paired
    # with ~/.local/share/forgejo-cli/keys.json (modules/agent-secrets.nix) for
    # `git.crussell.io`.
    environment.systemPackages = [
      (wrapWithAgentSecrets agents.codex)
      (wrapWithAgentSecrets agents.claude-code)
      (wrapWithAgentSecrets opencode)
      (wrapWithAgentSecrets agents.antigravity-cli)
      (wrapWithAgentSecrets cursor)
      (wrapWithAgentSecrets pkgs.wrangler)
      pkgs.nodejs_22
      pkgs.forgejo-cli
      # Publish HTML/diagrams to artifacts.internal.crussell.io from any host
      # (uploads to bee's artifacts-server; see hosts/bee/artifacts.nix).
      (pkgs.callPackage ../pkgs/publish-artifact { })
    ];

    # Use Numtide's signed builds for the pinned harness packages.
    nix.settings = {
      extra-substituters = [ "https://cache.numtide.com" ];
      extra-trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
    };
  };
}
