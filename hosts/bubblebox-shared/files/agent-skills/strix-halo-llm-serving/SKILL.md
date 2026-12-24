---
name: strix-halo-llm-serving
description: Run local LLMs on bees via llama.cpp (OpenAI-compatible API on port 8888 plus its built-in web UI) and operate ComfyUI image generation — start/stop, swap GGUF models, pick quants, wire consumers. Use when a task needs the local LLM endpoint, model management, or GPU/VRAM facts for bees.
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
  'sudo systemctl start llama-server@gemma-4-31B-it-uncensored-heretic-Q6_K'
curl -s http://10.10.0.6:8888/v1/models     # health/list
ssh -o IdentitiesOnly=yes crussell@10.10.0.6 \
  'sudo systemctl stop llama-server@gemma-4-31B-it-uncensored-heretic-Q6_K'
```

Instance name = GGUF basename minus `.gguf`; one model at a time;
on-demand (no boot auto-start). From think, `cjust llama`
(recipe group `bees` in `hosts/think/Justfile`) wraps the dance —
`cjust llama [start <model> | stop | status | models]`; `start` refuses
if a different model is loaded and health-polls `/v1/models` (the 31B
loads in 6-10 s warm, up to ~60 s cold).

While a model is loaded, llama.cpp's own web UI is served at
`http://10.10.0.6:8888/` (Nebula-only): markdown chat, image attach, a
thinking toggle, and conversations kept in that browser — they do not
sync between devices. No browser can start the model; use `cjust llama`
from think, or an agent on bees.

## Thinking is off unless a request asks

The wrapper starts the server with `--reasoning off`. At ~8 tok/s a
thinking reply costs 2-3 minutes, and the model often writes the answer
inside the thinking block and never closes it: measured 2026-12-23 on
Gemma 4 31B, 2 of 3 story prompts came back empty or cut off at a
1500-token cap. A request opts back in with
`"chat_template_kwargs": {"enable_thinking": true}` in the
`/v1/chat/completions` body (`false` forces it off if the default is
ever changed). The request flag wins over the server flag in both
directions, on both the Sep 2026 and Dec 2026 image builds.
`--reasoning-budget 0` is not a substitute: it left the planning in
`content`, unparsed.

## As built

A systemd TEMPLATE service `llama-server@<model>.service` (template, not
a quadlet, so the instance name selects the model) runs
`docker.io/kyuz0/amd-strix-halo-toolboxes:vulkan-radv` via a Nix-built
`llama-run` podman wrapper: `/dev/dri` passthrough, models read-only at
`/models`, host 8888 → container 8080. That image is purpose-built for
gfx1151 — stock llama.cpp/Ollama builds misbehave there, and Vulkan
(RADV) avoids ROCm fragility (rebuilt daily, OpenAI-native).
Wrapper flags: `-fa 1` (flash attention — prevents gfx1151 crashes),
`--load-mode none` (replaces the removed `--no-mmap`), `-ngl 999`,
`-c 131072`, `--cache-type-k/-v q8_0`, `--reasoning off`, `--alias
<model>`.

The image tag floats and nothing pulls it for you. Its flags are
accepted by both the Sep 2026 and Dec 2026 builds; a start that fails
with `invalid argument` means the local image is older than the wrapper
— `sudo podman pull` the tag. Pull, test a model, then trust it: the
Dec 2026 build dropped `--no-mmap`.

Adding a model, on bees: `HF_XET_HIGH_PERFORMANCE=1 hf download
<repo>/<model>-GGUF <file>.gguf --local-dir /var/lib/llama/models`, then
start the instance. `setsid` downloads so they survive SSH drops; a
killed download leaves a `.lock` in `.cache/huggingface/download/` —
delete and rerun. First deploy needs `sudo chown -R crussell:users
/var/lib/llama` (activation creates it as root).

Vision models: also fetch the projector from the same repo and release
(`mmproj-*.gguf`) and symlink it to `<model>.mmproj.gguf` beside the
model — the wrapper auto-detects the sidecar and passes `--mmproj`. Take
the projector from the model's own release: a fine-tune run with another
release's projector for the same base got the shapes in a test image
right and invented the text in it, 4 tries out of 4. Check vision with
an image whose text you know.

Models (story writing and chat): current Gemma 4 31B "Uncensored Heretic"
Q6_K (`llmfan46/gemma-4-31B-it-uncensored-heretic-v1-GGUF`; 25.2 GB +
1.2 GB projector; ~8.3 tok/s generation, 85-110 tok/s prompt processing,
33.1 GiB VRAM, 262K native context). Chosen 2026-12-23 over stock
Qwen3.8-27B (thought past a 1500-token budget on every prompt; softens
adult-content prompts instead of refusing) and DavidAU's Qwen3.8-27B
TURBO (ignored the adult-content prompt with thinking off; half its
stories never left the thinking block with it on). It is a 31B model:
for factual research it states wrong specifics with confidence — every
27-31B model tried got 1912 ship fees and deck locations wrong — so
verify anything you did not already know. Quants: with 64 GB VRAM, Q6_K
is the default for a ~30B dense model and Q8_0 (32.6 GB) also fits;
keep repo-native labels. Finding GGUFs without a CLI: the repo page
`https://huggingface.co/<repo>?local-app=llama.cpp` names the
recommended quant; confirm files via the tree API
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

- **llama.cpp web UI** — `http://10.10.0.6:8888/` while a model is
  loaded. No setup; history stays in that browser.
- **Alpaca** (thinkpad flatpak `com.jeffser.Alpaca`) — instance type
  "llama.cpp"/OpenAI-compatible, URL `http://10.10.0.6:8888/v1`, API key
  blank. Raise `max_tokens` above the 2048 default for long chapters
  (silent truncation).
- **comfy-edit** skill — chat-driven image editing pipeline.
- Any other OpenAI-compatible client works as is: thinking is off by
  default, so nothing has to send a special flag.

The server speaks OpenAI `/v1/*` ONLY — `/api/tags` and other Ollama
routes 404 (verified live). Never configure a client in Ollama mode.

## Pitfalls

- Clients pointed here get a 131072-token context (`contextSize` in
  `llama-server.nix`).
- Thinking-mode replies are slow and unreliable here — leave the default
  off (see above).
- Don't propose kernel params for LLM work: the toolboxes params
  (`amdgpu.gttsize`, `ttm.pages_limit`) are for ~512 MB-reservation
  machines — bees doesn't need them, and `amd_iommu=off` (5–12% speedup)
  breaks the NPU (`amdxdna`). Stock config works.
- The Aug 2026 bees blackout during inference was the Intel E610 NIC
  dropping carrier under load (known firmware bug), NOT the GPU — never
  attribute from timing; pull `journalctl -b -1` first. Heavy sustained
  GPU load remains a trigger until the NIC firmware update.
- Image handling is NATIVE as of 2026-09-14 — agents never boot
  llama-server, podman vision containers, or improvised vision backends
  on bees just to read an image. (The loaded model does accept images
  in the owner's own chats.)

## Verify

```bash
ssh -F /dev/null -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 crussell@10.10.0.6 'ls -lh /var/lib/llama/models/'
# (plain ssh fails under the dsh sandbox; -F/-i is the tested form)
# expect: the Gemma GGUF, its mmproj-BF16.gguf, and the <model>.mmproj.gguf
# symlink to it — basenames are the valid llama-server@ instances; read-only
```
