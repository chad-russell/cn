# ── think: display manager, sessions, portals, desktop utilities ────
#
# Ports the desktop half of the Bluefin image's Containerfile (step 2; the
# file is in git history). Everything USER-side is bubblebox's: niri's config.kdl, the
# dconf defaults layer, monitors.xml, GTK settings, autostart entries.

{ lib, pkgs, ... }:

{
  # ── Sessions ─────────────────────────────────────────────────────
  # GNOME is the only session (decided 2026-12-09): the compositor stack
  # that was tried on Bluefin — niri + Ambxst, ShojiWM — is not ported.
  # GDM picks the sole session by itself. GNOME's module also enables
  # gnome-keyring and unlocks it at login, which is what opens the
  # carried-over login keyring.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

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
