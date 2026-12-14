# ── Media Services (bees) ──────────────────────────────────────────
#
# Jellyfin, Sonarr, Radarr, Prowlarr, and qBittorrent all run as Podman
# quadlets (hosts/bees/media/*.container). Shared `media` group (GID 2000)
# for NFS access.

{
  config,
  lib,
  pkgs,
  ...
}:

{
  # ── Shared media group ──────────────────────────────────────────
  users.groups.media = {
    gid = 2000;
  };
  users.users.crussell.extraGroups = [ "media" ];

  # ── Jellyfin (podman quadlet) ───────────────────────────────────
  # Runs as uid 995 (carried over from the native NixOS module) so it reads
  # the existing /var/lib/jellyfin data unchanged. The container binds the
  # same paths the native service used and passes the same jellyfin flags,
  # keeping the library DB and config valid. See hosts/bees/media/jellyfin.container.
  environment.etc."containers/systemd/jellyfin.container" = {
    source = ./media/jellyfin.container;
    mode = "0644";
  };
  users.groups.jellyfin = {
    gid = 994;
  };
  users.users.jellyfin = {
    uid = 995;
    isSystemUser = true;
    group = "jellyfin";
    extraGroups = [ "media" ];
    home = "/var/lib/jellyfin";
    createHome = false;
  };

  # ── Sonarr (podman quadlet) ─────────────────────────────────────
  # Runs as uid 274 via the linuxserver image's PUID/PGID (PGID = media, 2000),
  # so it reads the existing /var/lib/sonarr/.config/NzbDrone data unchanged.
  # See hosts/bees/media/sonarr.container.
  environment.etc."containers/systemd/sonarr.container" = {
    source = ./media/sonarr.container;
    mode = "0644";
  };
  users.users.sonarr = {
    uid = 274;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/sonarr";
    createHome = false;
  };

  # ── Radarr (podman quadlet) ─────────────────────────────────────
  # Runs as uid 275 via the linuxserver image's PUID/PGID (PGID = media, 2000),
  # so it reads the existing /var/lib/radarr/.config/Radarr data unchanged.
  # See hosts/bees/media/radarr.container.
  environment.etc."containers/systemd/radarr.container" = {
    source = ./media/radarr.container;
    mode = "0644";
  };
  users.users.radarr = {
    uid = 275;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/radarr";
    createHome = false;
  };

  # ── Prowlarr (podman quadlet) ───────────────────────────────────
  # Runs as uid 993 via the linuxserver image's PUID/PGID (PGID = media, 2000),
  # so it reads the existing /var/lib/prowlarr data unchanged. No /mnt/media
  # mount — Prowlarr is an indexer manager, not a media service.
  # See hosts/bees/media/prowlarr.container.
  environment.etc."containers/systemd/prowlarr.container" = {
    source = ./media/prowlarr.container;
    mode = "0644";
  };
  users.users.prowlarr = {
    uid = 993;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/prowlarr";
    createHome = false;
  };

  # ── qBittorrent (podman quadlet) ────────────────────────────────
  # Runs as uid 992 via the linuxserver image's PUID/PGID (PGID = media, 2000).
  # Downloads go to /mnt/media/Downloads. The native --profile data dir
  # (/var/lib/qBittorrent) was consolidated into linuxserver's flat layout;
  # webui is 8080, torrenting port 51413 (Session\Port in qBittorrent.conf).
  # See hosts/bees/media/qbittorrent.container.
  environment.etc."containers/systemd/qbittorrent.container" = {
    source = ./media/qbittorrent.container;
    mode = "0644";
  };
  users.users.qbittorrent = {
    uid = 992;
    isSystemUser = true;
    group = "media";
    home = "/var/lib/qBittorrent";
    createHome = false;
  };
}
