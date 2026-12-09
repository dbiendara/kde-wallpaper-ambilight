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


def dominant_hue(pxs: list[tuple[int, int, int]]) -> float:
    """Ermittelt den dominanten Farbton (0.0..1.0) aller ausreichend farbigen Pixel."""
    buckets = [0.0] * 36
    for r, g, b in pxs:
        h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
        if s >= 0.18 and v >= 0.15:
            buckets[int(h * 36) % 36] += s * v
    best = max(range(36), key=lambda i: buckets[i])
    return (best + 0.5) / 36.0


def boost_segment(r: int, g: int, b: int, fallback_hue: float) -> tuple[list[int], float]:
    """Liefert (rgb_color, brightness_factor 0.25..1.0) mit maximaler Sättigung.
    Verhindert, dass schwarze/graue Bereiche im Wallpaper als blasses Weiß leuchten.
    """
    h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    if v < 0.14:
        # Tiefschwarzer Bereich: satter dominanter Farbton, aber deutlich gedimmt
        rr, gg, bb = colorsys.hsv_to_rgb(fallback_hue, 1.0, 1.0)
        return [int(rr * 255), int(gg * 255), int(bb * 255)], 0.28
    if s < 0.16:
        # Grauer oder weißer Bereich in einem farbigen Bild: mit Hauptfarbe tönen statt blassem Weiß
        sat = 0.72 if v > 0.65 else 1.0
        bri_factor = 0.85 if v > 0.65 else max(0.35, min(0.75, v * 1.1))
        rr, gg, bb = colorsys.hsv_to_rgb(fallback_hue, sat, 1.0)
        return [int(rr * 255), int(gg * 255), int(bb * 255)], bri_factor

    # Farbiger Bereich: volle 100 % Sättigung für kräftige Wandfarben
    rr, gg, bb = colorsys.hsv_to_rgb(h, 1.0, 1.0)
    bri_factor = max(0.55, min(1.0, 0.45 + v * 0.65))
    return [int(rr * 255), int(gg * 255), int(bb * 255)], bri_factor


def sample_wallpaper_bars() -> tuple[list[tuple[list[int], float]], list[tuple[list[int], float]]]:
    """Liefert (top_15, sub_15) mit je (rgb, brightness_factor) in Reihenfolge LINKS -> RECHTS.
    Bei S/W-Wallpapern greift automatisch das Orange/Bernstein-Gold/Glut-Rot-Fallback.
    """
    orange_top = [
        ([255, 102, 0] if i % 3 == 0 else ([255, 145, 0] if i % 3 == 1 else [255, 55, 0]), 1.0)
        for i in range(15)
    ]
    orange_sub = [
        ([255, 65, 0] if i % 2 == 0 else [255, 110, 0], 1.0)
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

        dom_hue = dominant_hue(pxs)

        # 15 Spalten x 4 Zeilen leicht weichgezeichnet (Zeile 0 = oberer Rand, Zeile 3 = unterer Rand)
        grid = im.resize((60, 16), Image.Resampling.BILINEAR).filter(ImageFilter.GaussianBlur(radius=1.0))
        grid = grid.resize((15, 4), Image.Resampling.BOX)

        top_segs = [boost_segment(*grid.getpixel((x, 0)), dom_hue) for x in range(15)]
        sub_segs = [boost_segment(*grid.getpixel((x, 3)), dom_hue) for x in range(15)]
        return top_segs, sub_segs
    except Exception:
        return orange_top, orange_sub


def main() -> None:
    if not FLAG_FILE.exists() and "--force" not in sys.argv:
        return
    ha_url, token = load_env()
    if not ha_url or not token:
        return

    top_segs, sub_segs = sample_wallpaper_bars()

    # Hauptlichter zuerst auf Zielhelligkeit einschalten
    try:
        ha_turn_on(ha_url, token, "light.schreibtisch_bars", None, TOP_BRIGHTNESS)
        ha_turn_on(ha_url, token, "light.schreibtisch_subbars", None, SUB_BRIGHTNESS)
        time.sleep(0.25)
    except Exception:
        return

    # Alle 15 Segmente oben & unten sauber mit kurzer Pause senden (govee2mqtt-freundlich)
    for pos_idx, seg_num in enumerate(GOVEE_ORDER_L_TO_R):
        top_rgb, top_fac = top_segs[pos_idx]
        sub_rgb, sub_fac = sub_segs[pos_idx]
        top_bri = max(12, min(100, int(round(TOP_BRIGHTNESS * top_fac))))
        sub_bri = max(8, min(100, int(round(SUB_BRIGHTNESS * sub_fac))))
        try:
            ha_turn_on(ha_url, token, f"light.schreibtisch_bars_segment_{seg_num:03d}", top_rgb, top_bri)
            time.sleep(0.08)
            ha_turn_on(ha_url, token, f"light.schreibtisch_subbars_segment_{seg_num:03d}", sub_rgb, sub_bri)
            time.sleep(0.08)
        except Exception:
            continue


if __name__ == "__main__":
    main()
