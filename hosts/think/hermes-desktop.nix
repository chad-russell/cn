# ── think: Hermes Desktop (Electron app) ──────────────────────────────
#
# The redesigned Hermes Desktop that upstream shipped with v1.0 ("The
# Olympus Release"). It is a client for the agent on bee: chats, terminals
# and file operations run against whichever machine the app is connected
# to, and bee is the only Hermes with a brain (single-brain doctrine, see
# hosts/bee/hermes.nix). Connecting it is an in-app step — README.md,
# "Hermes Desktop".
#
# WHAT THIS INSTALLS. The upstream flake's `desktop` package: an Electron
# shell around the same Nix-built `hermes` that bee's gateway runs, taken
# from the same flake input (flake.nix pins both to one rev). The wrapper
# points the app at that binary with HERMES_DESKTOP_HERMES, so nothing is
# downloaded or built on first launch and there is no managed checkout
# under ~/.hermes to drift.
#
# WHY THE SYSTEM PROFILE, AND NOT bubblebox OR home-manager:
#   - bubblebox: its launchers (~/.local/bin/{t3code,physcad}) exist for
#     payloads that self-update OUTSIDE the store. This one is a store
#     path; it updates the way every other NixOS package here does.
#   - home-manager: not used anywhere in this flake, so bubblebox stays
#     the sole owner of the user layer (configuration.nix header).
#   - the upstream NixOS module: it runs the gateway service and does not
#     offer the desktop; the Home Manager module's desktop.enable only
#     adds the package. This is that, on the system profile.
#
# The package ships its own XDG launcher (com.nousresearch.hermes.desktop,
# `Name=Hermes`) and icon, so GNOME picks it up from the system profile —
# no bubblebox [[files]] entry, and nothing to go stale in
# ~/.local/share/icons/hicolor.
#
# WHAT THE LAUNCHER STRIPS. Until the app is pointed at bee it runs its
# own LOCAL backend, and with nothing configured Hermes' provider ladder
# falls through to OpenRouter and takes OPENROUTER_API_KEY from the
# environment. /etc/zshenv exports the four shared agent secrets from
# modules/agent-secrets.nix into every zsh invocation on this host, so
# launched from a terminal the local backend would inherit
# OPENROUTER_API_KEY and become a working, billable agent with its own
# sessions, on a laptop that is supposed to have none. A menu launch has
# no such env, which is why this is a rule and not a launch-time
# convention: the wrapper unsets all four before Electron starts, and the
# backend inherits the cleaned environment. bee's agent is untouched — it
# runs on bee, from bee's own environment.
#
# WHAT IS DELIBERATELY NOT SET:
#   - `hermes` on PATH. The app finds its backend by absolute path. (bee
#     exports the CLI because the SSH connection kind needs it THERE.)
#   - HERMES_DESKTOP_REMOTE_URL / _TOKEN. That pair is the non-interactive
#     path: it is session-token auth only, both variables must be set, and
#     it makes the Machines panel read-only. bee's API uses username/
#     password sign-in, which is entered once in the app and saved.
#   - HERMES_HOME. The app uses ~/.hermes like any other install; there is
#     no Hermes service here whose state directory it should share.
#
# The app's own update prompts do not apply: `hermes update` refuses on a
# Nix install. Bump the hermes-agent input in flake.nix instead — the same
# bump moves bee's gateway.

{ pkgs, hermes-agent, ... }:

{
  environment.systemPackages = [
    (hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.desktop.override {
      # Keep in step with modules/agent-secrets.nix. `extraRun` (not
      # `extraEnv`): makeWrapper runs each line in the wrapper shell at
      # start, which is what an unset needs; --set would only add values.
      extraRun = [ "unset OPENROUTER_API_KEY ZHIPU_API_KEY GLOO_API_KEY FORGEJO_TOKEN" ];
    })
  ];
}
