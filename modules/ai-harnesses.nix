{
  config,
  lib,
  pkgs,
  llm-agents,
  ...
}:

let
  cfg = config.services.t3code-nix;
  agents = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  # Resolve harnesses from the host profile.
  t3code = agents.t3code.override { providerPackages = [ ]; };
  t3Port = "3773";

  # Keep the two command names provided by Cursor's installer.
  cursor = agents.cursor-agent.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      ln -s cursor-agent "$out/bin/agent"
    '';
  });

  # Anthropic promotes releases to a separate stable channel.
  claudeCode = agents.claude-code.overrideAttrs {
    version = "2.1.332";
    src = pkgs.fetchurl {
      url = "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.332/linux-x64/claude";
      hash = "sha256-ot8fQbsAJQmSkmQg0AY/ibEny4Gr3ShNvvuAxQ/x0CY=";
    };
  };

  # Use the official bundle until Numtide ships this release.
  codex =
    if lib.versionAtLeast agents.codex.version "0.177.4" then
      agents.codex
    else
      pkgs.callPackage ../pkgs/codex-release { };

  # numtide ships OpenCode 2.x as `opencode2` (the `opencode` package stays on
  # 1.x, which T3 Code flags as "Limited support"). T3 looks up `opencode` on
  # PATH, and 2.x converts the shared database on first run, so 1.x and 2.x
  # must not coexist: expose 2.x under the plain name instead.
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
  imports = [ ./agent-secrets.nix ];

  options.services.t3code-nix.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Install the headless T3 Code server CLI and run t3code-nix.service (servers only; disable on desktop hosts using the T3 Code AppImage).";
  };

  config = {
    # Shared coding-agent CLIs across bee, bees, and think so every NixOS host
    # tracks the same pinned harness versions. `forgejo-cli` (`fj`) is needed
    # alongside ~/.local/share/forgejo-cli/keys.json (modules/agent-secrets.nix)
    # so T3 Code recognizes git.crussell.io as Forgejo and can browse/sync PRs.
    environment.systemPackages = [
      (wrapWithAgentSecrets codex)
      (wrapWithAgentSecrets claudeCode)
      (wrapWithAgentSecrets opencode)
      (wrapWithAgentSecrets agents.antigravity-cli)
      (wrapWithAgentSecrets cursor)
      (wrapWithAgentSecrets pkgs.wrangler)
      pkgs.nodejs_22
      pkgs.forgejo-cli
    ]
    ++ lib.optional cfg.enable t3code;

    # Declaratively link in-repo global agent skills into ~/.agents/skills and
    # each coding harness's skill directory across bee, bees, and think.
    system.activationScripts.prototype-app-skill = lib.stringAfter [ "users" ] ''
      home_dir=${lib.escapeShellArg config.users.users.crussell.home}
      if id -u crussell >/dev/null 2>&1 && [ -d "$home_dir" ]; then
        for dir in \
          "$home_dir/.agents/skills" \
          "$home_dir/.claude/skills" \
          "$home_dir/.codex/skills" \
          "$home_dir/.config/opencode/skills" \
          "$home_dir/.gemini/config/skills"; do
          ${pkgs.util-linux}/bin/runuser -u crussell -- ${pkgs.coreutils}/bin/mkdir -p "$dir"
          ${pkgs.util-linux}/bin/runuser -u crussell -- ${pkgs.coreutils}/bin/ln -sfn ${../skills/prototype-app} "$dir/prototype-app"
        done
      fi
    '';

    # Keep the user manager running at boot without an SSH session (servers).
    users.users.crussell.linger = lib.mkIf cfg.enable true;

    systemd.user.services.t3code-nix = lib.mkIf cfg.enable {
      description = "T3 Code server (Nix)";
      wantedBy = [ "default.target" ];
      # User-manager ntfy-failure@ template from modules/freshness-checks.nix.
      onFailure = [ "ntfy-failure@t3code-nix.service" ];
      unitConfig.ConditionUser = "crussell";
      # Clear T3 Code's 1h negative unknown-remote cache when forgejo-cli changes.
      restartTriggers = [ pkgs.forgejo-cli ];
      environment.PATH = lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin";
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
          config.age.secrets.cloudflare-lab-token.path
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
        ExecStart =
          "${t3code}/bin/t3 --mode desktop --no-browser "
          + "--host 127.0.0.1 --port ${t3Port} --base-dir %h/.t3";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };

    # Use Numtide's signed builds for the pinned harness packages.
    nix.settings = {
      extra-substituters = [ "https://cache.numtide.com" ];
      extra-trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
    };
  };
}
