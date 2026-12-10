# ── Shared Agent & Provider Secrets ─────────────────────────────────
#
# User-readable agenix env files for coding harnesses (T3 Code, OpenCode,
# Codex, Claude Code, dsh) and login shells on bee, bees, and think.
# Each file holds a single `KEY=value` line; owner crussell (0400) lets
# systemd user units (t3code-nix.service) and desktop launchers (think's
# t3code wrapper) read them directly from /run/agenix (tmpfs, never
# persistent disk). System services (dsh-web, tastyquant) run as root and
# still read them cleanly.
{ ... }:

let
  userSecret = file: {
    inherit file;
    owner = "crussell";
    mode = "0400";
  };
in {
  age.secrets = {
    zai-api-key = userSecret ../secrets/zai-api-key.age;
    gloo-api-key = userSecret ../secrets/gloo-api-key.age;
    openrouter-api-key = userSecret ../secrets/openrouter-api-key.age;
    forgejo-token = userSecret ../secrets/forgejo-token.age;
  };
}
