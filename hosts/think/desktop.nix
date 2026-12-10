# ── think: display manager, sessions, portals, desktop utilities ────
#
# System-level desktop stack (GDM, GNOME, PipeWire, Wayland utilities,
# fonts, Flatpak daemon). Everything USER-side is bubblebox's (./bubblebox/):
# the dconf defaults layer, monitors.xml, GTK settings, autostart entries.

{ lib, pkgs, ... }:

{
  # ── Sessions ─────────────────────────────────────────────────────
  # GNOME is the only session. GDM picks the sole session by itself, and
  # GNOME's module enables and unlocks gnome-keyring at login.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # ── Audio ────────────────────────────────────────────────────────
  # GNOME defaults these on; set explicitly to keep audio/input/power
  # wiring self-documenting.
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
  # network applets — the generic Wayland set the image installed. GNOME
  # has its own for most of these; they are kept because they are small
  # and scriptable.
  environment.systemPackages = with pkgs; [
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
