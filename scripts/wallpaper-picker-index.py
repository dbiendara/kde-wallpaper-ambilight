#!/usr/bin/env python3
"""Baut den schnellen Thumbnail- & Farbpaletten-Index für den Quickshell Wallpaper-Picker.

Erzeugt 360x202-Thumbnails in ~/.cache/wallpaper-picker-thumbs/ (inkrementell)
und schreibt ~/.cache/wallpaper-picker-index.json.
"""

from __future__ import annotations

import colorsys
import concurrent.futures
import hashlib
import json
import os
import sys
from pathlib import Path

WALL_DIR = Path("/home/dennis/Bilder/Wallpaper")
CACHE_DIR = Path.home() / ".cache"
THUMB_DIR = CACHE_DIR / "wallpaper-picker-thumbs"
INDEX_FILE = CACHE_DIR / "wallpaper-picker-index.json"
ALLOWED_EXTS = {".jpg", ".jpeg", ".png", ".webp"}


def is_excluded(path: Path) -> bool:
    low = str(path).lower()
    if "/.git/" in low:
        return True
    for part in path.relative_to(WALL_DIR).parts[:-1]:
        pl = part.lower()
        if pl.startswith("vertical") or pl.startswith("_aussortiert"):
            return True
    return False


def extract_swatches(im) -> list[str]:
    """Extrahiert 3 repräsentative, gut sichtbare Farb-Swatches aus einem Pillow-Image."""
    small = im.resize((48, 27))
    pixels = list(small.get_flattened_data()) if hasattr(small, "get_flattened_data") else list(small.getdata())
    buckets: dict[int, list[tuple[int, int, int]]] = {}
    for r, g, b in pixels:
        mx = max(r, g, b)
        mn = min(r, g, b)
        if mx < 32:
            continue
        sat = (mx - mn) / mx if mx else 0.0
        if sat < 0.16:
            continue
        h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
        b_idx = int(h * 18) % 18
        buckets.setdefault(b_idx, []).append((r, g, b))

    if not buckets:
        return ["#d98a4e", "#b86b35", "#6e4c3b"]

    ordered = sorted(buckets.items(), key=lambda kv: len(kv[1]), reverse=True)
    chosen: list[int] = []
    swatches: list[str] = []
    for b_idx, cols in ordered:
        if any(min(abs(b_idx - c), 18 - abs(b_idx - c)) < 2 for c in chosen):
            continue
        chosen.append(b_idx)
        ar = sum(c[0] for c in cols) // len(cols)
        ag = sum(c[1] for c in cols) // len(cols)
        ab = sum(c[2] for c in cols) // len(cols)
        h, s, v = colorsys.rgb_to_hsv(ar / 255.0, ag / 255.0, ab / 255.0)
        s = min(1.0, max(0.45, s * 1.15))
        v = min(0.95, max(0.55, v * 1.10))
        rr, gg, bb = colorsys.hsv_to_rgb(h, s, v)
        swatches.append(f"#{int(rr * 255):02x}{int(gg * 255):02x}{int(bb * 255):02x}")
        if len(swatches) == 3:
            break

    while len(swatches) < 3:
        swatches.append(swatches[-1])
    return swatches


def process_one(args: tuple[Path, dict | None]) -> dict | None:
    path, prev = args
    try:
        st = path.stat()
    except OSError:
        return None

    rel = path.relative_to(WALL_DIR)
    folder = rel.parent.as_posix() if rel.parent != Path(".") else "Wallpaper"
    key = hashlib.sha1(f"{path}:{st.st_mtime_ns}:{st.st_size}".encode("utf-8")).hexdigest()[:16]
    thumb_path = THUMB_DIR / f"{key}.jpg"

    if prev and prev.get("key") == key and thumb_path.is_file() and prev.get("swatches"):
        return {
            "path": str(path),
            "name": path.stem,
            "filename": path.name,
            "folder": folder,
            "thumb": str(thumb_path),
            "key": key,
            "swatches": prev["swatches"],
        }

    try:
        from PIL import Image, ImageOps

        with Image.open(path) as im:
            im = ImageOps.exif_transpose(im).convert("RGB")
            swatches = extract_swatches(im)
            thumb = ImageOps.fit(im, (360, 202), method=Image.Resampling.LANCZOS)
            tmp_thumb = THUMB_DIR / f"{key}.tmp.jpg"
            thumb.save(tmp_thumb, format="JPEG", quality=84, optimize=True)
            os.replace(tmp_thumb, thumb_path)
    except Exception:
        return None

    return {
        "path": str(path),
        "name": path.stem,
        "filename": path.name,
        "folder": folder,
        "thumb": str(thumb_path),
        "key": key,
        "swatches": swatches,
    }


def reject_wallpaper(target_path: str) -> None:
    src = Path(target_path)
    if not src.is_file():
        return
    reject_dir = WALL_DIR / "_aussortiert"
    reject_dir.mkdir(parents=True, exist_ok=True)
    dst = reject_dir / src.name
    if dst.exists():
        import time
        dst = reject_dir / f"{int(time.time())}-{src.name}"
    os.replace(src, dst)


def build_index() -> list[dict]:
    THUMB_DIR.mkdir(parents=True, exist_ok=True)
    prev_map: dict[str, dict] = {}
    if INDEX_FILE.is_file():
        try:
            for item in json.loads(INDEX_FILE.read_text(encoding="utf-8")):
                if isinstance(item, dict) and "path" in item:
                    prev_map[item["path"]] = item
        except Exception:
            pass

    files: list[Path] = []
    if WALL_DIR.is_dir():
        for root_dir, dirs, filenames in os.walk(WALL_DIR):
            dirs[:] = sorted(
                d for d in dirs
                if d != ".git" and not d.lower().startswith("vertical") and not d.lower().startswith("_aussortiert")
            )
            for fn in sorted(filenames):
                p = Path(root_dir) / fn
                if p.suffix.lower() in ALLOWED_EXTS and not is_excluded(p):
                    files.append(p)

    work = [(p, prev_map.get(str(p))) for p in files]
    items: list[dict] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, os.cpu_count() or 4)) as ex:
        for res in ex.map(process_one, work):
            if res is not None:
                items.append(res)

    # Verwaiste Thumbnails bereinigen
    valid_thumbs = {Path(it["thumb"]).name for it in items}
    for f in THUMB_DIR.glob("*.jpg"):
        if f.name not in valid_thumbs:
            try:
                f.unlink()
            except OSError:
                pass

    tmp = INDEX_FILE.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(items, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp, INDEX_FILE)
    return items


def main() -> None:
    if len(sys.argv) >= 3 and sys.argv[1] == "--reject":
        reject_wallpaper(sys.argv[2])
        build_index()
        return
    items = build_index()
    print(f"Wallpaper-Index bereit: {len(items)} Bilder")


if __name__ == "__main__":
    main()
