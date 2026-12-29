# Agent Runbook: Adding & Processing Hubble Wallpapers

This document is for coding agents (Claude Code, Codex, Antigravity, OpenCode, Pi, etc.) tasked with adding new Hubble, JWST, or NASA deep-space images to **`outcrop.hubble`**, processing them through the bundled ComfyUI batch pipeline, or contributing new defaults to this repository.

---

## 1. Repository & Runtime Layout

```text
omarchy-hubble/
├── manifest.json                                         # Omarchy plugin manifest (id: outcrop.hubble)
├── Service.qml                                           # Per-monitor crossfade renderer & 10m cooldown scheduler
├── BarWidget.qml                                         # Bar telescope button + NOW ORBITING info panel
├── i18n/en.json                                          # UI strings
├── bin/hubble-wallpaper-index                            # Scans bundled + user wallpaper dirs & parses CREDITS.txt
├── wallpapers/                                           # Default bundled 4K WebP (q=92) ESA/Hubble Top 100 set
│   ├── CREDITS.txt                                       # Official titles, science descriptions & esahubble.org URLs
│   └── 001 .. 100 *.webp
└── comfyui/
    ├── custom_nodes/comfyui_batch_wallpaper/__init__.py  # Streaming OOM-safe batch nodes
    └── workflows/Hubble Wallpaper Denoise Upscale.json   # Ready-to-run ComfyUI batch workflow
```

### How `bin/hubble-wallpaper-index` discovers images

By default (when `wallpaperDir` is blank in `shell.json`):
1. It loads the **bundled default set** from `<plugin-dir>/wallpapers/` and `<plugin-dir>/wallpapers/CREDITS.txt`.
2. It also checks common user/ComfyUI output locations (`~/ComfyUI/output/wallpaper`, `/mnt/storage/comfyui/output/wallpaper`, `~/Pictures/Hubble-Wallpapers`) and merges them in by `relStem` (relative path without extension):
   - Matching stems (e.g., a user's lossless local `.png` for `001 ...`) override the bundled `.webp`.
   - New files and subfolders (e.g., `Notable/003 Eagle Nebula.png` or `101 ...`) automatically join the live rotation pool.
3. Metadata is merged from `CREDITS.txt` and `Notable/CREDITS.txt` across `<plugin-dir>/wallpapers/`, the user's wallpaper directory, and `~/Pictures/Hubble`.

---

## 2. Adding New Source Images (ESA/Hubble, JWST, NASA)

### Step A: Download official high-res press images

Prefer official unwatermarked science press releases from:
- **ESA/Hubble**: `https://esahubble.org/images/<id>/` (download the *Large JPEG* or *Publication JPEG*, e.g. `https://cdn.esahubble.org/archives/images/large/<id>.jpg`)
- **ESA/Webb (JWST)**: `https://esawebb.org/images/<id>/`
- **NASA Science**: `https://science.nasa.gov/...`

Save raw source images into `~/Pictures/Hubble/` (or a named subfolder such as `~/Pictures/Hubble/Notable/` or `~/Pictures/Hubble/JWST/`) using a clean zero-padded prefix (`101 <Title>.jpg`, `102 <Title>.jpg`, etc.).

### Step B: Record metadata in `CREDITS.txt`

Every image should have a matching entry in `CREDITS.txt` (in the same directory as the source images or wallpapers, or in `wallpapers/CREDITS.txt` if committing into the repo). Follow this exact 4-line block format (blank line between entries):

```text
101  101 Pillars of Creation — Webb NIRCam.jpg
     Pillars of Creation — Webb NIRCam
     A lush, highly detailed landscape where new stars are forming inside dense clouds of gas and dust in the Eagle Nebula, 6,500 light-years away.
     https://esawebb.org/images/weic2216b/
```

Rules enforced by `bin/hubble-wallpaper-index` and `Service.qml`:
- Line 1: `<3-or-4-digit-number><2+ spaces><exact filename>` (the stem before the extension is matched against `.png`/`.webp`/`.jpg`).
- Line 2: Clean display title (<= 140 chars).
- Line 3+: Concise science description (plain text only — never HTML/Markdown; `BarWidget.qml` renders with `Text.PlainText`).
- Final line: Direct HTTPS learn-more URL matching `^https://(esahubble\.org|esawebb\.org|science\.nasa\.gov)/[A-Za-z0-9_/.%-]+$`.
- Respect ESA/NASA copyright terms (`esahubble.org/copyright`): preserve attribution when redistributing.

---

## 3. Processing New Images into 4K Wallpapers

### Option A: ComfyUI Batch Pipeline (Recommended — GPU Denoise + Conditional Upscale)

1. **Ensure the custom node pack & models are installed in ComfyUI**:
   - Copy `comfyui/custom_nodes/comfyui_batch_wallpaper/` into ComfyUI's `custom_nodes/` directory and restart ComfyUI.
   - Ensure [ComfyUI-KJNodes](https://github.com/kijai/ComfyUI-KJNodes) is installed (provides `ImageResizeKJv2` with GPU `lanczos_antiring`).
   - Place these two models in ComfyUI's `models/upscale_models/`:
     - `scunet_color_real_psnr.pth` (1x star-safe denoiser)
     - `RealESRGAN_x2plus.pth` (2x CNN upscaler — no diffusion hallucination)

2. **What the pipeline does per image (1-by-1 streaming, OOM-safe)**:
   - `BatchFolderImagePaths`: Streams paths via `OUTPUT_IS_LIST`, skipping files already present in `skip_existing_in`.
   - `LoadImageSafe`: Lifts `PIL.Image.MAX_IMAGE_PIXELS` (handles 400+ MP mosaics), uses fast libjpeg DCT pre-scaling + Lanczos to cap >4096 px frames before hitting GPU VRAM.
   - `SmartUpscaleWithModel` (SCUNet PSNR, `strength=0.75`): Strips JPEG compression noise while preserving faint pinpoint stars.
   - `SmartUpscaleWithModel` (RealESRGAN x2plus, `mode="fit"`, `max_passes=2`, `strength=0.90`): **Skips** images already `>= 4K` (preserving genuine telescope optics) and runs 1–2 passes (up to 4x) on smaller classics.
   - `ImageResizeKJv2` (`3840x2160`, `lanczos_antiring`, `keep_proportion="resize"`, `device="gpu"`): Sharp star-halo-free downscale.
   - `SaveImagePreserveName`: Saves under `output/wallpaper/` keeping the exact filename stem and subfolder hierarchy.

3. **Run headlessly via ComfyUI API (for agents)**:

```bash
python3 - <<'PY'
import json, time, urllib.request

COMFY_API = "http://127.0.0.1:8188"
prompt = {
    "2": {
        "class_type": "BatchFolderImagePaths",
        "inputs": {
            "folder": "/home/USER/Pictures/Hubble",     # replace with real source folder
            "start_index": 0,
            "max_images": 0,                            # 0 = all unrendered images
            "include_subfolders": False,                # True to include Notable/ etc.
            "skip_existing_in": "output/wallpaper",
            "output_format": "png",                     # or "webp"
            "name_filter": ""                           # e.g. "101, 102" to run specific files
        }
    },
    "3": {"class_type": "LoadImageSafe", "inputs": {"image_path": ["2", 0], "max_long_edge": 4096}},
    "4": {"class_type": "UpscaleModelLoader", "inputs": {"model_name": "scunet_color_real_psnr.pth"}},
    "5": {"class_type": "SmartUpscaleWithModel", "inputs": {"upscale_model": ["4", 0], "image": ["3", 0], "target_width": 3840, "target_height": 2160, "mode": "fit", "max_passes": 1, "strength": 0.75, "tile_size": 512}},
    "6": {"class_type": "UpscaleModelLoader", "inputs": {"model_name": "RealESRGAN_x2plus.pth"}},
    "7": {"class_type": "SmartUpscaleWithModel", "inputs": {"upscale_model": ["6", 0], "image": ["5", 0], "target_width": 3840, "target_height": 2160, "mode": "fit", "max_passes": 2, "strength": 0.9, "tile_size": 512}},
    "8": {"class_type": "ImageResizeKJv2", "inputs": {"image": ["7", 0], "width": 3840, "height": 2160, "upscale_method": "lanczos_antiring", "keep_proportion": "resize", "pad_color": "0, 0, 0", "crop_position": "center", "divisible_by": 2, "device": "gpu"}},
    "9": {"class_type": "SaveImagePreserveName", "inputs": {"images": ["8", 0], "filename_stem": ["2", 1], "output_folder": "output/wallpaper", "format": "png", "quality": 95, "overwrite": True, "embed_workflow": True}}
}
req = urllib.request.Request(f"{COMFY_API}/api/prompt", data=json.dumps({"prompt": prompt}).encode(), headers={"Content-Type": "application/json"})
pid = json.loads(urllib.request.urlopen(req).read())["prompt_id"]
print("Queued:", pid)
while True:
    hist = json.loads(urllib.request.urlopen(f"{COMFY_API}/api/history/{pid}").read())
    if pid in hist:
        print("Done:", hist[pid]["status"]["status_str"])
        break
    time.sleep(2)
PY
```

### Option B: Lightweight Fallback (No ComfyUI / CPU-only)

If ComfyUI is not available and the source photo is already high resolution (`>= 2560px`), resize safely with Pillow (`Image.MAX_IMAGE_PIXELS = None`) and save as WebP `q=92`:

```bash
python3 -c '
from PIL import Image, ImageOps
from pathlib import Path
import sys
Image.MAX_IMAGE_PIXELS = None
src, dst = Path(sys.argv[1]), Path(sys.argv[2])
with Image.open(src) as im:
    im = ImageOps.exif_transpose(im).convert("RGB")
    im.thumbnail((3840, 2160), Image.Resampling.LANCZOS)
    dst.parent.mkdir(parents=True, exist_ok=True)
    im.save(dst, format="WEBP", quality=92, method=4)
' input.jpg output.webp
```

---

## 4. Packaging New Wallpapers into This Git Repo

If committing new default wallpapers into `wallpapers/`:
- **Always encode to WebP `quality=92, method=4`** (keeps 100 4K wallpapers around ~53 MB instead of 560+ MB PNGs, with zero Git LFS requirement and fast `omarchy plugin add` clones).
- **Never commit symlinks** anywhere in the repository (`omarchy plugin validate` rejects symlinks for security).
- Update `wallpapers/CREDITS.txt` for every image added.

### Verification Checklist (Run Before Pushing)

```bash
# 1. Confirm every bundled image resolves to a title, description, and allowlisted URL
./bin/hubble-wallpaper-index --bundled-only | python3 -c "
import json, re, sys
d = json.load(sys.stdin)
url_re = re.compile(r'^https://(esahubble\.org|esawebb\.org|science\.nasa\.gov)/[A-Za-z0-9_/.%-]+$')
missing = [x['relStem'] for x in d['items'] if not url_re.match(x['url']) or not x['title']]
print(f'Bundled count: {d[\"count\"]} | Invalid/missing metadata: {len(missing)}', missing[:5])
assert d['count'] > 0 and not missing
"

# 2. Validate Omarchy plugin manifest & QML
omarchy plugin validate .
omarchy agent look plugin .

# 3. Reload the live shell (when testing local edits inside ~/.config/omarchy/plugins/outcrop.hubble)
omarchy-shell shell reloadPlugins
```
