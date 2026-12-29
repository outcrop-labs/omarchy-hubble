# Hubble (`outcrop.hubble`)

Per-monitor **Hubble Space Telescope** wallpaper rotator for the [Omarchy](https://omarchy.org/) shell—**pre-loaded with all 100 denoised, 4K-upscaled ESA/Hubble Top 100 wallpapers**, slow cinema-grade crossfades, a strict 10-minute cross-monitor cooldown, and an interactive bar panel showing live NASA/ESA science descriptions with direct `esahubble.org` links for every monitor.

![Hubble hero preview](preview.png)

Also includes the **ComfyUI streaming batch pipeline** (`comfyui/`) and an **[AGENTS.md](AGENTS.md)** runbook so you or your coding agent can add and process new Hubble, JWST, or NASA images seamlessly.

## Screenshots

### Bar Widget & Deep-Space Info Panel

![Hubble bar widget and NOW ORBITING panel](screenshots/panel.png)

### Blank Desktop Example

![Blank Omarchy desktop with live Hubble wallpaper](screenshots/desktop.png)

## Features

- **100 Ready-to-Orbit 4K Wallpapers Included**: Ships with the complete **ESA/Hubble Top 100** processed through SCUNet PSNR denoise + conditional RealESRGAN x2plus + GPU `lanczos_antiring` and packed as crisp `WebP q=92` (~53 MB total) alongside `wallpapers/CREDITS.txt`—works immediately after install with zero extra setup.
- **Works Across Any Monitor Layout (1 to N Displays)**: Automatically adapts to single-monitor laptops, multi-monitor desks, ultrawides, portrait screens, and hot-plugged/undocked displays.
- **Independent Per-Monitor Slow Crossfades**: Double-buffered GPU-accelerated `3.2s` `InOutSine` crossfades per display (`WlrLayer.Bottom`, click-through), waiting for async image decode before starting each fade so there is zero flash or flicker.
- **Full-Density Edge-to-Edge Fill (or Fit)**: Defaults to crisp edge-to-edge `Fill` (`PreserveAspectCrop`) decoded against the monitor's longest physical edge so square/portrait nebulae stay razor-sharp even on ultrawide and 4K displays, with a 1-click switch to `Fit` (full nebula on pure deep-space black).
- **10-Minute Cross-Monitor Cooldown**: No two monitors ever display the same image simultaneously, and once an image leaves any monitor it stays locked out across all displays for 10 minutes (persisted across reloads).
- **Live Deep-Space Info & ESA/Hubble Links**: Click the telescope icon (`󰭎`) in the bar to see what is currently orbiting each display, read the official NASA/ESA blurb, advance any single monitor, shuffle all displays, or open the official `esahubble.org` / `esawebb.org` / `science.nasa.gov` page.
- **Instant On/Off Toggle**: Toggle cleanly via the popup switch or right-click the bar icon; when off, the overlay fades away smoothly to reveal your regular Omarchy theme background and releases GPU textures & timers.

## Install

Review the repository, then add the plugin:

```bash
omarchy plugin add https://github.com/outcrop-labs/omarchy-hubble.git
```

Accept the prompt to enable the plugin during installation. For an unattended install from a repository you already trust:

```bash
omarchy plugin add https://github.com/outcrop-labs/omarchy-hubble.git --enable --yes
```

That's it—the bundled 100 Hubble wallpapers start orbiting immediately across all connected monitors.

## Update

```bash
omarchy plugin update outcrop.hubble
```

## Uninstall

Disable and remove the plugin cleanly:

```bash
omarchy plugin disable outcrop.hubble
omarchy plugin remove outcrop.hubble
```

Optional persisted state (toggle state, cadence, cooldown history) can also be removed:

```bash
rm -f ~/.local/state/omarchy/hubble-wallpapers.json
```

## Dependencies

- **Omarchy Shell** (Quickshell / Qt 6, standard on Omarchy)
- **Python 3** (standard library only, used by `bin/hubble-wallpaper-index` and atomic state writes)
- **`xdg-open`** (standard on Omarchy, used only when you click a validated *Learn more* link)
- **Optional**: ComfyUI + [ComfyUI-KJNodes](https://github.com/kijai/ComfyUI-KJNodes) + `scunet_color_real_psnr.pth` & `RealESRGAN_x2plus.pth` only if you want to batch-process additional raw archives via `comfyui/`.

## Configuration

By default, `bin/hubble-wallpaper-index` serves the bundled `wallpapers/` set and automatically merges any extra wallpapers found in `~/ComfyUI/output/wallpaper`, `/mnt/storage/comfyui/output/wallpaper`, or `~/Pictures/Hubble-Wallpapers` (matching filenames upgrade to your local copy, and new images join the pool).

Override settings anytime via `omarchy bar set`:

```bash
omarchy bar set outcrop.hubble wallpaperDir "$HOME/Pictures/Hubble-Wallpapers"
omarchy bar set outcrop.hubble creditsDir "$HOME/Pictures/Hubble"
omarchy bar set outcrop.hubble crossfadeMs 3200
omarchy bar set outcrop.hubble cooldownMinutes 10
```

## Keyboard & Mouse Controls

- **Left-click telescope icon (`󰭎`)**: Open / close the **NOW ORBITING** panel
- **Right-click telescope icon**: Toggle Hubble wallpapers on / off
- **`T`** (panel open): Toggle on / off
- **`S`** or **`N`** (panel open): Shuffle all monitors / next photo

## Security & Privacy

This plugin runs unsandboxed inside `omarchy-shell` when enabled. It requires no elevated privileges, modifies no user configuration files, and makes **zero background network requests**:

- **Commands executed**: `python3 bin/hubble-wallpaper-index` (bounded directory & `CREDITS.txt` scanner with depth, file-count, byte, and time limits), `python3 bin/hubble-state-io` (symlink-safe, bounded atomic reader/writer using `O_NOFOLLOW`, `tempfile.mkstemp` `0600` temp files, and `fstat` checks for `~/.local/state/omarchy/hubble-wallpapers.json`), and `xdg-open` (only when you explicitly click a learn-more link matching `^https://(esahubble\.org|esawebb\.org|science\.nasa\.gov)/`).
- **UI safety**: All dynamic strings from `CREDITS.txt` are rendered strictly as `Text.PlainText`.

## Adding & Processing New Photos (Humans & Agents)

See **[AGENTS.md](AGENTS.md)** for the full step-by-step runbook (including ComfyUI API automation, `CREDITS.txt` formatting, WebP packaging, and validation checks).

## License & Imagery Credits

Code is licensed under the [MIT License](LICENSE) — © 2026 Outcrop Labs. Hubble Space Telescope imagery is courtesy of NASA & ESA; full per-image credit links are preserved in [`wallpapers/CREDITS.txt`](wallpapers/CREDITS.txt) (`esahubble.org/copyright`).
