# Omarchy Hubble Wallpapers (`outcrop.hubble`)

Per-monitor **Hubble Space Telescope** wallpaper rotator for the [Omarchy](https://omarchy.org/) shell, featuring slow cinema-grade crossfades, a strict 10-minute cross-monitor cooldown, and an interactive bar panel showing live NASA/ESA science descriptions with direct `esahubble.org` links for every monitor.

Also includes the **ComfyUI streaming batch pipeline** (`comfyui/`) used to denoise, conditionally upscale, and frame ESA/Hubble archive photos (including 400+ megapixel mosaics) cleanly to 4K.

## Features

- **Independent Per-Monitor Slow Crossfades**: Double-buffered GPU-accelerated `3.2s` `InOutSine` crossfades per display (`WlrLayer.Bottom`, click-through), waiting for async image decode before starting each fade so there is zero flash or flicker.
- **Full-Density Edge-to-Edge Fill (or Fit)**: Defaults to crisp edge-to-edge `Fill` (`PreserveAspectCrop`) decoded against the monitor's longest physical edge so square/portrait nebulae stay razor-sharp even on ultrawide and 4K displays, with a 1-click switch to `Fit` (full nebula on pure deep-space black).
- **10-Minute Cross-Monitor Cooldown**: No two monitors ever display the same image simultaneously, and once an image leaves any monitor it stays locked out across all displays for 10 minutes (persisted across reloads).
- **Staggered Rotation**: Gently advances one monitor at a time (default 5 min per monitor, selectable `1m` / `3m` / `5m` / `10m`) and periodically rescans the wallpaper directory so newly rendered ComfyUI outputs enter rotation automatically.
- **Live Deep-Space Info & ESA/Hubble Links**: Click the telescope icon (`󰭎`) in the bar to see what is currently orbiting each display, read the official NASA/ESA blurb parsed from `CREDITS.txt`, advance any single monitor, shuffle all displays, or open the official `esahubble.org` page.
- **Instant On/Off Toggle**: Toggle cleanly via the popup switch or right-click the bar icon; when off, the overlay fades away smoothly to reveal your regular Omarchy theme background and releases GPU textures & timers.

## Install (Omarchy Shell Plugin)

```bash
omarchy plugin add https://github.com/outcrop-labs/omarchy-hubble.git --enable
```

### Wallpaper & Credits Paths

By default, `bin/hubble-wallpaper-index` automatically checks (in order):

1. `~/ComfyUI/output/wallpaper`
2. `/mnt/storage/comfyui/output/wallpaper`
3. `~/Pictures/Hubble-Wallpapers`
4. `~/Pictures/Hubble`

You can override paths or timing anytime via `omarchy bar set`:

```bash
omarchy bar set outcrop.hubble wallpaperDir "$HOME/Pictures/Hubble-Wallpapers"
omarchy bar set outcrop.hubble creditsDir "$HOME/Pictures/Hubble"
omarchy bar set outcrop.hubble crossfadeMs 3200
omarchy bar set outcrop.hubble cooldownMinutes 10
```

### ESA/Hubble `CREDITS.txt` Format

Drop a `CREDITS.txt` (and optional `Notable/CREDITS.txt`) next to your source archive or wallpapers using numbered blocks:

```text
001  001 Hubble's View of Jupiter and Europa in August 2020.jpg
     Hubble's View of Jupiter and Europa in August 2020
     This latest image of Jupiter, taken by the NASA/ESA Hubble Space Telescope...
     https://esahubble.org/images/heic2017a/
```

Only validated `https://esahubble.org/...` links are opened, and all text from `CREDITS.txt` is rendered as strict `Text.PlainText`.

## Keyboard & Mouse Controls

- **Left-click telescope icon (`󰭎`)**: Open / close the **NOW ORBITING** panel
- **Right-click telescope icon**: Toggle Hubble wallpapers on / off
- **`T`** (panel open): Toggle on / off
- **`S`** or **`N`** (panel open): Shuffle all monitors

## Included ComfyUI Batch Pipeline (`comfyui/`)

The `comfyui/` folder bundles the streaming batch workflow and custom node pack built for denoising and upscaling ESA/Hubble archives without blowing up VRAM or crashing PIL on 400 MP mosaics:

- `comfyui/custom_nodes/comfyui_batch_wallpaper/__init__.py`
  - **`BatchFolderImagePaths`**: Streams images 1-by-1 via ComfyUI's native `OUTPUT_IS_LIST`, with `start_index`, `max_images`, `include_subfolders`, `name_filter`, and automatic stop/resume via `skip_existing_in`.
  - **`LoadImageSafe`**: Lifts PIL's decompression-bomb limit and uses fast libjpeg DCT pre-scaling + Lanczos to cap ultra-huge mosaics (e.g. 423 MP) before GPU processing.
  - **`SmartUpscaleWithModel`**: Runs `scunet_color_real_psnr.pth` (1x star-safe blended denoise) and conditionally runs `RealESRGAN_x2plus.pth` (skips images already `>= 4K`, auto-runs 1–2 passes up to 4x on smaller classics).
  - **`SaveImagePreserveName`**: Saves PNG/WebP/JPEG preserving the original Hubble filenames and subfolder layout.
- `comfyui/workflows/Hubble Wallpaper Denoise Upscale.json`

Required models (in ComfyUI's `models/upscale_models/`):
- `scunet_color_real_psnr.pth`
- `RealESRGAN_x2plus.pth`
- Plus [ComfyUI-KJNodes](https://github.com/kijai/ComfyUI-KJNodes) (`ImageResizeKJv2` with GPU `lanczos_antiring`).

## License

MIT — © 2026 Outcrop Labs. Hubble Space Telescope imagery is courtesy of NASA & ESA (`esahubble.org/copyright`).
