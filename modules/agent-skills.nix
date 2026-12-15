# modules/agent-skills.nix — agent skills that ship inside Nix-packaged tools.
#
# Two sources feed the harness skill roots (~/.agents/skills, read by Codex,
# Antigravity, Cursor, and dsh/Hermes; ~/.claude/skills, read by Claude Code,
# OpenCode, and Cursor):
#
#   - Our own skills are vendored in hosts/*/bubblebox/files/agent-skills/ and
#     linked file-by-file by bubblebox (hosts/bubblebox-shared/profile.toml).
#   - Skills bundled with a tool from a flake input (forgery, quadview, sagent,
#     preview) are versioned with that tool, so the tool's module declares them
#     here (via lib/mk-toolkit-service.nix `skills`) and activation links each
#     one as a whole-directory symlink into the Nix store.
#
# Ownership: names linked by this module are recorded in
# ~/.local/state/agent-skills/nix-managed; a name dropped from the config is
# unlinked on the next switch, but only if it is still a symlink into
# /nix/store (never a real directory or a link something else made).
#
# Legacy sweep: the old prototype-app activation script (ai-harnesses.nix)
# also linked into ~/.codex/skills, ~/.config/opencode/skills, and
# ~/.gemini/config/skills, and bees has hand-made tool-skill links there
# pointing at ~/Code checkouts. Those dirs are redundant now (every harness
# reads one of the two roots), so duplicates of names we manage are removed.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.homelab.agentSkills;
  user = "crussell";
  home = config.users.users.${user}.home;
  roots = [
    ".agents/skills"
    ".claude/skills"
  ];
  legacyRoots = [
    ".codex/skills"
    ".config/opencode/skills"
    ".gemini/config/skills"
  ];
  # Formerly Nix-linked, now a bubblebox-managed skill: its old store link
  # must go before bubblebox creates a real directory at the same path.
  retired = [ "prototype-app" ];

  linkScript = pkgs.writeShellScript "agent-skills-link" ''
    set -u
    home=${lib.escapeShellArg home}
    state_dir="$home/.local/state/agent-skills"
    state="$state_dir/nix-managed"
    mkdir -p "$state_dir"

    is_store_link() { [ -L "$1" ] && case "$(readlink "$1")" in /nix/store/*) return 0 ;; esac; return 1; }

    declared=(${lib.escapeShellArgs (lib.attrNames cfg.fromNix)})
    is_declared() { local n; for n in "''${declared[@]}"; do [ "$n" = "$1" ] && return 0; done; return 1; }

    for root in ${lib.escapeShellArgs roots}; do
      dir="$home/$root"
      mkdir -p "$dir"
    ${lib.concatStrings (
      lib.mapAttrsToList (name: src: ''
        dst="$dir/"${lib.escapeShellArg name}
        if [ -e "$dst" ] && [ ! -L "$dst" ]; then
          echo "agent-skills: $dst is a real path, not replacing it with ${name}" >&2
        else
          ln -sfn ${lib.escapeShellArg (toString src)} "$dst"
        fi
      '') cfg.fromNix
    )}
      # Unlink names this module managed last time but no longer declares.
      if [ -r "$state" ]; then
        while IFS= read -r name; do
          [ -n "$name" ] || continue
          is_declared "$name" && continue
          is_store_link "$dir/$name" && rm -f "$dir/$name"
        done < "$state"
      fi
      for name in ${lib.escapeShellArgs retired}; do
        is_store_link "$dir/$name" && rm -f "$dir/$name"
      done
    done

    for root in ${lib.escapeShellArgs legacyRoots}; do
      dir="$home/$root"
      [ -d "$dir" ] || continue
      for name in "''${declared[@]}" ${lib.escapeShellArgs retired}; do
        dst="$dir/$name"
        [ -L "$dst" ] || continue
        case "$(readlink "$dst")" in
          /nix/store/* | "$home"/Code/*/skills/*) rm -f "$dst" ;;
        esac
      done
    done

    printf '%s\n' "''${declared[@]}" > "$state"
  '';
in
{
  options.homelab.agentSkills.fromNix = lib.mkOption {
    type = lib.types.attrsOf lib.types.path;
    default = { };
    example = lib.literalExpression ''{ forgery = "''${forgery}/skills/forgery"; }'';
    description = ''
      Skills shipped inside Nix-packaged tools, linked as
      ~/.agents/skills/<name> and ~/.claude/skills/<name>. Our own skills are
      vendored in the bubblebox profiles instead (agent-skills/ under
      hosts/bubblebox-shared/files or a host profile's files/).
    '';
  };

  config = {
    # Runs on every host that imports this module, even with no tool skills,
    # so a dropped tool's links and the retired prototype-app links are
    # cleaned up.
    system.activationScripts.agent-skills = lib.stringAfter [ "users" ] ''
      if id -u ${user} >/dev/null 2>&1 && [ -d ${lib.escapeShellArg home} ]; then
        ${pkgs.util-linux}/bin/runuser -u ${user} -- ${linkScript} || true
      fi
    '';
  };
}
