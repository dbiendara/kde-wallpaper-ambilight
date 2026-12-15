#!/usr/bin/env python3
"""Synchronisiert die beiden Govee Flow Plus H6056 Schreibtisch-Bars (Oben & Unten)
blitzschnell über die lokale Govee LAN-UDP-API (Port 4003) mit gemeinsamer
Kalibrierungs- & Zonen-Engine (~/.config/kde-material-you-colors/openrgb-calibration.json).

- Oben (govee_top) & Unten (govee_sub) als zwei einzelne Ganz-Geräte (kein Segment-Rate-Limit)
- Position auf dem Wallpaper, Helligkeit, Weißabgleich, Gamma & Sampling direkt im
  OpenRGB & Govee Farbkalibrator (http://127.0.0.1:8765) konfigurierbar
- Lokales LAN-UDP (~20-50 ms, kein Cloud-Roundtrip), automatischer Cloud-Fallback nur bei Bedarf
- Nur aktiv, wenn ~/.cache/govee-sync-enabled existiert (oder --force)
"""

from __future__ import annotations

import os
import signal
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import openrgb_calibration as oc

FLAG_FILE = Path.home() / ".cache/govee-sync-enabled"
PID_FILE = Path.home() / ".cache/sync-govee-bars.pid"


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


def main() -> None:
    args = list(sys.argv[1:])
    arg_set = set(args)
    force = "--force" in arg_set
    init_mode = "--init" in arg_set
    discover = "--discover" in arg_set
    verbose = "--verbose" in arg_set or "-v" in arg_set

    brightness_scale: float | None = None
    for a in args:
        if a.startswith("--brightness-scale="):
            try:
                brightness_scale = max(0.0, min(1.0, float(a.split("=", 1)[1])))
            except ValueError:
                pass

    if not FLAG_FILE.exists() and not force:
        return

    kill_previous_instance()

    # Bei --init oder --force schalten wir die Bars gezielt ein; beim normalen
    # Wallpaper-Wechsel respektieren wir ausgeschaltete Bars (z. B. nach "Tisch aus").
    force_power = init_mode or force
    respect_power = not force_power

    res = oc.apply_wallpaper_to_govee(
        brightness_scale=brightness_scale,
        force_power_on=force_power,
        respect_power_state=respect_power,
        discover_first=discover,
    )

    if verbose:
        print(
            f"Govee sync ({res.get('transport')}): "
            f"applied={res.get('applied')} skipped_off={res.get('skipped_off')} "
            f"in {res.get('latency_ms')} ms"
        )


if __name__ == "__main__":
    main()
