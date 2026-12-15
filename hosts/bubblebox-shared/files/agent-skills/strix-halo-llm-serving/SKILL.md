---
name: strix-halo-llm-serving
description: Run local LLMs on bees via llama.cpp (OpenAI-compatible API, port 8888) and operate ComfyUI image generation — start/stop, swap GGUF models, pick quants, wire consumers. Use when a task needs the local LLM endpoint, model management, or GPU/VRAM facts for bees.
---

# Strix Halo LLM + ComfyUI serving (bees)

bees (10.10.0.6) is the household GPU host — AMD Ryzen AI MAX+ 395,
gfx1151, 64 GB VRAM (BIOS-reserved) + 31 GB GTT ≈ 95 GB GPU-accessible.
Models live on local NVMe at `/var/lib/llama/models/` — never NFS (load
times explode). Units are defined in the cn repo:
`hosts/bees/llama-server.nix` + `comfyui.nix`; deploy on bees with
`nix run .#deploy -- bees`.

## Daily operations

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6 \
  'sudo systemctl start llama-server@Qwen3.8-27B-UD-Q6_K_XL'  # serve :8888
curl -s http://10.10.0.6:8888/v1/models                       # health/list
ssh -o IdentitiesOnly=yes crussell@10.10.0.6 \
  'sudo systemctl stop llama-server@Qwen3.8-27B-UD-Q6_K_XL'   # frees VRAM
```

Instance name = GGUF basename minus `.gguf`; one model at a time;
on-demand (no boot auto-start). From think, `cjust llama`
(recipe group `bees` in `hosts/think/Justfile`) wraps the dance —
`cjust llama [start <model> | stop | status | models]`; `start` refuses
if a different model is loaded and health-polls `/v1/models` (27B loads
~8.5 s warm, up to ~60 s cold).

## As built

A systemd TEMPLATE service `llama-server@<model>.service` (template, not
a quadlet, so the instance name selects the model) runs
`docker.io/kyuz0/amd-strix-halo-toolboxes:vulkan-radv` via a Nix-built
`llama-run` podman wrapper: `/dev/dri` passthrough, models read-only at
`/models`, host 8888 → container 8080. That image is purpose-built for
gfx1151 — stock llama.cpp/Ollama builds misbehave there, and Vulkan
(RADV) avoids ROCm fragility (567 MB, rebuilt daily, OpenAI-native).
Mandatory wrapper flags: `-fa 1` (flash attention — prevents gfx1151
crashes), `--no-mmap` (unified memory; deprecated upstream but keep),
`-ngl 999`, `-c 65536`, `--cache-type-k/-v q8_0` (Q8 KV cache, required
for 64K context on 70B), `--alias <model>`.

Adding a model, on bees: `HF_XET_HIGH_PERFORMANCE=1 hf download
<repo>/<model>-GGUF <file>.gguf --local-dir /var/lib/llama/models`, then
start the instance. `setsid` downloads so they survive SSH drops; a
killed download leaves a `.lock` in `.cache/huggingface/download/` —
delete and rerun. First deploy needs `sudo chown -R crussell:users
/var/lib/llama` (activation creates it as root).

Vision models: also fetch `mmproj-F16.gguf`, symlink it to
`<model>.mmproj.gguf` beside the model — the wrapper auto-detects the
sidecar and passes `--mmproj`. Verify: `curl -s
http://10.10.0.6:8888/v1/models | grep -o '"capabilities":[^]]*]'` →
`multimodal`.

Models (conversational/story-writing): current Qwen3.8-27B UD-Q6_K_XL
(25.3 GB, ~8.8 tok/s; thinking mode ON by default — replies carry
`reasoning_content`, cap client `max_tokens`; Vulkan prompt processing
is the weak spot, 10–28 tok/s). Previous L3.3-MS-Nevoria-70b Q4_K_M
(39.6 GB, ~5.3 tok/s) still on disk — a top-ranked 70B creative merge.
Quant rules: Q4_K_M to start; 70B Q4 + 32K context ≈ 48 GB, fits the
64 GB VRAM; keep repo-native labels (`UD-Q6_K_XL`). Finding GGUFs
without a CLI: the repo page `https://huggingface.co/<repo>?local-app=llama.cpp`
names the recommended quant; confirm files via the tree API
`https://huggingface.co/api/models/<repo>/tree/main?recursive=true`.
`mmproj-*.gguf` is the projector, not the model.

## ComfyUI (sibling service)

`comfyui.service` (source `hosts/bees/comfyui.nix`) runs
`docker.io/kyuz0/amd-strix-halo-comfyui:latest` (TheRock ROCm 7,
gfx1151-scoped PyTorch). UI + API at `http://10.10.0.6:8188` (Nebula,
keyless). `sudo systemctl start|stop comfyui`; model management
`sudo podman exec -it comfyui model_manager` (TUI) or
`/opt/get_qwen_image.sh 1`. Rules that bite: never run simultaneously
with `llama-server@` (both want the 64 GB VRAM); never queue a different
model family while another is loaded (memory-manager livelock — restart
comfyui between Qwen↔Flux2). Chat-driven editing lives in the sibling
`comfy-edit` skill.

## Consumers

- **Alpaca** (thinkpad flatpak `com.jeffser.Alpaca`) — instance type
  "llama.cpp"/OpenAI-compatible, URL `http://10.10.0.6:8888/v1`, API key
  blank. Raise `max_tokens` above the 2048 default (silent truncation).
- **comfy-edit** skill — chat-driven image editing pipeline.
- **dsh** `bees-llamacpp` provider — seed wiring lives in cn
  `modules/dsh.nix` (compat flags there).

The server speaks OpenAI `/v1/*` ONLY — `/api/tags` and other Ollama
routes 404 (verified live). Never configure a client in Ollama mode.

## Pitfalls

- Clients pointed here need ≥64K context — the server serves 65536.
- Don't propose kernel params for LLM work: the toolboxes params
  (`amdgpu.gttsize`, `ttm.pages_limit`) are for ~512 MB-reservation
  machines — bees doesn't need them, and `amd_iommu=off` (5–12% speedup)
  breaks the NPU (`amdxdna`). Stock config works.
- The Aug 2026 bees blackout during inference was the Intel E610 NIC
  dropping carrier under load (known firmware bug), NOT the GPU — never
  attribute from timing; pull `journalctl -b -1` first. Heavy sustained
  GPU load remains a trigger until the NIC firmware update.
- Image handling is NATIVE as of 2026-09-14 — never boot llama-server,
  podman vision containers, or improvised vision backends on bees to
  read an image.

## Verify

```bash
ssh -F /dev/null -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 crussell@10.10.0.6 'ls -lh /var/lib/llama/models/'
# (plain ssh fails under the dsh sandbox; -F/-i is the tested form)
# expect: GGUF files — basenames are the valid llama-server@ instances; read-only
```
