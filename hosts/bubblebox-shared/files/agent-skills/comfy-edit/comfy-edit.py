#!/usr/bin/env python3
"""comfy-edit — deterministic CLI for ComfyUI image editing/generation on bees.

Usage:
  comfy-edit.py <prompt> [--workflow qwen-edit|klein-edit|klein-t2i]
                [--image PATH] [--image2 PATH] [--steps N] [--seed N]
                [--mp FLOAT] [--width N] [--height N] [--outdir DIR] [--host IP]

Flow: ensure service up (start if needed) → detect model-family conflict in
recent history (restart if foreign models were served — prevents the
--disable-smart-memory livelock) → upload input image → queue API graph →
poll → download result. Prints the local output path on the last line.

Family markers (a family switch requires a service restart):
  qwen  : Qwen-Rapid-AIO, qwen_2.5_vl, qwen_image_vae
  klein : flux-2-klein, qwen_3_8b, flux2-vae
"""
import argparse
import json
import mimetypes
import random
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid

BEES = "10.10.0.6"
PORT = 8188
SSH = ["ssh", "-o", "IdentitiesOnly=yes", "-o", "ConnectTimeout=8", f"crussell@{BEES}"]

QWEN_MARKERS = ["Qwen-Rapid-AIO", "qwen_2.5_vl", "qwen_image_vae"]
KLEIN_MARKERS = ["flux-2-klein", "qwen_3_8b", "flux2-vae"]
FAMILY = {"qwen-edit": "qwen", "klein-edit": "klein", "klein-t2i": "klein"}


def http(url, payload=None, headers=None, method=None, timeout=30):
    data = json.dumps(payload).encode() if isinstance(payload, (dict, list)) else payload
    req = urllib.request.Request(url, data=data, method=method or ("POST" if data else "GET"))
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def api(path):
    return f"http://{BEES}:{PORT}{path}"


def log(msg):
    print(f"[comfy-edit] {msg}", file=sys.stderr)


# ── service lifecycle ─────────────────────────────────────────────────────
def service_active():
    r = subprocess.run(SSH + ["systemctl is-active comfyui"], capture_output=True, text=True, timeout=30)
    return r.stdout.strip() == "active"


def system_up(poll_s=180):
    for _ in range(poll_s // 3):
        try:
            http(api("/system_stats"), timeout=5)
            return True
        except Exception:
            time.sleep(3)
    return False


def start_service():
    log("starting comfyui.service (on-demand)...")
    subprocess.run(SSH + ["sudo", "systemctl", "start", "comfyui"], check=True, timeout=60)
    if not system_up():
        raise RuntimeError("comfyui did not come up in time")


def restart_service():
    log("restarting comfyui.service (model-family switch)...")
    subprocess.run(SSH + ["sudo", "systemctl", "restart", "comfyui"], check=True, timeout=120)
    if not system_up():
        raise RuntimeError("comfyui did not come back up in time")


def ensure_family(wf):
    want = FAMILY[wf]
    other = KLEIN_MARKERS if want == "qwen" else QWEN_MARKERS
    if not service_active():
        start_service()
        return  # fresh process → empty history, no conflict possible
    try:
        hist = json.loads(http(api("/history?max_items=16"), timeout=15))
    except Exception:
        hist = {}
    for run in hist.values():
        graph = run.get("prompt") or {}
        blob = json.dumps(graph)
        if any(m in blob for m in other):
            log("foreign model family in recent history — restart required")
            restart_service()
            return
    log(f"service warm, no {('klein' if want == 'qwen' else 'qwen')} runs in history — keeping models loaded")


# ── upload ────────────────────────────────────────────────────────────────
def upload_image(path):
    boundary = uuid.uuid4().hex
    name = path.rsplit("/", 1)[-1]
    ctype = mimetypes.guess_type(name)[0] or "image/png"
    with open(path, "rb") as f:
        content = f.read()
    body = (
        f"--{boundary}\r\n"
        f'Content-Disposition: form-data; name="image"; filename="{name}"\r\n'
        f"Content-Type: {ctype}\r\n\r\n"
    ).encode() + content + (
        f"\r\n--{boundary}\r\n"
        'Content-Disposition: form-data; name="overwrite"\r\n\r\ntrue\r\n'
        f"--{boundary}--\r\n"
    ).encode()
    r = json.loads(
        http(
            api("/upload/image"),
            payload=body,
            headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
            timeout=120,
        )
    )
    return r["name"]


# ── workflow templates (validated Aug 28 2026 — see skill SKILL.md) ───────
def graph_qwen_edit(prompt, image, steps, seed, mp):
    return {
        "8": {"inputs": {"samples": ["65", 0], "vae": ["10", 0]}, "class_type": "VAEDecode"},
        "9": {"inputs": {"filename_prefix": "QwenEdit", "images": ["8", 0]}, "class_type": "SaveImage"},
        "10": {"inputs": {"vae_name": "qwen_image_vae.safetensors"}, "class_type": "VAELoader"},
        "12": {"inputs": {"unet_name": "Qwen-Rapid-AIO-NSFW-v19.safetensors", "weight_dtype": "default"}, "class_type": "UNETLoader"},
        "41": {"inputs": {"image": image}, "class_type": "LoadImage"},
        "61": {"inputs": {"clip_name": "qwen_2.5_vl_7b_fp8_scaled.safetensors", "type": "qwen_image", "device": "default"}, "class_type": "CLIPLoader"},
        "64": {"inputs": {"strength": 1, "model": ["67", 0]}, "class_type": "CFGNorm"},
        "65": {"inputs": {"seed": seed, "steps": steps, "cfg": 1, "sampler_name": "er_sde", "scheduler": "beta",
                          "denoise": 1, "model": ["64", 0], "positive": ["70", 0], "negative": ["71", 0],
                          "latent_image": ["75", 0]}, "class_type": "KSampler"},
        "67": {"inputs": {"shift": 3.1, "model": ["12", 0]}, "class_type": "ModelSamplingAuraFlow"},
        "68": {"inputs": {"prompt": prompt, "clip": ["61", 0], "vae": ["10", 0], "image1": ["79", 0]}, "class_type": "TextEncodeQwenImageEditPlus"},
        "69": {"inputs": {"prompt": "", "clip": ["61", 0], "vae": ["10", 0], "image1": ["79", 0]}, "class_type": "TextEncodeQwenImageEditPlus"},
        "70": {"inputs": {"reference_latents_method": "index_timestep_zero", "conditioning": ["68", 0]}, "class_type": "FluxKontextMultiReferenceLatentMethod"},
        "71": {"inputs": {"reference_latents_method": "index_timestep_zero", "conditioning": ["69", 0]}, "class_type": "FluxKontextMultiReferenceLatentMethod"},
        "75": {"inputs": {"pixels": ["79", 0], "vae": ["10", 0]}, "class_type": "VAEEncode"},
        "79": {"inputs": {"upscale_method": "lanczos", "megapixels": mp, "resolution_steps": 1, "image": ["41", 0]}, "class_type": "ImageScaleToTotalPixels"},
    }


def graph_klein_edit(prompt, image, steps, seed, mp, image2=None):
    g = {
        "9": {"inputs": {"images": ["104", 0], "filename_prefix": "Flux2KleinEdit"}, "class_type": "SaveImage"},
        "100": {"inputs": {"conditioning": ["112", 0], "guidance": 4}, "class_type": "FluxGuidance"},
        "102": {"inputs": {"vae_name": "flux2-vae.safetensors"}, "class_type": "VAELoader"},
        "104": {"inputs": {"samples": ["133", 0], "vae": ["102", 0]}, "class_type": "VAEDecode"},
        "105": {"inputs": {"width": ["148", 0], "height": ["148", 1], "batch_size": 1}, "class_type": "EmptyFlux2LatentImage"},
        "107": {"inputs": {"clip": ["146", 0], "text": prompt}, "class_type": "CLIPTextEncode"},
        "112": {"inputs": {"conditioning": ["107", 0], "latent": ["150", 0]}, "class_type": "ReferenceLatent"},
        "115": {"inputs": {"image": ["151", 0], "upscale_method": "lanczos", "resolution_steps": 1, "megapixels": ["135", 0]}, "class_type": "ImageScaleToTotalPixels"},
        "125": {"inputs": {"pixels": ["115", 0], "vae": ["102", 0]}, "class_type": "VAEEncode"},
        "126": {"inputs": {"unet_name": "flux-2-klein-9b.safetensors", "weight_dtype": "default"}, "class_type": "UNETLoader"},
        "133": {"inputs": {"seed": seed, "steps": steps, "cfg": 1, "sampler_name": "euler", "scheduler": "simple",
                           "denoise": 1, "model": ["161", 0], "positive": ["100", 0], "negative": ["136", 0],
                           "latent_image": ["105", 0]}, "class_type": "KSampler"},
        "135": {"inputs": {"value": mp}, "class_type": "PrimitiveFloat"},
        "136": {"inputs": {"conditioning": ["107", 0]}, "class_type": "ConditioningZeroOut"},
        "146": {"inputs": {"clip_name": "qwen_3_8b.safetensors", "type": "flux2", "device": "default"}, "class_type": "CLIPLoader"},
        "147": {"inputs": {"samples": ["125", 0], "vae": ["102", 0]}, "class_type": "VAEDecode"},
        "148": {"inputs": {"image": ["147", 0]}, "class_type": "GetImageSize"},
        "149": {"inputs": {"image": ["151", 0], "upscale_method": "lanczos", "crop": "center", "width": ["148", 0], "height": ["148", 1]}, "class_type": "ImageScale"},
        "150": {"inputs": {"pixels": ["149", 0], "vae": ["102", 0]}, "class_type": "VAEEncode"},
        "151": {"inputs": {"image": image}, "class_type": "LoadImage"},
        "160": {"inputs": {"model": ["126", 0], "lora_name": "klein_snofs_v1_4.safetensors", "strength_model": 0.9}, "class_type": "LoraLoaderModelOnly"},
        "161": {"inputs": {"model": ["160", 0], "lora_name": "lenovo_flux_klein9b.safetensors", "strength_model": 0.9}, "class_type": "LoraLoaderModelOnly"},
    }
    # Optional second reference image (validated Aug 31 2026): ReferenceLatent
    # APPENDS to reference_latents (CONDList), so chaining a second one adds a
    # second conditioning image. Image 1 stays the canvas (output size derives
    # from nodes 148/149/150); image 2 is a reference only. FluxGuidance must
    # read from the END of the chain.
    if image2 is not None:
        g.update({
            "212": {"inputs": {"conditioning": ["112", 0], "latent": ["225", 0]}, "class_type": "ReferenceLatent"},
            "215": {"inputs": {"image": ["251", 0], "upscale_method": "lanczos", "resolution_steps": 1, "megapixels": ["135", 0]}, "class_type": "ImageScaleToTotalPixels"},
            "225": {"inputs": {"pixels": ["215", 0], "vae": ["102", 0]}, "class_type": "VAEEncode"},
            "251": {"inputs": {"image": image2}, "class_type": "LoadImage"},
        })
        g["100"]["inputs"]["conditioning"] = ["212", 0]
    return g


def graph_klein_t2i(prompt, steps, seed, width, height):
    return {
        "9": {"inputs": {"filename_prefix": "Flux2Klein", "images": ["104", 0]}, "class_type": "SaveImage"},
        "100": {"inputs": {"conditioning": ["107", 0], "guidance": 4}, "class_type": "FluxGuidance"},
        "102": {"inputs": {"vae_name": "flux2-vae.safetensors"}, "class_type": "VAELoader"},
        "104": {"inputs": {"samples": ["133", 0], "vae": ["102", 0]}, "class_type": "VAEDecode"},
        "105": {"inputs": {"width": width, "height": height, "batch_size": 1}, "class_type": "EmptyFlux2LatentImage"},
        "107": {"inputs": {"text": prompt, "clip": ["146", 0]}, "class_type": "CLIPTextEncode"},
        "126": {"inputs": {"unet_name": "flux-2-klein-9b.safetensors", "weight_dtype": "default"}, "class_type": "UNETLoader"},
        "133": {"inputs": {"seed": seed, "steps": steps, "cfg": 1, "sampler_name": "euler", "scheduler": "simple",
                           "denoise": 1, "model": ["161", 0], "positive": ["100", 0], "negative": ["136", 0],
                           "latent_image": ["105", 0]}, "class_type": "KSampler"},
        "136": {"inputs": {"conditioning": ["107", 0]}, "class_type": "ConditioningZeroOut"},
        "146": {"inputs": {"clip_name": "qwen_3_8b.safetensors", "type": "flux2", "device": "default"}, "class_type": "CLIPLoader"},
        "160": {"inputs": {"model": ["126", 0], "lora_name": "klein_snofs_v1_4.safetensors", "strength_model": 0.9}, "class_type": "LoraLoaderModelOnly"},
        "161": {"inputs": {"model": ["160", 0], "lora_name": "lenovo_flux_klein9b.safetensors", "strength_model": 0.9}, "class_type": "LoraLoaderModelOnly"},
    }


# ── queue + poll + fetch ──────────────────────────────────────────────────
def run_graph(graph, outdir, timeout_s=1200):
    resp = json.loads(http(api("/prompt"), payload={"prompt": graph}, headers={"Content-Type": "application/json"}, timeout=30))
    if resp.get("node_errors"):
        raise RuntimeError(f"validation errors: {json.dumps(resp['node_errors'])[:800]}")
    pid = resp["prompt_id"]
    log(f"queued prompt {pid}")
    t0 = time.time()
    while time.time() - t0 < timeout_s:
        time.sleep(5)
        try:
            hist = json.loads(http(api(f"/history/{pid}"), timeout=15))
        except Exception:
            continue
        run = hist.get(pid)
        if not run:
            continue
        status = run.get("status", {})
        if status.get("status_str") == "error":
            msgs = [m for m in status.get("messages", []) if m[0] == "execution_error"]
            raise RuntimeError(f"execution error: {json.dumps(msgs)[:800]}")
        if status.get("completed"):
            for out in run.get("outputs", {}).values():
                for im in out.get("images", []):
                    if im.get("type") == "output":
                        url = api(f"/view?filename={urllib.parse.quote(im['filename'])}&type=output&subfolder={urllib.parse.quote(im.get('subfolder', ''))}")
                        data = http(url, timeout=120)
                        local = f"{outdir}/{im['filename']}"
                        with open(local, "wb") as f:
                            f.write(data)
                        return local
    raise RuntimeError("timed out waiting for generation")


def main():
    import urllib.parse  # noqa: F401 (used in run_graph)
    ap = argparse.ArgumentParser()
    ap.add_argument("prompt")
    ap.add_argument("--workflow", default="klein-edit", choices=list(FAMILY))
    ap.add_argument("--image", help="primary image (the canvas for edits)")
    ap.add_argument("--image2", help="optional second reference image (klein-edit only; image1 stays the canvas)")
    ap.add_argument("--steps", type=int, default=4)
    ap.add_argument("--seed", type=int, default=None)
    ap.add_argument("--mp", type=float, default=1.0, help="reference megapixels (edit workflows)")
    ap.add_argument("--width", type=int, default=1008)
    ap.add_argument("--height", type=int, default=1024)
    ap.add_argument("--outdir", default="/tmp/comfy-edit")
    args = ap.parse_args()

    wf = args.workflow
    seed = args.seed if args.seed is not None else random.randint(0, 2**48)
    needs_image = wf in ("qwen-edit", "klein-edit")
    if needs_image and not args.image:
        ap.error(f"--image is required for {wf}")
    if args.image2 and wf != "klein-edit":
        ap.error("--image2 is only supported by klein-edit")

    import os
    os.makedirs(args.outdir, exist_ok=True)

    ensure_family(wf)

    image_name = None
    image2_name = None
    if needs_image:
        log(f"uploading {args.image} ...")
        image_name = upload_image(args.image)
        log(f"uploaded as {image_name}")
    if args.image2:
        log(f"uploading {args.image2} (reference 2) ...")
        image2_name = upload_image(args.image2)
        log(f"uploaded as {image2_name}")

    if wf == "qwen-edit":
        g = graph_qwen_edit(args.prompt, image_name, args.steps, seed, args.mp)
    elif wf == "klein-edit":
        g = graph_klein_edit(args.prompt, image_name, args.steps, seed, args.mp, image2=image2_name)
    else:
        g = graph_klein_t2i(args.prompt, args.steps, seed, args.width, args.height)

    out = run_graph(g, args.outdir)
    print(out)


if __name__ == "__main__":
    main()
