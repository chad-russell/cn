# ── DeepSeek Harness (dsh) agent web UI ──────────────────────────────
#
# Self-hosted DeepSeek Harness (github.com/deepseek-ai/deepseek-harness)
# serving its Web UI on bee. Uses the official npm distribution packaged
# at pkgs/dsh (buildNpmPackage).
#
# Exposure model (preserves dsh's own safety posture):
#   dsh web binds 127.0.0.1 ONLY — the CLI intentionally refuses
#   --host 0.0.0.0 because the web surface is agent-driven RCE by design
#   (shell + file tools). We keep that and bridge to Nebula externally:
#
#     dsh (127.0.0.1:3080)
#       ← systemd-socket-proxyd (10.10.0.12:3080, Nebula interface only)
#         ← bees Caddy  https://dsh.internal.crussell.io
#              (wildcard *.internal.crussell.io DNS + TLS already exist)
#
#   The proxy also satisfies dsh's /api browser-trust fence: the fence
#   validates the Host header authority, so dsh must be told to trust
#   `dsh.internal.crussell.io` via --trusted-host.
#
#   Model backends (mirrors the Hermes model set in
#   hosts/bee/configuration.nix):
#     zai-coding       Z.AI coding plan, glm-5.3 — PERSONAL default
#                      (same subscription Hermes runs on; key from
#                      secrets/zai-api-key.age via ZHIPU_API_KEY)
#     bees-llamacpp    local Qwen3.8-27B on bees over Nebula
#     gloo             employer-paid platform, WORK ONLY — hand-declared
#                      catalog (the platform 403s /models), no compat
#                      overrides: developer role + max_completion_tokens
#                      + tool calls all verified accepted 2026-08-25
#     openrouter       catalog route — inherits pi-ai's full OpenRouter
#                      model catalog; personal fallback provider
#
# Settings lifecycle (dsh 0.2.0): DSH_HOME=/var/lib/dsh is seeded ONCE
# with settings.yaml (providers + default model) on a fresh home. On next
# start dsh 0.2.0's Settings plugin IMPORTS that file into the active
# profile's Cordis patch (profiles/glen/cordis.patch.yml) and renames it
# settings.yaml.imported — thereafter the PATCH is the live catalog
# (watched + hot-reloaded by the loader; also where GUI Settings edits
# persist), maintained as part of the DSH_HOME git repo. The seed's
# ConditionPathExists gate must check BOTH names: settings.yaml is always
# absent after the import, so a gate on it alone would re-seed on every
# reboot/unit-restart, and the 0.2.0 import would then clobber live patch
# edits with the (stale) seed copy. The catalogs below are the
# fresh-home bootstrap copy — keep them in sync with the live patch when
# models change.
#
#   Change tracking (2026-09-13+): /var/lib/dsh is a LOCAL git repo
#   (branch main, no remote). The hand-maintained subset — AGENTS.md,
#   cordis patch layers, .agent-presets, skills/, settings.yaml, and the
#   only-copy sources at profiles/glen/node_modules/{@glen/*,dsh-relay} —
#   is committed in place after each change (author "glen (dsh agent)").
#   Runtime state (sessions/, storages/, relay/, .credentials.yaml) is
#   gitignored; restic (hosts/bee/backup.nix) remains the off-machine
#   copy. Plan: fold the hand-maintained subset into this flake once
#   iteration settles.

{
  config,
  lib,
  pkgs,
  dsh,
  ...
}:

let
  cfg = config.services.dsh;

  # dsh's loopback-only webserver; bridged to Nebula by socket-proxyd.
  port = 3080;

  # bee's Nebula address (lib/host-meta.nix is the source of truth).
  nebulaIp = (import ../lib/host-meta.nix).bee.nebula;

  # Public hostname (bees Caddy route → this service).
  hostname = "dsh.internal.crussell.io";

  # bees llama.cpp endpoint over Nebula (llama-server@Qwen3.8 systemd unit).
  llamaBaseUrl = "http://10.10.0.6:8888/v1";
  llamaModel = "Qwen3.8-27B-UD-Q6_K_XL";

  # Gloo platform (employer-paid, WORK ONLY — never for personal tasks).
  # Direct to platform.ai.gloo.com; the self-hosted proxy on bees is
  # retired. /models is forbidden, so the catalog is hand-declared —
  # same model set as Hermes' gloo provider (hosts/bee/configuration.nix),
  # minus supports_vision flags (pi-ai pricing/modalities ride the
  # installed entry or are absent — no harness consumer).
  glooBase = "https://platform.ai.gloo.com/ai/v2";
  # contextWindow/maxTokens per model, sourced from pi-ai's pinned
  # OpenRouter catalog (same upstream vendor models) where an exact-id
  # match exists; sensible defaults otherwise. These are advisory
  # sizing, not hard caps.
  glooModels = [
    # 2026-10-01: opus/sonnet -> 5.5, gpt-5.x -> 6 (astra/luna/sol). All
    # five ids verified HTTP 200 against platform.ai.gloo.com (gpt-6-sol
    # works again — the 2026-09-23 rejection is gone). Sizing from
    # 9router /v1/models capabilities. Vision: `input = [ "text"
    # "image" ]` on every vision-capable row — a custom route's models
    # default to text-only otherwise. Flags sourced from 9router
    # capabilities, pi-ai's pinned OpenRouter catalog (exact vendor ids),
    # and tiny-image probes against the platform (haiku-4.5 and
    # mistral-large-3 answered live). qwen-3.7-max and qwen-3-coder
    # REMOVED — the platform returns "model is not available" — replaced
    # by the live qwen-3.8 pair (3.8-max vision, 3.8-flash text).
    {
      id = "gloo-anthropic-claude-opus-5.5";
      contextWindow = 1000000;
      maxTokens = 128000;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-anthropic-claude-sonnet-5.5";
      contextWindow = 1000000;
      maxTokens = 128000;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-anthropic-claude-haiku-4.5";
      contextWindow = 200000;
      maxTokens = 64000;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-openai-gpt-6-astra";
      contextWindow = 1050000;
      maxTokens = 128000;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-openai-gpt-6-luna";
      contextWindow = 1050000;
      maxTokens = 128000;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-openai-gpt-6-sol";
      contextWindow = 1050000;
      maxTokens = 128000;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-google-gemini-3.5-flash";
      contextWindow = 1048576;
      maxTokens = 65536;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-google-gemini-3.1-pro";
      contextWindow = 1048576;
      maxTokens = 65536;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-google-gemini-2.5-pro";
      contextWindow = 1048576;
      maxTokens = 65536;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-deepseek-v4-pro";
      contextWindow = 1048576;
      maxTokens = 384000;
    }
    {
      id = "gloo-deepseek-v4-flash";
      contextWindow = 1048575;
      maxTokens = 4096;
    }
    {
      id = "gloo-xai-grok-4.5";
      contextWindow = 500000;
      maxTokens = 4096;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-qwen-3.8-max";
      contextWindow = 1000000;
      maxTokens = 65536;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-qwen-3.8-flash";
      contextWindow = 262144;
      maxTokens = 64000;
    }
    {
      id = "gloo-kimi-k3";
      contextWindow = 1048576;
      maxTokens = 131072;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-z-ai-glm-5.2";
      contextWindow = 1048576;
      maxTokens = 131072;
    }
    {
      id = "gloo-minimax-m3";
      contextWindow = 524288;
      maxTokens = 512000;
      input = [
        "text"
        "image"
      ];
    }
    {
      id = "gloo-mistral-large-3";
      contextWindow = 262144;
      maxTokens = 4096;
      input = [
        "text"
        "image"
      ];
    }
  ];

  seedSettings = (pkgs.formats.yaml { }).generate "settings.yaml" {
    llm-pi-ai = {
      providers = {
        bees-llamacpp = {
          displayName = "bees llama.cpp";
          api = "openai-completions";
          baseURL = llamaBaseUrl;
          # llama-server is keyless, but pi-ai has no anonymous mode: a
          # request without any credential fails MISSING_CREDENTIAL. The
          # dummy value comes from the dsh-web unit environment (see
          # environment.BEES_LLAMACPP_API_KEY below); llama-server ignores
          # Authorization headers, so the wire is unchanged.
          apiKeyEnv = "BEES_LLAMACPP_API_KEY";
          defaultInput = [
            "text"
            "image"
          ];
          compat = {
            supportsDeveloperRole = false;
            maxTokensField = "max_tokens";
          };
          models = [
            {
              id = llamaModel;
              contextWindow = 131072; # match bees llama-server -c (128K)
              # Canonical form per providers.md: per-model input, not just
              # the route-level defaultInput fallback.
              input = [
                "text"
                "image"
              ];
            }
          ];
        };
        # Hand-declared Z.AI coding-plan route (pi-ai ships a zai catalog
        # keyed to ZAI_API_KEY/GLM_API_KEY env names, not ZHIPU_API_KEY,
        # and our route key is "zai-coding", which the catalog does not
        # know — so no catalog defaults apply and everything is spelled
        # out here). Wire compat: pi-ai's URL detection recognizes
        # api.z.ai (thinkingFormat "zai", max_tokens, no developer role);
        # developer role, max_completion_tokens, and OpenAI tools all
        # additionally verified accepted 2026-09-02. Quirk: the endpoint
        # rejects system/developer-ONLY message lists with error 1214 —
        # harmless for pi-ai, which always sends a user message.
        #
        # Thinking effort (2026-10-01, live-verified): glm-5.3 and
        # glm-5.3-flash accept reasoning_effort low/high/max with
        # thinking {type: "enabled"}; "off" is NOT honored server-side
        # (thinking.type = disabled still emits reasoning_content), so it
        # is not offered. compat.supportsReasoningEffort is REQUIRED —
        # pi-ai's zai detection force-disables it. glm-5-turbo has no
        # effort levels (pi-ai zai catalog) and stays non-reasoning.
        zai-coding = {
          displayName = "Z.AI coding plan (personal)";
          api = "openai-completions";
          baseURL = "https://api.z.ai/api/coding/paas/v4";
          apiKeyEnv = "ZHIPU_API_KEY";
          # Sizing: glm-5.2's row in pi-ai's pinned OpenRouter catalog
          # (1048576/131072) — glm-5.3 isn't in the pinned catalog yet;
          # same-series values, advisory not hard caps.
          models = [
            {
              id = "glm-5.3";
              contextWindow = 1048576;
              maxTokens = 131072;
              reasoningEfforts.low = "low";
              reasoningEfforts.high = "high";
              reasoningEfforts.max = "max";
              compat.supportsReasoningEffort = true;
            }
            {
              id = "glm-5.3-flash";
              contextWindow = 1048576;
              maxTokens = 131072;
              # image input per pi-ai zai catalog (inputLimits present);
              # live-verified with a tiny image 2026-10-01
              input = [
                "text"
                "image"
              ];
              reasoningEfforts.low = "low";
              reasoningEfforts.high = "high";
              reasoningEfforts.max = "max";
              compat.supportsReasoningEffort = true;
            }
            {
              id = "glm-5-turbo";
              contextWindow = 202752;
              maxTokens = 131072;
            }
          ];
        };
        # Hand-declared Gloo route (pi-ai ships nothing under "gloo").
        # No compat overrides: the platform accepts the developer role,
        # max_completion_tokens, and tool calls (verified 2026-08-25).
        # Credential via EnvironmentFile gloo-api-key (see below) —
        # WORK ONLY, employer-paid.
        gloo = {
          displayName = "Gloo (work)";
          api = "openai-completions";
          baseURL = glooBase;
          apiKeyEnv = "GLOO_API_KEY";
          models = glooModels;
        };
        # Catalog route: pi-ai ships a full OpenRouter provider (276
        # models), so only the credential reference is needed — the
        # endpoint, wire protocol, and model catalog all come from
        # pi-ai's installed catalog.
        openrouter = {
          apiKeyEnv = "OPENROUTER_API_KEY";
        };
      };
    };
    agent-default-model = {
      provider = "zai-coding";
      model = "glm-5.3";
    };
  };

in
{
  options.services.dsh = {
    enable = lib.mkEnableOption "DeepSeek Harness web UI";
    # dsh arrives as a specialArg from flake.nix (dshPkg); the package
    # is not in nixpkgs.
    package = lib.mkOption {
      type = lib.types.package;
      default = dsh;
      description = "dsh package (flake pkgs/dsh via specialArg).";
    };
  };

  config = lib.mkIf cfg.enable {
    # dsh's local sandbox probes PATH for bwrap at tool-run time.
    environment.systemPackages = [
      cfg.package
      pkgs.bubblewrap
    ];

    # Provider credentials (same .age files the login-shell zshenv
    # pattern exports; equal definitions across modules merge cleanly).
    # zai-api-key was first consumed by modules/opencode.nix (retired
    # 2026-09-02); dsh now owns it alongside server-shell.
    age.secrets.zai-api-key.file = ../secrets/zai-api-key.age;
    age.secrets.gloo-api-key.file = ../secrets/gloo-api-key.age;
    age.secrets.openrouter-api-key.file = ../secrets/openrouter-api-key.age;
    # FORGEJO_TOKEN for glen's tool shells (tea / git.crussell.io API).
    age.secrets.forgejo-token.file = ../secrets/forgejo-token.age;

    # ── State + seed ───────────────────────────────────────────────
    systemd.tmpfiles.rules = [ "d /var/lib/dsh 0700 crussell users -" ];

    systemd.services.dsh-seed = {
      description = "Seed dsh settings (first boot only)";
      wantedBy = [ "multi-user.target" ];
      before = [ "dsh-web.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "crussell";
        Group = "users";
      };
      # Both names must be absent: after dsh 0.2.0 imports settings.yaml
      # into the profile patch it renames the file to settings.yaml.imported
      # — gating on settings.yaml alone would re-seed (and re-import,
      # clobbering live patch config) on every restart. See the settings
      # lifecycle note above.
      unitConfig.ConditionPathExists = [
        "!/var/lib/dsh/settings.yaml"
        "!/var/lib/dsh/settings.yaml.imported"
      ];
      script = ''
        install -D -m 0600 ${seedSettings} /var/lib/dsh/settings.yaml
      '';
    };

    # ── Web service ────────────────────────────────────────────────
    systemd.services.dsh-web = {
      description = "DeepSeek Harness web UI (dsh web)";
      # before the 16-container stack is fully serving — ordering alone is not
      # enough, the channel plugin retries with backoff until the API answers.
      wants = [
        "dsh-seed.service"
        "network-online.target"
      ];
      after = [
        "network-online.target"
        "dsh-seed.service"
      ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        User = "crussell";
        Group = "users";
        WorkingDirectory = "/home/crussell";
        ExecStart = "${cfg.package}/bin/dsh --profile glen -- --port ${toString port} --no-open --trusted-host ${hostname} --trusted-host ${nebulaIp}";
        # ZHIPU_API_KEY (zai-coding route) + GLOO_API_KEY (gloo route) +
        # OPENROUTER_API_KEY (openrouter route) + FORGEJO_TOKEN (tea),
        # resolved per request via the settings.yaml apiKeyEnv references.
        # Same .age sources as the zshenv login-shell pattern
        # (modules/server-shell.nix).
        EnvironmentFile = [
          config.age.secrets.zai-api-key.path
          config.age.secrets.gloo-api-key.path
          config.age.secrets.openrouter-api-key.path
          config.age.secrets.forgejo-token.path
        ];
        Restart = "on-failure";
        RestartSec = "5";
      };
      environment.DSH_HOME = "/var/lib/dsh";
      # The harness resolves `bash`, `bwrap`, and user commands by bare name
      # (PATH lookup). The systemd default unit PATH contains none of them:
      # the bwrap sandbox probe fails ENOENT and landlock-run's exec of the
      # command fails ENOENT → "no sandbox backend is usable". Point PATH at
      # the system profile (bash, bwrap, git, and everything else on bee).
      # pnpm: dsh's plugin manager shells out to bare `pnpm` (install,
      # remove, repair of profiles/glen) — bee has no system pnpm, so
      # uninstalling from the Plugins UI failed "spawn pnpm ENOENT".
      # Scoped to this unit rather than systemPackages.
      environment.PATH = lib.mkForce "${pkgs.pnpm}/bin:/run/current-system/sw/bin";
      # Pin pnpm's store to the one profiles/glen/node_modules is already
      # linked from (.modules.yaml storeDir). Without it pnpm 11 picks
      # /var/lib/dsh/.pnpm-store (the profile lives on a different mount
      # than $HOME) and refuses every remove/install with
      # ERR_PNPM_UNEXPECTED_STORE.
      environment.pnpm_config_store_dir = "/var/lib/dsh/.local/share/pnpm/store";
      # Credential for the keyless bees llama.cpp route (see apiKeyEnv in
      # the seed): non-empty placeholder so pi-ai's credential resolution
      # succeeds; llama-server never checks it.
      environment.BEES_LLAMACPP_API_KEY = "keyless-llamacpp";
    };

    # ── Nebula exposure via systemd socket proxy ───────────────────
    # dsh binds loopback only by design. A socket unit on the Nebula IP
    # with systemd-socket-proxyd gives bees Caddy a stable target
    # without fighting dsh's bind policy. listen stream on Nebula IP
    # means the proxy is unreachable from the LAN/public side.
    systemd.sockets."dsh-web-proxy" = {
      description = "Nebula socket for dsh web proxy";
      wantedBy = [ "sockets.target" ];
      # 26.05 boot ordering: nebula's tun often appears after sockets.target,
      # so binding the Nebula IP failed with I/O error and left the socket
      # dead until manual restart (seen on 2026-09-06 boots). FreeBind lets
      # the socket bind before the address exists; PartOf re-creates it
      # whenever nebula itself restarts.
      #
      # No wants/after on nebula: nebula@homelab is a normal service
      # (After=basic.target) and basic.target is After=sockets.target, so
      # ordering a sockets.target socket after nebula is a cycle. It stayed
      # latent until a switch restarted nebula (2026-11-05, PR #132 changed
      # the nebula firewall) — "Failed to start basic.target: Transaction
      # order is cyclic" aborted the bee deploy. FreeBind already covers
      # the late-address race, which is all the ordering was for.
      partOf = [ "nebula@homelab.service" ];
      socketConfig = {
        # Nebula only: bees Caddy (dsh.internal.crussell.io) is the sole
        # client. The LAN bind for dsh-mobile's subnet scan was dropped
        # 2026-11-05 (mobile retired) — this is an agent-driven RCE
        # surface, so it no longer listens on 192.168.20.105.
        ListenStream = "${nebulaIp}:${toString port}";
        FreeBind = true;
      };
    };

    systemd.services."dsh-web-proxy" = {
      description = "Socket proxy: Nebula :${toString port} → dsh loopback";
      requires = [ "dsh-web.service" ];
      after = [ "dsh-web.service" ];
      serviceConfig = {
        TriggerLimitIntervalSec = "1s";
        TriggerLimitBurst = "10000";
        ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString port}";
      };
    };
  };
}
