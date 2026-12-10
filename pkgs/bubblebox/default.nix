# ── bubblebox ────────────────────────────────────────────────────────
#
# Prebuilt portable Linux x86_64 release of the bubblebox engine
# (bubblebox + bubblebox-fuse + sandbox shell helpers) from Forgejo.
# Packaged via autoPatchelfHook so it runs natively on NixOS without
# relying on nix-ld or imperative ~/.local/bin installs.
#
# Bump: update `version` and `src.hash`, then refresh `bubblebox_version`
# in hosts/think/Justfile.

{ lib, stdenv, stdenvNoCC, fetchurl, autoPatchelfHook }:

stdenvNoCC.mkDerivation rec {
  pname = "bubblebox";
  version = "0.4.3";

  src = fetchurl {
    url =
      "https://git.crussell.io/chad/bubblebox/releases/download/v${version}/bubblebox-v${version}-linux-x86_64.tar.gz";
    hash = "sha256-EpSK2FATzDoWHhlKow8JAhEdzhuUddffnRzE1HfpbGo=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;
  # Keep `#!/bin/sh` in bubblebox-enter-shell and bubblebox-host-shell:
  # both helpers are executed inside bwrap sandboxes where /nix/store is
  # not mounted.
  dontPatchShebangs = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 bubblebox $out/bin/bubblebox
    install -Dm755 bubblebox-fuse $out/bin/bubblebox-fuse
    install -Dm755 bin/bubblebox-enter-shell $out/bin/bubblebox-enter-shell
    install -Dm755 bin/bubblebox-host-shell $out/bin/bubblebox-host-shell
    runHook postInstall
  '';

  meta = with lib; {
    description =
      "Rootless composefs + bubblewrap sandbox engine for declarative CLI and desktop tools";
    homepage = "https://git.crussell.io/chad/bubblebox";
    license = licenses.mit;
    mainProgram = "bubblebox";
    platforms = [ "x86_64-linux" ];
  };
}
