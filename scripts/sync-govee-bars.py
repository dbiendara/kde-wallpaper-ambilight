#!/usr/bin/env python3
"""Synchronisiert die 4 Einzel-Bars der Govee Flow Plus Lichtbalken (Oben-Links, Oben-Rechts,
Unten-Links, Unten-Rechts) direkt über die Govee Platform API (Batch-Segment-Calls).
- Sofortiges Umschalten ohne 15-Segment-Rate-Limit (nur 2 Farb-Calls pro Controller, parallel)
- Obere Bars: 100 % Helligkeit, untere Subbars: 72 % Helligkeit (~28 % dunkler)
- 100 % Sättigung & intelligentes Hue-Histogramm pro Bild-Quadrant
- S/W-Wallpaper: automatisches Orange/Bernstein-Fallback
Nur aktiv, wenn ~/.cache/govee-sync-enabled existiert (oder --force).
"""

import colorsys
import json
import os
import signal
import sys
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ENV_FILE = Path.home() / ".config/kde-material-you-colors/govee-sync.env"
FLAG_FILE = Path.home() / ".cache/govee-sync-enabled"
WALLPAPER_STATE_FILE = Path.home() / ".cache/current-sync-wallpaper.txt"
PID_FILE = Path.home() / ".cache/sync-govee-bars.pid"

GOVEE_API_URL = "https://openapi.api.govee.com/router/api/v1/device/control"

LEFT_SEGMENTS = [0, 1, 2, 3, 4, 5, 6]
RIGHT_SEGMENTS = [7, 8, 9, 10, 11, 12, 13, 14]

TOP_BRIGHTNESS = 100
SUB_BRIGHTNESS = 72  # ~28 % dunkler als oben


def kill_previous_instance() -> None:
    """Beendet einen ggf. noch laufenden vorherigen Sync-Lauf (bei schnellem Durchklicken)."""
    try:
        if PID_FILE.exists():
            old_pid = int(PID_FILE.read_text(encoding="utf-8").strip())
            if old_pid != os.getpid():
                os.kill(old_pid, signal.SIGTERM)
    except Exception:
        pass
    try:
        PID_FILE.parent.mkdir(parents=True, exist_ok=True)
        PID_FILE.write_text(str(os.getpid()), encoding="utf-8")
    except Exception:
        pass


def load_env() -> dict[str, str]:
    if not ENV_FILE.is_file():
        return {}
    data: dict[str, str] = {}
    for line in ENV_FILE.read_text(encoding="utf-8").splitlines():
        if "=" in line and not line.strip().startswith("#"):
            k, v = line.split("=", 1)
            data[k.strip()] = v.strip()
    return data


def govee_control(api_key: str, sku: str, device: str, cap_type: str, instance: str, value) -> None:
    body = {
        "requestId": str(uuid.uuid4()),
        "payload": {
            "sku": sku,
            "device": device,
            "capability": {
                "type": cap_type,
                "instance": instance,
                "value": value,
            },
        },
    }
    req = urllib.request.Request(
        GOVEE_API_URL,
        data=json.dumps(body).encode("utf-8"),
        headers={"Govee-API-Key": api_key, "Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=8) as r:
        r.read()


def rgb_to_int(rgb: tuple[int, int, int]) -> int:
    return (rgb[0] << 16) | (rgb[1] << 8) | rgb[2]


def dominant_vivid_color(
    pxs: list[tuple[int, int, int]],
    fallback_hue: float | None = None,
) -> tuple[tuple[int, int, int], float]:
    """Ermittelt die dominierende, vollgesättigte Farbe (s=1.0, v=1.0) einer Pixel-Region
    sowie einen Helligkeitsfaktor (0.35..1.0) für sehr dunkle Bereiche.
    """
    buckets = [0.0] * 36
    total_colored = 0
    avg_v = 0.0

    for r, g, b in pxs:
        h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
        avg_v += v
        if s >= 0.16 and v >= 0.14:
            buckets[int(h * 36) % 36] += (s ** 1.3) * (v ** 0.8)
            total_colored += 1

    avg_v /= max(1, len(pxs))

    if total_colored >= max(3, int(len(pxs) * 0.05)):
        best_bucket = max(range(36), key=lambda i: buckets[i])
        hue = (best_bucket + 0.5) / 36.0
        rr, gg, bb = colorsys.hsv_to_rgb(hue, 1.0, 1.0)
        bri_factor = 1.0 if avg_v >= 0.22 else 0.65
        return (int(rr * 255), int(gg * 255), int(bb * 255)), bri_factor

    # Achromatischer / sehr dunkler Quadrant -> dominanter Farbton des Gesamtbildes
    hue = fallback_hue if fallback_hue is not None else 0.07
    rr, gg, bb = colorsys.hsv_to_rgb(hue, 1.0, 1.0)
    bri_factor = 0.35 if avg_v < 0.18 else 0.70
    return (int(rr * 255), int(gg * 255), int(bb * 255)), bri_factor


def sample_quadrants() -> dict[str, tuple[tuple[int, int, int], float]]:
    """Liefert die 4 Bar-Farben + Helligkeitsfaktor:
    top_left, top_right, sub_left, sub_right.
    """
    orange_fallback = {
        "top_left": ((255, 95, 0), 1.0),
        "top_right": ((255, 135, 0), 1.0),
        "sub_left": ((255, 65, 0), 1.0),
        "sub_right": ((255, 105, 0), 1.0),
    }

    try:
        if not WALLPAPER_STATE_FILE.exists():
            return orange_fallback
        wp_path = Path(WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip())
        if "monochrome" in str(wp_path).lower() or not wp_path.is_file():
            return orange_fallback

        from PIL import Image
        im = Image.open(wp_path).convert("RGB")
        small = im.resize((64, 36), Image.Resampling.BILINEAR)
        all_pxs = list(small.get_flattened_data()) if hasattr(small, "get_flattened_data") else list(small.getdata())

        # Monochrom-Check (< 4 % farbige Pixel -> Orange-Fallback)
        colored = sum(
            1
            for r, g, b in all_pxs
            if (max(r, g, b) > 38 and (max(r, g, b) - min(r, g, b)) / max(r, g, b) >= 0.16)
        )
        if colored < len(all_pxs) * 0.04:
            return orange_fallback

        # Globaler dominanter Farbton als Fallback für tiefschwarze Quadranten
        dom_rgb, _ = dominant_vivid_color(all_pxs)
        dom_hue = colorsys.rgb_to_hsv(dom_rgb[0] / 255.0, dom_rgb[1] / 255.0, dom_rgb[2] / 255.0)[0]

        w, h = small.size

        def region_pxs(x0: float, y0: float, x1: float, y1: float) -> list[tuple[int, int, int]]:
            crop = small.crop((int(w * x0), int(h * y0), int(w * x1), int(h * y1)))
            return list(crop.get_flattened_data()) if hasattr(crop, "get_flattened_data") else list(crop.getdata())

        return {
            "top_left": dominant_vivid_color(region_pxs(0.0, 0.0, 0.45, 0.50), dom_hue),
            "top_right": dominant_vivid_color(region_pxs(0.55, 0.0, 1.0, 0.50), dom_hue),
            "sub_left": dominant_vivid_color(region_pxs(0.0, 0.50, 0.45, 1.0), dom_hue),
            "sub_right": dominant_vivid_color(region_pxs(0.55, 0.50, 1.0, 1.0), dom_hue),
        }
    except Exception:
        return orange_fallback


def update_controller(
    api_key: str,
    sku: str,
    device: str,
    base_bri: int,
    left_cfg: tuple[tuple[int, int, int], float],
    right_cfg: tuple[tuple[int, int, int], float],
) -> None:
    left_rgb, left_fac = left_cfg
    right_rgb, right_fac = right_cfg
    try:
        govee_control(api_key, sku, device, "devices.capabilities.on_off", "powerSwitch", 1)
        govee_control(api_key, sku, device, "devices.capabilities.range", "brightness", base_bri)
        govee_control(
            api_key,
            sku,
            device,
            "devices.capabilities.segment_color_setting",
            "segmentedColorRgb",
            {"segment": LEFT_SEGMENTS, "rgb": rgb_to_int(left_rgb)},
        )
        govee_control(
            api_key,
            sku,
            device,
            "devices.capabilities.segment_color_setting",
            "segmentedColorRgb",
            {"segment": RIGHT_SEGMENTS, "rgb": rgb_to_int(right_rgb)},
        )
        # Falls eine Seite deutlich dunkler ist (z. B. tiefschwarze Wallpaper-Hälfte), per Segment-Helligkeit dimmen
        if left_fac < 0.95 or right_fac < 0.95:
            govee_control(
                api_key,
                sku,
                device,
                "devices.capabilities.segment_color_setting",
                "segmentedBrightness",
                {"segment": LEFT_SEGMENTS, "brightness": max(15, int(round(100 * left_fac)))},
            )
            govee_control(
                api_key,
                sku,
                device,
                "devices.capabilities.segment_color_setting",
                "segmentedBrightness",
                {"segment": RIGHT_SEGMENTS, "brightness": max(15, int(round(100 * right_fac)))},
            )
    except Exception:
        pass


def main() -> None:
    if not FLAG_FILE.exists() and "--force" not in sys.argv:
        return
    kill_previous_instance()

    env = load_env()
    api_key = env.get("GOVEE_API_KEY", "")
    sku = env.get("GOVEE_SKU", "H6056")
    top_dev = env.get("GOVEE_TOP_DEVICE", "")
    sub_dev = env.get("GOVEE_SUB_DEVICE", "")
    if not api_key or not top_dev or not sub_dev:
        return

    quads = sample_quadrants()

    with ThreadPoolExecutor(max_workers=2) as pool:
        f_top = pool.submit(
            update_controller, api_key, sku, top_dev, TOP_BRIGHTNESS, quads["top_left"], quads["top_right"]
        )
        f_sub = pool.submit(
            update_controller, api_key, sku, sub_dev, SUB_BRIGHTNESS, quads["sub_left"], quads["sub_right"]
        )
        f_top.result()
        f_sub.result()


if __name__ == "__main__":
    main()
