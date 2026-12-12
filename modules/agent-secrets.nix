# ── Shared Agent & Provider Secrets ─────────────────────────────────
#
# User-readable agenix secrets for coding harnesses (T3 Code, OpenCode,
# Codex, Claude Code, dsh) and zsh shells on bee, bees, and think.
# Env files hold a single `KEY=value` line; owner crussell (0400) lets
# systemd user units (t3code-nix.service), desktop launchers (think's
# t3code wrapper), and /etc/zshenv read them directly from /run/agenix
# (tmpfs, never persistent disk). System services (dsh-web, tastyquant)
# run as root and still read them cleanly.
#
# `forgejo-cli-keys` holds `fj`'s `keys.json` (`git.crussell.io` + `:2222`
# SSH alias) and is materialized as a regular 0600 file at
# `~/.local/share/forgejo-cli/keys.json` so both native T3 Code / `fj` and
# bubblebox-sandboxed `fj` (which does not bind `/run/agenix.d`) can read it.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  crussellHome = config.users.users.crussell.home;
  crussellGroup = config.users.users.crussell.group;
  userSecret = file: {
    inherit file;
    owner = "crussell";
    mode = "0400";
  };
in
{
  options.homelab.agentSecrets.exportToZshenv = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Export shared provider + Forgejo tokens into every crussell zsh shell via /etc/zshenv. Disable on hosts that inject secrets per-tool via bubblebox [[secrets]].";
  };

  config = {
    age.secrets = {
      zai-api-key = userSecret ../secrets/zai-api-key.age;
      gloo-api-key = userSecret ../secrets/gloo-api-key.age;
      openrouter-api-key = userSecret ../secrets/openrouter-api-key.age;
      forgejo-token = userSecret ../secrets/forgejo-token.age;
      forgejo-cli-keys = userSecret ../secrets/forgejo-cli-keys.age;
      cloudflare-lab-token = userSecret ../secrets/cloudflare-lab-token.age;
    };

    # Materialize ~/.local/share/forgejo-cli/keys.json from agenix so T3 Code's
    # Forgejo provider (`fj`) recognizes git.crussell.io on every host (bee,
    # bees, think) without manual per-host login state.
    system.activationScripts.forgejo-cli-keys = lib.stringAfter [ "users" "agenix" "agenixInstall" ] ''
      src=${lib.escapeShellArg config.age.secrets.forgejo-cli-keys.path}
      home_dir=${lib.escapeShellArg crussellHome}
      dir="$home_dir/.local/share/forgejo-cli"
      dst="$dir/keys.json"
      if [ -r "$src" ] && id -u crussell >/dev/null 2>&1 && [ -d "$home_dir" ]; then
        ${pkgs.util-linux}/bin/runuser -u crussell -- ${pkgs.coreutils}/bin/mkdir -p "$dir"
        ${pkgs.coreutils}/bin/chmod 0700 "$dir"
        if [ -L "$dst" ] || [ ! -f "$dst" ] || ! ${pkgs.diffutils}/bin/cmp -s "$src" "$dst"; then
          tmp="$dst.tmp.$$"
          ${pkgs.coreutils}/bin/install -m 0600 -o crussell -g ${lib.escapeShellArg crussellGroup} "$src" "$tmp"
          ${pkgs.coreutils}/bin/mv -f "$tmp" "$dst"
        fi
      fi
    '';

    # Load the four shared secrets in every zsh invocation for crussell
    # on hosts with exportToZshenv = true (servers). Disabled on think, where
    # bubblebox [[secrets]] decrypts them into $XDG_RUNTIME_DIR/bubblebox/secrets
    # and coding harnesses / AppImage launchers load them per-process.
    # Never `set -eu` here — options leak into NixOS's /etc/zshrc.
    environment.etc."zshenv".text = lib.mkIf config.homelab.agentSecrets.exportToZshenv ''
      if [ "$USER" = "crussell" ]; then
        [ -z "''${ZHIPU_API_KEY:-}" ]      && [ -r /run/agenix/zai-api-key ]        && { set -a; . /run/agenix/zai-api-key; set +a; }
        [ -z "''${OPENROUTER_API_KEY:-}" ] && [ -r /run/agenix/openrouter-api-key ] && { set -a; . /run/agenix/openrouter-api-key; set +a; }
        [ -z "''${GLOO_API_KEY:-}" ]       && [ -r /run/agenix/gloo-api-key ]       && { set -a; . /run/agenix/gloo-api-key; set +a; }
        [ -z "''${FORGEJO_TOKEN:-}" ]      && [ -r /run/agenix/forgejo-token ]      && { set -a; . /run/agenix/forgejo-token; set +a; }
        [ -z "''${CLOUDFLARE_API_TOKEN:-}" ] && [ -r /run/agenix/cloudflare-lab-token ] && { set -a; . /run/agenix/cloudflare-lab-token; set +a; }
      fi
    '';
  };
}
