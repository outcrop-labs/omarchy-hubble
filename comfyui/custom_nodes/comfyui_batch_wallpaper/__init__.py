"""
comfyui_batch_wallpaper — Streaming, OOM-safe batch folder loader, conditional smart upscaler/denoiser,
and filename-preserving wallpaper saver for ComfyUI.
"""

from __future__ import annotations

import json
import os
from pathlib import Path

import numpy as np
import torch
from PIL import Image, ImageOps
from PIL.PngImagePlugin import PngInfo

import comfy.model_management as model_management
import comfy.utils
import folder_paths

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".tif", ".tiff"}


def _safe_rel_stem(root: Path, path: Path) -> str:
    rel = path.relative_to(root).with_suffix("")
    return rel.as_posix()


def _resolve_output_folder(output_folder: str) -> Path:
    raw = output_folder.strip()
    if not raw:
        return Path(folder_paths.get_output_directory()) / "wallpaper"
    expanded = Path(os.path.expanduser(raw))
    if expanded.is_absolute():
        return expanded
    # Relative paths resolve cleanly inside ComfyUI's output directory
    if expanded.parts and expanded.parts[0] == "output":
        expanded = Path(*expanded.parts[1:]) if len(expanded.parts) > 1 else Path(".")
    return Path(folder_paths.get_output_directory()) / expanded


class BatchFolderImagePaths:
    """Scans a folder of images and yields paths + filename stems as a ComfyUI list so downstream
    nodes stream one image at a time (constant memory, mixed resolutions supported)."""

    @classmethod
    def INPUT_TYPES(cls):
        return {
            "required": {
                "folder": ("STRING", {"default": "~/Pictures/Hubble", "multiline": False}),
                "start_index": ("INT", {"default": 0, "min": 0, "max": 100000, "step": 1}),
                "max_images": ("INT", {"default": 0, "min": 0, "max": 100000, "step": 1}),
                "include_subfolders": ("BOOLEAN", {"default": False}),
                "skip_existing_in": ("STRING", {"default": "output/wallpaper", "multiline": False}),
                "output_format": (["png", "webp", "jpeg"], {"default": "png"}),
            },
            "optional": {
                "name_filter": ("STRING", {"default": "", "multiline": False}),
            },
        }

    RETURN_TYPES = ("STRING", "STRING", "INT")
    RETURN_NAMES = ("image_path", "filename_stem", "total_count")
    OUTPUT_IS_LIST = (True, True, False)
    FUNCTION = "scan"
    CATEGORY = "image/batch"

    @classmethod
    def IS_CHANGED(cls, **kwargs):
        return float("NaN")

    def scan(
        self,
        folder: str,
        start_index: int,
        max_images: int,
        include_subfolders: bool,
        skip_existing_in: str,
        output_format: str,
        name_filter: str = "",
    ):
        root = Path(os.path.expanduser(folder.strip()))
        if not root.is_dir():
            raise ValueError(f"Source folder does not exist: {root}")

        iterator = root.rglob("*") if include_subfolders else root.iterdir()
        files = sorted(
            p for p in iterator
            if p.is_file() and p.suffix.lower() in IMAGE_EXTS
        )

        flt = name_filter.strip().lower()
        if flt:
            tokens = [t.strip() for t in flt.split(",") if t.strip()]
            files = [p for p in files if any(tok in p.name.lower() for tok in tokens)]

        if start_index > 0:
            files = files[start_index:]

        ext = "jpg" if output_format == "jpeg" else output_format
        skip_dir = _resolve_output_folder(skip_existing_in) if skip_existing_in.strip() else None

        paths: list[str] = []
        stems: list[str] = []
        for p in files:
            stem = _safe_rel_stem(root, p)
            if skip_dir is not None and (skip_dir / f"{stem}.{ext}").is_file():
                continue
            paths.append(str(p))
            stems.append(stem)
            if max_images > 0 and len(paths) >= max_images:
                break

        if not paths:
            raise ValueError(
                f"No images left to process in {root} "
                f"(matched={len(files)}, skip_existing_in={skip_existing_in!r})."
            )

        return (paths, stems, len(paths))


class LoadImageSafe:
    """Loads a single image from an absolute path without PIL DecompressionBomb failures,
    optionally capping ultra-high-res mosaics (e.g. 400MP Hubble frames) before GPU processing."""

    @classmethod
    def INPUT_TYPES(cls):
        return {
            "required": {
                "image_path": ("STRING", {"forceInput": True}),
                "max_long_edge": ("INT", {"default": 4096, "min": 0, "max": 16384, "step": 64}),
            },
        }

    RETURN_TYPES = ("IMAGE", "INT", "INT")
    RETURN_NAMES = ("image", "orig_width", "orig_height")
    FUNCTION = "load"
    CATEGORY = "image/batch"

    def load(self, image_path: str, max_long_edge: int):
        prev_max = Image.MAX_IMAGE_PIXELS
        Image.MAX_IMAGE_PIXELS = None
        try:
            with Image.open(image_path) as im:
                orig_w, orig_h = im.size
                if max_long_edge > 0 and max(orig_w, orig_h) > max_long_edge * 2:
                    try:
                        im.draft("RGB", (max_long_edge * 2, max_long_edge * 2))
                    except Exception:
                        pass
                im = ImageOps.exif_transpose(im)
                if im.mode != "RGB":
                    im = im.convert("RGB")
                w, h = im.size
                if max_long_edge > 0 and max(w, h) > max_long_edge:
                    scale = max_long_edge / float(max(w, h))
                    new_w = max(2, int(round(w * scale)))
                    new_h = max(2, int(round(h * scale)))
                    im = im.resize((new_w, new_h), Image.Resampling.LANCZOS)
                arr = np.asarray(im, dtype=np.float32) / 255.0
        finally:
            Image.MAX_IMAGE_PIXELS = prev_max

        tensor = torch.from_numpy(arr).unsqueeze(0)
        return (tensor, orig_w, orig_h)


class SmartUpscaleWithModel:
    """Runs a ComfyUI upscale/denoise model (SCUNet 1x, RealESRGAN 2x/4x, etc.) with:
    - Conditional skip when image already meets target resolution (for scale > 1 models)
    - Automatic multi-pass upscaling for small images (e.g. 465px -> 930px -> 1860px)
    - Optional strength blending (great for preserving pinpoint stars with SCUNet denoise)
    """

    @classmethod
    def INPUT_TYPES(cls):
        return {
            "required": {
                "upscale_model": ("UPSCALE_MODEL",),
                "image": ("IMAGE",),
                "target_width": ("INT", {"default": 3840, "min": 256, "max": 16384, "step": 16}),
                "target_height": ("INT", {"default": 2160, "min": 256, "max": 16384, "step": 16}),
                "mode": (["fit", "cover", "always"], {"default": "fit"}),
                "max_passes": ("INT", {"default": 2, "min": 1, "max": 3, "step": 1}),
                "strength": ("FLOAT", {"default": 1.0, "min": 0.0, "max": 1.0, "step": 0.05}),
                "tile_size": ("INT", {"default": 512, "min": 256, "max": 1024, "step": 64}),
            },
        }

    RETURN_TYPES = ("IMAGE",)
    RETURN_NAMES = ("image",)
    FUNCTION = "run"
    CATEGORY = "image/upscaling"

    def _run_once(self, upscale_model, image: torch.Tensor, tile_size: int) -> torch.Tensor:
        device = upscale_model.patcher.load_device
        alpha = None
        if image.shape[-1] == 4:
            alpha = image[..., 3:4]
            image = image[..., :3]

        memory_required = (tile_size * tile_size * 3) * image.element_size() * max(upscale_model.scale, 1.0) * 384.0
        memory_required += image.nelement() * image.element_size()
        model_management.load_models_gpu([upscale_model.patcher], memory_required=memory_required, force_full_load=True)

        in_img = image.movedim(-1, -3).to(device)
        tile = tile_size
        overlap = 32
        output_device = model_management.intermediate_device()

        while True:
            try:
                steps = in_img.shape[0] * comfy.utils.get_tiled_scale_steps(
                    in_img.shape[3], in_img.shape[2], tile_x=tile, tile_y=tile, overlap=overlap
                )
                pbar = comfy.utils.ProgressBar(steps)
                s = comfy.utils.tiled_scale(
                    in_img,
                    lambda a: upscale_model(a.float()),
                    tile_x=tile,
                    tile_y=tile,
                    overlap=overlap,
                    upscale_amount=upscale_model.scale,
                    pbar=pbar,
                    output_device=output_device,
                )
                break
            except Exception as e:
                model_management.raise_non_oom(e)
                tile //= 2
                if tile < 128:
                    raise

        s = torch.clamp(s.movedim(-3, -1), min=0.0, max=1.0).to(model_management.intermediate_dtype())
        if alpha is not None:
            alpha = comfy.utils.common_upscale(
                alpha.movedim(-1, -3).to(s), s.shape[2], s.shape[1], "bilinear", "disabled"
            )
            s = torch.cat((s, alpha.movedim(-3, -1)), dim=-1)
        return s

    @staticmethod
    def _needs_upscale(h: int, w: int, target_w: int, target_h: int, mode: str) -> bool:
        if mode == "always":
            return True
        if mode == "cover":
            return w < target_w or h < target_h
        return w < target_w and h < target_h

    def run(
        self,
        upscale_model,
        image: torch.Tensor,
        target_width: int,
        target_height: int,
        mode: str,
        max_passes: int,
        strength: float,
        tile_size: int,
    ):
        if strength <= 0.0:
            return (image,)

        scale = int(getattr(upscale_model, "scale", 1) or 1)

        if scale <= 1:
            out = self._run_once(upscale_model, image, tile_size)
            if strength < 1.0:
                out = torch.clamp(image * (1.0 - strength) + out * strength, 0.0, 1.0)
            return (out,)

        cur = image
        passes = 0
        while passes < max_passes:
            _, h, w, _ = cur.shape
            if not self._needs_upscale(h, w, target_width, target_height, mode):
                break
            if max(w, h) * scale > max(target_width, target_height) * 2 and passes > 0:
                break
            upscaled = self._run_once(upscale_model, cur, tile_size)
            if strength < 1.0:
                ref = comfy.utils.common_upscale(
                    cur.movedim(-1, -3), upscaled.shape[2], upscaled.shape[1], "lanczos", "disabled"
                ).movedim(-3, -1).to(upscaled.device)
                upscaled = torch.clamp(ref * (1.0 - strength) + upscaled * strength, 0.0, 1.0)
            cur = upscaled
            passes += 1
            if mode == "always":
                break

        return (cur,)


class SaveImagePreserveName:
    """Saves each processed image preserving its original filename stem (and optional subfolder structure)."""

    @classmethod
    def INPUT_TYPES(cls):
        return {
            "required": {
                "images": ("IMAGE",),
                "filename_stem": ("STRING", {"forceInput": True}),
                "output_folder": ("STRING", {"default": "output/wallpaper", "multiline": False}),
                "format": (["png", "webp", "jpeg"], {"default": "png"}),
                "quality": ("INT", {"default": 95, "min": 50, "max": 100, "step": 1}),
                "overwrite": ("BOOLEAN", {"default": True}),
                "embed_workflow": ("BOOLEAN", {"default": True}),
            },
            "hidden": {
                "prompt": "PROMPT",
                "extra_pnginfo": "EXTRA_PNGINFO",
            },
        }

    RETURN_TYPES = ()
    FUNCTION = "save"
    OUTPUT_NODE = True
    CATEGORY = "image/batch"

    def save(
        self,
        images: torch.Tensor,
        filename_stem: str,
        output_folder: str,
        format: str,
        quality: int,
        overwrite: bool,
        embed_workflow: bool,
        prompt=None,
        extra_pnginfo=None,
    ):
        out_root = _resolve_output_folder(output_folder)
        out_root.mkdir(parents=True, exist_ok=True)
        comfy_output = Path(folder_paths.get_output_directory()).resolve()

        ext = "jpg" if format == "jpeg" else format
        ui_results = []

        for idx, img_tensor in enumerate(images):
            arr = np.clip(img_tensor.cpu().numpy() * 255.0, 0, 255).astype(np.uint8)
            pil_img = Image.fromarray(arr)

            suffix = f"_{idx:02d}" if images.shape[0] > 1 else ""
            target = out_root / f"{filename_stem}{suffix}.{ext}"
            target.parent.mkdir(parents=True, exist_ok=True)

            if not overwrite and target.exists():
                n = 1
                while (out_root / f"{filename_stem}{suffix}_{n:03d}.{ext}").exists():
                    n += 1
                target = out_root / f"{filename_stem}{suffix}_{n:03d}.{ext}"

            if format == "png":
                pnginfo = None
                if embed_workflow:
                    pnginfo = PngInfo()
                    if prompt is not None:
                        pnginfo.add_text("prompt", json.dumps(prompt))
                    if extra_pnginfo is not None:
                        for k, v in extra_pnginfo.items():
                            pnginfo.add_text(k, json.dumps(v))
                pil_img.save(target, format="PNG", pnginfo=pnginfo, compress_level=4)
            elif format == "webp":
                pil_img.save(target, format="WEBP", quality=quality, method=4)
            else:
                if pil_img.mode != "RGB":
                    pil_img = pil_img.convert("RGB")
                pil_img.save(target, format="JPEG", quality=quality, subsampling=0)

            try:
                rel = target.resolve().relative_to(comfy_output)
                ui_results.append({
                    "filename": rel.name,
                    "subfolder": "" if str(rel.parent) == "." else rel.parent.as_posix(),
                    "type": "output",
                })
            except ValueError:
                pass

        return {"ui": {"images": ui_results}}


NODE_CLASS_MAPPINGS = {
    "BatchFolderImagePaths": BatchFolderImagePaths,
    "LoadImageSafe": LoadImageSafe,
    "SmartUpscaleWithModel": SmartUpscaleWithModel,
    "SaveImagePreserveName": SaveImagePreserveName,
}

NODE_DISPLAY_NAME_MAPPINGS = {
    "BatchFolderImagePaths": "Batch Folder Image Paths (Streaming)",
    "LoadImageSafe": "Load Image (Safe Huge-Res Cap)",
    "SmartUpscaleWithModel": "Smart Upscale / Denoise (Conditional)",
    "SaveImagePreserveName": "Save Image (Preserve Filename)",
}

__all__ = ["NODE_CLASS_MAPPINGS", "NODE_DISPLAY_NAME_MAPPINGS"]
