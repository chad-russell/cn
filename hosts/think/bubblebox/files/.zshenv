# /usr/share/dev-shell/.zshenv — read first by every zsh.
# Keep it to environment/PATH only (no interactive stuff here).

# Host $HOME is shared with the toolbox; user-local bins if present.
typeset -U path  # dedupe PATH
path=(
  $HOME/.local/bin
  $HOME/.cargo/bin
  $path
)

# fnm-managed node/npm on PATH. fnm env wires the current node version in.
# (Sourced in .zshrc; here we only export the stable bits.)
export EDITOR=nvim
export VISUAL=nvim
export PAGER=bat
export LESS='-R -F -X'

# zoxide data dir
export _ZO_DATA_DIR="$HOME/.local/share/zoxide"
export _ZO_ECHO=1
export _ZO_EXCLUDE_DIRS="$HOME/.cache:$HOME/tmp"

# Cursor (kept from old config; applies to GUI apps that read it, harmless here)
export XCURSOR_SIZE=24

# Suppress GTK/Qt noise for CLI tools
export GIO_EXTRA_MODULES=

# ── Secrets → shell env (agenix) ──────────────────────────────────────
# /etc/zshenv (modules/agent-secrets.nix) already loads these from
# /run/agenix/* on NixOS; these guards are an idempotent fallback when
# /etc/zshenv was skipped (e.g. zsh -f). Silent and non-fatal when absent;
# pre-existing env vars are left untouched.
#
# Currently sourced secrets (matches modules/agent-secrets.nix):
#   zai-api-key        → ZHIPU_API_KEY
#   openrouter-api-key → OPENROUTER_API_KEY
#   gloo-api-key       → GLOO_API_KEY
#   forgejo-token      → FORGEJO_TOKEN
#
# NOTE: this only covers shells + their children. GUI apps launched directly
#       by the desktop session don't read .zshenv — ~/.local/bin/t3code
#       sources these same /run/agenix files before exec'ing the AppImage.
[ -z "${ZHIPU_API_KEY:-}" ]      && [ -r /run/agenix/zai-api-key ]        && { set -a; . /run/agenix/zai-api-key; set +a; }
[ -z "${OPENROUTER_API_KEY:-}" ] && [ -r /run/agenix/openrouter-api-key ] && { set -a; . /run/agenix/openrouter-api-key; set +a; }
[ -z "${GLOO_API_KEY:-}" ]       && [ -r /run/agenix/gloo-api-key ]       && { set -a; . /run/agenix/gloo-api-key; set +a; }
[ -z "${FORGEJO_TOKEN:-}" ]      && [ -r /run/agenix/forgejo-token ]      && { set -a; . /run/agenix/forgejo-token; set +a; }

. "$HOME/.cargo/env"
