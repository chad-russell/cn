{
  lib,
  stdenvNoCC,
  fetchurl,
  zstd,
  installShellFiles,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "codex";
  version = "0.177.4";

  src = fetchurl {
    url = "https://github.com/openai/codex/releases/download/rust-v${finalAttrs.version}/codex-package-x86_64-unknown-linux-musl.tar.zst";
    hash = "sha256-2ufKR/nNKDXE5tfI+E2Pnc82M7Ti9V93KXxA13CM1ls=";
  };

  nativeBuildInputs = [
    installShellFiles
    zstd
  ];
  dontUnpack = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/libexec/codex"
    tar --zstd -xf "$src" -C "$out/libexec/codex"
    for binary in "$out/libexec/codex/bin/"*; do
      ln -s "../libexec/codex/bin/''${binary##*/}" "$out/bin/"
    done

    export HOME="$TMPDIR"
    installShellCompletion --cmd codex \
      --bash <("$out/bin/codex" completion bash) \
      --fish <("$out/bin/codex" completion fish) \
      --zsh <("$out/bin/codex" completion zsh)

    runHook postInstall
  '';

  meta = {
    description = "OpenAI Codex CLI official release bundle";
    homepage = "https://github.com/openai/codex";
    license = lib.licenses.asl20;
    mainProgram = "codex";
    platforms = [ "x86_64-linux" ];
  };
})
