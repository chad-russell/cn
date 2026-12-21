# ── Gloo model catalog: single source of truth ──────────────────────
#
# Employer-paid Gloo platform (WORK ONLY — never for personal tasks).
# Direct to platform.ai.gloo.com; the self-hosted proxy on bees is retired.
# Model IDs carry the gloo- prefix on the platform API.
#
# One curated list feeds every harness, so they cannot drift:
#   - hosts/bee/hermes.nix  -> providers.gloo.models (id + supports_vision)
#   - modules/opencode.nix  -> /etc/opencode/opencode.json (both Gloo
#                              providers, with limits, capabilities, cost)
#
# To add, retire, or re-order a model, edit `glooModels` ONLY, then deploy.
# Never keep a hand-edited ~/.config/opencode/opencode.jsonc on a host: the
# system config wins on conflicts, and a model that only the user file lists
# still shows up (non-conflicting keys merge).
#
# Metadata comes from Gloo's live catalog, unauthenticated:
#   curl -s https://platform.ai.gloo.com/platform/v2/models \
#     | jq '.data[] | select(.id == "gloo-…")'
# (The AI endpoints' own /models is not served.) scripts/check-updates.sh
# diffs this list against that catalog weekly — retired or deprecated IDs,
# price, limit, vision and effort drift — and pings #infra.
#
# Fields:
#   api           The Gloo endpoint that serves the model. It only decides
#                 the OpenCode provider; Hermes routes everything through
#                 the OpenAI-compatible base `glooBase`.
#                   "anthropic" — Anthropic Messages: Claude only, and NOT
#                                 Fable (404 model_not_available there).
#                   "openai"    — OpenAI-compatible /chat/completions,
#                                 which also serves Claude.
#   vision        Image input (Gloo `supports_vision`).
#   effortLevels  Gloo's `reasoning.effort_levels` verbatim. "none" means
#                 reasoning can be switched off (OpenCode `toggle`).
#   cost          USD per million tokens at Gloo's list price. cacheWrite
#                 only where Gloo publishes one: Anthropic models at their
#                 5m tier (the 1h tier is 2x input and never requested),
#                 OpenAI/Google/Qwen at `default`.
#                 NOT modeled: Gloo's long-context surcharges (2-5x above
#                 100K-272K prompt tokens on haiku-5.5, the GPTs, and
#                 grok-4.7), so very long prompts cost more than OpenCode's
#                 estimate shows.

let
  glooBase = "https://platform.ai.gloo.com/ai/v2";

  glooModels = [
    {
      id = "gloo-anthropic-claude-haiku-5.5";
      name = "Claude Haiku 5.5";
      api = "anthropic";
      contextWindow = 1000000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 0.1;
        output = 0.5;
        cacheRead = 0.01;
        cacheWrite = 0.125;
      };
    }
    {
      id = "gloo-anthropic-claude-sonnet-5.5";
      name = "Claude Sonnet 5.5";
      api = "anthropic";
      contextWindow = 1000000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 2.0;
        output = 10.0;
        cacheRead = 0.1;
        cacheWrite = 2.5;
      };
    }
    {
      id = "gloo-anthropic-claude-opus-5.5";
      name = "Claude Opus 5.5";
      api = "anthropic";
      contextWindow = 1000000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 4.0;
        output = 20.0;
        cacheRead = 0.2;
        cacheWrite = 5.0;
      };
    }
    {
      id = "gloo-openai-gpt-6.1-terra";
      name = "GPT-6.1 Terra";
      api = "openai";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 1.0;
        output = 5.0;
        cacheRead = 0.05;
        cacheWrite = 1.25;
      };
    }
    {
      id = "gloo-openai-gpt-6.1-sol";
      name = "GPT-6.1 Sol";
      api = "openai";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 2.0;
        output = 10.0;
        cacheRead = 0.1;
        cacheWrite = 2.5;
      };
    }
    {
      id = "gloo-openai-gpt-6-luna";
      name = "GPT-6 Luna";
      api = "openai";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "none"
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 0.1;
        output = 0.5;
        cacheRead = 0.01;
        cacheWrite = 0.125;
      };
    }
    {
      id = "gloo-openai-gpt-6.2-sol";
      name = "GPT-6.2 Sol";
      api = "openai";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 2.0;
        output = 10.0;
        cacheRead = 0.1;
        cacheWrite = 2.5;
      };
    }
    {
      id = "gloo-openai-gpt-6.3-astra";
      name = "GPT-6.3 Astra";
      api = "openai";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 8.0;
        output = 40.0;
        cacheRead = 0.4;
        cacheWrite = 10.0;
      };
    }
    {
      id = "gloo-minimax-m3";
      name = "MiniMax M3";
      api = "openai";
      contextWindow = 524288;
      maxTokens = 524288;
      vision = true;
      reasoning = true;
      effortLevels = [ "none" ];
      cost = {
        input = 0.3;
        output = 1.2;
        cacheRead = 0.06;
      };
    }
    {
      id = "gloo-deepseek-v4-pro";
      name = "DeepSeek V4 Pro";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 384000;
      vision = false;
      reasoning = true;
      effortLevels = [
        "none"
        "high"
        "xhigh"
      ];
      cost = {
        input = 1.333578;
        output = 2.567303;
        cacheRead = 0.126229;
      };
    }
    {
      id = "gloo-qwen-3-coder-next";
      name = "Qwen3 Coder Next 80B";
      api = "openai";
      contextWindow = 262144;
      maxTokens = 262144;
      vision = false;
      reasoning = false;
      effortLevels = [ ];
      cost = {
        input = 0.12;
        output = 0.8;
        cacheRead = 0.07;
      };
    }
    {
      id = "gloo-google-gemini-4-carbon";
      name = "Gemini 4 Carbon";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 65536;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
      ];
      cost = {
        input = 2.0;
        output = 10.0;
        cacheRead = 0.1;
        cacheWrite = 0.1875;
      };
    }
    {
      id = "gloo-google-gemini-4-neon";
      name = "Gemini 4 Neon";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 65536;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
      ];
      cost = {
        input = 3.0;
        output = 15.0;
        cacheRead = 0.15;
        cacheWrite = 0.08333;
      };
    }
    {
      id = "gloo-google-gemini-helium";
      name = "Gemini Helium";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 65536;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
      ];
      cost = {
        input = 1.5;
        output = 7.5;
        cacheRead = 0.075;
        cacheWrite = 1.5;
      };
    }
    {
      id = "gloo-qwen-4-max";
      name = "Qwen4 Max";
      api = "openai";
      contextWindow = 1000000;
      maxTokens = 131072;
      vision = true;
      reasoning = true;
      effortLevels = [
        "none"
        "low"
        "high"
        "xhigh"
      ];
      cost = {
        input = 1.425;
        output = 4.275;
        cacheRead = 0.07125;
        cacheWrite = 1.78125;
      };
    }
    {
      id = "gloo-xiaomi-mimo-v2.6-pro";
      name = "MiMo V2.6 Pro";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 131072;
      vision = true;
      reasoning = true;
      effortLevels = [ "none" ];
      cost = {
        input = 0.435;
        output = 0.87;
        cacheRead = 0.0036;
      };
    }
    {
      id = "gloo-z-ai-glm-5.3";
      name = "GLM-5.3";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 131072;
      vision = false;
      reasoning = true;
      effortLevels = [
        "low"
        "high"
        "max"
      ];
      cost = {
        input = 1.4;
        output = 4.4;
        cacheRead = 0.26;
      };
    }
    {
      id = "gloo-z-ai-glm-5.4";
      name = "GLM-5.4";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 131072;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "high"
        "max"
      ];
      cost = {
        input = 1.4;
        output = 4.4;
        cacheRead = 0.26;
      };
    }
    {
      id = "gloo-z-ai-glm-5.3-flash";
      name = "GLM-5.3 Flash";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 131072;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "high"
        "max"
      ];
      cost = {
        input = 0.075;
        output = 0.25;
        cacheRead = 0.015;
      };
    }
    {
      id = "gloo-kimi-k3";
      name = "Kimi K3";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 32768;
      vision = true;
      reasoning = true;
      effortLevels = [
        "none"
        "low"
        "high"
        "max"
      ];
      cost = {
        input = 3.0;
        output = 15.0;
        cacheRead = 0.3;
      };
    }
    {
      id = "gloo-xai-grok-4.7";
      name = "Grok 4.7";
      api = "openai";
      contextWindow = 200000;
      maxTokens = 131072;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
      ];
      cost = {
        input = 2.0;
        output = 6.0;
        cacheRead = 0.5;
      };
    }
    {
      id = "gloo-deepseek-v4.1-flash";
      name = "DeepSeek V4.1 Flash";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 384000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "none"
        "low"
        "high"
        "max"
      ];
      cost = {
        input = 0.21926;
        output = 0.845302;
        cacheRead = 0.011158;
      };
    }
    {
      id = "gloo-kimi-k3.1-pro";
      name = "Kimi K3.1 Pro";
      api = "openai";
      contextWindow = 1048576;
      maxTokens = 32768;
      vision = true;
      reasoning = true;
      effortLevels = [
        "none"
        "low"
        "high"
        "max"
      ];
      cost = {
        input = 0.253;
        output = 8.1;
        cacheRead = 0.18;
      };
    }
    {
      id = "gloo-anthropic-claude-fable-5.1";
      name = "Claude Fable 5.1";
      api = "openai";
      contextWindow = 1000000;
      maxTokens = 128000;
      vision = true;
      reasoning = true;
      effortLevels = [
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      cost = {
        input = 10.0;
        output = 50.0;
        cacheRead = 0.25;
        cacheWrite = 12.5;
      };
    }
  ];

  # ── OpenCode adapter ─────────────────────────────────────────────
  # `providers` blocks in OpenCode's V2 config shape, one per Gloo
  # endpoint. modules/opencode.nix writes them to /etc/opencode/opencode.json.
  apiKey = "{env:GLOO_API_KEY}";

  # OpenCode builds a model's effort variants from capabilities.reasoning;
  # `supported = true` on its own yields none. Gloo's "none" is the off
  # switch rather than an effort level, which OpenCode models as `toggle`.
  # OpenCode 2.6.6 does not turn `toggle` into a selectable `none` variant
  # on the openai-compatible package (models whose only level is "none" get
  # no variants at all). An explicit `variants` entry with
  # settings.reasoningEffort = "none" does work, but on kimi-k3.1-pro it
  # makes the model emit its reasoning as the answer, so it is not offered.
  openCodeReasoning =
    m:
    if !m.reasoning then
      { supported = false; }
    else
      {
        supported = true;
      }
      // (if builtins.elem "none" m.effortLevels then { toggle = true; } else { })
      // (
        let
          levels = builtins.filter (level: level != "none") m.effortLevels;
        in
        if levels == [ ] then { } else { effort = levels; }
      );

  openCodeModel = m: {
    name = "${m.name} (Gloo)";
    capabilities = {
      tools = true;
      input =
        if m.vision then
          [
            "text"
            "image"
          ]
        else
          [ "text" ];
      output = [ "text" ];
      temperature = true;
      reasoning = openCodeReasoning m;
    };
    cost = {
      inherit (m.cost) input output;
      cache = {
        read = m.cost.cacheRead;
      }
      // (if m.cost ? cacheWrite then { write = m.cost.cacheWrite; } else { });
    };
    limit = {
      context = m.contextWindow;
      output = m.maxTokens;
    };
  };

  modelsOn =
    api:
    builtins.listToAttrs (
      map (m: {
        name = m.id;
        value = openCodeModel m;
      }) (builtins.filter (m: m.api == api) glooModels)
    );
in
{
  inherit glooBase glooModels;

  glooOpenCodeProviders = {
    gloo-claude = {
      name = "Gloo AI (Claude)";
      package = "@opencode/ai/providers/anthropic";
      settings = {
        baseURL = "${glooBase}/direct/anthropic/v1";
        inherit apiKey;
      };
      # Gloo's Anthropic endpoint takes the key as a bearer token.
      headers.Authorization = "Bearer ${apiKey}";
      models = modelsOn "anthropic";
    };
    gloo-other = {
      name = "Gloo AI (other models)";
      package = "@opencode/ai/providers/openai-compatible";
      settings = {
        baseURL = "${glooBase}/direct";
        inherit apiKey;
      };
      models = modelsOn "openai";
    };
  };
}
