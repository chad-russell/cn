# ── Gloo model catalog: single source of truth ──────────────────────
#
# Employer-paid Gloo platform (WORK ONLY — never for personal tasks).
# Direct to platform.ai.gloo.com; the self-hosted proxy on bees is retired.
# /models returns 403 on the platform API, so the catalog is hand-declared
# here and consumed by both:
#   - modules/dsh.nix        (derives input = [ "text" "image" ] when vision)
#   - hosts/bee/hermes.nix   (derives supports_vision = true when vision)
#
# contextWindow/maxTokens are advisory sizing sourced from 9router /v1/models
# capabilities and pi-ai's pinned OpenRouter catalog where an exact vendor ID
# match exists; sensible defaults otherwise.
#
# 2026-10-01 verification against platform.ai.gloo.com:
#   - opus/sonnet -> 5.5, gpt-5.x -> 6 (astra/luna/sol): all HTTP 200.
#   - Vision flags verified via 9router capabilities, pi-ai's pinned
#     OpenRouter catalog, and live tiny-image probes (haiku-4.5 and
#     mistral-large-3 answered live).
#   - qwen-3.7-max and qwen-3-coder retired ("model is not available") and
#     replaced by qwen-3.8-max (vision) and qwen-3.8-flash (text).

{
  glooBase = "https://platform.ai.gloo.com/ai/v2";

  glooModels = [
    {
      id = "gloo-anthropic-claude-opus-5.5";
      contextWindow = 1000000;
      maxTokens = 128000;
      vision = true;
    }
    {
      id = "gloo-anthropic-claude-sonnet-5.5";
      contextWindow = 1000000;
      maxTokens = 128000;
      vision = true;
    }
    {
      id = "gloo-anthropic-claude-haiku-4.5";
      contextWindow = 200000;
      maxTokens = 64000;
      vision = true;
    }
    {
      id = "gloo-openai-gpt-6-astra";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
    }
    {
      id = "gloo-openai-gpt-6-luna";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
    }
    {
      id = "gloo-openai-gpt-6-sol";
      contextWindow = 1050000;
      maxTokens = 128000;
      vision = true;
    }
    {
      id = "gloo-google-gemini-3.5-flash";
      contextWindow = 1048576;
      maxTokens = 65536;
      vision = true;
    }
    {
      id = "gloo-google-gemini-3.1-pro";
      contextWindow = 1048576;
      maxTokens = 65536;
      vision = true;
    }
    {
      id = "gloo-google-gemini-2.5-pro";
      contextWindow = 1048576;
      maxTokens = 65536;
      vision = true;
    }
    {
      id = "gloo-deepseek-v4-pro";
      contextWindow = 1048576;
      maxTokens = 384000;
      vision = false;
    }
    {
      id = "gloo-deepseek-v4-flash";
      contextWindow = 1048575;
      maxTokens = 4096;
      vision = false;
    }
    {
      id = "gloo-xai-grok-4.5";
      contextWindow = 500000;
      maxTokens = 4096;
      vision = true;
    }
    {
      id = "gloo-qwen-3.8-max";
      contextWindow = 1000000;
      maxTokens = 65536;
      vision = true;
    }
    {
      id = "gloo-qwen-3.8-flash";
      contextWindow = 262144;
      maxTokens = 64000;
      vision = false;
    }
    {
      id = "gloo-kimi-k3";
      contextWindow = 1048576;
      maxTokens = 131072;
      vision = true;
    }
    {
      id = "gloo-z-ai-glm-5.2";
      contextWindow = 1048576;
      maxTokens = 131072;
      vision = false;
    }
    {
      id = "gloo-minimax-m3";
      contextWindow = 524288;
      maxTokens = 512000;
      vision = true;
    }
    {
      id = "gloo-mistral-large-3";
      contextWindow = 262144;
      maxTokens = 4096;
      vision = true;
    }
  ];
}
