#!/usr/bin/env python3
"""Lokaler Web-Server für die Live-Farbkalibrierung aller OpenRGB- & Govee-Geräte.

Start:
    /home/dennis/scripts/openrgb-calibrator.py [--port 8765] [--open]
"""

from __future__ import annotations

import argparse
import io
import json
import signal
import subprocess
import sys
import threading
import time
import urllib.parse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import govee_lan as gl
import openrgb_calibration as oc

UI_FILE = SCRIPT_DIR / "openrgb-calibrator-ui.html"
GOVEE_FLAG_FILE = Path.home() / ".cache/govee-sync-enabled"
WALLPAPER_THUMB_CACHE: dict[tuple[str, int], bytes] = {}


class OpenRGBSession:
    """Thread-sicherer, persistenter OpenRGB-SDK-Client mit Auto-Reconnect."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._client = oc.OpenRGBClient(client_name="kde-openrgb-calibrator-ui")

    def apply(
        self,
        calibrated: dict[str, list[tuple[int, int, int]]],
        solo_output: str | None = None,
    ) -> tuple[bool, int, float]:
        t0 = time.perf_counter()
        with self._lock:
            for attempt in range(2):
                try:
                    self._client.ensure_connected()
                    applied = self._client.apply_output_map(calibrated, solo_output=solo_output)
                    return True, len(applied), round((time.perf_counter() - t0) * 1000.0, 1)
                except Exception:
                    self._client.close()
                    if attempt == 1:
                        return False, 0, round((time.perf_counter() - t0) * 1000.0, 1)
        return False, 0, 0.0

    def identify(
        self,
        output_id: str,
        restore_calibrated: dict[str, list[tuple[int, int, int]]],
        solo_output: str | None = None,
    ) -> bool:
        if output_id not in oc.OUTPUT_SPEC_MAP:
            return False

        def make_frame(color: tuple[int, int, int]) -> dict[str, list[tuple[int, int, int]]]:
            frame: dict[str, list[tuple[int, int, int]]] = {}
            for oid in oc.OUTPUT_IDS:
                n = oc.OUTPUT_SPEC_MAP[oid]["led_count"]
                frame[oid] = [color if oid == output_id else (0, 0, 0)] * n
            return frame

        with self._lock:
            try:
                self._client.ensure_connected()
                for flash_col in ((255, 255, 255), (0, 0, 0), (0, 220, 255), (0, 0, 0), (255, 255, 255)):
                    self._client.apply_output_map(make_frame(flash_col), solo_output=output_id)
                    time.sleep(0.16)
                self._client.apply_output_map(restore_calibrated, solo_output=solo_output)
                return True
            except Exception:
                self._client.close()
                return False

    def close(self) -> None:
        with self._lock:
            self._client.close()


class GoveeLiveSession:
    """Thread-sichere, gedrosselte Live-UDP-Session für Govee H6056 Oben & Unten.

    - Blockiert niemals die 2-ms-OpenRGB-Preview-Antwort
    - Sendet nur bei tatsächlichen Farb-/Helligkeitsänderungen
    - Trailing-Edge-Throttle (~75 ms), damit der letzte Slider-Wert garantiert sauber ankommt
    """

    MIN_INTERVAL = 0.075

    def __init__(self) -> None:
        self._client = gl.GoveeLanClient()
        self._lock = threading.Lock()
        self._send_lock = threading.Lock()
        self._pending: dict[str, list[tuple[int, int, int]]] | None = None
        self._pending_force = False
        self._timer: threading.Timer | None = None
        self._last_sent_ts = 0.0
        self._last_latency_ms = 0.0
        self._reachable: dict[str, bool] = {}
        self._identifying = False

    def probe_async(self, force_discover: bool = False) -> None:
        threading.Thread(target=self.probe, kwargs={"force_discover": force_discover}, daemon=True).start()

    def probe(self, force_discover: bool = False) -> dict[str, Any]:
        self._client.ensure_discovered(force=force_discover, timeout=1.2)
        t0 = time.perf_counter()
        statuses = self._client.query_statuses(timeout=0.75)
        dt = round((time.perf_counter() - t0) * 1000.0, 1)
        with self._lock:
            self._reachable = {oid: (oid in statuses) for oid in gl.GOVEE_DEVICES}
            if statuses:
                self._last_latency_ms = dt
        return self.status_summary()

    def status_summary(self) -> dict[str, Any]:
        devs = self._client.get_device_info()
        with self._lock:
            reachable = dict(self._reachable)
            latency_ms = self._last_latency_ms
        online_count = sum(1 for v in reachable.values() if v)
        total = len(gl.GOVEE_DEVICES)
        # Wenn noch kein Probe abgeschlossen ist, optimistisch auf Cache-IPs verweisen
        connected = online_count > 0 if reachable else any(bool(d.get("ip")) for d in devs.values())
        return {
            "connected": connected,
            "online_count": online_count if reachable else len(devs),
            "total_count": total,
            "latency_ms": latency_ms,
            "devices": {
                oid: {
                    "ip": devs.get(oid, {}).get("ip", ""),
                    "online": reachable.get(oid, True),
                }
                for oid in gl.GOVEE_DEVICES
            },
        }

    def schedule_apply(
        self,
        calibrated: dict[str, list[tuple[int, int, int]]],
        *,
        force_resend: bool = False,
    ) -> None:
        govee_slice = {oid: list(calibrated[oid]) for oid in gl.GOVEE_DEVICES if oid in calibrated}
        if not govee_slice:
            return
        with self._lock:
            if self._identifying:
                return
            self._pending = govee_slice
            self._pending_force = self._pending_force or force_resend
            if self._timer is not None:
                return
            elapsed = time.monotonic() - self._last_sent_ts
            delay = 0.0 if elapsed >= self.MIN_INTERVAL else (self.MIN_INTERVAL - elapsed)
            self._timer = threading.Timer(delay, self._flush)
            self._timer.daemon = True
            self._timer.start()

    def _flush(self) -> None:
        with self._lock:
            self._timer = None
            data = self._pending
            force = self._pending_force
            self._pending = None
            self._pending_force = False
            if self._identifying or not data:
                return

        with self._send_lock:
            res = self._client.apply_output_map(
                data,
                force_power_on=False,
                force_resend=force,
                respect_power_state=False,
                allow_cloud_fallback=False,
            )
        with self._lock:
            self._last_sent_ts = time.monotonic()
            if res.get("latency_ms", 0.0) > 0:
                self._last_latency_ms = float(res["latency_ms"])
            # Falls während des Sendens ein neuer Slider-Wert eingetroffen ist -> direkt nachziehen
            if self._pending is not None and self._timer is None and not self._identifying:
                self._timer = threading.Timer(self.MIN_INTERVAL, self._flush)
                self._timer.daemon = True
                self._timer.start()

    def identify(
        self,
        output_id: str,
        restore_calibrated: dict[str, list[tuple[int, int, int]]],
    ) -> bool:
        if output_id not in gl.GOVEE_DEVICES:
            return False
        with self._lock:
            self._identifying = True
            if self._timer is not None:
                self._timer.cancel()
                self._timer = None
            self._pending = None

        try:
            with self._send_lock:
                self._client.reset_state_cache(output_id)
                for flash_col in ((255, 255, 255), (0, 0, 0), (0, 220, 255), (0, 0, 0), (255, 255, 255)):
                    self._client.set_device_rgb(output_id, flash_col, force_power_on=(flash_col != (0, 0, 0)), force_resend=True)
                    time.sleep(0.24)
                # Ursprünglichen Kalibrator-Zustand sauber wiederherstellen
                self._client.reset_state_cache()
                govee_slice = {oid: list(restore_calibrated[oid]) for oid in gl.GOVEE_DEVICES if oid in restore_calibrated}
                if govee_slice:
                    self._client.apply_output_map(
                        govee_slice,
                        force_power_on=False,
                        force_resend=True,
                        respect_power_state=False,
                        allow_cloud_fallback=False,
                    )
                return True
        except Exception:
            return False
        finally:
            with self._lock:
                self._identifying = False

    def close(self) -> None:
        with self._lock:
            if self._timer is not None:
                self._timer.cancel()
                self._timer = None
            self._pending = None


SESSION = OpenRGBSession()
GOVEE_SESSION = GoveeLiveSession()


def _compute_preview(payload: dict[str, Any]) -> tuple[dict[str, Any], str | None]:
    cfg = oc.sanitize_calibration(payload.get("config") or oc.load_calibration())
    mode = payload.get("mode", "swatch")
    solo_output = payload.get("solo_output")
    if solo_output not in oc.OUTPUT_SPEC_MAP:
        solo_output = None

    if mode == "wallpaper":
        wp = payload.get("wallpaper") or None
        res = oc.compute_wallpaper_outputs(cfg, wallpaper_path=wp)
        if solo_output:
            for oid in oc.OUTPUT_IDS:
                if oid != solo_output:
                    n = oc.OUTPUT_SPEC_MAP[oid]["led_count"]
                    res["calibrated"][oid] = [(0, 0, 0)] * n
                    res["summary"][oid]["calibrated_hex"] = ["#000000"]
        return res, solo_output

    swatch_hex = str(payload.get("swatch_hex") or "#FFFFFF")
    res = oc.compute_swatch_outputs(cfg, swatch_hex=swatch_hex, solo_output=solo_output)
    return res, solo_output


def _get_wallpaper_thumb(raw_path: str) -> bytes | None:
    try:
        p = Path(raw_path).resolve()
        wp_root = oc.WALLPAPER_DIR.resolve()
        # Erlaube nur Dateien innerhalb ~/Bilder/Wallpaper oder das aktuell aktive Wallpaper
        allowed = p.is_relative_to(wp_root)
        if not allowed and oc.WALLPAPER_STATE_FILE.is_file():
            cur = Path(oc.WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip()).resolve()
            allowed = (p == cur)
        if not allowed or not p.is_file():
            return None

        key = (str(p), int(p.stat().st_mtime_ns))
        cached = WALLPAPER_THUMB_CACHE.get(key)
        if cached is not None:
            return cached

        from PIL import Image
        im = Image.open(p).convert("RGB")
        im.thumbnail((1280, 720), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, format="JPEG", quality=86)
        data = buf.getvalue()
        if len(WALLPAPER_THUMB_CACHE) >= 24:
            WALLPAPER_THUMB_CACHE.pop(next(iter(WALLPAPER_THUMB_CACHE)))
        WALLPAPER_THUMB_CACHE[key] = data
        return data
    except Exception:
        return None


class CalibratorHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args: Any) -> None:
        return

    def _send_bytes(self, status: int, content_type: str, body: bytes) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _send_json(self, data: dict[str, Any], status: int = 200) -> None:
        raw = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self._send_bytes(status, "application/json; charset=utf-8", raw)

    def _read_json(self) -> dict[str, Any]:
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(length) if length > 0 else b"{}"
        return json.loads(raw.decode("utf-8"))

    def do_GET(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path in ("/", "/index.html"):
            if not UI_FILE.is_file():
                self._send_bytes(404, "text/plain; charset=utf-8", b"UI file missing")
                return
            self._send_bytes(200, "text/html; charset=utf-8", UI_FILE.read_bytes())
            return

        if parsed.path == "/api/state":
            cur_wp = ""
            if oc.WALLPAPER_STATE_FILE.is_file():
                cur_wp = oc.WALLPAPER_STATE_FILE.read_text(encoding="utf-8").strip()
            self._send_json({
                "specs": oc.OUTPUT_SPECS,
                "swatches": oc.REFERENCE_SWATCHES,
                "wallpapers": oc.list_wallpapers(limit=250),
                "current_wallpaper": cur_wp,
                "config": oc.load_calibration(),
                "defaults": oc.default_calibration(),
                "calibration_file": str(oc.CALIBRATION_FILE),
                "govee": GOVEE_SESSION.status_summary(),
                "govee_sync_enabled": GOVEE_FLAG_FILE.exists(),
            })
            return

        if parsed.path == "/api/wallpaper-image":
            qs = urllib.parse.parse_qs(parsed.query)
            raw_path = (qs.get("path") or [""])[0]
            data = _get_wallpaper_thumb(raw_path)
            if data is None:
                self._send_bytes(404, "text/plain; charset=utf-8", b"Wallpaper not found")
                return
            self._send_bytes(200, "image/jpeg", data)
            return

        self._send_bytes(HTTPStatus.NOT_FOUND, "text/plain; charset=utf-8", b"Not found")

    def do_POST(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        try:
            payload = self._read_json()
        except Exception:
            self._send_json({"ok": False, "error": "Invalid JSON"}, status=400)
            return

        if parsed.path == "/api/preview":
            res, solo_output = _compute_preview(payload)
            connected, dev_count, latency_ms = SESSION.apply(res["calibrated"], solo_output=solo_output)
            govee_live = bool(payload.get("govee_live", True))
            if govee_live:
                GOVEE_SESSION.schedule_apply(res["calibrated"])
            self._send_json({
                "ok": True,
                "connected": connected,
                "device_count": dev_count,
                "latency_ms": latency_ms,
                "govee": GOVEE_SESSION.status_summary(),
                "summary": res["summary"],
            })
            return

        if parsed.path == "/api/identify":
            output_id = str(payload.get("output_id") or "")
            res, solo_output = _compute_preview(payload)
            spec = oc.OUTPUT_SPEC_MAP.get(output_id)
            if spec and spec.get("transport") == "govee":
                ok = GOVEE_SESSION.identify(output_id, res["calibrated"])
            else:
                ok = SESSION.identify(output_id, res["calibrated"], solo_output=solo_output)
            self._send_json({"ok": ok})
            return

        if parsed.path == "/api/govee-discover":
            info = GOVEE_SESSION.probe(force_discover=True)
            self._send_json({"ok": True, "govee": info})
            return

        if parsed.path == "/api/save":
            cfg = oc.save_calibration(payload.get("config") or {})
            self._send_json({"ok": True, "config": cfg, "path": str(oc.CALIBRATION_FILE)})
            return

        if parsed.path == "/api/apply-wallpaper":
            ok = oc.apply_wallpaper_to_openrgb()
            govee_res = None
            if GOVEE_FLAG_FILE.exists():
                govee_res = oc.apply_wallpaper_to_govee(respect_power_state=True)
            self._send_json({"ok": ok, "govee": govee_res})
            return

        if parsed.path == "/api/shutdown":
            self._send_json({"ok": True})
            threading.Thread(target=self.server.shutdown, daemon=True).start()
            return

        self._send_json({"ok": False, "error": "Unknown endpoint"}, status=404)


def main() -> None:
    parser = argparse.ArgumentParser(description="OpenRGB & Govee Live-Farbkalibrator (Web-UI)")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--open", action="store_true", help="Öffnet die Web-UI automatisch im Browser")
    args = parser.parse_args()

    class ReusableHTTPServer(ThreadingHTTPServer):
        allow_reuse_address = True

    url = f"http://{args.host}:{args.port}"

    # Falls bereits eine Instanz läuft, bei --open direkt Browser öffnen und sauber beenden
    import socket as _sock
    try:
        with _sock.create_connection((args.host, args.port), timeout=0.3):
            if args.open:
                subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            print(f"OpenRGB & Govee Farbkalibrator läuft bereits auf {url}", flush=True)
            return
    except OSError:
        pass

    GOVEE_SESSION.probe_async(force_discover=False)

    server = ReusableHTTPServer((args.host, args.port), CalibratorHandler)
    print(f"OpenRGB & Govee Farbkalibrator läuft auf {url}", flush=True)

    def handle_shutdown(_sig: int, _frame: Any) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGINT, handle_shutdown)
    signal.signal(signal.SIGTERM, handle_shutdown)

    if args.open:
        try:
            subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception:
            pass

    try:
        server.serve_forever()
    finally:
        server.server_close()
        SESSION.close()
        GOVEE_SESSION.close()
        # Beim Beenden sauber das gespeicherte Wallpaper-Profil wiederherstellen
        oc.apply_wallpaper_to_openrgb()
        if GOVEE_FLAG_FILE.exists():
            oc.apply_wallpaper_to_govee(respect_power_state=True)


if __name__ == "__main__":
    main()
