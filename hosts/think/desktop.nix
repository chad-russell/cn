# ── think: display manager, sessions, portals, desktop utilities ────
#
# Ports the desktop half of ../thinkpad/host-image/Containerfile
# (step 2). Everything USER-side is bubblebox's: niri's config.kdl, the
# dconf defaults layer, monitors.xml, GTK settings, autostart entries.

{ lib, pkgs, ... }:

{
  # ── Sessions ─────────────────────────────────────────────────────
  services.displayManager.gdm.enable = true;
  # niri is the daily session; GNOME stays as the full fallback desktop
  # (and supplies the file chooser / settings panels niri apps use).
  services.displayManager.defaultSession = "niri";
  services.desktopManager.gnome.enable = true;

  # Adds the niri session, its portal config (gnome + gtk) and
  # gnome-keyring. No XWayland: niri leaves that to xwayland-satellite.
  programs.niri.enable = true;

  # ── Audio ────────────────────────────────────────────────────────
  # GNOME defaults these on; set explicitly so the niri session keeps
  # them if GNOME is ever dropped.
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
  services.libinput.enable = true;
  services.power-profiles-daemon.enable = true;

  # ── Desktop utilities (image step 2) ─────────────────────────────
  # Screenshots / recording, clipboard, input, brightness, audio and
  # network applets — the generic Wayland set the image installed.
  environment.systemPackages = with pkgs; [
    # niri has no native XWayland (user config spawns it at startup)
    xwayland-satellite
    # theme + icons (the dconf layer selects Papirus-Dark for GNOME)
    adw-gtk3
    papirus-icon-theme
    bibata-cursors
    wl-clipboard
    cliphist
    grim
    slurp
    swappy
    wf-recorder
    wtype
    tesseract
    brightnessctl
    ddcutil
    playerctl
    pavucontrol
    networkmanagerapplet
    qalculate-gtk
    cava
    translate-shell
    lm_sensors
  ];

  fonts.packages = with pkgs; [
    inter
    dejavu_fonts
    noto-fonts
    noto-fonts-color-emoji
    cascadia-code
    jetbrains-mono
    # icon fonts the desktop shell and prompt use
    material-symbols
  ];

  # ── Flatpak ──────────────────────────────────────────────────────
  # Daemon only. The per-user app set is declared by bubblebox
  # (profile.toml [flatpak]) and installed by `cjust bubblebox-apply`.
  services.flatpak.enable = true;
}
