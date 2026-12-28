#!/usr/bin/env python3
"""Gemeinsame OpenRGB-SDK- & Farbkalibrierungs-Engine für KDE Material You Ambilight.

- Zero-Dependency OpenRGB TCP SDK Client (127.0.0.1:6742, < 5 ms Update-Latenz)
- Per-Gerät & Per-Ausgang Kalibrierungsprofile in ~/.config/kde-material-you-colors/openrgb-calibration.json
  * Weißabgleich (gain_r, gain_g, gain_b)
  * Per-Kanal-Gamma (gamma_r, gamma_g, gamma_b)
  * Helligkeit, Hue-Shift, Anti-Pink-Korrektur
  * Räumliches Zonen-Sampling (Dominant-Hue-Histogramm, Smooth-Average, Gradient, Matrix)
"""

from __future__ import annotations

import colorsys
import copy
import json
import math
import os
import socket
import struct
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

CALIBRATION_FILE = Path.home() / ".config/kde-material-you-colors/openrgb-calibration.json"
WALLPAPER_STATE_FILE = Path.home() / ".cache/current-sync-wallpaper.txt"
WALLPAPER_DIR = Path.home() / "Bilder/Wallpaper"
SCREENSAVER_ACTIVE_FLAG = Path.home() / ".cache/screensaver-active"

# Dark Project ALU87A (Midnight ISO) 88-LED 6x17 Koordinaten-Matrix (row, col)
ALU87A_COORDS: list[tuple[int, int]] = [
    (0, 0), (0, 2), (0, 3), (0, 4), (0, 5), (0, 6), (0, 7), (0, 8), (0, 9), (0, 10), (0, 11), (0, 12), (0, 13), (0, 14), (0, 15), (0, 16),
    (1, 0), (1, 1), (1, 2), (1, 3), (1, 4), (1, 5), (1, 6), (1, 7), (1, 8), (1, 9), (1, 10), (1, 11), (1, 12), (1, 13), (1, 14), (1, 15), (1, 16),
    (2, 0), (2, 1), (2, 2), (2, 3), (2, 4), (2, 5), (2, 6), (2, 7), (2, 8), (2, 9), (2, 10), (2, 11), (2, 12), (3, 13), (2, 14), (2, 15), (2, 16),
    (3, 0), (3, 1), (3, 2), (3, 3), (3, 4), (3, 5), (3, 6), (3, 7), (3, 8), (3, 9), (3, 10), (3, 11), (3, 12),
    (4, 0), (4, 1), (4, 2), (4, 3), (4, 4), (4, 5), (4, 6), (4, 7), (4, 8), (4, 9), (4, 10), (4, 11), (4, 13), (4, 15),
    (5, 0), (5, 1), (5, 2), (5, 6), (5, 10), (5, 11), (5, 12), (5, 13), (5, 14), (5, 15), (5, 16),
]

OUTPUT_SPECS: list[dict[str, Any]] = [
    {
        "id": "govee_top",
        "label": "Govee Bars Oben",
        "hardware": "Govee Flow Plus H6056 · 15 Segmente (LAN ptReal)",
        "group": "Govee Schreibtisch",
        "kind": "strip",
        "transport": "govee",
        "led_count": 15,
    },
    {
        "id": "govee_sub",
        "label": "Govee Subbars Unten",
        "hardware": "Govee Flow Plus H6056 · 15 Segmente (LAN ptReal)",
        "group": "Govee Schreibtisch",
        "kind": "strip",
        "transport": "govee",
        "led_count": 15,
    },
    {
        "id": "keyboard",
        "label": "Tastatur (ALU87A)",
        "hardware": "Dark Project ALU87A · 88 LEDs (17×6)",
        "group": "Schreibtisch",
        "kind": "matrix",
        "transport": "openrgb",
        "led_count": 88,
    },
    {
        "id": "mouse",
        "label": "Maus (Logitech G502)",
        "hardware": "Logitech G502 · Logo & DPI (2 LEDs)",
        "group": "Schreibtisch",
        "kind": "zone",
        "transport": "openrgb",
        "led_count": 2,
    },
    {
        "id": "board_header2",
        "label": "Header 2 – Obere Lüfter",
        "hardware": "ASUS PRIME X470-PRO · 12V RGB Header 2 (LED 7)",
        "group": "Gehäuse",
        "kind": "zone",
        "transport": "openrgb",
        "led_count": 1,
    },
    {
        "id": "board_backio",
        "label": "Mainboard Back I/O",
        "hardware": "ASUS PRIME X470-PRO · Onboard Back I/O (LED 0–1)",
        "group": "Gehäuse",
        "kind": "zone",
        "transport": "openrgb",
        "led_count": 2,
    },
    {
        "id": "board_center",
        "label": "Mainboard Center",
        "hardware": "ASUS PRIME X470-PRO · Onboard Mitte (LED 2–5)",
        "group": "Gehäuse",
        "kind": "zone",
        "transport": "openrgb",
        "led_count": 4,
    },
    {
        "id": "board_header1",
        "label": "Header 1 – Hinter GPU",
        "hardware": "ASUS PRIME X470-PRO · 12V RGB Header 1 (LED 6)",
        "group": "Gehäuse",
        "kind": "zone",
        "transport": "openrgb",
        "led_count": 1,
    },
    {
        "id": "corsair_fan_upper",
        "label": "CPU-Lüfter Oben (ARCTIC P12)",
        "hardware": "Corsair Lighting Node Pro · Header 1 (LED 12–23)",
        "group": "Gehäuse",
        "kind": "split",
        "transport": "openrgb",
        "led_count": 12,
    },
    {
        "id": "corsair_fan_lower",
        "label": "CPU-Lüfter Unten (ARCTIC P12)",
        "hardware": "Corsair Lighting Node Pro · Header 1 (LED 0–11)",
        "group": "Gehäuse",
        "kind": "split",
        "transport": "openrgb",
        "led_count": 12,
    },
    {
        "id": "ram1",
        "label": "RAM Oben (ENE DRAM)",
        "hardware": "ENE DRAM 0x73 · 8 LEDs horizontal",
        "group": "Gehäuse",
        "kind": "strip",
        "transport": "openrgb",
        "led_count": 8,
    },
    {
        "id": "ram0",
        "label": "RAM Unten (ENE DRAM)",
        "hardware": "ENE DRAM 0x72 · 8 LEDs horizontal",
        "group": "Gehäuse",
        "kind": "strip",
        "transport": "openrgb",
        "led_count": 8,
    },
]

OUTPUT_IDS: list[str] = [spec["id"] for spec in OUTPUT_SPECS]
OUTPUT_SPEC_MAP: dict[str, dict[str, Any]] = {spec["id"]: spec for spec in OUTPUT_SPECS}
GOVEE_OUTPUT_IDS: list[str] = [spec["id"] for spec in OUTPUT_SPECS if spec.get("transport") == "govee"]
OPENRGB_OUTPUT_IDS: list[str] = [spec["id"] for spec in OUTPUT_SPECS if spec.get("transport") == "openrgb"]

REFERENCE_SWATCHES: list[dict[str, Any]] = [
    {"id": "white65", "name": "Neutralweiß", "hex": "#FFFFFF", "step": "Weißabgleich", "tip": "R/G/B-Gain so abstimmen, bis die LED genau so neutral weiß leuchtet wie diese Fläche."},
    {"id": "warmwhite", "name": "Warmweiß", "hex": "#FFE4C4", "step": "Weißabgleich", "tip": "Prüft ob Warmtöne ohne Grün- oder Blaustich dargestellt werden."},
    {"id": "gray50", "name": "50 % Grau", "hex": "#808080", "step": "Gamma", "tip": "Prüft die Gamma-Kurve in den Mitten – sollte neutral grau statt bunt wirken."},
    {"id": "orange", "name": "Warm-Orange", "hex": "#FF6600", "step": "Gamma", "tip": "Klassischer LED-Test: Wirkt es gelb, erhöhe Gamma G oder senke Gain G."},
    {"id": "gold", "name": "Bernstein-Gold", "hex": "#FFB800", "step": "Gamma", "tip": "Prüft den Übergang zwischen Orange und Gelb ohne Grünstich."},
    {"id": "red", "name": "Tiefrot", "hex": "#FF0000", "step": "Primär", "tip": "Sattes Rot – prüft Maximalhelligkeit des Rot-Kanals im Vergleich zu Grün/Blau."},
    {"id": "green", "name": "Sattgrün", "hex": "#00FF00", "step": "Primär", "tip": "Reines Grün – prüft Helligkeitsbalance im Vergleich zu Rot/Blau."},
    {"id": "blue", "name": "Tiefblau", "hex": "#0044FF", "step": "Primär", "tip": "Sattes Blau – oft auf LEDs deutlich heller als Rot."},
    {"id": "cyan", "name": "Cyan / Eisblau", "hex": "#00D8FF", "step": "Mischfarbe", "tip": "Prüft das Verhältnis Grün zu Blau – darf weder giftgrün noch blassweiß wirken."},
    {"id": "violet", "name": "Violett / Lila", "hex": "#8B00FF", "step": "Mischfarbe", "tip": "Prüft Rot+Blau-Balance: Wirkt es zu blau, Gamma R senken oder Gain B senken."},
    {"id": "magenta", "name": "Magenta / Pink", "hex": "#FF0099", "step": "Mischfarbe", "tip": "Prüft Pink/Magenta-Mischung ohne komplettes Abrutschen ins Rot."},
    {"id": "peach", "name": "Pastell-Pfirsich", "hex": "#FFA880", "step": "Pastell", "tip": "Prüft weiche Wallpaper-Töne – ob noch Farbe statt kaltem Weiß sichtbar bleibt."},
]


def _default_output_profile(
    *,
    gain_r: float = 1.0,
    gain_g: float = 0.88,
    gain_b: float = 0.78,
    gamma_r: float = 2.0,
    gamma_g: float = 2.2,
    gamma_b: float = 2.2,
    brightness: float = 0.85,
    hue_shift: float = 0.0,
    anti_pink: float = 0.0,
    reverse_leds: bool = False,
    mode: str = "dominant",
    x: float = 0.25,
    y: float = 0.25,
    w: float = 0.50,
    h: float = 0.50,
    sat_boost: float = 1.35,
    min_sat: float = 0.60,
    max_sat: float = 1.0,
    min_val: float = 0.75,
    val_boost: float = 1.25,
) -> dict[str, Any]:
    return {
        "enabled": True,
        "gain_r": gain_r,
        "gain_g": gain_g,
        "gain_b": gain_b,
        "gamma_r": gamma_r,
        "gamma_g": gamma_g,
        "gamma_b": gamma_b,
        "brightness": brightness,
        "hue_shift": hue_shift,
        "anti_pink": anti_pink,
        "reverse_leds": reverse_leds,
        "sampling": {
            "mode": mode,
            "x": x,
            "y": y,
            "w": w,
            "h": h,
            "sat_boost": sat_boost,
            "min_sat": min_sat,
            "max_sat": max_sat,
            "min_val": min_val,
            "val_boost": val_boost,
        },
    }


def default_calibration() -> dict[str, Any]:
    return {
        "version": 1,
        "global": {
            "master_brightness": 1.0,
            "monochrome_threshold": 0.04,
            "monochrome_fallback": {
                "primary": "#FF5E00",
                "secondary": "#FFB000",
                "tertiary": "#FF1E00",
            },
        },
        "outputs": {
            "govee_top": _default_output_profile(
                gain_r=1.0, gain_g=1.0, gain_b=1.0,
                gamma_r=1.0, gamma_g=1.0, gamma_b=1.0,
                brightness=1.0, anti_pink=0.0,
                mode="gradient", x=0.06, y=0.02, w=0.88, h=0.30,
                sat_boost=1.45, min_sat=0.65, min_val=0.80, val_boost=1.25,
            ),
            "govee_sub": _default_output_profile(
                gain_r=1.0, gain_g=1.0, gain_b=1.0,
                gamma_r=1.0, gamma_g=1.0, gamma_b=1.0,
                brightness=0.60, anti_pink=0.0,
                mode="gradient", x=0.06, y=0.68, w=0.88, h=0.30,
                sat_boost=1.45, min_sat=0.65, min_val=0.80, val_boost=1.25,
            ),
            "keyboard": _default_output_profile(
                gain_r=1.0, gain_g=0.92, gain_b=0.84,
                gamma_r=1.6, gamma_g=1.8, gamma_b=1.8,
                brightness=1.0, anti_pink=0.0,
                mode="matrix", x=0.0, y=0.0, w=1.0, h=1.0,
                sat_boost=1.35, min_sat=0.55, min_val=0.65, val_boost=1.25,
            ),
            "mouse": _default_output_profile(
                gain_r=1.0, gain_g=0.85, gain_b=0.75,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=1.0, anti_pink=0.0,
                mode="dominant", x=0.78, y=0.25, w=0.22, h=0.50,
                sat_boost=1.40, min_sat=0.65, min_val=0.78, val_boost=1.25,
            ),
            "board_header2": _default_output_profile(
                gain_r=1.0, gain_g=0.82, gain_b=0.72,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.85, anti_pink=0.0,
                mode="dominant", x=0.22, y=0.0, w=0.56, h=0.24,
                sat_boost=1.45, min_sat=0.75, min_val=0.82, val_boost=1.25,
            ),
            "board_backio": _default_output_profile(
                gain_r=1.0, gain_g=0.86, gain_b=0.78,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.85, anti_pink=0.0,
                mode="dominant", x=0.58, y=0.10, w=0.32, h=0.30,
                sat_boost=1.40, min_sat=0.70, min_val=0.78, val_boost=1.25,
            ),
            "board_center": _default_output_profile(
                gain_r=1.0, gain_g=0.86, gain_b=0.78,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.85, anti_pink=0.0,
                mode="dominant", x=0.36, y=0.32, w=0.34, h=0.28,
                sat_boost=1.40, min_sat=0.70, min_val=0.78, val_boost=1.25,
            ),
            "board_header1": _default_output_profile(
                gain_r=1.0, gain_g=0.82, gain_b=0.72,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.85, anti_pink=0.0,
                mode="dominant", x=0.04, y=0.34, w=0.32, h=0.38,
                sat_boost=1.45, min_sat=0.72, min_val=0.80, val_boost=1.25,
            ),
            "corsair_fan_upper": _default_output_profile(
                gain_r=1.0, gain_g=0.84, gain_b=0.74,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.82, anti_pink=0.0,
                mode="dominant", x=0.14, y=0.12, w=0.72, h=0.34,
                sat_boost=1.50, min_sat=0.80, min_val=0.84, val_boost=1.25,
            ),
            "corsair_fan_lower": _default_output_profile(
                gain_r=1.0, gain_g=0.84, gain_b=0.74,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.82, anti_pink=0.0,
                mode="dominant", x=0.14, y=0.54, w=0.72, h=0.36,
                sat_boost=1.50, min_sat=0.80, min_val=0.82, val_boost=1.25,
            ),
            "ram1": _default_output_profile(
                gain_r=1.0, gain_g=0.86, gain_b=0.76,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.85, anti_pink=0.0, reverse_leds=True,
                mode="gradient", x=0.34, y=0.48, w=0.44, h=0.12,
                sat_boost=1.45, min_sat=0.72, min_val=0.80, val_boost=1.25,
            ),
            "ram0": _default_output_profile(
                gain_r=1.0, gain_g=0.86, gain_b=0.76,
                gamma_r=2.0, gamma_g=2.2, gamma_b=2.2,
                brightness=0.85, anti_pink=0.0, reverse_leds=True,
                mode="gradient", x=0.34, y=0.60, w=0.44, h=0.12,
                sat_boost=1.45, min_sat=0.72, min_val=0.80, val_boost=1.25,
            ),
        },
    }


def _deep_merge(base: dict[str, Any], override: dict[str, Any]) -> dict[str, Any]:
    out = copy.deepcopy(base)
    for k, v in override.items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _deep_merge(out[k], v)
        else:
            out[k] = copy.deepcopy(v)
    return out


def clamp_float(val: Any, lo: float, hi: float, default: float) -> float:
    try:
        f = float(val)
        if math.isnan(f) or math.isinf(f):
            return default
        return max(lo, min(hi, f))
    except (TypeError, ValueError):
        return default


def sanitize_calibration(raw: dict[str, Any]) -> dict[str, Any]:
    cfg = _deep_merge(default_calibration(), raw if isinstance(raw, dict) else {})
    g = cfg["global"]
    g["master_brightness"] = clamp_float(g.get("master_brightness"), 0.0, 1.0, 1.0)
    g["monochrome_threshold"] = clamp_float(g.get("monochrome_threshold"), 0.0, 0.25, 0.04)

    for out_id in OUTPUT_IDS:
        p = cfg["outputs"][out_id]
        p["enabled"] = bool(p.get("enabled", True))
        p["gain_r"] = round(clamp_float(p.get("gain_r"), 0.0, 1.0, 1.0), 4)
        p["gain_g"] = round(clamp_float(p.get("gain_g"), 0.0, 1.0, 0.88), 4)
        p["gain_b"] = round(clamp_float(p.get("gain_b"), 0.0, 1.0, 0.78), 4)
        p["gamma_r"] = round(clamp_float(p.get("gamma_r"), 0.4, 4.0, 2.0), 3)
        p["gamma_g"] = round(clamp_float(p.get("gamma_g"), 0.4, 4.0, 2.2), 3)
        p["gamma_b"] = round(clamp_float(p.get("gamma_b"), 0.4, 4.0, 2.2), 3)
        p["brightness"] = round(clamp_float(p.get("brightness"), 0.0, 1.0, 0.85), 4)
        p["hue_shift"] = round(clamp_float(p.get("hue_shift"), -45.0, 45.0, 0.0), 2)
        p["anti_pink"] = round(clamp_float(p.get("anti_pink"), 0.0, 1.0, 0.6), 3)
        p["reverse_leds"] = bool(p.get("reverse_leds", out_id in ("ram0", "ram1")))

        s = p["sampling"]
        allowed_modes = {"dominant", "average", "gradient", "matrix"}
        if OUTPUT_SPEC_MAP[out_id].get("transport") == "govee":
            if s.get("mode") not in {"gradient", "dominant", "average"}:
                s["mode"] = "gradient"
        elif s.get("mode") not in allowed_modes:
            s["mode"] = "matrix" if out_id == "keyboard" else "dominant"
        s["x"] = round(clamp_float(s.get("x"), 0.0, 0.95, 0.2), 4)
        s["y"] = round(clamp_float(s.get("y"), 0.0, 0.95, 0.2), 4)
        s["w"] = round(clamp_float(s.get("w"), 0.05, 1.0 - s["x"], 0.4), 4)
        s["h"] = round(clamp_float(s.get("h"), 0.05, 1.0 - s["y"], 0.4), 4)
        s["sat_boost"] = round(clamp_float(s.get("sat_boost"), 0.5, 2.5, 1.35), 3)
        s["min_sat"] = round(clamp_float(s.get("min_sat"), 0.0, 1.0, 0.6), 3)
        s["max_sat"] = round(clamp_float(s.get("max_sat"), 0.0, 1.0, 1.0), 3)
        if s["min_sat"] > s["max_sat"]:
            s["min_sat"] = s["max_sat"]
        s["min_val"] = round(clamp_float(s.get("min_val"), 0.0, 1.0, 0.45), 3)
        s["val_boost"] = round(clamp_float(s.get("val_boost"), 0.5, 2.0, 1.12), 3)

    return cfg


def load_calibration(path: Path = CALIBRATION_FILE) -> dict[str, Any]:
    if path.is_file():
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            return sanitize_calibration(data)
        except Exception:
            pass
    return default_calibration()


def save_calibration(cfg: dict[str, Any], path: Path = CALIBRATION_FILE) -> dict[str, Any]:
    clean = sanitize_calibration(cfg)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(clean, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(tmp, path)
    return clean


# ---------------------------------------------------------------------------
# Farbraum-, Sampling- & Hardware-Kalibrierungsmathematik
# ---------------------------------------------------------------------------

def hex_to_rgb(h: str) -> tuple[int, int, int]:
    clean = h.strip().lstrip("#")
    if len(clean) == 3:
        clean = "".join(c * 2 for c in clean)
    if len(clean) != 6:
        return (255, 255, 255)
    return (int(clean[0:2], 16), int(clean[2:4], 16), int(clean[4:6], 16))


def rgb_to_hex(rgb: tuple[int, int, int]) -> str:
    return f"#{rgb[0]:02X}{rgb[1]:02X}{rgb[2]:02X}"


def calibrate_hardware_rgb(
    rgb: tuple[int, int, int],
    profile: dict[str, Any],
    global_brightness: float = 1.0,
) -> tuple[int, int, int]:
    """Wandelt eine gewünschte Bildschirm-sRGB-Farbe mittels Hardware-Profil in physische LED-PWM-Werte um.

    Orthogonale Kalibrierung:
    - Bei reinem Weiß (#FFFFFF) gilt 1.0 ** gamma == 1.0 -> nur Gain R/G/B & Brightness wirken!
    - Danach steuert Gamma R/G/B gezielt alle Mischfarben (Orange, Violett, Cyan, 50 % Grau) ohne Weiß zu verschieben.
    """
    if not profile.get("enabled", True):
        return (0, 0, 0)
    r, g, b = rgb
    if r <= 0 and g <= 0 and b <= 0:
        return (0, 0, 0)

    rn, gn, bn = r / 255.0, g / 255.0, b / 255.0

    hue_shift = float(profile.get("hue_shift", 0.0))
    anti_pink = float(profile.get("anti_pink", 0.0))
    if abs(hue_shift) > 0.01 or anti_pink > 0.001:
        h, s, v = colorsys.rgb_to_hsv(rn, gn, bn)
        if s > 0.04:
            if abs(hue_shift) > 0.01:
                h = (h + hue_shift / 360.0) % 1.0
            # Anti-Pink greift gezielt im roten Randbereich (> 342°), lässt echtes Magenta/Rosa intakt
            if anti_pink > 0.001 and s > 0.18 and h >= 0.95:
                dist = 1.0 - h
                h = (1.0 - dist * (1.0 - 0.88 * anti_pink)) % 1.0
            rn, gn, bn = colorsys.hsv_to_rgb(h, s, v)

    gr = float(profile.get("gamma_r", 2.0))
    gg = float(profile.get("gamma_g", 2.2))
    gb = float(profile.get("gamma_b", 2.2))

    rn = (max(0.0, rn) ** gr) if rn > 0.0 else 0.0
    gn = (max(0.0, gn) ** gg) if gn > 0.0 else 0.0
    bn = (max(0.0, bn) ** gb) if bn > 0.0 else 0.0

    scale = float(profile.get("brightness", 1.0)) * max(0.0, min(1.0, float(global_brightness)))
    ro = int(round(max(0.0, min(1.0, rn * float(profile.get("gain_r", 1.0)) * scale)) * 255.0))
    go = int(round(max(0.0, min(1.0, gn * float(profile.get("gain_g", 1.0)) * scale)) * 255.0))
    bo = int(round(max(0.0, min(1.0, bn * float(profile.get("gain_b", 1.0)) * scale)) * 255.0))
    return (ro, go, bo)


def _shape_sampled_rgb(rgb: tuple[int, int, int], sampling: dict[str, Any]) -> tuple[int, int, int]:
    """Passt Sättigung und Helligkeit einer aus dem Wallpaper gesampelten Zielfarbe an,
    ohne graue/schwarze Bereiche in zufällige Neonfarben aufzublasen.
    """
    r, g, b = rgb
    h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    sat_boost = float(sampling.get("sat_boost", 1.35))
    min_sat = float(sampling.get("min_sat", 0.55))
    max_sat = float(sampling.get("max_sat", 1.0))
    min_val = float(sampling.get("min_val", 0.45))
    val_boost = float(sampling.get("val_boost", 1.12))

    if s >= 0.12:
        # Sanfter Übergang ab s=0.12..0.28, damit fast-graue Schatten nicht hart springen
        ramp = min(1.0, (s - 0.12) / 0.16)
        boosted = min(max_sat, max(s * sat_boost, min_sat))
        s = s * (1.0 - ramp) + boosted * ramp
    else:
        s = min(max_sat, s * sat_boost)

    v = max(min_val, min(1.0, v * val_boost))
    rr, gg, bb = colorsys.hsv_to_rgb(h, max(0.0, min(1.0, s)), max(0.0, min(1.0, v)))
    return (int(round(rr * 255)), int(round(gg * 255)), int(round(bb * 255)))


def _dominant_region_rgb(
    pxs: list[tuple[int, int, int]],
    fallback_rgb: tuple[int, int, int],
) -> tuple[int, int, int]:
    """Extrahiert die dominante Farbe einer Region über ein gewichtetes 36-Bucket-Hue-Histogramm.
    Bei überwiegend dunklen/grauen Pixeln wird sauber auf fallback_rgb zurückgefallen.
    """
    if not pxs:
        return fallback_rgb

    buckets = [0.0] * 36
    sin_sum = [0.0] * 36
    cos_sum = [0.0] * 36
    sat_sum = [0.0] * 36
    val_sum = [0.0] * 36
    colored = 0
    avg_v = 0.0

    for r, g, b in pxs:
        h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
        avg_v += v
        if s >= 0.14 and v >= 0.12:
            colored += 1
            idx = int(h * 36) % 36
            w = (s ** 1.35) * (0.35 + 0.65 * v)
            ang = h * 2.0 * math.pi
            buckets[idx] += w
            sin_sum[idx] += math.sin(ang) * w
            cos_sum[idx] += math.cos(ang) * w
            sat_sum[idx] += s * w
            val_sum[idx] += v * w

    avg_v /= len(pxs)
    if colored < max(3, int(len(pxs) * 0.06)):
        # Achromatischer / sehr dunkler Bereich -> dominanten Ton des Bildes gedimmt übernehmen
        fh, fs, fv = colorsys.rgb_to_hsv(fallback_rgb[0] / 255.0, fallback_rgb[1] / 255.0, fallback_rgb[2] / 255.0)
        v_out = max(0.35, min(0.85, avg_v * 1.4 + 0.25))
        rr, gg, bb = colorsys.hsv_to_rgb(fh, fs, v_out)
        return (int(round(rr * 255)), int(round(gg * 255)), int(round(bb * 255)))

    # 3-Bucket-Smoothing für stabilere Peaks bei Farbverläufen
    best = max(range(36), key=lambda i: buckets[i] + 0.35 * (buckets[(i - 1) % 36] + buckets[(i + 1) % 36]))
    w_tot = 0.0
    s_tot = 0.0
    c_tot = 0.0
    sat_tot = 0.0
    val_tot = 0.0
    for offset, factor in ((-1, 0.35), (0, 1.0), (1, 0.35)):
        idx = (best + offset) % 36
        if buckets[idx] > 0:
            w_tot += buckets[idx] * factor
            s_tot += sin_sum[idx] * factor
            c_tot += cos_sum[idx] * factor
            sat_tot += sat_sum[idx] * factor
            val_tot += val_sum[idx] * factor

    hue = (math.atan2(s_tot, c_tot) / (2.0 * math.pi)) % 1.0
    sat = sat_tot / max(w_tot, 1e-6)
    val = max(val_tot / max(w_tot, 1e-6), avg_v)
    rr, gg, bb = colorsys.hsv_to_rgb(hue, min(1.0, sat), min(1.0, val))
    return (int(round(rr * 255)), int(round(gg * 255)), int(round(bb * 255)))


def _average_region_rgb(pxs: list[tuple[int, int, int]]) -> tuple[int, int, int]:
    if not pxs:
        return (0, 0, 0)
    n = len(pxs)
    return (
        sum(p[0] for p in pxs) // n,
        sum(p[1] for p in pxs) // n,
        sum(p[2] for p in pxs) // n,
    )


def _crop_pixels(im: Any, x: float, y: float, w: float, h: float) -> list[tuple[int, int, int]]:
    iw, ih = im.size
    x0 = max(0, min(iw - 1, int(round(x * iw))))
    y0 = max(0, min(ih - 1, int(round(y * ih))))
    x1 = max(x0 + 1, min(iw, int(round((x + w) * iw))))
    y1 = max(y0 + 1, min(ih, int(round((y + h) * ih))))
    crop = im.crop((x0, y0, x1, y1))
    return list(crop.get_flattened_data()) if hasattr(crop, "get_flattened_data") else list(crop.getdata())


_WALLPAPER_CACHE: dict[tuple[str, int], dict[str, Any]] = {}


def _load_wallpaper_prepared(wp_path: Path, mono_thresh: float, fallback_hex: str) -> dict[str, Any]:
    """Lädt und skaliert ein Wallpaper einmalig (mit kleinem In-Memory-Cache für Live-Slider < 3 ms)."""
    try:
        st = wp_path.stat()
        key = (str(wp_path), int(st.st_mtime_ns))
    except OSError:
        return {"monochrome": True}

    cached = _WALLPAPER_CACHE.get(key)
    if cached is not None and abs(cached.get("mono_thresh", -1.0) - mono_thresh) < 1e-6:
        return cached

    if "monochrome" in str(wp_path).lower():
        res: dict[str, Any] = {"monochrome": True, "mono_thresh": mono_thresh}
    else:
        from PIL import Image, ImageFilter
        im = Image.open(wp_path).convert("RGB")
        small = im.resize((64, 48), Image.Resampling.BILINEAR)
        all_pxs = list(small.get_flattened_data()) if hasattr(small, "get_flattened_data") else list(small.getdata())
        colored = sum(
            1
            for r, g, b in all_pxs
            if (max(r, g, b) > 38 and (max(r, g, b) - min(r, g, b)) / max(r, g, b) >= 0.16)
        )
        if colored < len(all_pxs) * mono_thresh:
            res = {"monochrome": True, "mono_thresh": mono_thresh}
        else:
            global_dom = _dominant_region_rgb(all_pxs, hex_to_rgb(fallback_hex))
            grid_km = im.resize((68, 24), Image.Resampling.BILINEAR).filter(ImageFilter.GaussianBlur(radius=1.2))
            grid_km = grid_km.resize((17, 6), Image.Resampling.BOX)
            res = {
                "monochrome": False,
                "mono_thresh": mono_thresh,
                "small": small,
                "global_dom": global_dom,
                "grid_km": grid_km,
            }

    if len(_WALLPAPER_CACHE) >= 8:
        _WALLPAPER_CACHE.pop(next(iter(_WALLPAPER_CACHE)))
    _WALLPAPER_CACHE[key] = res
    return res


def compute_wallpaper_outputs(
    cfg: dict[str, Any],
    wallpaper_path: Path | str | None = None,
    fallback_hex: str = "#FF5E00",
    global_brightness: float = 1.0,
) -> dict[str, Any]:
    """Berechnet sowohl die unkalibrierten Ziel-Farben (Bildschirm-Vorschau) als auch die
    kalibrierten Hardware-LED-Farben für alle 10 Ausgänge.
    """
    if wallpaper_path is None:
        if WALLPAPER_STATE_FILE.exists():
            wallpaper_path = Path(WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip())
    elif isinstance(wallpaper_path, str):
        wallpaper_path = Path(wallpaper_path)

    mono_cfg = cfg["global"]["monochrome_fallback"]
    fb_primary = hex_to_rgb(mono_cfg.get("primary", "#FF5E00"))
    fb_secondary = hex_to_rgb(mono_cfg.get("secondary", "#FFB000"))
    fb_tertiary = hex_to_rgb(mono_cfg.get("tertiary", "#FF1E00"))
    mono_thresh = float(cfg["global"].get("monochrome_threshold", 0.04))

    master_bri = float(cfg["global"].get("master_brightness", 1.0)) * max(0.0, min(1.0, float(global_brightness)))

    is_monochrome = True
    small = None
    global_dom = fb_primary
    grid_km = None
    try:
        if wallpaper_path and Path(wallpaper_path).is_file():
            prep = _load_wallpaper_prepared(Path(wallpaper_path), mono_thresh, fallback_hex)
            is_monochrome = bool(prep.get("monochrome", True))
            if not is_monochrome:
                small = prep["small"]
                global_dom = prep["global_dom"]
                grid_km = prep["grid_km"]
    except Exception:
        is_monochrome = True

    targets: dict[str, list[tuple[int, int, int]]] = {}
    calibrated: dict[str, list[tuple[int, int, int]]] = {}
    summary: dict[str, dict[str, Any]] = {}

    for out_id in OUTPUT_IDS:
        prof = cfg["outputs"][out_id]
        samp = prof["sampling"]
        spec = OUTPUT_SPEC_MAP[out_id]
        kind = spec["kind"]
        n_leds = spec["led_count"]

        if is_monochrome or small is None or grid_km is None:
            if out_id == "keyboard":
                raw_leds = [fb_primary] * 33 + [fb_secondary] * 30 + [fb_tertiary] * 25
            elif out_id == "govee_top":
                raw_leds = [fb_primary] * 5 + [fb_secondary] * 5 + [fb_tertiary] * 5
            elif out_id == "govee_sub":
                raw_leds = [fb_tertiary] * 5 + [fb_primary] * 5 + [fb_secondary] * 5
            elif out_id in ("board_header2", "board_backio", "corsair_fan_upper"):
                raw_leds = [fb_primary] * n_leds
            elif out_id in ("ram0", "ram1", "board_center"):
                raw_leds = [fb_secondary] * n_leds
            else:
                raw_leds = [fb_tertiary] * n_leds
        else:
            x, y, w, h = float(samp["x"]), float(samp["y"]), float(samp["w"]), float(samp["h"])
            mode = samp["mode"]

            if kind == "matrix":
                raw_leds = [
                    _shape_sampled_rgb(grid_km.getpixel((c_idx, r_idx)), samp)
                    for r_idx, c_idx in ALU87A_COORDS
                ]
            elif kind == "split":
                # Linke Hälfte (6 LEDs) + rechte Hälfte (6 LEDs) der ausgewählten Box
                left_pxs = _crop_pixels(small, x, y, w * 0.5, h)
                right_pxs = _crop_pixels(small, x + w * 0.5, y, w * 0.5, h)
                if mode == "average":
                    c_l = _shape_sampled_rgb(_average_region_rgb(left_pxs), samp)
                    c_r = _shape_sampled_rgb(_average_region_rgb(right_pxs), samp)
                else:
                    c_l = _shape_sampled_rgb(_dominant_region_rgb(left_pxs, global_dom), samp)
                    c_r = _shape_sampled_rgb(_dominant_region_rgb(right_pxs, global_dom), samp)
                raw_leds = [c_l] * 6 + [c_r] * 6
            elif kind == "strip" and mode == "gradient":
                raw_leds = []
                seg_w = w / n_leds
                win_w = min(w, max(seg_w, 0.05))
                for i in range(n_leds):
                    cx = x + (i + 0.5) * seg_w
                    sx = max(x, min(x + w - win_w, cx - win_w * 0.5))
                    seg_pxs = _crop_pixels(small, sx, y, win_w, h)
                    c = _shape_sampled_rgb(_dominant_region_rgb(seg_pxs, global_dom), samp)
                    raw_leds.append(c)
            else:
                box_pxs = _crop_pixels(small, x, y, w, h)
                if mode == "average":
                    c = _shape_sampled_rgb(_average_region_rgb(box_pxs), samp)
                else:
                    c = _shape_sampled_rgb(_dominant_region_rgb(box_pxs, global_dom), samp)
                raw_leds = [c] * n_leds

        cal_leds = [calibrate_hardware_rgb(c, prof, master_bri) for c in raw_leds]
        targets[out_id] = raw_leds
        calibrated[out_id] = list(reversed(cal_leds)) if prof.get("reverse_leds", False) else cal_leds

        # Repräsentative Vorschau-Farbe(n) für die UI (immer räumlich links -> rechts)
        if kind == "split":
            preview_target = [rgb_to_hex(raw_leds[0]), rgb_to_hex(raw_leds[-1])]
            preview_cal = [rgb_to_hex(cal_leds[0]), rgb_to_hex(cal_leds[-1])]
        elif kind == "strip":
            preview_target = [rgb_to_hex(c) for c in raw_leds]
            preview_cal = [rgb_to_hex(c) for c in cal_leds]
        elif kind == "matrix":
            # 5 repräsentative Stützpunkte quer über die Tastatur
            idxs = [0, 20, 44, 65, 87]
            preview_target = [rgb_to_hex(raw_leds[i]) for i in idxs]
            preview_cal = [rgb_to_hex(cal_leds[i]) for i in idxs]
        else:
            preview_target = [rgb_to_hex(raw_leds[0])]
            preview_cal = [rgb_to_hex(cal_leds[0])]

        summary[out_id] = {
            "target_hex": preview_target,
            "calibrated_hex": preview_cal,
        }

    return {
        "wallpaper": str(wallpaper_path) if wallpaper_path else "",
        "monochrome": is_monochrome,
        "targets": targets,
        "calibrated": calibrated,
        "summary": summary,
    }


def compute_swatch_outputs(
    cfg: dict[str, Any],
    swatch_hex: str,
    solo_output: str | None = None,
    global_brightness: float = 1.0,
) -> dict[str, Any]:
    """Berechnet eine einheitliche Referenz-Testfarbe für alle Ausgänge (oder im Solo-Modus nur für einen)."""
    rgb = hex_to_rgb(swatch_hex)
    master_bri = float(cfg["global"].get("master_brightness", 1.0)) * max(0.0, min(1.0, float(global_brightness)))

    targets: dict[str, list[tuple[int, int, int]]] = {}
    calibrated: dict[str, list[tuple[int, int, int]]] = {}
    summary: dict[str, dict[str, Any]] = {}

    for out_id in OUTPUT_IDS:
        prof = cfg["outputs"][out_id]
        n_leds = OUTPUT_SPEC_MAP[out_id]["led_count"]
        if solo_output and out_id != solo_output:
            t_col = (0, 0, 0)
            c_col = (0, 0, 0)
        else:
            t_col = rgb
            c_col = calibrate_hardware_rgb(rgb, prof, master_bri)
        targets[out_id] = [t_col] * n_leds
        calibrated[out_id] = [c_col] * n_leds
        summary[out_id] = {
            "target_hex": [rgb_to_hex(t_col)],
            "calibrated_hex": [rgb_to_hex(c_col)],
        }

    return {
        "swatch": rgb_to_hex(rgb),
        "solo_output": solo_output,
        "targets": targets,
        "calibrated": calibrated,
        "summary": summary,
    }


# ---------------------------------------------------------------------------
# Pure-Python OpenRGB TCP SDK Client
# ---------------------------------------------------------------------------

NET_PACKET_ID_REQUEST_CONTROLLER_COUNT = 0
NET_PACKET_ID_REQUEST_CONTROLLER_DATA = 1
NET_PACKET_ID_REQUEST_PROTOCOL_VERSION = 40
NET_PACKET_ID_SET_CLIENT_NAME = 50
NET_PACKET_ID_RGBCONTROLLER_UPDATELEDS = 1050
NET_PACKET_ID_RGBCONTROLLER_SETCUSTOMMODE = 1100
NET_PACKET_ID_RGBCONTROLLER_UPDATEMODE = 1101


@dataclass
class OpenRGBController:
    dev_id: int
    name: str
    location: str
    active_mode: int
    direct_mode_idx: int | None
    direct_mode_raw: bytes | None
    num_leds: int
    zones: list[tuple[int, str, int]] = field(default_factory=list)


class OpenRGBClient:
    """Leichtgewichtiger, persistenter OpenRGB SDK TCP-Client ohne externe Abhängigkeiten."""

    def __init__(self, host: str = "127.0.0.1", port: int = 6742, client_name: str = "kde-openrgb-calibrator") -> None:
        self.host = host
        self.port = port
        self.client_name = client_name
        self.sock: socket.socket | None = None
        self.proto_ver: int = 3
        self.controllers: list[OpenRGBController] = []

    def close(self) -> None:
        if self.sock is not None:
            try:
                self.sock.close()
            except Exception:
                pass
            self.sock = None

    def _send_pkt(self, dev_idx: int, pkt_id: int, data: bytes = b"") -> None:
        assert self.sock is not None
        hdr = struct.pack("<4sIII", b"ORGB", dev_idx, pkt_id, len(data))
        self.sock.sendall(hdr + data)

    def _recv_exact(self, n: int) -> bytes:
        assert self.sock is not None
        chunks: list[bytes] = []
        rem = n
        while rem > 0:
            c = self.sock.recv(rem)
            if not c:
                raise ConnectionError("OpenRGB server closed connection")
            chunks.append(c)
            rem -= len(c)
        return b"".join(chunks)

    def _recv_pkt(self) -> tuple[int, int, bytes]:
        hdr = self._recv_exact(16)
        magic, dev_idx, pkt_id, size = struct.unpack("<4sIII", hdr)
        if magic != b"ORGB":
            raise ConnectionError(f"Invalid OpenRGB packet magic: {magic!r}")
        data = self._recv_exact(size) if size else b""
        return dev_idx, pkt_id, data

    @staticmethod
    def _read_str(data: bytes, off: int) -> tuple[str, int]:
        ln = struct.unpack_from("<H", data, off)[0]
        off += 2
        s = data[off : off + ln].rstrip(b"\x00").decode("utf-8", errors="replace")
        return s, off + ln

    def connect(self, timeout: float = 2.0) -> list[OpenRGBController]:
        self.close()
        s = socket.create_connection((self.host, self.port), timeout=timeout)
        s.settimeout(timeout)
        self.sock = s

        self._send_pkt(0, NET_PACKET_ID_REQUEST_PROTOCOL_VERSION, struct.pack("<I", 3))
        _, _, d = self._recv_pkt()
        server_ver = struct.unpack("<I", d)[0]
        self.proto_ver = min(server_ver, 3)

        self._send_pkt(0, NET_PACKET_ID_SET_CLIENT_NAME, self.client_name.encode("utf-8") + b"\x00")
        return self.refresh_controllers()

    def refresh_controllers(self) -> list[OpenRGBController]:
        self._send_pkt(0, NET_PACKET_ID_REQUEST_CONTROLLER_COUNT)
        _, _, d = self._recv_pkt()
        count = struct.unpack("<I", d)[0]

        ctrls: list[OpenRGBController] = []
        for i in range(count):
            self._send_pkt(i, NET_PACKET_ID_REQUEST_CONTROLLER_DATA, struct.pack("<I", self.proto_ver))
            _, _, data = self._recv_pkt()
            off = 4  # data_size
            off += 4  # dev_type
            name, off = self._read_str(data, off)
            _, off = self._read_str(data, off)  # vendor
            _, off = self._read_str(data, off)  # description
            _, off = self._read_str(data, off)  # version
            _, off = self._read_str(data, off)  # serial
            loc, off = self._read_str(data, off)

            num_modes = struct.unpack_from("<H", data, off)[0]
            off += 2
            active_mode = struct.unpack_from("<i", data, off)[0]
            off += 4

            direct_idx: int | None = None
            direct_raw: bytes | None = None
            for m in range(num_modes):
                m_start = off
                mname, off = self._read_str(data, off)
                off += 48  # 12 x 4B fields in protocol v3
                num_mcol = struct.unpack_from("<H", data, off)[0]
                off += 2 + 4 * num_mcol
                if mname.lower() == "direct" and direct_idx is None:
                    direct_idx = m
                    direct_raw = data[m_start:off]

            num_zones = struct.unpack_from("<H", data, off)[0]
            off += 2
            zones: list[tuple[int, str, int]] = []
            for z in range(num_zones):
                zname, off = self._read_str(data, off)
                _ztype, _zmin, _zmax, zcnt, zmat_len = struct.unpack_from("<iIIIH", data, off)
                off += 18 + zmat_len
                zones.append((z, zname, zcnt))

            num_leds = struct.unpack_from("<H", data, off)[0]
            ctrls.append(
                OpenRGBController(
                    dev_id=i,
                    name=name,
                    location=loc,
                    active_mode=active_mode,
                    direct_mode_idx=direct_idx,
                    direct_mode_raw=direct_raw,
                    num_leds=num_leds,
                    zones=zones,
                )
            )
        self.controllers = ctrls
        return ctrls

    def ensure_connected(self) -> list[OpenRGBController]:
        if self.sock is None or not self.controllers:
            return self.connect()
        return self.controllers

    def ensure_direct_mode(self, ctrl: OpenRGBController, force: bool = False) -> None:
        if ctrl.direct_mode_idx is None:
            return
        if not force and ctrl.active_mode == ctrl.direct_mode_idx:
            return
        if ctrl.direct_mode_raw is not None:
            payload = struct.pack("<Ii", 4 + 4 + len(ctrl.direct_mode_raw), ctrl.direct_mode_idx) + ctrl.direct_mode_raw
            self._send_pkt(ctrl.dev_id, NET_PACKET_ID_RGBCONTROLLER_UPDATEMODE, payload)
        else:
            self._send_pkt(ctrl.dev_id, NET_PACKET_ID_RGBCONTROLLER_SETCUSTOMMODE)
        ctrl.active_mode = ctrl.direct_mode_idx

    def update_leds(
        self,
        ctrl: OpenRGBController,
        colors: list[tuple[int, int, int]],
        force_mode: bool = False,
    ) -> None:
        n = ctrl.num_leds
        if n <= 0:
            return
        if len(colors) < n:
            pad = colors[-1] if colors else (0, 0, 0)
            colors = list(colors) + [pad] * (n - len(colors))
        elif len(colors) > n:
            colors = colors[:n]

        self.ensure_direct_mode(ctrl, force=force_mode)
        buf = bytearray(6 + 4 * n)
        struct.pack_into("<IH", buf, 0, 6 + 4 * n, n)
        pos = 6
        for r, g, b in colors:
            buf[pos] = r & 0xFF
            buf[pos + 1] = g & 0xFF
            buf[pos + 2] = b & 0xFF
            buf[pos + 3] = 0
            pos += 4
        self._send_pkt(ctrl.dev_id, NET_PACKET_ID_RGBCONTROLLER_UPDATELEDS, bytes(buf))

    def apply_output_map(
        self,
        calibrated: dict[str, list[tuple[int, int, int]]],
        solo_output: str | None = None,
        force_mode: bool = False,
    ) -> list[dict[str, Any]]:
        """Sendet alle berechneten Ausgänge blitzschnell an die passenden OpenRGB-Controller."""
        ctrls = self.ensure_connected()

        # ENE DRAM deterministisch nach SMBus-Adresse (0x72 = ram0, 0x73 = ram1) sortieren
        dram_ctrls = sorted(
            [c for c in ctrls if "dram" in c.name.lower() or "ene" in c.name.lower()],
            key=lambda c: (c.location, c.dev_id),
        )
        dram_slot = {c.dev_id: idx for idx, c in enumerate(dram_ctrls)}

        applied: list[dict[str, Any]] = []
        for ctrl in ctrls:
            lname = ctrl.name.lower()
            leds: list[tuple[int, int, int]] | None = None

            if "alu87" in lname or "keyboard" in lname or "dark project" in lname:
                leds = calibrated["keyboard"]
            elif "g502" in lname or "mouse" in lname:
                leds = calibrated["mouse"]
            elif "asus" in lname or "prime" in lname:
                leds = (
                    calibrated["board_backio"][:2]
                    + calibrated["board_center"][:4]
                    + calibrated["board_header1"][:1]
                    + calibrated["board_header2"][:1]
                )
            elif ctrl.dev_id in dram_slot:
                key = "ram0" if (dram_slot[ctrl.dev_id] % 2 == 0) else "ram1"
                leds = calibrated[key]
            elif "corsair" in lname or "lighting node" in lname:
                lower = calibrated["corsair_fan_lower"][:12]
                upper = calibrated["corsair_fan_upper"][:12]
                # LEDs 24..119 bleiben im Solo-Modus schwarz, sonst folgen sie dem oberen Lüfter
                if solo_output is not None:
                    extra = [(0, 0, 0)] * max(0, ctrl.num_leds - 24)
                else:
                    extra = [upper[0]] * max(0, ctrl.num_leds - 24)
                leds = lower + upper + extra

            if leds is not None:
                self.update_leds(ctrl, leds, force_mode=force_mode)
                applied.append({"dev_id": ctrl.dev_id, "name": ctrl.name, "leds": ctrl.num_leds})

        return applied


def apply_wallpaper_to_openrgb(
    fallback_hex: str = "#FF5E00",
    wait_for_boot: bool = False,
    brightness_scale: float | None = None,
    wallpaper_path: Path | str | None = None,
    force_mode: bool = True,
    min_controllers: int = 6,
) -> bool:
    """High-Level-Einstiegspunkt für sync-starship-colors.py (Boot-Retry + Screensaver-Dimming).

    force_mode=True sendet UPDATEMODE(Direct) immer erneut an alle Controller, damit Hardware-Chips
    (v. a. ASUS Aura SMBus / ENE DRAM / Corsair) nach Standby/S3 aus ihrem Hardware-Standardeffekt
    zurück in den Direct-Modus geschaltet werden, selbst wenn OpenRGB im RAM noch Direct anzeigt.
    """
    if brightness_scale is None:
        brightness_scale = 0.20 if SCREENSAVER_ACTIVE_FLAG.exists() else 1.0

    max_attempts = 45 if wait_for_boot else 1
    waited = False
    client = OpenRGBClient()
    try:
        for attempt in range(max_attempts):
            try:
                ctrls = client.connect(timeout=1.5)
                if len(ctrls) >= min_controllers:
                    break
                if wait_for_boot and attempt >= 15 and len(ctrls) >= 4:
                    break
            except Exception:
                client.close()
            if attempt + 1 < max_attempts:
                waited = True
                time.sleep(1.0)

        if not wait_for_boot and len(client.controllers) < min_controllers:
            return False
        if len(client.controllers) < 1:
            return False

        if waited:
            time.sleep(2.5)
            client.refresh_controllers()

        cfg = load_calibration()
        res = compute_wallpaper_outputs(
            cfg,
            wallpaper_path=wallpaper_path,
            fallback_hex=fallback_hex,
            global_brightness=brightness_scale,
        )
        client.apply_output_map(res["calibrated"], force_mode=force_mode)
        return True
    except Exception:
        return False
    finally:
        client.close()


def apply_wallpaper_to_govee(
    fallback_hex: str = "#FF5E00",
    brightness_scale: float | None = None,
    wallpaper_path: Path | str | None = None,
    *,
    force_power_on: bool = False,
    respect_power_state: bool = True,
    discover_first: bool = False,
) -> dict[str, Any]:
    """High-Level-Einstiegspunkt für Govee H6056 Oben & Unten (nutzt dieselbe Kalibrierung & Zonen)."""
    if brightness_scale is None:
        brightness_scale = 0.20 if SCREENSAVER_ACTIVE_FLAG.exists() else 1.0

    import sys as _sys
    script_dir = str(Path(__file__).resolve().parent)
    if script_dir not in _sys.path:
        _sys.path.insert(0, script_dir)
    import govee_lan as gl

    cfg = load_calibration()
    res = compute_wallpaper_outputs(
        cfg,
        wallpaper_path=wallpaper_path,
        fallback_hex=fallback_hex,
        global_brightness=brightness_scale,
    )
    client = gl.GoveeLanClient()
    client.ensure_discovered(force=discover_first)
    return client.apply_output_map(
        res["calibrated"],
        force_power_on=force_power_on,
        force_resend=True,
        respect_power_state=respect_power_state,
    )


def list_wallpapers(limit: int = 120) -> list[str]:
    """Listet Landscape-Wallpaper aus ~/Bilder/Wallpaper (ohne Vertical-wallpapers / _aussortiert / .git)."""
    if not WALLPAPER_DIR.is_dir():
        return []
    exts = {".jpg", ".jpeg", ".png", ".webp"}
    found: list[str] = []
    for root, dirs, files in os.walk(WALLPAPER_DIR):
        dirs[:] = sorted(d for d in dirs if d not in {"Vertical-wallpapers", "_aussortiert", ".git"} and not d.startswith("."))
        for f in sorted(files):
            if Path(f).suffix.lower() in exts:
                found.append(str(Path(root) / f))
                if len(found) >= limit:
                    return found
    return found


if __name__ == "__main__":
    ok = apply_wallpaper_to_openrgb()
    print("OpenRGB sync:", "OK" if ok else "FAILED")
