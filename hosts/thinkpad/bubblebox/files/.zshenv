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
# Prefer NixOS agenix files in /run/agenix (modules/agent-secrets.nix,
# owner crussell, tmpfs-backed). Fall back to decrypting the same .age
# files into $XDG_RUNTIME_DIR/cn-secrets.env on non-NixOS (Bluefin
# rollback). Silent and non-fatal when absent; pre-existing env vars are
# left untouched.
#
# Currently sourced secrets (matches modules/server-shell.nix):
#   zai-api-key        → ZHIPU_API_KEY
#   openrouter-api-key → OPENROUTER_API_KEY
#   gloo-api-key       → GLOO_API_KEY
#   forgejo-token      → FORGEJO_TOKEN
#
# NOTE: this only covers shells + their children. GUI apps launched directly
#       by the compositor don't read .zshenv — ~/.local/bin/t3code sources
#       these same /run/agenix files (with cn-secrets.env fallback) before
#       exec'ing the AppImage.
[ -z "${ZHIPU_API_KEY:-}" ]      && [ -r /run/agenix/zai-api-key ]        && { set -a; . /run/agenix/zai-api-key; set +a; }
[ -z "${OPENROUTER_API_KEY:-}" ] && [ -r /run/agenix/openrouter-api-key ] && { set -a; . /run/agenix/openrouter-api-key; set +a; }
[ -z "${GLOO_API_KEY:-}" ]       && [ -r /run/agenix/gloo-api-key ]       && { set -a; . /run/agenix/gloo-api-key; set +a; }
[ -z "${FORGEJO_TOKEN:-}" ]      && [ -r /run/agenix/forgejo-token ]      && { set -a; . /run/agenix/forgejo-token; set +a; }

if [ -z "${ZHIPU_API_KEY:-}" ] || [ -z "${OPENROUTER_API_KEY:-}" ] || [ -z "${GLOO_API_KEY:-}" ] || [ -z "${FORGEJO_TOKEN:-}" ]; then
  _cn_secrets_cache="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/cn-secrets.env"
  if [ ! -f "$_cn_secrets_cache" ] \
     && [ -f "$HOME/.config/age/key.txt" ] \
     && [ -f "$HOME/Code/cn/secrets/zai-api-key.age" ] \
     && command -v age >/dev/null 2>&1; then
    : >"$_cn_secrets_cache".tmp
    chmod 600 "$_cn_secrets_cache".tmp
    for _age_src in \
        "$HOME/Code/cn/secrets/zai-api-key.age" \
        "$HOME/Code/cn/secrets/openrouter-api-key.age" \
        "$HOME/Code/cn/secrets/gloo-api-key.age" \
        "$HOME/Code/cn/secrets/forgejo-token.age"; do
      [ -f "$_age_src" ] || continue
      if age -d -i "$HOME/.config/age/key.txt" "$_age_src" 2>/dev/null >>"$_cn_secrets_cache".tmp; then
        : # appended
      fi
    done
    if [ -s "$_cn_secrets_cache".tmp ]; then
      mv "$_cn_secrets_cache".tmp "$_cn_secrets_cache"
    else
      rm -f "$_cn_secrets_cache".tmp
    fi
    unset _age_src
  fi
  if [ -f "$_cn_secrets_cache" ]; then
    set -a; . "$_cn_secrets_cache"; set +a
  fi
  unset _cn_secrets_cache
fi

. "$HOME/.cargo/env"
