# ~/.zshrc — interactive zsh config for crussell on bubblebox servers (bee, bees).
# System-wide history, completion, autosuggestions, and syntax-highlighting come
# from /etc/zshrc (modules/server-shell.nix); personal prompt, keybindings,
# aliases, and helper functions live here.

# ---- Vi keymap ---------------------------------------------------------
bindkey -v

# ---- fzf history widget (Ctrl+R) ---------------------------------------
# Single source of truth: modules/fzf-history-widget.zsh (installed by NixOS
# to /etc/zsh/fzf-history-widget.zsh).
if [ -r /etc/zsh/fzf-history-widget.zsh ]; then
  source /etc/zsh/fzf-history-widget.zsh
fi
if (( $+widgets[fzf-history-widget] )); then
  bindkey -M vicmd '^R' fzf-history-widget
fi

# ---- Keybindings -------------------------------------------------------
bindkey '^F' autosuggest-accept
bindkey '^[[C' autosuggest-accept
bindkey '^P' up-line-or-history
bindkey '^N' down-line-or-history

# ---- History search ----------------------------------------------------
alias -- hist='history 1'

hgrep() {
  history 1 | command grep --color=auto "$@"
}

# ---- Custom functions --------------------------------------------------
mkcd() {
  mkdir -p "$1"
  builtin cd "$1"
}

killport() {
  lsof -ti:"$1" | xargs -r kill -9
}

# ---- Shell aliases -----------------------------------------------------
alias e='eza'
alias el='eza -alF'
alias ll='eza -l --icons'
alias la='eza -la --icons'
alias cd='z'
alias v='vim'
alias vi='vim'

# ---- Oh My Posh prompt -------------------------------------------------
if [ "$TERM" != dumb ] && command -v oh-my-posh >/dev/null 2>&1; then
  # --strict: resolve the executable through PATH at prompt time. oh-my-posh is
  # a bubblebox package, and `init` runs INSIDE its sandbox — without --strict
  # it bakes the sandbox-internal path (/usr/bin/oh-my-posh) into the init
  # script, which doesn't exist on the host. --strict emits a bare
  # PATH-resolvable name instead (the ~/.local/bin wrapper).
  eval "$(oh-my-posh init zsh --strict --config "${XDG_CONFIG_HOME:-$HOME/.config}/oh-my-posh.json")"
fi

# ---- Zoxide (smart cd) -------------------------------------------------
if command -v zoxide >/dev/null 2>&1; then
  eval "$(zoxide init zsh)"
fi
