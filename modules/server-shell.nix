# ── Server Shell Configuration ─────────────────────────────────────
#
# Shared zsh + CLI tools for all server hosts.
# Derived from the thinkpad zsh setup but without GUI/desktop specifics.
# Imported by base-server.nix so all k* machines get it automatically.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  ohMyPoshConfig = ../hosts/bubblebox-shared/files/.config/oh-my-posh.json;
  hasBubblebox = config.services.homelab-bubblebox.enable;
in
{
  # ── Shell ────────────────────────────────────────────────────────
  programs.zsh.enable = true;

  users.users.crussell.shell = pkgs.zsh;

  # Install the shared Ctrl+R widget so bubblebox-managed ~/.zshrc sources the
  # same single source of truth as hosts/think/configuration.nix.
  environment.etc."zsh/fzf-history-widget.zsh".source = ./fzf-history-widget.zsh;

  # Default editor (vim is installed via modules/base-server.nix)
  environment.variables = {
    EDITOR = "vim";
    VISUAL = "vim";
  };

  # ── CLI packages ─────────────────────────────────────────────────
  environment.systemPackages =
    (with pkgs; [
      fd
      ghostty.terminfo
      tea # Gitea/Forgejo CLI (PRs, issues) — login "glen", FORGEJO_TOKEN
    ])
    # On bee/bees, oh-my-posh, fzf, zoxide, age, eza, and bat come from
    # bubblebox (hosts/bubblebox-shared/ + hosts/server-bubblebox/); keep them
    # native on minimal appliances (nas, gateway) without bubblebox.
    ++ lib.optionals (!hasBubblebox) (
      with pkgs;
      [
        oh-my-posh
        fzf
        zoxide
        age
        eza
        bat
      ]
    );

  # ── Zsh system config ────────────────────────────────────────────
  # On bubblebox servers (bee, bees), crussell's personal prompt, keybindings,
  # aliases, and functions live in hosts/server-bubblebox/files/.zshrc; keep
  # system-wide history, autosuggestions, and syntax-highlighting here, and keep
  # the full system-wide interactiveShellInit + promptInit on non-bubblebox
  # appliances (nas, gateway).
  programs.zsh = {
    autosuggestions.enable = true;
    syntaxHighlighting.enable = true;

    histSize = 100000;
    histFile = "$HOME/.local/state/zsh/history";

    setOptions = [
      "HIST_SAVE_NO_DUPS"
      "HIST_IGNORE_DUPS"
      "HIST_IGNORE_SPACE"
      "SHARE_HISTORY"
      "EXTENDED_HISTORY"
      "HIST_EXPIRE_DUPS_FIRST"
    ];

    promptInit = lib.mkIf (!hasBubblebox) ''
      # -- Oh My Posh prompt --
      if command -v oh-my-posh &>/dev/null; then
        eval "$(oh-my-posh init zsh --config ${ohMyPoshConfig})"
      fi
    '';

    interactiveShellInit = lib.mkIf (!hasBubblebox) ''
      # -- Vi keymap --
      bindkey -v

      # -- fzf-history-widget (Ctrl+R) --
      ${builtins.readFile ./fzf-history-widget.zsh}
      bindkey -M vicmd '^R' fzf-history-widget

      # -- Keybindings --
      bindkey '^F' autosuggest-accept
      bindkey '^[[C' autosuggest-accept
      bindkey '^P' up-line-or-history
      bindkey '^N' down-line-or-history

      # -- History search aliases --
      alias -- hist='history 1'

      hgrep() {
        history 1 | command grep --color=auto "$@"
      }

      # -- Custom functions --
      mkcd() {
        mkdir -p $1
        cd $1
      }

      killport() {
        lsof -ti:$1 | xargs kill -9
      }

      # -- Shell aliases --
      alias e='eza'
      alias el='eza -alF'
      alias ll='eza -l --icons'
      alias la='eza -la --icons'
      alias cd='z'
      alias v='vim'
      alias vi='vim'

      # -- Zoxide init --
      if command -v zoxide &>/dev/null; then
        eval "$(zoxide init zsh)"
      fi
    '';
  };

  # Ensure zsh history directory exists; on non-bubblebox hosts also create a
  # minimal .zshrc so zsh-newuser-install doesn't run on first login. On
  # bubblebox hosts, ~/.zshrc is symlinked by hosts/server-bubblebox/.
  systemd.tmpfiles.rules = [
    "d /home/crussell/.local/state/zsh 0755 crussell users -"
  ]
  ++ lib.optionals (!hasBubblebox) [
    "f /home/crussell/.zshrc 0644 crussell users -"
  ];
}
