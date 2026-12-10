# ── Shared Agent & Provider Secrets ─────────────────────────────────
#
# User-readable agenix env files for coding harnesses (T3 Code, OpenCode,
# Codex, Claude Code, dsh) and zsh shells on bee, bees, and think.
# Each file holds a single `KEY=value` line; owner crussell (0400) lets
# systemd user units (t3code-nix.service), desktop launchers (think's
# t3code wrapper), and /etc/zshenv read them directly from /run/agenix
# (tmpfs, never persistent disk). System services (dsh-web, tastyquant)
# run as root and still read them cleanly.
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

  # Load the four shared secrets in every zsh invocation for crussell
  # across bee, bees, and think without invoking `age` or managing a
  # tmpfs cache. Pre-existing env vars are left untouched.
  # Never `set -eu` here — options leak into NixOS's /etc/zshrc.
  environment.etc."zshenv".text = ''
    if [ "$USER" = "crussell" ]; then
      [ -z "''${ZHIPU_API_KEY:-}" ]      && [ -r /run/agenix/zai-api-key ]        && { set -a; . /run/agenix/zai-api-key; set +a; }
      [ -z "''${OPENROUTER_API_KEY:-}" ] && [ -r /run/agenix/openrouter-api-key ] && { set -a; . /run/agenix/openrouter-api-key; set +a; }
      [ -z "''${GLOO_API_KEY:-}" ]       && [ -r /run/agenix/gloo-api-key ]       && { set -a; . /run/agenix/gloo-api-key; set +a; }
      [ -z "''${FORGEJO_TOKEN:-}" ]      && [ -r /run/agenix/forgejo-token ]      && { set -a; . /run/agenix/forgejo-token; set +a; }
    fi
  '';
}
