# ~/.zshenv — read first by every zsh (managed by bubblebox on think).
# Keep it to environment/PATH only (no interactive stuff here).

# Host $HOME is shared with the toolbox; user-local bins if present.
typeset -U path  # dedupe PATH
path=(
  $HOME/.local/bin
  $HOME/.cargo/bin
  $path
)

# Editor and pager defaults.
export EDITOR=nvim
export VISUAL=nvim
export PAGER=bat
export LESS='-R -F -X'

# zoxide data dir
export _ZO_DATA_DIR="$HOME/.local/share/zoxide"
export _ZO_ECHO=1
export _ZO_EXCLUDE_DIRS="$HOME/.cache:$HOME/tmp"

# Cursor (applies to GUI apps that read it, harmless in shells)
export XCURSOR_SIZE=24

# Suppress GTK/Qt noise for CLI tools
export GIO_EXTRA_MODULES=

# Provider + Forgejo secrets (ZHIPU_API_KEY, OPENROUTER_API_KEY, GLOO_API_KEY,
# FORGEJO_TOKEN) are NOT exported globally in shells on think: bubblebox
# [[secrets]] decrypts them into $XDG_RUNTIME_DIR/bubblebox/secrets/ and only
# coding harnesses (wrapped by modules/ai-harnesses.nix) and desktop launchers
# (~/.local/bin/t3code, ~/.local/bin/orca-desktop) load them per-process.

. "$HOME/.cargo/env"
