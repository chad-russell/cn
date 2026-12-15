---
name: comfy-edit
description: Edit an attached image or generate one from text on bees' ComfyUI — comfy-edit.py auto-starts the service, picks the workflow, and prints the output path. Use when the user wants an image edited, restyled, or generated.
---

# ComfyUI image edit / generation (comfy-edit)

`comfy-edit.py` is vendored beside this SKILL.md — stdlib-only Python,
HTTP to the ComfyUI API, SSH to bees (10.10.0.6, the household GPU host)
only for systemd. All workflow graphs live inside the script (validated
Aug 28 2026); the UI-format workflows for manual use sit in bees'
`comfyui-user` volume under `default/workflows/`
(`Qwen-Edit-Rapid-AIO-v19-NSFW.json`,
`Flux2-Klein-9B-EDIT-SNOFS-Lenovo.json`,
`Flux2-Klein-9B-T2I-SNOFS-Lenovo.json`).

Serving and infra (service deployment, model sourcing, VRAM, ComfyUI
internals) belong to the sibling `strix-halo-llm-serving` skill — this
one owns the chat-driven edit workflow.

## Invocation (run from this skill's directory)

```bash
python3 comfy-edit.py "<edit prompt>" \
  --workflow klein-edit --image /path/to/attachment.png
```

| Workflow | Pick when | Input | Defaults |
|---|---|---|---|
| `qwen-edit` | instruction-following edits ("remove the cables", "change background") | `--image` required | er_sde/beta, 4 steps |
| `klein-edit` | photorealistic re-styling (SNOFS + Lenovo UltraReal LoRAs baked in) | image + optional `--image2` | euler/simple, 4 steps |
| `klein-t2i` | text-to-image from nothing | none | 1008×1024 |

Model guidance: Qwen-Edit-Rapid-AIO v19 is fast and follows edits
literally — prefer it for plain edits; Klein with the two LoRAs gives the
"high-end camera" photoreal look.

Flags: `--steps N` (4 default; 6–8 for finer or structural edits),
`--seed N` (rerun same seed to tweak the prompt), `--mp 1.0` (reference
megapixels for edits), `--width/--height` (t2i),
`--outdir /tmp/comfy-edit`.

Two-reference edits (klein-edit only, validated Aug 31 2026): `--image2`
conditions on a second image. Image 1 stays the canvas (output size and
scene base derive from it); image 2 is a reference only ("put the dog
from the second image on the chair"). Mechanism: a second ReferenceLatent
node appends to the conditioning list — Flux2 natively consumes N
reference latents; without `--image2` the graph is byte-identical to the
single-image one. Attention cost grows ~linearly in reference megapixels;
2×1 MP is comfortable on Strix Halo (~280 s @ 6 steps, ~1 MP out).

Prompt quality matters: write a full descriptive sentence of the target
scene, not a bare style word — "a professional marketing photo of the
server on a clean light gray studio background, no cables" beats
"marketing photo". For klein workflows use photographic language (lens,
lighting, skin texture) — the Lenovo LoRA is camera-trained. Structural
edits: describe eliminating the visible defect across the full extent
("remove the strip of exposed wall above the cabinets / fill the gap so
no bare wall remains"), not growing a salient object ("make the cabinets
taller" grew only the center stack twice); add `--steps 6` for geometry.

The script prints the output path on the LAST stdout line (progress logs
go to stderr). On chat surfaces that render media, reply `MEDIA:<path>`;
on dsh, reply with the path and present the image. State
workflow/steps/seed used and offer a variation.

## Lifecycle + gotchas (handled by the script — know why)

- Service is on-demand (`comfyui.service`, `10.10.0.6:8188`): the script
  starts it over SSH if down (~40 s boot; cold path 3–4 min with first
  model load, warm ~60–90 s).
- Model-family livelock: with `--disable-smart-memory`, queueing a Klein
  graph while Qwen models are resident (or vice versa) wedges ComfyUI
  (GPU idle, CPU spin, zero progress). The script inspects `/history`
  for foreign model markers and restarts the service first when needed.
  A run hung >5 min with no progress: `sudo systemctl restart comfyui`
  over SSH, then rerun.
- NEVER run alongside `llama-server@` — VRAM conflict on bees.
- Leave the service running after the last edit (cheap, warm for
  follow-ups; no boot auto-start anyway).
- Both edit models are NSFW variants (household choice, Aug 2026).

## Verify

```bash
python3 <path-to-this-skill>/comfy-edit.py --help
# expect: argparse usage + flag list, exit 0 — no network, no SSH, no
# service touched; safe from a cold start
```
