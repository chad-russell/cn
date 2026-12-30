# Hermes routing policy. The model catalog is shared with OpenCode.
{ lib }:
let
  models = import ../../../lib/models.nix;
  fastModel = {
    provider = "zai-coding";
    model = "glm-5.3-flash";
    reasoning_effort = "none";
  };
in
{
  # Custom providers in the MODERN v12+ `providers:` DICT shape (keyed
  # by provider id), NOT the legacy `custom_providers:` list.
  #
  # WHY (2026-09-07 incident — "Provider authentication failed"):
  # Hermes 0.21.0 runs a v11→v12 config migration that converts a
  # `custom_providers` LIST into a `providers` DICT and pops the list
  # (config_migrations.py:_migrate_to_12). The NixOS module deep-merges
  # our declared settings into config.yaml on every switch
  # (hermes-agent nix/configMergeScript.nix). When Nix declared the
  # legacy LIST, the module's merge and Hermes' own migration fought:
  # a switch left `providers:` holding LIST content, which the runtime
  # reader (config_providers.providers_dict_to_custom_providers) rejects
  # because it requires a dict — so zai-coding AND gloo silently vanished
  # ("Unknown provider 'zai-coding'") and every request, including all
  # auxiliary slots, failed provider auth with the fallback also failing.
  # Declaring the dict form directly makes the NixOS merge and the Hermes
  # migration agree on ONE shape; verified idempotent under a full
  # v0→current migration pass, so it cannot regress on a future
  # switch/restart. Runtime still reads a list view via
  # get_compatible_custom_providers(). Modern entries use `api:` for the
  # base URL (not `base_url:`); an explicit `enabled = false` hides a
  # provider from the picker/resolver/doctor (is_provider_enabled).
  providers = {
    # Disable the built-in zai provider so it doesn't shadow the
    # zai-coding custom provider. The built-in zai auto-detects ZAI keys
    # in env vars (GLM_API_KEY, ZAI_API_KEY, Z_AI_API_KEY) and would
    # re-seed itself in auth.json on every restart. Using ZAI_CODING_KEY
    # avoids this, and this flag suppresses any stale state.
    zai.enabled = false;

    zai-coding = {
      api = "https://api.z.ai/api/coding/paas/v4";
      key_env = "ZAI_CODING_KEY";
    };

    # Work-only provider (employer-paid). Direct to Gloo's platform —
    # the self-hosted gloo proxy on bees is retired. Model IDs carry
    # the gloo- prefix on the platform API. Never use for personal
    # tasks; Z.AI (zai-coding) is the personal default.
    # Shared catalog lives in lib/models.nix.
    gloo = {
      api = models.glooBase;
      key_env = "GLOO_API_KEY";
      discover_models = false;
      # Per-model vision flags. agent/image_routing.py (branch 2b) reads
      # providers.<name>.models.<model>.supports_vision: when a
      # multimodal gloo model is the main model, images attach to it
      # natively instead of detouring through the auxiliary vision
      # pipeline.
      models = builtins.listToAttrs (
        map (m: {
          name = m.id;
          value = lib.optionalAttrs m.vision { supports_vision = true; };
        }) models.glooModels
      );
    };
  };
  model = {
    provider = "zai-coding";
    default = "glm-5.3";
  };
  # Context compression (summarization). glm-5.3-flash on the Z.AI
  # coding subscription: free, 1M context, thinking disabled for speed.
  # Replaced openrouter/qwen3.7-flash 2026-08-27 — zero personal spend.
  auxiliary.compression = fastModel;
  # Auxiliary vision model: fallback for image analysis whenever the
  # main model lacks vision (e.g. glm-5.3 on zai-coding is text-only).
  # glm-5.3-flash is natively multimodal and the coding endpoint
  # accepts images on it (verified 2026-08-27: correct descriptions of
  # a red-circle/blue-square test image, ~1.6s, with and without
  # thinking). Replaced gloo-google-gemini-3.5-flash — vision is now
  # fully on the personal subscription, no employer-platform usage.
  auxiliary.vision = fastModel;
  # Title generation: trivial text task, fires every session — cheap
  # slot on the subscription, thinking off.
  auxiliary.title_generation = fastModel;
  # Fast aux slots on the subscription (thinking off):
  #   approval             — dangerous-command classifier (reliability matters)
  #   mcp                  — tool dispatch
  #   memory_query_rewrite — 8s timeout demands a fast model
  # (auxiliary.web_extract and auxiliary.skills_hub dropped in v1.0.0 —
  # upstream no longer uses an auxiliary LLM for them.)
  auxiliary.approval = fastModel;
  auxiliary.mcp = fastModel;
  auxiliary.memory_query_rewrite = fastModel;
  # Fallback chain when the primary fails (rate limit, overload, auth,
  # connection). MUST be top-level `fallback_providers` — hermes reads
  # ONLY that key (hermes_cli/fallback_config.py::get_fallback_chain);
  # a nested model.fallback is silently ignored. Found 2026-09-08: the
  # previous `model.fallback` declaration was dead config and bee ran
  # with NO effective fallback. Pruned on switch (see activation script).
  # Hop 1: same Z.AI subscription (free, absorbs soft rate limits).
  # Hop 2: OpenAI Codex subscription (company-given, ChatGPT OAuth
  # credential in auth.json — verified `hermes auth status openai-codex`).
  # Genuinely cross-provider: covers a full Z.AI outage. gpt-6.1-sol is
  # upstream v1.0.0's recommended Codex replacement for retired gpt-5.5
  # (hermes_cli/model_retirement.py + config_migrations.py; gpt-6.2-sol
  # requires account-level discovery and is not enabled on all plans).
  # Fires only on failure-class errors; primary is restored automatically
  # next turn.
  fallback_providers = [
    {
      provider = "zai-coding";
      model = "glm-5.3-flash";
    }
    {
      provider = "openai-codex";
      model = "gpt-6.1-sol";
    }
  ];
  # Pull-based access to the Codex subscription: `/model gpt` in any
  # session (session-scoped; `--global` to persist) routes to gpt-6.1-sol
  # on the OAuth provider (replaced retired gpt-5.5 per v1.0.0
  # model_retirement.py). Other catalog slugs (`gpt-6-sol`, `gpt-6-luna`,
  # `gpt-6.2-sol` if entitled, ...) resolve natively once the provider is
  # active. User aliases shadow builtins, so this pins `gpt` to the Codex
  # OAuth path rather than the API-key path we have no key for. Agentic
  # coding stays on the codex CLI (see the codex skill) — this alias is
  # for pulling extra reasoning into a normal session, not delegation.
  model_aliases.gpt = {
    provider = "openai-codex";
    model = "gpt-6.1-sol";
  };
}
