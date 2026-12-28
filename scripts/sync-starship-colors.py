#!/usr/bin/env python3
"""Synchronisiert [palettes.material_you] in ~/.config/starship.toml mit KDE MaterialYouDark."""

import base64
import colorsys
import configparser
import io
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

COLORS_FILE = Path.home() / ".local/share/color-schemes/MaterialYouDark.colors"
STARSHIP_FILE = Path.home() / ".config/starship.toml"
FASTFETCH_FILE = Path.home() / ".config/fastfetch/config.jsonc"
VIVALDI_CSS_FILE = Path.home() / ".config/vivaldi-custom-css/material-you.css"
VICINAE_THEME_FILE = Path.home() / ".local/share/vicinae/themes/material-you.toml"
OBSIDIAN_CONFIG_FILE = Path.home() / ".config/obsidian/obsidian.json"
OBSIDIAN_FALLBACK_VAULT = Path.home() / "Dokumente/ObsidianVault/DennisVaullt"
SPICETIFY_BIN = Path.home() / ".spicetify/spicetify"
SPICETIFY_THEME_DIR = Path.home() / ".config/spicetify/Themes/MaterialYou"
SPICETIFY_CONFIG_FILE = Path.home() / ".config/spicetify/config-xpui.ini"
MIDIKONTROL_OSD_THEME_FILE = Path.home() / ".cache/midikontrol-osd-theme.json"
WALLPAPER_STATE_FILE = Path.home() / ".cache/current-sync-wallpaper.txt"
BTOP_CONFIG_FILE = Path.home() / ".config/btop/btop.conf"
BTOP_THEME_FILE = Path.home() / ".config/btop/themes/material-you.theme"
CAVA_CONFIG_FILE = Path.home() / ".config/cava/config"
SDDM_CACHE_DIR = Path.home() / ".cache/sddm-material-you"
SDDM_SUGAR_DIR = Path("/usr/share/sddm/themes/sugar-dark")


ALU87A_COORDS = [
    (0,0),(0,2),(0,3),(0,4),(0,5),(0,6),(0,7),(0,8),(0,9),(0,10),(0,11),(0,12),(0,13),(0,14),(0,15),(0,16),
    (1,0),(1,1),(1,2),(1,3),(1,4),(1,5),(1,6),(1,7),(1,8),(1,9),(1,10),(1,11),(1,12),(1,13),(1,14),(1,15),(1,16),
    (2,0),(2,1),(2,2),(2,3),(2,4),(2,5),(2,6),(2,7),(2,8),(2,9),(2,10),(2,11),(2,12),(3,13),(2,14),(2,15),(2,16),
    (3,0),(3,1),(3,2),(3,3),(3,4),(3,5),(3,6),(3,7),(3,8),(3,9),(3,10),(3,11),(3,12),
    (4,0),(4,1),(4,2),(4,3),(4,4),(4,5),(4,6),(4,7),(4,8),(4,9),(4,10),(4,11),(4,13),(4,15),
    (5,0),(5,1),(5,2),(5,6),(5,10),(5,11),(5,12),(5,13),(5,14),(5,15),(5,16),
]


def build_spatial_wallpaper_rgb(primary: str, secondary: str, tertiary: str) -> dict[str, str]:
    """Projiziert das aktuelle Wallpaper räumlich auf ALLE RGB-Geräte:
    - Tastatur (88 LEDs, 6x17) + Maus rechts daneben (20x6 Raster)
    - Thermaltake Tower-Case (100% anhand realer Fotos gemappt):
      * ASUS PRIME X470-PRO (8 LEDs): Back I/O oben-rechts, Center Mitte, Header 1 links hinter GPU, Header 2 obere Lüfter
      * RAM 0 (unten) & RAM 1 (oben): je 8 LEDs horizontal unter dem CPU-Kühler
      * Corsair Lighting Node Pro (120 LEDs): 0..7 Boden, 8..15 rechts-unten, 16..23 über CPU-Kühler, 24..31 oben-rechts
    Bei S/W-Wallpapern greift sauber das Orange/Gold/Glut-Rot-Fallback.
    """
    fallback = {
        "keyboard": ",".join([primary] * 33 + [secondary] * 30 + [tertiary] * 25),
        "mouse": primary,
        "board": ",".join([tertiary] * 6 + [secondary] + [primary]),
        "ram0": secondary,
        "ram1": secondary,
        "corsair": primary,
    }
    try:
        if not WALLPAPER_STATE_FILE.exists():
            return fallback
        wp_path = Path(WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip())
        if "monochrome" in str(wp_path).lower() or not wp_path.is_file():
            return fallback

        from PIL import Image, ImageFilter
        im = Image.open(wp_path).convert("RGB")

        small = im.resize((64, 64), Image.Resampling.BILINEAR)
        pxs = list(small.get_flattened_data()) if hasattr(small, "get_flattened_data") else list(small.getdata())
        colored = sum(1 for r, g, b in pxs if (max(r, g, b) > 38 and (max(r, g, b) - min(r, g, b)) / max(r, g, b) >= 0.16))
        if colored < len(pxs) * 0.04:
            return fallback

        def boost_pixel(
            px: tuple[int, int, int],
            min_sat: float = 0.80,
            min_v: float = 0.40,
            led_gamma: float = 1.0,
            brightness_scale: float = 1.0,
        ) -> str:
            r, g, b = px
            h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
            orig_s, orig_v = s, v

            # LED-Kalibrierung gegen Pink-Stich bei roten/orangen Wallpapern:
            # Auf ARGB-LEDs wirkt schon wenig Blau im Rot (335..360°) sofort knallpink,
            # und dunkle rote Felsen-/Haut-Schatten (310..335°) dürfen nicht zu Neon-Pink geboostet werden.
            if h >= 0.93:
                h = 0.0  # reines, sattes Rot (B=0) statt Pink-Stich
            elif h >= 0.86 and (orig_v < 0.55 or orig_s < 0.65):
                # Dunkler/entsättigter rot-violetter Schatten -> warmes Tiefrot statt Neon-Pink
                h = 0.012

            if s > 0.08:
                s = min(1.0, max(s * 1.55, min_sat))
            v = max(min_v, min(1.0, v * 1.15)) * brightness_scale
            rr, gg, bb = colorsys.hsv_to_rgb(h, s, v)

            # Physikalische LED-Gamma-Korrektur (drückt blasse Mischkanäle weg:
            # Gelb->warmes Orange/Rot, Gelbgrün->sattes Grün, Babyblau->tiefes Blau)
            if led_gamma > 1.0:
                max_c = max(rr, gg, bb, 1e-6)
                rr = ((rr / max_c) ** led_gamma) * max_c
                gg = ((gg / max_c) ** led_gamma) * max_c
                bb = ((bb / max_c) ** led_gamma) * max_c

            return f"{int(rr * 255):02X}{int(gg * 255):02X}{int(bb * 255):02X}"

        # 1. Tastatur exakt 17x6 (0..100% des Wallpapers -> Bildmitte = Mitte der TKL-Tastatur!)
        #    Maus rechts daneben greift den rechten Bildrand (Spalten 15..16, Zeilen 2..4) ab
        grid_km = im.resize((68, 24), Image.Resampling.BILINEAR).filter(ImageFilter.GaussianBlur(radius=1.2))
        grid_km = grid_km.resize((17, 6), Image.Resampling.BOX)
        kb_leds = [boost_pixel(grid_km.getpixel((c_idx, r_idx)), min_sat=0.75, min_v=0.35) for r_idx, c_idx in ALU87A_COORDS]

        samples = [(c, r) for c in (15, 16) for r in (2, 3, 4)]
        mr = sum(grid_km.getpixel((c, r))[0] for c, r in samples) // len(samples)
        mg = sum(grid_km.getpixel((c, r))[1] for c, r in samples) // len(samples)
        mb = sum(grid_km.getpixel((c, r))[2] for c, r in samples) // len(samples)
        mouse_col = boost_pixel((mr, mg, mb), min_sat=0.85, min_v=0.45)

        # 2. Gehäuse-2D-Sampler (20x20 weichgezeichnetes Wallpaper für flüssige Zonen-Übergänge)
        case_img = im.resize((80, 80), Image.Resampling.BILINEAR).filter(ImageFilter.GaussianBlur(radius=3.0))
        case_img = case_img.resize((20, 20), Image.Resampling.BOX)

        def sample_case(xf: float, yf: float, min_sat: float = 1.0, min_v: float = 0.60) -> str:
            cx = max(0, min(19, int(xf * 19.99)))
            cy = max(0, min(19, int(yf * 19.99)))
            return boost_pixel(
                case_img.getpixel((cx, cy)),
                min_sat=min_sat,
                min_v=min_v,
                led_gamma=1.85,
                brightness_scale=0.80,
            )

        # ASUS PRIME X470-PRO (8 LEDs):
        # 0-1: Back I/O (oben rechts), 2-5: Center (Mitte), 6: RGB Header 1 (links hinter GPU), 7: RGB Header 2 (obere Lüfter)
        c_backio  = sample_case(0.72, 0.25)
        c_center  = sample_case(0.55, 0.45)
        c_header1 = sample_case(0.22, 0.52)
        c_header2 = sample_case(0.50, 0.10, min_sat=1.0, min_v=0.75)  # obere Lüfter extra satt!
        board_leds = ",".join([c_backio, c_backio, c_center, c_center, c_center, c_center, c_header1, c_header2])

        # RAM 1 (oberer Riegel unter CPU-Kühler, 8 LEDs horizontal) & RAM 0 (unterer Riegel, 8 LEDs)
        ram1_leds = ",".join(sample_case(0.45 + i * 0.055, 0.56) for i in range(8))
        ram0_leds = ",".join(sample_case(0.45 + i * 0.055, 0.64) for i in range(8))

        # Corsair Lighting Node Pro (120 LEDs):
        # Exakt verifiziert: 2x ARCTIC P12 PWM PST A-RGB (Freezer 36 White) auf Header 1:
        # Da weiße Lüfterblätter starke Farbmischungen zu Weiß verwaschen, nutzen wir exakt
        # 2 satte Hälften pro Lüfter (0..5 / 12..17 = links zur GPU, 6..11 / 18..23 = rechts):
        lower_left  = sample_case(0.32, 0.72, min_sat=1.0, min_v=0.72)
        lower_right = sample_case(0.68, 0.72, min_sat=1.0, min_v=0.72)
        upper_left  = sample_case(0.32, 0.28, min_sat=1.0, min_v=0.78)
        upper_right = sample_case(0.68, 0.28, min_sat=1.0, min_v=0.78)
        corsair_leds = (
            [lower_left] * 6
            + [lower_right] * 6
            + [upper_left] * 6
            + [upper_right] * 6
            + [sample_case(0.50, 0.50, min_sat=1.0, min_v=0.65)] * 96
        )

        return {
            "keyboard": ",".join(kb_leds),
            "mouse": mouse_col,
            "board": board_leds,
            "ram0": ram0_leds,
            "ram1": ram1_leds,
            "corsair": ",".join(corsair_leds),
        }
    except Exception:
        return fallback


def extract_wallpaper_led_palette(fallback_hex: str) -> tuple[str, str, str]:
    """Extrahiert die 3 dominantesten, klar getrennten Farben direkt aus dem aktuellen Wallpaper.
    Bei Schwarz/Weiß-Wallpapern greift automatisch das Orange/Gold/Glut-Rot-Fallback.
    """
    def hsv_to_hex(h: float, s: float, v: float) -> str:
        rr, gg, bb = colorsys.hsv_to_rgb(h % 1.0, max(0.0, min(1.0, s)), max(0.0, min(1.0, v)))
        return f"{int(rr * 255):02X}{int(gg * 255):02X}{int(bb * 255):02X}"

    def orange_fallback() -> tuple[str, str, str]:
        return (
            hsv_to_hex(24.0 / 360.0, 1.0, 0.95),  # Orange
            hsv_to_hex(42.0 / 360.0, 1.0, 0.92),  # Bernstein-Gold
            hsv_to_hex(8.0 / 360.0, 1.0, 0.94),   # Glut-Rot
        )

    try:
        if not WALLPAPER_STATE_FILE.exists():
            raise FileNotFoundError()
        wp_path = Path(WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip())
        if "monochrome" in str(wp_path).lower():
            return orange_fallback()
        if not wp_path.is_file():
            raise FileNotFoundError()

        from PIL import Image
        im = Image.open(wp_path).convert("RGB").resize((120, 120), Image.Resampling.BILINEAR)
        pixels = list(im.get_flattened_data()) if hasattr(im, "get_flattened_data") else list(im.getdata())

        # 36 Hue-Buckets (je 10 Grad) gewichtet nach Flaeche * Saettigung
        buckets = [0.0] * 36
        bucket_h_sum = [0.0] * 36
        colored_pixels = 0
        total_pixels = len(pixels)

        for r, g, b in pixels:
            h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
            if s >= 0.16 and v >= 0.15:
                colored_pixels += 1
                idx = int(h * 36) % 36
                weight = (s ** 1.4) * (0.4 + 0.6 * v)
                buckets[idx] += weight
                # Zirkulaeren Mittelwert innerhalb des 10-Grad-Buckets naehern
                bucket_h_sum[idx] += h * weight

        # Wenn weniger als 4 % der Pixel wirklich farbig sind -> S/W-Wallpaper -> Orange-Fallback
        if colored_pixels < total_pixels * 0.04:
            return orange_fallback()

        # Lokale Peaks / staerkste Buckets mit mind. 35 Grad Abstand (4 Buckets) waehlen
        ranked = sorted(range(36), key=lambda i: buckets[i], reverse=True)
        chosen_hues: list[float] = []
        min_weight = buckets[ranked[0]] * 0.06  # Nebenfarbe muss mind. 6 % des Haupt-Peaks haben

        def hue_dist_deg(h1: float, h2: float) -> float:
            d = abs(h1 - h2) * 360.0
            return min(d, 360.0 - d)

        for idx in ranked:
            if buckets[idx] < min_weight:
                break
            avg_h = (bucket_h_sum[idx] / buckets[idx]) if buckets[idx] > 0 else (idx + 0.5) / 36.0
            if all(hue_dist_deg(avg_h, ch) >= 36.0 for ch in chosen_hues):
                chosen_hues.append(avg_h)
                if len(chosen_hues) == 3:
                    break

        if not chosen_hues:
            return orange_fallback()

        # Falls das Bild nur 1 oder 2 echte Farben hat, harmonisch ergaenzen
        while len(chosen_hues) < 3:
            shift = 32.0 if len(chosen_hues) == 1 else -32.0
            chosen_hues.append((chosen_hues[0] + shift / 360.0) % 1.0)

        return (
            hsv_to_hex(chosen_hues[0], 1.0, 0.95),
            hsv_to_hex(chosen_hues[1], 1.0, 0.92),
            hsv_to_hex(chosen_hues[2], 1.0, 0.94),
        )
    except Exception:
        r, g, b = int(fallback_hex[1:3], 16) / 255.0, int(fallback_hex[3:5], 16) / 255.0, int(fallback_hex[5:7], 16) / 255.0
        h, s, _ = colorsys.rgb_to_hsv(r, g, b)
        if s <= 0.14:
            return orange_fallback()
        return (
            hsv_to_hex(h, 1.0, 0.95),
            hsv_to_hex(h + 28.0 / 360.0, 1.0, 0.92),
            hsv_to_hex(h + 58.0 / 360.0, 1.0, 0.94),
        )


def hex_to_ansi_fg(c: str) -> str:
    r, g, b = int(c[1:3], 16), int(c[3:5], 16), int(c[5:7], 16)
    return f"38;2;{r};{g};{b}"


def to_hex(val: str, fallback: str) -> str:
    if not val:
        return fallback
    val = val.strip()
    if val.startswith("#") and len(val) in (4, 7):
        return val
    parts = [p.strip() for p in val.split(",")]
    if len(parts) >= 3 and all(p.isdigit() for p in parts[:3]):
        r, g, b = (int(parts[0]), int(parts[1]), int(parts[2]))
        return f"#{r:02x}{g:02x}{b:02x}"
    return fallback


def mix_hex(c1: str, c2: str, t: float) -> str:
    r1, g1, b1 = int(c1[1:3], 16), int(c1[3:5], 16), int(c1[5:7], 16)
    r2, g2, b2 = int(c2[1:3], 16), int(c2[3:5], 16), int(c2[5:7], 16)
    r = int(r1 + (r2 - r1) * t)
    g = int(g1 + (g2 - g1) * t)
    b = int(b1 + (b2 - b1) * t)
    return f"#{r:02x}{g:02x}{b:02x}"


def push_vivaldi_live_css(css: str) -> None:
    """Injiziert das aktuelle Material-You-CSS via lokalem CDP-Port (127.0.0.1:9222) live in offene Vivaldi-Fenster."""
    try:
        with urllib.request.urlopen("http://127.0.0.1:9222/json/list", timeout=0.4) as resp:
            targets = json.loads(resp.read().decode("utf-8"))
    except Exception:
        return

    expr = (
        "(function(c){"
        "var el=document.getElementById('material-you-live');"
        "if(!el){el=document.createElement('style');el.id='material-you-live';document.head.appendChild(el);}"
        "el.textContent=c;"
        f"}})({json.dumps(css)});"
    )
    payload = json.dumps({
        "id": 1,
        "method": "Runtime.evaluate",
        "params": {"expression": expr},
    }).encode("utf-8")

    for t in targets:
        url = t.get("url", "")
        ws_url = t.get("webSocketDebuggerUrl", "")
        if not ws_url or ("window.html" not in url and "vivaldi" not in url):
            continue
        try:
            # Minimaler RFC6455 Client-WebSocket-Handshake & Masked Text Frame (pure stdlib)
            m = re.match(r"ws://([^:/]+):(\d+)(/.*)", ws_url)
            if not m:
                continue
            host, port, path = m.group(1), int(m.group(2)), m.group(3)
            with socket.create_connection((host, port), timeout=1.0) as s:
                key = base64.b64encode(os.urandom(16)).decode("ascii")
                req = (
                    f"GET {path} HTTP/1.1\r\n"
                    f"Host: {host}:{port}\r\n"
                    "Upgrade: websocket\r\n"
                    "Connection: Upgrade\r\n"
                    f"Sec-WebSocket-Key: {key}\r\n"
                    "Sec-WebSocket-Version: 13\r\n\r\n"
                )
                s.sendall(req.encode("ascii"))
                # HTTP-Upgrade-Header lesen
                hdr = b""
                while b"\r\n\r\n" not in hdr:
                    chunk = s.recv(1024)
                    if not chunk:
                        break
                    hdr += chunk
                if b"101 " not in hdr:
                    continue
                # Masked Text Frame (opcode 0x81) senden
                mask = os.urandom(4)
                ln = len(payload)
                if ln < 126:
                    frame_hdr = bytes([0x81, 0x80 | ln])
                elif ln < 65536:
                    frame_hdr = bytes([0x81, 0x80 | 126]) + struct.pack("!H", ln)
                else:
                    frame_hdr = bytes([0x81, 0x80 | 127]) + struct.pack("!Q", ln)
                masked = bytes(b ^ mask[i & 3] for i, b in enumerate(payload))
                s.sendall(frame_hdr + mask + masked)
                s.settimeout(0.3)
                try:
                    s.recv(512)
                except Exception:
                    pass
        except Exception:
            continue


def sync_obsidian(
    bg_dark: str,
    bg_alt: str,
    fg_light: str,
    bright_text: str,
    accent: str,
    focus: str,
    positive: str,
    neutral: str,
    negative: str,
    link: str,
    p_hex: str,
) -> None:
    """Generiert ein Live-Material-You-CSS-Snippet (.obsidian/snippets/material-you.css)
    für alle registrierten Obsidian-Vaults (inkl. Fallback-Vault).
    Obsidian lädt aktive Snippets automatisch per File-Watcher ohne Neustart neu.
    """
    vault_paths: list[Path] = []
    try:
        if OBSIDIAN_CONFIG_FILE.is_file():
            data = json.loads(OBSIDIAN_CONFIG_FILE.read_text(encoding="utf-8"))
            for v in (data.get("vaults") or {}).values():
                p = v.get("path")
                if p:
                    vp = Path(p)
                    if vp not in vault_paths:
                        vault_paths.append(vp)
    except Exception:
        pass

    if OBSIDIAN_FALLBACK_VAULT not in vault_paths:
        vault_paths.append(OBSIDIAN_FALLBACK_VAULT)

    # Akzentfarbe in HSL fuer Obsidians natives --accent-h/s/l System
    r = int(focus[1:3], 16) / 255.0
    g = int(focus[3:5], 16) / 255.0
    b = int(focus[5:7], 16) / 255.0
    h, l, s = colorsys.rgb_to_hls(r, g, b)
    accent_h = round(h * 360)
    accent_s = round(max(35.0, min(85.0, s * 100.0)))
    accent_l = round(max(50.0, min(70.0, l * 100.0)))

    # Edle, augenschonende Material-You-Tonal-Surfaces (dunkel + dezente Wallpaper-Toenung)
    obs_bg_primary = mix_hex(bg_dark, p_hex, 0.04)
    obs_bg_primary_alt = mix_hex(bg_alt, p_hex, 0.06)
    obs_bg_secondary = mix_hex(bg_dark, p_hex, 0.09)
    obs_bg_secondary_alt = mix_hex(bg_dark, p_hex, 0.13)
    obs_border = mix_hex(bg_alt, focus, 0.22)
    obs_border_hover = mix_hex(bg_alt, focus, 0.45)
    obs_hover = mix_hex(bg_alt, focus, 0.16)
    obs_active_bg = mix_hex(bg_alt, focus, 0.26)
    obs_field = mix_hex(bg_dark, bg_alt, 0.45)
    obs_text_muted = mix_hex(fg_light, bg_dark, 0.32)
    obs_text_faint = mix_hex(fg_light, bg_dark, 0.52)
    obs_h1 = focus
    obs_h2 = mix_hex(focus, bright_text, 0.35)
    obs_h3 = mix_hex(focus, bright_text, 0.55)
    obs_tag_bg = mix_hex(bg_alt, focus, 0.22)
    obs_tag_hover = mix_hex(bg_alt, focus, 0.36)
    obs_accent_hover = mix_hex(focus, "#ffffff", 0.18)
    obs_interactive_accent = mix_hex(accent, focus, 0.55)

    obs_css = (
        "/* Auto-generated by sync-starship-colors.py (KDE Material You) */\n"
        "/* Wird von Obsidian live ohne Neustart neu geladen */\n\n"
        ".theme-dark {\n"
        f"  --accent-h: {accent_h};\n"
        f"  --accent-s: {accent_s}%;\n"
        f"  --accent-l: {accent_l}%;\n\n"
        "  /* Getönte Material-You-Flächen */\n"
        f"  --background-primary: {obs_bg_primary};\n"
        f"  --background-primary-alt: {obs_bg_primary_alt};\n"
        f"  --background-secondary: {obs_bg_secondary};\n"
        f"  --background-secondary-alt: {obs_bg_secondary_alt};\n"
        f"  --titlebar-background: {obs_bg_secondary_alt};\n"
        f"  --titlebar-background-focused: {obs_bg_secondary_alt};\n"
        f"  --ribbon-background: {obs_bg_secondary_alt};\n"
        f"  --ribbon-background-collapsed: {obs_bg_secondary_alt};\n"
        f"  --tab-container-background: {obs_bg_secondary};\n"
        f"  --tab-background-active: {obs_bg_primary};\n"
        f"  --status-bar-background: {obs_bg_secondary_alt};\n"
        f"  --modal-background: {obs_bg_secondary};\n"
        f"  --prompt-border-color: {obs_border_hover};\n\n"
        "  /* Rahmen, Hover & Eingabefelder */\n"
        f"  --background-modifier-hover: {obs_hover};\n"
        f"  --background-modifier-active-hover: {obs_active_bg};\n"
        f"  --background-modifier-border: {obs_border};\n"
        f"  --background-modifier-border-hover: {obs_border_hover};\n"
        f"  --background-modifier-border-focus: {focus};\n"
        f"  --background-modifier-form-field: {obs_field};\n"
        f"  --background-modifier-form-field-highlighted: {obs_bg_primary_alt};\n\n"
        "  /* Typografie & Akzente */\n"
        f"  --text-normal: {bright_text};\n"
        f"  --text-muted: {obs_text_muted};\n"
        f"  --text-faint: {obs_text_faint};\n"
        f"  --text-accent: {focus};\n"
        f"  --text-accent-hover: {obs_accent_hover};\n"
        f"  --text-on-accent: {bg_dark};\n"
        f"  --text-selection: {focus}3d;\n"
        f"  --text-highlight-bg: {focus}33;\n"
        f"  --interactive-normal: {obs_bg_primary_alt};\n"
        f"  --interactive-hover: {obs_hover};\n"
        f"  --interactive-accent: {obs_interactive_accent};\n"
        f"  --interactive-accent-hover: {obs_accent_hover};\n\n"
        "  /* Überschriften, Code, Tags & Navigation */\n"
        f"  --h1-color: {obs_h1};\n"
        f"  --h2-color: {obs_h2};\n"
        f"  --h3-color: {obs_h3};\n"
        f"  --code-background: {obs_bg_primary_alt};\n"
        f"  --blockquote-border-color: {focus};\n"
        f"  --tag-background: {obs_tag_bg};\n"
        f"  --tag-background-hover: {obs_tag_hover};\n"
        f"  --tag-color: {bright_text};\n"
        f"  --tag-border-color: {obs_border};\n"
        f"  --nav-item-background-hover: {obs_hover};\n"
        f"  --nav-item-background-active: {obs_active_bg};\n"
        f"  --nav-item-color-active: {bright_text};\n"
        f"  --nav-indentation-guide-color: {obs_border};\n"
        f"  --scrollbar-thumb-bg: {obs_border};\n"
        f"  --scrollbar-active-thumb-bg: {focus};\n\n"
        "  /* Graph & Semantikfarben */\n"
        f"  --graph-line: {obs_border};\n"
        f"  --graph-node: {obs_text_muted};\n"
        f"  --graph-node-focused: {focus};\n"
        f"  --graph-node-unresolved: {obs_text_faint};\n"
        f"  --color-green: {positive};\n"
        f"  --color-yellow: {neutral};\n"
        f"  --color-orange: {neutral};\n"
        f"  --color-red: {negative};\n"
        f"  --color-blue: {link};\n"
        "}\n\n"
        "/* Dezente Hyprland-/Pill-Akzente für Tabs, Navigation & Suche */\n"
        ".theme-dark .workspace-tab-header.is-active {\n"
        f"  box-shadow: inset 0 -2px 0 0 {focus};\n"
        "}\n"
        ".theme-dark .nav-file-title.is-active,\n"
        ".theme-dark .nav-folder-title.is-active {\n"
        "  border-radius: 8px;\n"
        f"  border-left: 2px solid {focus};\n"
        "}\n"
        ".theme-dark .nav-file-title:hover,\n"
        ".theme-dark .nav-folder-title:hover {\n"
        "  border-radius: 8px;\n"
        "}\n"
        ".theme-dark input[type='search']:focus,\n"
        ".theme-dark input[type='text']:focus,\n"
        ".theme-dark .prompt-input:focus {\n"
        f"  border-color: {focus};\n"
        f"  box-shadow: 0 0 0 2px {focus}44;\n"
        "}\n"
    )

    for vp in vault_paths:
        obs_dir = vp / ".obsidian"
        if not obs_dir.is_dir():
            continue
        try:
            snippets_dir = obs_dir / "snippets"
            snippets_dir.mkdir(parents=True, exist_ok=True)
            # Direktes Schreiben (ohne .tmp im snippets-Ordner), damit Obsidians
            # File-Watcher genau ein Change-Event sieht und sofort live neu lädt.
            (snippets_dir / "material-you.css").write_text(obs_css, encoding="utf-8")
        except Exception:
            continue


def sync_spotify(
    bg_dark: str,
    bg_alt: str,
    fg_light: str,
    bright_text: str,
    accent: str,
    focus: str,
    negative: str,
    p_hex: str,
) -> None:
    """Generiert das Spicetify-Material-You-Theme (~/.config/spicetify/Themes/MaterialYou)
    und aktualisiert es non-destructive via `spicetify update` (kein Spotify-Neustart).
    Eine kleine theme.js-Erweiterung lädt colors.css/user.css live im offenen Spotify-Fenster nach.
    """
    spicetify_cmd = str(SPICETIFY_BIN) if SPICETIFY_BIN.is_file() else shutil.which("spicetify")
    if not spicetify_cmd:
        return

    def no_hash(c: str) -> str:
        return c.lstrip("#").lower()

    sp_main = mix_hex(bg_dark, p_hex, 0.05)
    sp_main_elevated = mix_hex(bg_alt, p_hex, 0.08)
    sp_sidebar = mix_hex(bg_dark, p_hex, 0.11)
    sp_player = mix_hex(bg_dark, p_hex, 0.14)
    sp_card = mix_hex(bg_alt, p_hex, 0.07)
    sp_highlight = mix_hex(bg_alt, focus, 0.18)
    sp_highlight_elevated = mix_hex(bg_alt, focus, 0.28)
    sp_selected_row = mix_hex(bg_alt, focus, 0.30)
    sp_tab_active = mix_hex(bg_alt, focus, 0.24)
    sp_button = focus
    sp_button_active = mix_hex(focus, "#ffffff", 0.18)
    sp_button_disabled = mix_hex(bg_alt, fg_light, 0.25)
    sp_subtext = mix_hex(fg_light, bg_dark, 0.28)
    sp_border = mix_hex(bg_alt, focus, 0.26)
    sp_shadow = mix_hex(bg_dark, "#000000", 0.55)
    sp_notif = mix_hex(accent, focus, 0.50)

    color_ini = (
        "; Auto-generated by sync-starship-colors.py (KDE Material You)\n"
        "[MaterialYou]\n"
        f"text               = {no_hash(bright_text)}\n"
        f"subtext            = {no_hash(sp_subtext)}\n"
        f"main               = {no_hash(sp_main)}\n"
        f"main-elevated      = {no_hash(sp_main_elevated)}\n"
        f"highlight          = {no_hash(sp_highlight)}\n"
        f"highlight-elevated = {no_hash(sp_highlight_elevated)}\n"
        f"sidebar            = {no_hash(sp_sidebar)}\n"
        f"player             = {no_hash(sp_player)}\n"
        f"card               = {no_hash(sp_card)}\n"
        f"shadow             = {no_hash(sp_shadow)}\n"
        f"selected-row       = {no_hash(sp_selected_row)}\n"
        f"button             = {no_hash(sp_button)}\n"
        f"button-active      = {no_hash(sp_button_active)}\n"
        f"button-disabled    = {no_hash(sp_button_disabled)}\n"
        f"tab-active         = {no_hash(sp_tab_active)}\n"
        f"notification       = {no_hash(sp_notif)}\n"
        f"notification-error = {no_hash(negative)}\n"
        f"misc               = {no_hash(sp_border)}\n"
    )

    user_css = (
        "/* Auto-generated by sync-starship-colors.py (KDE Material You) */\n"
        ":root {\n"
        f"  --my-accent: {focus};\n"
        f"  --my-border: {sp_border};\n"
        f"  --my-bg-main: {sp_main};\n"
        f"  --my-bg-sidebar: {sp_sidebar};\n"
        f"  --my-bg-player: {sp_player};\n"
        f"  --my-text-on-accent: {bg_dark};\n"
        "}\n\n"
        "/* Einheitlicher Material-You-Hintergrund & dezente Panel-Rahmen */\n"
        ".Root__main-view,\n"
        ".Root__nav-bar,\n"
        ".Root__right-sidebar {\n"
        "  border: 1px solid var(--my-border) !important;\n"
        "  border-radius: 10px !important;\n"
        "}\n\n"
        ".Root__now-playing-bar {\n"
        "  background-color: var(--my-bg-player) !important;\n"
        "  border-top: 1px solid var(--my-border) !important;\n"
        "}\n\n"
        "/* Suchfeld & Fokus-Ring */\n"
        "input[data-testid='search-input']:focus {\n"
        "  box-shadow: 0 0 0 2px var(--my-accent) !important;\n"
        "}\n\n"
        "/* Fortschrittsbalken & aktive Elemente */\n"
        ".progress-bar__fg,\n"
        "[data-testid='progress-bar'] .epWhU7hHGktzlO_dop6z {\n"
        "  background-color: var(--my-accent) !important;\n"
        "}\n"
    )

    theme_js = (
        "// Auto-generated by sync-starship-colors.py: Live-Reload für Material-You-Farben ohne Neustart\n"
        "(function materialYouLiveReload() {\n"
        "  let lastColors = '';\n"
        "  let lastUser = '';\n"
        "  function ensureStyle(id) {\n"
        "    let el = document.getElementById(id);\n"
        "    if (!el) {\n"
        "      el = document.createElement('style');\n"
        "      el.id = id;\n"
        "      (document.body || document.documentElement).appendChild(el);\n"
        "    }\n"
        "    return el;\n"
        "  }\n"
        "  async function fetchFresh(file) {\n"
        "    try {\n"
        "      const r = await fetch(file, { cache: 'no-store' });\n"
        "      if (r.ok) return await r.text();\n"
        "    } catch (_) {}\n"
        "    try {\n"
        "      const r2 = await fetch(file + '?t=' + Date.now(), { cache: 'no-store' });\n"
        "      if (r2.ok) return await r2.text();\n"
        "    } catch (_) {}\n"
        "    return '';\n"
        "  }\n"
        "  async function poll() {\n"
        "    try {\n"
        "      const [cTxt, uTxt] = await Promise.all([\n"
        "        fetchFresh('colors.css'),\n"
        "        fetchFresh('user.css'),\n"
        "      ]);\n"
        "      if (cTxt && cTxt !== lastColors) {\n"
        "        lastColors = cTxt;\n"
        "        ensureStyle('material-you-live-colors').textContent = cTxt;\n"
        "        document.querySelectorAll('link.userCSS[href*=\"colors.css\"]').forEach((n) => n.remove());\n"
        "      }\n"
        "      if (uTxt && uTxt !== lastUser) {\n"
        "        lastUser = uTxt;\n"
        "        ensureStyle('material-you-live-user').textContent = uTxt;\n"
        "        document.querySelectorAll('link.userCSS[href*=\"user.css\"]').forEach((n) => n.remove());\n"
        "      }\n"
        "    } catch (_) {}\n"
        "  }\n"
        "  poll();\n"
        "  setInterval(poll, 2000);\n"
        "})();\n"
    )

    try:
        SPICETIFY_THEME_DIR.mkdir(parents=True, exist_ok=True)
        (SPICETIFY_THEME_DIR / "color.ini").write_text(color_ini, encoding="utf-8")
        (SPICETIFY_THEME_DIR / "user.css").write_text(user_css, encoding="utf-8")
        (SPICETIFY_THEME_DIR / "theme.js").write_text(theme_js, encoding="utf-8")

        # Nur `spicetify update` ausführen, wenn Spicetify bereits initialisiert (Backup vorhanden) ist
        if SPICETIFY_CONFIG_FILE.is_file():
            sp_cfg = configparser.RawConfigParser(strict=False)
            sp_cfg.read(SPICETIFY_CONFIG_FILE, encoding="utf-8")
            backup_ver = sp_cfg.get("Backup", "version", fallback="").strip()
            if backup_ver:
                subprocess.run(
                    [spicetify_cmd, "refresh"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=8,
                )
    except Exception:
        pass


def sync_midikontrol_osd(
    bg_dark: str,
    bg_alt: str,
    fg_light: str,
    bright_text: str,
    accent: str,
    focus: str,
    negative: str,
    p_hex: str,
) -> None:
    """Synchronisiert das Quickshell-OSD von midikontrol-rust live mit Material-You-Farben."""
    try:
        osd_bg_hex = mix_hex(bg_dark, p_hex, 0.22)
        osd_border_hex = mix_hex(bg_dark, focus, 0.60)
        osd_secondary_hex = mix_hex(focus, accent, 0.35)
        osd_muted_text_hex = mix_hex(fg_light, bg_alt, 0.32)

        payload = {
            "name": "Material You",
            "osd_accent": focus,
            "osd_bg": f"#eb{osd_bg_hex.lstrip('#')}",
            "osd_border": f"#8c{osd_border_hex.lstrip('#')}",
            "osd_secondary": f"#d9{osd_secondary_hex.lstrip('#')}",
            "osd_mute": negative,
            "osd_text": bright_text,
            "osd_muted_text": osd_muted_text_hex,
        }
        MIDIKONTROL_OSD_THEME_FILE.parent.mkdir(parents=True, exist_ok=True)
        tmp = MIDIKONTROL_OSD_THEME_FILE.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        os.replace(tmp, MIDIKONTROL_OSD_THEME_FILE)

        if shutil.which("quickshell"):
            for qs_cfg in ("midikontrol-osd", "wallpaper-picker", "control-drawer", "trie-launcher"):
                subprocess.run(
                    ["quickshell", "ipc", "-c", qs_cfg, "call", "osd", "reloadTheme"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=1,
                )
    except Exception:
        pass


def sync_kando_theme(
    accent: str,
    focus: str,
    bright_text: str,
    p_hex: str,
) -> None:
    """Synchronisiert Kandos 'neon-lights' Theme live mit Material-You-Farben."""
    cfg_path = Path.home() / ".config" / "kando" / "config.json"
    if not cfg_path.exists():
        return

    def _to_rgb(h: str) -> tuple[int, int, int]:
        s = h.lstrip("#")
        return int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16)

    try:
        cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
        glow_r, glow_g, glow_b = _to_rgb(focus)
        conn_hex = mix_hex(focus, bright_text, 0.35)
        conn_r, conn_g, conn_b = _to_rgb(conn_hex)
        sep_r, sep_g, sep_b = _to_rgb(bright_text)
        wedge_hex = mix_hex(p_hex, accent, 0.45)
        wedge_r, wedge_g, wedge_b = _to_rgb(wedge_hex)

        neon_colors = {
            "glow-color": f"rgb({glow_r} {glow_g} {glow_b} / 0.85)",
            "connector-color": f"rgb({conn_r} {conn_g} {conn_b} / 0.80)",
            "separator-color": f"rgb({sep_r} {sep_g} {sep_b} / 0.22)",
            "wedge-color": f"rgb({wedge_r} {wedge_g} {wedge_b} / 0.14)",
        }

        cfg["menuTheme"] = "neon-lights"
        cfg["darkMenuTheme"] = "neon-lights"
        for key in ("menuThemeColors", "darkMenuThemeColors"):
            existing = cfg.get(key)
            if not isinstance(existing, dict):
                existing = {}
            existing["neon-lights"] = neon_colors
            cfg[key] = existing

        tmp = cfg_path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        os.replace(tmp, cfg_path)

        if shutil.which("kando"):
            res = subprocess.run(
                ["pgrep", "-x", "kando"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if res.returncode == 0:
                subprocess.run(
                    ["kando", "--reload-menu-theme"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=2,
                )
    except Exception:
        pass


def sync_btop(
    bg_dark: str,
    bg_alt: str,
    fg_light: str,
    bright_text: str,
    accent: str,
    focus: str,
    positive: str,
    neutral: str,
    negative: str,
    link: str,
    p_hex: str,
    p2_hex: str,
    p3_hex: str,
) -> None:
    """Generiert ein Material-You-Theme für btop und lädt laufende Instanzen per SIGUSR2 live neu."""
    try:
        BTOP_THEME_FILE.parent.mkdir(parents=True, exist_ok=True)
        box_dim = mix_hex(bg_dark, focus, 0.42)
        title_fg = bright_text
        hi_fg = focus
        sel_bg = mix_hex(bg_dark, focus, 0.34)
        sel_fg = bright_text
        inactive_fg = mix_hex(bg_alt, fg_light, 0.45)
        graph_text = mix_hex(fg_light, focus, 0.30)
        meter_bg = mix_hex(bg_dark, fg_light, 0.16)
        proc_misc = mix_hex(focus, bright_text, 0.35)

        cpu_start = mix_hex(bg_dark, p_hex, 0.72)
        cpu_mid = focus
        cpu_end = mix_hex(p2_hex, bright_text, 0.25)

        mem_start = mix_hex(bg_dark, p2_hex, 0.70)
        mem_mid = p2_hex
        mem_end = mix_hex(p3_hex, bright_text, 0.20)

        dl_start = mix_hex(bg_dark, link, 0.70)
        dl_mid = link
        dl_end = mix_hex(focus, bright_text, 0.25)

        ul_start = mix_hex(bg_dark, p3_hex, 0.70)
        ul_mid = p3_hex
        ul_end = mix_hex(accent, bright_text, 0.25)

        theme_text = (
            "# Auto-generated by sync-starship-colors.py (KDE Material You)\n"
            f'theme[main_bg]="{bg_dark}"\n'
            f'theme[main_fg]="{bright_text}"\n'
            f'theme[title]="{title_fg}"\n'
            f'theme[hi_fg]="{hi_fg}"\n'
            f'theme[selected_bg]="{sel_bg}"\n'
            f'theme[selected_fg]="{sel_fg}"\n'
            f'theme[inactive_fg]="{inactive_fg}"\n'
            f'theme[graph_text]="{graph_text}"\n'
            f'theme[meter_bg]="{meter_bg}"\n'
            f'theme[proc_misc]="{proc_misc}"\n'
            f'theme[cpu_box]="{focus}"\n'
            f'theme[mem_box]="{p2_hex}"\n'
            f'theme[net_box]="{p3_hex}"\n'
            f'theme[proc_box]="{box_dim}"\n'
            f'theme[div_line]="{box_dim}"\n'
            f'theme[temp_start]="{positive}"\n'
            f'theme[temp_mid]="{neutral}"\n'
            f'theme[temp_end]="{negative}"\n'
            f'theme[cpu_start]="{cpu_start}"\n'
            f'theme[cpu_mid]="{cpu_mid}"\n'
            f'theme[cpu_end]="{cpu_end}"\n'
            f'theme[free_start]="{mix_hex(bg_dark, positive, 0.65)}"\n'
            f'theme[free_mid]="{positive}"\n'
            f'theme[free_end]="{mix_hex(positive, bright_text, 0.25)}"\n'
            f'theme[cached_start]="{mem_start}"\n'
            f'theme[cached_mid]="{mem_mid}"\n'
            f'theme[cached_end]="{mem_end}"\n'
            f'theme[available_start]="{dl_start}"\n'
            f'theme[available_mid]="{dl_mid}"\n'
            f'theme[available_end]="{dl_end}"\n'
            f'theme[used_start]="{mix_hex(bg_dark, neutral, 0.70)}"\n'
            f'theme[used_mid]="{neutral}"\n'
            f'theme[used_end]="{negative}"\n'
            f'theme[download_start]="{dl_start}"\n'
            f'theme[download_mid]="{dl_mid}"\n'
            f'theme[download_end]="{dl_end}"\n'
            f'theme[upload_start]="{ul_start}"\n'
            f'theme[upload_mid]="{ul_mid}"\n'
            f'theme[upload_end]="{ul_end}"\n'
            f'theme[process_start]="{cpu_start}"\n'
            f'theme[process_mid]="{cpu_mid}"\n'
            f'theme[process_end]="{negative}"\n'
        )
        tmp = BTOP_THEME_FILE.with_suffix(".theme.tmp")
        tmp.write_text(theme_text, encoding="utf-8")
        os.replace(tmp, BTOP_THEME_FILE)

        if BTOP_CONFIG_FILE.is_file():
            cfg = BTOP_CONFIG_FILE.read_text(encoding="utf-8")
            theme_line = f'color_theme = "{BTOP_THEME_FILE}"'
            if re.search(r'^color_theme\s*=', cfg, flags=re.MULTILINE):
                cfg = re.sub(r'^color_theme\s*=.*$', theme_line, cfg, flags=re.MULTILINE)
            else:
                cfg = theme_line + "\n" + cfg
            if re.search(r'^theme_background\s*=', cfg, flags=re.MULTILINE):
                cfg = re.sub(r'^theme_background\s*=.*$', 'theme_background = False', cfg, flags=re.MULTILINE)
            cfg_tmp = BTOP_CONFIG_FILE.with_suffix(".conf.tmp")
            cfg_tmp.write_text(cfg, encoding="utf-8")
            os.replace(cfg_tmp, BTOP_CONFIG_FILE)

        if shutil.which("pkill"):
            subprocess.run(["pkill", "-USR2", "-x", "btop"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass


def sync_cava(
    bg_dark: str,
    bright_text: str,
    focus: str,
    p_hex: str,
    p2_hex: str,
    p3_hex: str,
) -> None:
    """Aktualisiert den 7-stufigen Material-You-Farbverlauf in ~/.config/cava/config und lädt cava live neu."""
    try:
        if not CAVA_CONFIG_FILE.is_file():
            return
        g1 = mix_hex(bg_dark, p_hex, 0.55)
        g2 = mix_hex(bg_dark, p_hex, 0.82)
        g3 = p_hex
        g4 = mix_hex(p_hex, focus, 0.55)
        g5 = focus
        g6 = mix_hex(focus, p2_hex, 0.50)
        g7 = mix_hex(p3_hex, bright_text, 0.30)

        cfg = CAVA_CONFIG_FILE.read_text(encoding="utf-8")
        new_grad = (
            "# Auto-generated by sync-starship-colors.py (KDE Material You)\n"
            "gradient = 1\n"
            "gradient_count = 7\n"
            f"gradient_color_1 = '{g1}'\n"
            f"gradient_color_2 = '{g2}'\n"
            f"gradient_color_3 = '{g3}'\n"
            f"gradient_color_4 = '{g4}'\n"
            f"gradient_color_5 = '{g5}'\n"
            f"gradient_color_6 = '{g6}'\n"
            f"gradient_color_7 = '{g7}'"
        )
        pattern = re.compile(
            r"(?:#[^\n]*\n)?gradient\s*=\s*\d+(?:\ngradient_count\s*=\s*\d+)?(?:\ngradient_color_\d+\s*=\s*'[^']*')+",
            flags=re.MULTILINE,
        )
        if pattern.search(cfg):
            cfg = pattern.sub(new_grad, cfg, count=1)
        elif "[color]" in cfg:
            cfg = cfg.replace("[color]", "[color]\n" + new_grad, 1)
        else:
            cfg += "\n[color]\n" + new_grad + "\n"

        tmp = CAVA_CONFIG_FILE.with_suffix(".tmp")
        tmp.write_text(cfg, encoding="utf-8")
        os.replace(tmp, CAVA_CONFIG_FILE)

        if shutil.which("pkill"):
            subprocess.run(["pkill", "-USR1", "-x", "cava"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass


def sync_lockscreen_and_sddm(
    bright_text: str,
    focus: str,
) -> None:
    """Synchronisiert das aktuelle Wallpaper + Material-You-Akzentfarbe mit KDE-Lockscreen & SDDM (sugar-dark)."""
    try:
        if not WALLPAPER_STATE_FILE.is_file():
            return
        wp_str = WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip()
        wp_path = Path(wp_str)
        if not wp_path.is_file():
            return

        # 1. KDE Lockscreen (~/.config/kscreenlockerrc)
        if shutil.which("kwriteconfig6"):
            img_uri = f"file://{wp_path}"
            for key, val in (("Image", img_uri), ("PreviewImage", img_uri), ("FillMode", "2")):
                subprocess.run(
                    [
                        "kwriteconfig6", "--file", "kscreenlockerrc",
                        "--group", "Greeter", "--group", "Wallpaper",
                        "--group", "org.kde.image", "--group", "General",
                        "--key", key, val,
                    ],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=3,
                )

        # 2. SDDM (sugar-dark): vorbereitete Dateien im Cache + Kopie nach /usr/share/sddm/themes/sugar-dark falls schreibbar
        SDDM_CACHE_DIR.mkdir(parents=True, exist_ok=True)
        cached_bg = SDDM_CACHE_DIR / "Background.jpg"
        try:
            from PIL import Image, ImageEnhance, ImageFilter
            with Image.open(wp_path) as im:
                im = im.convert("RGB")
                # Leicht abgedunkelt & minimal weichgezeichnet für super Lesbarkeit des Login-Feldes
                if im.width > 3440:
                    im.thumbnail((3440, 1440), Image.Resampling.LANCZOS)
                im = ImageEnhance.Brightness(im).enhance(0.82)
                im = im.filter(ImageFilter.GaussianBlur(radius=2.5))
                tmp_bg = SDDM_CACHE_DIR / "Background.tmp.jpg"
                im.save(tmp_bg, format="JPEG", quality=92, optimize=True)
                os.replace(tmp_bg, cached_bg)
        except Exception:
            shutil.copy2(wp_path, cached_bg)

        sddm_conf = (
            "# Auto-generated by sync-starship-colors.py (KDE Material You)\n"
            "[General]\n"
            'Background="Background.jpg"\n'
            "ScaleImageCropped=true\n"
            "ScreenWidth=3440\n"
            "ScreenHeight=1440\n"
            f'MainColor="{bright_text}"\n'
            f'AccentColor="{focus}"\n'
            "RoundCorners=18\n"
            "ScreenPadding=0\n"
            'Font="Noto Sans"\n'
            "FontSize=\n"
            "Locale=\n"
            'HourFormat="HH:mm"\n'
            'DateFormat="dddd, d. MMMM"\n'
            "ForceRightToLeft=false\n"
            "ForceLastUser=true\n"
            "ForcePasswordFocus=true\n"
            "FullBlur=false\n"
            "PartialBlur=true\n"
            "FormPosition=center\n"
        )
        cached_conf = SDDM_CACHE_DIR / "theme.conf"
        tmp_conf = SDDM_CACHE_DIR / "theme.conf.tmp"
        tmp_conf.write_text(sddm_conf, encoding="utf-8")
        os.replace(tmp_conf, cached_conf)

        # Falls per ACL/chown für den User schreibbar gemacht, direkt live nach sugar-dark spiegeln
        target_bg = SDDM_SUGAR_DIR / "Background.jpg"
        target_conf = SDDM_SUGAR_DIR / "theme.conf"
        if target_bg.exists() and os.access(target_bg, os.W_OK):
            shutil.copyfile(cached_bg, target_bg)
        if target_conf.exists() and os.access(target_conf, os.W_OK):
            shutil.copyfile(cached_conf, target_conf)
    except Exception:
        pass


SCREENSAVER_ACTIVE_FLAG = Path.home() / ".cache" / "screensaver-active"


def scale_hex_rgb(hex_str: str, scale: float) -> str:
    """Skaliert einen (ggf. kommagetrennten) 6-stelligen Hex-Farbwert (ohne #) um den Faktor `scale`."""
    scaled_parts: list[str] = []
    for part in hex_str.split(","):
        clean = part.strip().lstrip("#")
        if len(clean) != 6:
            scaled_parts.append(clean)
            continue
        r = max(0, min(255, int(round(int(clean[0:2], 16) * scale))))
        g = max(0, min(255, int(round(int(clean[2:4], 16) * scale))))
        b = max(0, min(255, int(round(int(clean[4:6], 16) * scale))))
        scaled_parts.append(f"{r:02x}{g:02x}{b:02x}")
    return ",".join(scaled_parts)


def sync_openrgb(focus: str, wait_for_boot: bool = False, brightness_scale: float | None = None) -> bool:
    """Wendet das kalibrierte Spatial-Wallpaper-Ambilight auf alle OpenRGB-Geräte an.
    Nutzt bevorzugt die gemeinsame Kalibrierungs-Engine + OpenRGB-TCP-SDK (~3 ms),
    mit Fallback auf die OpenRGB-CLI.
    Bei wait_for_boot=True wird bis zu 45s gewartet, bis Port 6742 offen ist UND
    mindestens 5 Geräte erkannt wurden (+ 2,5s Puffer nach Boot-Detection).
    Liefert True bei Erfolg, False wenn OpenRGB noch nicht bereit ist.
    """
    if brightness_scale is None:
        brightness_scale = 0.20 if SCREENSAVER_ACTIVE_FLAG.exists() else 1.0
    if not shutil.which("openrgb"):
        return True

    # Primärpfad: Kalibrierungs-Engine (openrgb_calibration.py) über direktes OpenRGB-TCP-SDK
    try:
        script_dir = str(Path(__file__).resolve().parent)
        if script_dir not in sys.path:
            sys.path.insert(0, script_dir)
        import openrgb_calibration as oc

        return oc.apply_wallpaper_to_openrgb(
            fallback_hex=focus,
            wait_for_boot=wait_for_boot,
            brightness_scale=brightness_scale,
        )
    except ImportError:
        pass
    except Exception:
        return False

    try:
        max_attempts = 45 if wait_for_boot else 1
        waited = False
        devices: list[tuple[str, str]] = []

        for attempt in range(max_attempts):
            try:
                with socket.create_connection(("127.0.0.1", 6742), timeout=0.5):
                    pass
                list_res = subprocess.run(
                    ["openrgb", "--client", "127.0.0.1:6742", "--list-devices"],
                    capture_output=True,
                    text=True,
                    timeout=8,
                )
                found: list[tuple[str, str]] = []
                for line in list_res.stdout.splitlines():
                    m = re.match(r"^(\d+):\s+(.+)$", line.strip())
                    if m:
                        found.append((m.group(1), m.group(2).lower()))
                if len(found) >= 5:
                    devices = found
                    break
            except Exception:
                pass
            if attempt + 1 < max_attempts:
                waited = True
                time.sleep(1.0)

        if not devices:
            return False

        # Nach dem Boot kurz warten, damit OpenRGB seine eigene Initialisierung abschließt
        if waited:
            time.sleep(2.5)

        primary, secondary, tertiary = extract_wallpaper_led_palette(focus)
        rgb_map = build_spatial_wallpaper_rgb(primary, secondary, tertiary)

        cmd = ["openrgb", "--client", "127.0.0.1:6742"]
        dram_seen = 0
        for dev_id, dev_name in devices:
            if "alu87" in dev_name or "keyboard" in dev_name or "dark project" in dev_name:
                col = rgb_map["keyboard"]
            elif "corsair" in dev_name or "lighting node" in dev_name:
                col = rgb_map["corsair"]
            elif "g502" in dev_name or "mouse" in dev_name:
                col = rgb_map["mouse"]
            elif "dram" in dev_name or "ene" in dev_name:
                col = rgb_map["ram0"] if (dram_seen % 2 == 0) else rgb_map["ram1"]
                dram_seen += 1
            elif "asus" in dev_name or "prime" in dev_name:
                col = rgb_map["board"]
            else:
                col = primary
            if brightness_scale < 0.999:
                col = scale_hex_rgb(col, brightness_scale)
            cmd.extend(["-d", dev_id, "-m", "Direct", "-c", col])

        subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
        return True
    except Exception:
        return False


def main() -> None:
    if not COLORS_FILE.exists() or not STARSHIP_FILE.exists():
        return

    cfg = configparser.RawConfigParser(strict=False)
    cfg.optionxform = str
    cfg.read(COLORS_FILE, encoding="utf-8")

    def get(section: str, key: str, fallback: str) -> str:
        if cfg.has_section(section) and cfg.has_option(section, key):
            return to_hex(cfg.get(section, key), fallback)
        return fallback

    bg_dark = get("Colors:Window", "BackgroundNormal", "#1a1414")
    bg_alt = get("Colors:Button", "BackgroundAlternate", "#2c2222")
    fg_light = get("Colors:Window", "ForegroundNormal", "#f4e6e6")
    accent = get("Colors:Selection", "BackgroundNormal", "#8a4a4a")
    focus = get("Colors:Button", "DecorationFocus", "#f0b0a8")
    positive = get("Colors:Window", "ForegroundPositive", "#8bc34a")
    neutral = get("Colors:Window", "ForegroundNeutral", "#e0a040")
    negative = get("Colors:Window", "ForegroundNegative", "#e05050")
    link = get("Colors:Window", "ForegroundLink", "#7aa2f7")

    # Schnelle OpenRGB- & Govee-Dimm-/Restore-Modi für den Bildschirmschoner (ohne andere Apps anzufassen)
    def _trigger_govee_scale(scale: float) -> None:
        govee_script = Path("/home/dennis/scripts/sync-govee-bars.py")
        if govee_script.is_file() and (Path.home() / ".cache/govee-sync-enabled").exists():
            try:
                subprocess.Popen(
                    [str(govee_script), f"--brightness-scale={scale:.3f}"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
            except Exception:
                pass

    for arg in sys.argv[1:]:
        if arg.startswith("--openrgb-dim="):
            try:
                factor = max(0.0, min(1.0, float(arg.split("=", 1)[1])))
            except ValueError:
                factor = 0.20
            SCREENSAVER_ACTIVE_FLAG.parent.mkdir(parents=True, exist_ok=True)
            SCREENSAVER_ACTIVE_FLAG.touch()
            _trigger_govee_scale(factor)
            sync_openrgb(focus, wait_for_boot=False, brightness_scale=factor)
            return
    if "--openrgb-restore" in sys.argv:
        SCREENSAVER_ACTIVE_FLAG.unlink(missing_ok=True)
        _trigger_govee_scale(1.0)
        sync_openrgb(focus, wait_for_boot=False, brightness_scale=1.0)
        return

    # Harmonische Material-You-Palette fuer die Starship-Pills
    # cyan = User-Pill (heller Primary-Akzent + dunkle Schrift)
    # blue = Directory-Pill (satter Secondary-Akzent + helle Schrift)
    # violet = Time-Pill (dezenter Surface-Akzent + helle Schrift)
    fill_line = mix_hex(bg_dark, focus, 0.35)
    dir_pill = mix_hex(bg_dark, accent, 0.48)
    time_pill = mix_hex(bg_alt, focus, 0.25)
    bright_text = mix_hex(fg_light, "#ffffff", 0.75)

    palette_block = (
        "# BEGIN MATERIAL_YOU_PALETTE (auto-updated by kde-material-you-colors)\n"
        "[palettes.material_you]\n"
        f'base03 = "{bg_dark}"\n'
        f'base02 = "{bg_alt}"\n'
        f'base01 = "{fill_line}"\n'
        f'base00 = "{fill_line}"\n'
        f'base0 = "{fg_light}"\n'
        f'base1 = "{fg_light}"\n'
        f'base2 = "{bright_text}"\n'
        f'base3 = "{bright_text}"\n'
        f'cyan = "{focus}"\n'
        f'blue = "{dir_pill}"\n'
        f'violet = "{time_pill}"\n'
        f'green = "{positive}"\n'
        f'yellow = "{neutral}"\n'
        f'orange = "{neutral}"\n'
        f'red = "{negative}"\n'
        f'magenta = "{link}"\n'
        "# END MATERIAL_YOU_PALETTE"
    )

    text = STARSHIP_FILE.read_text(encoding="utf-8")

    # Palette aktivieren
    text = re.sub(r'^palette\s*=\s*"[^"]+"', 'palette = "material_you"', text, count=1, flags=re.MULTILINE)

    marker_re = re.compile(
        r"# BEGIN MATERIAL_YOU_PALETTE.*?# END MATERIAL_YOU_PALETTE",
        re.DOTALL,
    )
    if marker_re.search(text):
        text = marker_re.sub(palette_block, text, count=1)
    else:
        text = text.rstrip() + "\n\n" + palette_block + "\n"

    tmp = STARSHIP_FILE.with_suffix(".toml.tmp")
    tmp.write_text(text, encoding="utf-8")
    os.replace(tmp, STARSHIP_FILE)

    # Fastfetch-Farben synchronisieren
    if FASTFETCH_FILE.exists():
        try:
            ff = json.loads(FASTFETCH_FILE.read_text(encoding="utf-8"))
            logo_c1 = focus
            logo_c2 = mix_hex(accent, focus, 0.5)
            logo_c3 = mix_hex(focus, bright_text, 0.45)

            ff.setdefault("logo", {})["color"] = {
                "1": hex_to_ansi_fg(logo_c1),
                "2": hex_to_ansi_fg(logo_c2),
                "3": hex_to_ansi_fg(logo_c3),
            }
            ff.setdefault("display", {})["color"] = {
                "keys": hex_to_ansi_fg(logo_c1),
                "title": hex_to_ansi_fg(logo_c3),
                "output": hex_to_ansi_fg(bright_text),
                "separator": hex_to_ansi_fg(fill_line),
            }
            ff_tmp = FASTFETCH_FILE.with_suffix(".jsonc.tmp")
            ff_tmp.write_text(json.dumps(ff, indent=4) + "\n", encoding="utf-8")
            os.replace(ff_tmp, FASTFETCH_FILE)
        except Exception:
            pass

    # Spezieller Boot-Retry-Modus: nur auf OpenRGB + alle Geräte warten und einfärben
    if "--openrgb-only" in sys.argv:
        sync_openrgb(focus, wait_for_boot=True)
        return

    # OpenRGB: sofort anwenden, oder beim Boot detached im Hintergrund warten bis alle Geräte da sind
    if shutil.which("openrgb") and not sync_openrgb(focus, wait_for_boot=False):
        try:
            subprocess.Popen(
                [sys.executable, str(Path(__file__).resolve()), "--openrgb-only"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        except Exception:
            pass

    # Govee Schreibtisch-Bars (sofort parallel zu OpenRGB per lokalem LAN-UDP, non-blocking)
    govee_script = Path("/home/dennis/scripts/sync-govee-bars.py")
    if govee_script.is_file() and (Path.home() / ".cache/govee-sync-enabled").exists():
        govee_cmd = [str(govee_script)]
        if SCREENSAVER_ACTIVE_FLAG.exists():
            govee_cmd.append("--brightness-scale=0.20")
        try:
            subprocess.Popen(
                govee_cmd,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        except Exception:
            pass

    # Vivaldi Custom CSS synchronisieren (~/.config/vivaldi-custom-css/material-you.css)
    try:
        VIVALDI_CSS_FILE.parent.mkdir(parents=True, exist_ok=True)
        # Echte Wallpaper-Farben fuer farbig getoente Leisten & Startseiten-Mesh-Gradient
        p1, p2, p3 = extract_wallpaper_led_palette(focus)
        p_hex, p2_hex, p3_hex = f"#{p1}", f"#{p2}", f"#{p3}"
        v_bar_bg = mix_hex(bg_dark, p_hex, 0.28)
        v_field_bg = mix_hex(bg_dark, p_hex, 0.16)
        v_bg_light = mix_hex(bg_dark, p_hex, 0.36)
        v_accent_bg = mix_hex(bg_dark, p_hex, 0.52)
        v_border = mix_hex(bg_dark, focus, 0.48)
        v_grad1 = mix_hex(bg_dark, p_hex, 0.42)
        v_grad2 = mix_hex(bg_dark, p2_hex, 0.32)
        v_grad3 = mix_hex(bg_dark, p3_hex, 0.24)

        startpage_bg_css = (
            "\n/* Edler Material-You-Mesh-Gradient auf der Startseite (kein Doppelbild bei Inaktiv-Transparenz) */\n"
            "#browser .startpage,\n"
            "#browser .startpage .startpage-content,\n"
            "#browser .webpageview.active .startpage {\n"
            "  background-image:\n"
            f"    radial-gradient(circle at 18% 22%, {v_grad1}d0 0%, transparent 55%),\n"
            f"    radial-gradient(circle at 82% 78%, {v_grad2}b8 0%, transparent 58%),\n"
            f"    radial-gradient(circle at 75% 18%, {v_grad3}90 0%, transparent 50%),\n"
            f"    linear-gradient(135deg, {v_field_bg} 0%, {v_bar_bg} 100%) !important;\n"
            "  background-size: cover !important;\n"
            "}\n"
        )

        css = (
            "/* Auto-generated by sync-starship-colors.py (KDE Material You + Hyprland Pill Look) */\n"
            ":root,\n"
            "#browser,\n"
            "#browser.theme-dark,\n"
            "#browser.color-behind-tabs-on,\n"
            "#browser.color-behind-tabs-off {\n"
            f"  --colorBg: {v_bar_bg} !important;\n"
            f"  --colorBgAlpha: {v_bar_bg}e0 !important;\n"
            f"  --colorBgAlphaHeavy: {v_bar_bg}f0 !important;\n"
            f"  --colorBgAlphaBlur: {v_bar_bg}c8 !important;\n"
            f"  --colorBgLight: {v_bg_light} !important;\n"
            f"  --colorBgLighter: {v_field_bg} !important;\n"
            f"  --colorBgDark: {v_bar_bg} !important;\n"
            f"  --colorBgDarker: {v_bar_bg} !important;\n"
            f"  --colorBgIntense: {v_field_bg} !important;\n"
            f"  --colorFg: {bright_text} !important;\n"
            f"  --colorFgAlpha: {bright_text}cc !important;\n"
            f"  --colorFgFaded: {fg_light} !important;\n"
            f"  --colorFgFadedMore: {fill_line} !important;\n"
            f"  --colorAccentBg: {v_accent_bg} !important;\n"
            f"  --colorAccentBgDark: {v_bar_bg} !important;\n"
            f"  --colorAccentBgDarker: {v_field_bg} !important;\n"
            f"  --colorAccentBgFaded: {v_accent_bg} !important;\n"
            f"  --colorAccentFg: {bright_text} !important;\n"
            f"  --colorHighlightBg: {focus} !important;\n"
            f"  --colorHighlightFg: {bg_dark} !important;\n"
            f"  --colorBorder: {v_border} !important;\n"
            f"  --colorBorderSubtle: {v_border} !important;\n"
            "  --radius: 10px !important;\n"
            "  --radiusHalf: 6px !important;\n"
            "  --radiusRound: 12px !important;\n"
            "}\n\n"
            "/* Farbig getönte Material-You-Leisten statt Schwarz */\n"
            "#browser #header,\n"
            "#browser .tabbar-wrapper,\n"
            "#browser .mainbar,\n"
            "#browser .bookmark-bar,\n"
            "#browser #panels-container,\n"
            "#browser footer {\n"
            f"  background-color: {v_bar_bg} !important;\n"
            f"  border-color: {v_border} !important;\n"
            "}\n\n"
            "/* Waybar-Pill-Tabs */\n"
            "#browser .tab-position .tab {\n"
            "  border-radius: 10px !important;\n"
            "  margin: 2px 3px !important;\n"
            f"  background-color: {v_field_bg} !important;\n"
            f"  color: {fg_light} !important;\n"
            f"  border: 1px solid {v_border} !important;\n"
            "}\n"
            "#browser .tab-position .tab.active {\n"
            f"  background-color: {v_accent_bg} !important;\n"
            f"  color: {bright_text} !important;\n"
            f"  border: 1.5px solid {focus} !important;\n"
            "  font-weight: 600 !important;\n"
            "}\n\n"
            "/* Abgerundete Adressleiste mit Material-You-Fokus-Rahmen */\n"
            "#browser .UrlBar-AddressField,\n"
            "#browser .SearchField {\n"
            "  border-radius: 10px !important;\n"
            f"  background-color: {v_field_bg} !important;\n"
            f"  border: 1.5px solid {v_border} !important;\n"
            f"  color: {bright_text} !important;\n"
            "}\n"
            "#browser .UrlBar-AddressField:focus-within,\n"
            "#browser .SearchField:focus-within {\n"
            f"  border-color: {focus} !important;\n"
            f"  box-shadow: 0 0 0 2px {focus}55 !important;\n"
            "}\n\n"
            "/* Glas-Kacheln auf der Startseite */\n"
            "#browser .speeddial .dial {\n"
            "  border-radius: 14px !important;\n"
            f"  background-color: {v_bar_bg}a8 !important;\n"
            f"  border: 1px solid {v_border} !important;\n"
            "  backdrop-filter: blur(12px) !important;\n"
            "}\n"
            "#browser .speeddial .dial:hover {\n"
            f"  border-color: {focus} !important;\n"
            "}\n"
            + startpage_bg_css
        )
        v_tmp = VIVALDI_CSS_FILE.with_suffix(".css.tmp")
        v_tmp.write_text(css, encoding="utf-8")
        os.replace(v_tmp, VIVALDI_CSS_FILE)
        push_vivaldi_live_css(css)
    except Exception:
        pass


    # Vicinae Custom Theme (~/.local/share/vicinae/themes/material-you.toml) + Live-Reload
    if shutil.which("vicinae"):
        try:
            VICINAE_THEME_FILE.parent.mkdir(parents=True, exist_ok=True)
            p_hex = f"#{extract_wallpaper_led_palette(focus)[0]}"
            vic_bg = mix_hex(bg_dark, p_hex, 0.24)
            vic_bg2 = mix_hex(bg_dark, p_hex, 0.14)
            vic_border = mix_hex(bg_dark, focus, 0.55)
            vic_sel = mix_hex(bg_dark, p_hex, 0.45)
            vic_sel2 = mix_hex(bg_dark, p_hex, 0.34)
            vic_grid = mix_hex(bg_dark, p_hex, 0.28)
            vic_toml = (
                "# Auto-generated by sync-starship-colors.py (KDE Material You)\n"
                "[meta]\n"
                "version = 1\n"
                'name = "Material You"\n'
                'description = "Dynamisch aus deinem aktuellen KDE-Wallpaper generiert."\n'
                'variant = "dark"\n\n'
                "[colors.core]\n"
                f'background = "{vic_bg}"\n'
                f'foreground = "{bright_text}"\n'
                f'secondary_background = "{vic_bg2}"\n'
                f'border = "{vic_border}"\n'
                f'accent = "{focus}"\n\n'
                "[colors.accents]\n"
                f'blue = "{link}"\n'
                f'green = "{positive}"\n'
                f'magenta = "{focus}"\n'
                f'orange = "{neutral}"\n'
                f'purple = "{focus}"\n'
                f'red = "{negative}"\n'
                f'yellow = "{neutral}"\n'
                f'cyan = "{focus}"\n\n'
                "[colors.list.item.selection]\n"
                f'background = "{vic_sel}"\n'
                f'secondary_background = "{vic_sel2}"\n\n'
                "[colors.grid.item]\n"
                f'background = "{vic_grid}"\n'
            )
            vt_tmp = VICINAE_THEME_FILE.with_suffix(".toml.tmp")
            vt_tmp.write_text(vic_toml, encoding="utf-8")
            os.replace(vt_tmp, VICINAE_THEME_FILE)
            subprocess.run(
                ["vicinae", "theme", "set", "material-you"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3,
            )
        except Exception:
            pass

    # Obsidian Live-CSS-Snippet synchronisieren (<vault>/.obsidian/snippets/material-you.css)
    try:
        pal1, pal2, pal3 = extract_wallpaper_led_palette(focus)
        obs_p_hex, obs_p2_hex, obs_p3_hex = f"#{pal1}", f"#{pal2}", f"#{pal3}"
        sync_obsidian(
            bg_dark=bg_dark,
            bg_alt=bg_alt,
            fg_light=fg_light,
            bright_text=bright_text,
            accent=accent,
            focus=focus,
            positive=positive,
            neutral=neutral,
            negative=negative,
            link=link,
            p_hex=obs_p_hex,
        )
        sync_spotify(
            bg_dark=bg_dark,
            bg_alt=bg_alt,
            fg_light=fg_light,
            bright_text=bright_text,
            accent=accent,
            focus=focus,
            negative=negative,
            p_hex=obs_p_hex,
        )
        sync_midikontrol_osd(
            bg_dark=bg_dark,
            bg_alt=bg_alt,
            fg_light=fg_light,
            bright_text=bright_text,
            accent=accent,
            focus=focus,
            negative=negative,
            p_hex=obs_p_hex,
        )
        sync_kando_theme(
            accent=accent,
            focus=focus,
            bright_text=bright_text,
            p_hex=obs_p_hex,
        )
        sync_btop(
            bg_dark=bg_dark,
            bg_alt=bg_alt,
            fg_light=fg_light,
            bright_text=bright_text,
            accent=accent,
            focus=focus,
            positive=positive,
            neutral=neutral,
            negative=negative,
            link=link,
            p_hex=obs_p_hex,
            p2_hex=obs_p2_hex,
            p3_hex=obs_p3_hex,
        )
        sync_cava(
            bg_dark=bg_dark,
            bright_text=bright_text,
            focus=focus,
            p_hex=obs_p_hex,
            p2_hex=obs_p2_hex,
            p3_hex=obs_p3_hex,
        )
        sync_lockscreen_and_sddm(
            bright_text=bright_text,
            focus=focus,
        )
    except Exception:
        pass


    # KWin Rounded Corners Rahmenfarben live synchronisieren ([Round-Corners] in ~/.config/kwinrc)
    if shutil.which("kwriteconfig6") and shutil.which("qdbus6"):
        try:
            def _hex_to_rgb_csv(h: str) -> str:
                h = h.lstrip("#")
                return f"{int(h[0:2], 16)},{int(h[2:4], 16)},{int(h[4:6], 16)}"

            active_outline_rgb = _hex_to_rgb_csv(focus)
            inactive_outline_rgb = _hex_to_rgb_csv(mix_hex(bg_dark, focus, 0.25))
            subprocess.run(
                ["kwriteconfig6", "--file", "kwinrc", "--group", "Round-Corners", "--key", "OutlineColor", active_outline_rgb],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3,
            )
            subprocess.run(
                ["kwriteconfig6", "--file", "kwinrc", "--group", "Round-Corners", "--key", "InactiveOutlineColor", inactive_outline_rgb],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3,
            )
            subprocess.run(
                ["qdbus6", "org.kde.KWin", "/Effects", "reconfigureEffect", "kwin4_effect_shapecorners"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3,
            )
        except Exception:
            pass


if __name__ == "__main__":
    main()
