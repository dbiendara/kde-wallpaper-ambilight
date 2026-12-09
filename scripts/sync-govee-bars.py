#!/usr/bin/env python3
"""Synchronisiert die 2x15 Segmente der Govee Flow Plus Lichtbalken (Schreibtisch Bars & Subbars)
über die Home Assistant REST API räumlich exakt mit dem aktuellen Wallpaper.
Nur aktiv, wenn ~/.cache/govee-sync-enabled existiert.
"""

import colorsys
import json
import sys
import time
import urllib.request
from pathlib import Path

ENV_FILE = Path.home() / ".config/kde-material-you-colors/govee-sync.env"
FLAG_FILE = Path.home() / ".cache/govee-sync-enabled"
WALLPAPER_STATE_FILE = Path.home() / ".cache/current-sync-wallpaper.txt"

# Exakte physische Reihenfolge von LINKS nach RECHTS (anhand Fotos verifiziert):
# Linker Balken (7..1) von außen nach Mitte, rechter Balken (8..15) von Mitte nach außen
GOVEE_ORDER_L_TO_R = [7, 6, 5, 4, 3, 2, 1, 8, 9, 10, 11, 12, 13, 14, 15]

TOP_BRIGHTNESS = 100
SUB_BRIGHTNESS = 72  # ~28 % dunkler als oben


def load_env() -> tuple[str, str]:
    if not ENV_FILE.is_file():
        return "", ""
    data = {}
    for line in ENV_FILE.read_text(encoding="utf-8").splitlines():
        if "=" in line and not line.strip().startswith("#"):
            k, v = line.split("=", 1)
            data[k.strip()] = v.strip()
    return data.get("HA_URL", ""), data.get("HA_TOKEN", "")


def ha_turn_on(ha_url: str, token: str, entity_id: str | list[str], rgb: list[int] | None, bri: int) -> None:
    payload: dict = {"entity_id": entity_id, "brightness_pct": bri}
    if rgb is not None:
        payload["rgb_color"] = rgb
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{ha_url}/api/services/light/turn_on",
        data=body,
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=4) as r:
        r.read()


def boost_rgb(r: int, g: int, b: int) -> list[int]:
    h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    if s > 0.06:
        s = min(1.0, max(s * 1.55, 0.90))
    v = max(0.55, min(1.0, v * 1.15))
    rr, gg, bb = colorsys.hsv_to_rgb(h, s, v)
    return [int(rr * 255), int(gg * 255), int(bb * 255)]


def sample_wallpaper_bars() -> tuple[list[list[int]], list[list[int]]]:
    """Liefert (top_15_rgbs, sub_15_rgbs) jeweils in Reihenfolge LINKS -> RECHTS.
    Bei S/W-Wallpapern greift automatisch das Orange/Bernstein-Gold/Glut-Rot-Fallback.
    """
    orange_top = [
        [255, 102, 0] if i % 3 == 0 else ([255, 145, 0] if i % 3 == 1 else [255, 65, 0])
        for i in range(15)
    ]
    orange_sub = [
        [255, 70, 0] if i % 2 == 0 else [255, 110, 0]
        for i in range(15)
    ]

    try:
        if not WALLPAPER_STATE_FILE.exists():
            return orange_top, orange_sub
        wp_path = Path(WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip())
        if "monochrome" in str(wp_path).lower() or not wp_path.is_file():
            return orange_top, orange_sub

        from PIL import Image, ImageFilter
        im = Image.open(wp_path).convert("RGB")

        # Monochrom-Check (< 4 % farbige Pixel -> Orange-Fallback)
        small = im.resize((64, 64), Image.Resampling.BILINEAR)
        pxs = list(small.get_flattened_data()) if hasattr(small, "get_flattened_data") else list(small.getdata())
        colored = sum(1 for r, g, b in pxs if (max(r, g, b) > 38 and (max(r, g, b) - min(r, g, b)) / max(r, g, b) >= 0.16))
        if colored < len(pxs) * 0.04:
            return orange_top, orange_sub

        # 15 Spalten x 4 Zeilen weichgezeichnet (Zeile 0 = oberer Rand, Zeile 3 = unterer Rand)
        grid = im.resize((60, 16), Image.Resampling.BILINEAR).filter(ImageFilter.GaussianBlur(radius=1.8))
        grid = grid.resize((15, 4), Image.Resampling.BOX)

        top_rgbs = [boost_rgb(*grid.getpixel((x, 0))) for x in range(15)]
        sub_rgbs = [boost_rgb(*grid.getpixel((x, 3))) for x in range(15)]
        return top_rgbs, sub_rgbs
    except Exception:
        return orange_top, orange_sub


def main() -> None:
    if not FLAG_FILE.exists() and "--force" not in sys.argv:
        return
    ha_url, token = load_env()
    if not ha_url or not token:
        return

    top_rgbs, sub_rgbs = sample_wallpaper_bars()

    # Hauptlichter zuerst auf Zielhelligkeit einschalten
    try:
        ha_turn_on(ha_url, token, "light.schreibtisch_bars", None, TOP_BRIGHTNESS)
        ha_turn_on(ha_url, token, "light.schreibtisch_subbars", None, SUB_BRIGHTNESS)
        time.sleep(0.25)
    except Exception:
        return

    # Alle 15 Segmente oben & unten sauber mit kurzer Pause senden (govee2mqtt-freundlich)
    for pos_idx, seg_num in enumerate(GOVEE_ORDER_L_TO_R):
        try:
            ha_turn_on(ha_url, token, f"light.schreibtisch_bars_segment_{seg_num:03d}", top_rgbs[pos_idx], TOP_BRIGHTNESS)
            time.sleep(0.08)
            ha_turn_on(ha_url, token, f"light.schreibtisch_subbars_segment_{seg_num:03d}", sub_rgbs[pos_idx], SUB_BRIGHTNESS)
            time.sleep(0.08)
        except Exception:
            continue


if __name__ == "__main__":
    main()
