# ── llama.cpp Inference Server (Strix Halo) ──────────────────────
#
# On-demand local LLM serving via llama.cpp on the AMD Ryzen AI MAX+
# 395 iGPU (gfx1151 / Radeon 8060S). Uses the purpose-built
# strix-halo-toolboxes Vulkan (RADV) container — the most stable
# gfx1151 backend, rebuilt daily against llama.cpp master.
#
# GPU memory: 64 GB VRAM (BIOS-reserved) + 31 GB GTT aperture.
# No kernel-param changes needed — the BIOS reservation handles it.
#
# Usage:
#   sudo systemctl start llama-server@<model-name>
#   # model-name maps to /var/lib/llama/models/<model-name>.gguf
#   sudo systemctl stop llama-server@<model-name>
#   curl http://localhost:8888/v1/models   # check what's loaded
#
# The server exposes an OpenAI-compatible API at port 8888.
# Reachable over Nebula as http://10.10.0.6:8888
#
# Model download (run on bees):
#   hf download bartowski/L3.3-MS-Nevoria-70b-GGUF \
#     L3.3-MS-Nevoria-70b-Q4_K_M.gguf \
#     --local-dir /var/lib/llama/models

{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Purpose-built Strix Halo (gfx1151) llama.cpp container.
  # Vulkan RADV — most stable and compatible backend for Strix Halo.
  llamaImage = "docker.io/kyuz0/amd-strix-halo-toolboxes:vulkan-radv";

  # Host port for the OpenAI-compatible API (Nebula: 10.10.0.6:8888)
  hostPort = 8888;

  # Context window (tokens). 128K for long-doc sessions; Qwen3.8-27B is
  # hybrid attention (16/64 full-attn layers), so Q8 KV is only ~16 KB/token
  # — 128K costs a few GB, well within VRAM. Native max is 262K (n_ctx_train).
  contextSize = 131072;

  # Wrapper: takes a model basename, runs the llama-server container.
  # The model file must exist at /var/lib/llama/models/<name>.gguf
  # Vision: if a sidecar projector exists at <name>.mmproj.gguf (usually a
  # symlink to the family's mmproj-*.gguf), it is passed via --mmproj.
  # Text-only models simply have no sidecar.
  llama-run = pkgs.writeShellScriptBin "llama-run" ''
    set -euo pipefail
    MODEL="''${1:?usage: llama-run <model-name>}"
    # Probe on the HOST path; pass the CONTAINER path (--ro mount maps it).
    MMPROJ_ARGS=""
    if [ -f "/var/lib/llama/models/$MODEL.mmproj.gguf" ]; then
      MMPROJ_ARGS="--mmproj /models/$MODEL.mmproj.gguf"
    fi
    exec ${pkgs.podman}/bin/podman run --rm \
      --name "llama-server-$MODEL" \
      --device /dev/dri \
      --group-add video --group-add render \
      --security-opt seccomp=unconfined \
      -p ${toString hostPort}:8080 \
      -v /var/lib/llama/models:/models:ro \
      ${llamaImage} \
      llama-server \
        -m "/models/$MODEL.gguf" \
        $MMPROJ_ARGS \
        --host 0.0.0.0 --port 8080 \
        -c ${toString contextSize} \
        -ngl 999 \
        -fa 1 \
        --no-mmap \
        --cache-type-k q8_0 --cache-type-v q8_0 \
        --alias "$MODEL"
  '';
  # GPU VRAM + port 8888 mutual-exclusion guard: refuse to start if comfyui or
  # another llama-server@* model instance is already active/activating.
  gpuGuard = pkgs.writeShellScript "llama-server-gpu-guard" ''
    set -euo pipefail
    SELF="llama-server@$1.service"
    if ${config.systemd.package}/bin/systemctl is-active --quiet comfyui.service \
       || [ "$(${config.systemd.package}/bin/systemctl is-active comfyui.service 2>/dev/null || true)" = "activating" ]; then
      echo "ERROR: refusing to start $SELF while comfyui.service is active; stop comfyui first to avoid GPU OOM" >&2
      exit 1
    fi
    others="$(${config.systemd.package}/bin/systemctl list-units \
      --type=service --state=active,activating --no-legend --plain \
      'llama-server@*.service' | ${pkgs.gawk}/bin/awk -v self="$SELF" '$1 != self {print $1}')"
    if [ -n "$others" ]; then
      echo "ERROR: refusing to start $SELF while another llama-server is active ($others); stop it first" >&2
      exit 1
    fi
  '';
in
{
  # Model storage on local NVMe (1.7 TB free — never use NFS for model loading)
  system.activationScripts.llama-models-dir = lib.stringAfter [ "users" ] ''
    mkdir -p /var/lib/llama/models
  '';

  # HF Hub CLI for downloading GGUF models
  environment.systemPackages = [ (pkgs.python3.withPackages (ps: [ ps.huggingface-hub ])) ];

  # Systemd template service: sudo systemctl start llama-server@<model-name>
  # %i resolves to the model basename (without .gguf extension).
  # On-demand only — not auto-started (no [Install] section).
  systemd.services."llama-server@" = {
    description = "llama.cpp inference server (model: %i)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];

    serviceConfig = {
      Type = "simple";
      # Enforce GPU + port mutual exclusion before cleaning up/starting container
      ExecStartPre = [
        "${gpuGuard} %i"
        "-${pkgs.podman}/bin/podman rm -f llama-server-%i"
      ];
      ExecStart = "${llama-run}/bin/llama-run %i";
      # Graceful stop: let llama-server finish in-flight requests
      ExecStop = "-${pkgs.podman}/bin/podman stop --time 30 llama-server-%i";
      TimeoutStartSec = 600; # image pull + model load can take minutes
      TimeoutStopSec = 60;
    };
  };
}
