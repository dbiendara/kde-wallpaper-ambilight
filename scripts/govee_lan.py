#!/usr/bin/env python3
"""Schneller, lokaler Govee LAN-UDP-Client (H6056 Flow Plus) inkl. 15-Segment-ptReal.

Protokoll (Govee LAN API v1 + lokales ptReal auf Port 4003):
- Discovery: UDP Multicast 239.255.255.250:4001 -> Antworten auf UDP Port 4002
- Steuerung: UDP Unicast <device-ip>:4003 (turn, brightness, ptReal, colorwc, devStatus)
- Segmente:  ptReal mit 20-Byte-BLE-Frames (0x33 0x05 0x15 0x01 R G B ... Bitmask XOR)
             -> alle 15 Einzel-Segmente in EINEM lokalen UDP-Paket (< 5 ms, kein Rate-Limit!)
"""

from __future__ import annotations

import base64
import json
import os
import socket
import threading
import time
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

LAN_CACHE_FILE = Path.home() / ".cache/govee-lan-devices.json"
ENV_FILE = Path.home() / ".config/kde-material-you-colors/govee-sync.env"
GOVEE_CLOUD_URL = "https://openapi.api.govee.com/router/api/v1/device/control"

GOVEE_MULTICAST_ADDR = "239.255.255.250"
GOVEE_SCAN_PORT = 4001
GOVEE_LISTEN_PORT = 4002
GOVEE_CTRL_PORT = 4003

GOVEE_SEGMENT_COUNT = 15

# Eindeutige Zuordnung Output-ID -> Govee Hardware-Device-ID + Fallback-IP
GOVEE_DEVICES: dict[str, dict[str, str]] = {
    "govee_top": {
        "device_id": "EA:FA:E1:DE:C5:86:23:93",
        "fallback_ip": "192.168.178.125",
        "sku": "H6056",
        "name": "Schreibtisch Bars (Oben)",
        "env_key": "GOVEE_TOP_DEVICE",
    },
    "govee_sub": {
        "device_id": "3E:CE:D6:F4:05:86:0D:6D",
        "fallback_ip": "192.168.178.101",
        "sku": "H6056",
        "name": "Schreibtisch Subbars (Unten)",
        "env_key": "GOVEE_SUB_DEVICE",
    },
}

DEVICE_ID_TO_OUTPUT: dict[str, str] = {
    info["device_id"].upper(): out_id for out_id, info in GOVEE_DEVICES.items()
}

CACHE_TTL_SECONDS = 12 * 3600


def _load_env() -> dict[str, str]:
    if not ENV_FILE.is_file():
        return {}
    data: dict[str, str] = {}
    try:
        for line in ENV_FILE.read_text(encoding="utf-8").splitlines():
            if "=" in line and not line.strip().startswith("#"):
                k, v = line.split("=", 1)
                data[k.strip()] = v.strip()
    except OSError:
        pass
    return data


def _open_listen_socket(timeout: float) -> socket.socket:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    if hasattr(socket, "SO_REUSEPORT"):
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        except OSError:
            pass
    try:
        sock.bind(("", GOVEE_LISTEN_PORT))
    except OSError:
        sock.bind(("", 0))
    sock.settimeout(timeout)
    return sock


def load_cached_devices() -> dict[str, dict[str, Any]]:
    if not LAN_CACHE_FILE.is_file():
        return {}
    try:
        raw = json.loads(LAN_CACHE_FILE.read_text(encoding="utf-8"))
        if isinstance(raw, dict) and isinstance(raw.get("devices"), dict):
            return raw["devices"]
    except Exception:
        pass
    return {}


def _cache_is_fresh() -> bool:
    if not LAN_CACHE_FILE.is_file():
        return False
    try:
        raw = json.loads(LAN_CACHE_FILE.read_text(encoding="utf-8"))
        ts = float(raw.get("updated_at", 0))
        devs = raw.get("devices") or {}
        if not all(oid in devs and devs[oid].get("ip") for oid in GOVEE_DEVICES):
            return False
        return (time.time() - ts) < CACHE_TTL_SECONDS
    except Exception:
        return False


def save_cached_devices(devices: dict[str, dict[str, Any]]) -> None:
    try:
        LAN_CACHE_FILE.parent.mkdir(parents=True, exist_ok=True)
        payload = {"updated_at": time.time(), "devices": devices}
        tmp = LAN_CACHE_FILE.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        os.replace(tmp, LAN_CACHE_FILE)
    except OSError:
        pass


def discover_lan_devices(timeout: float = 1.2) -> dict[str, dict[str, Any]]:
    """Sucht per UDP-Multicast (239.255.255.250:4001) nach lokalen Govee-Geräten."""
    found: dict[str, dict[str, Any]] = {}
    sock: socket.socket | None = None
    try:
        sock = _open_listen_socket(timeout=0.35)
        scan_msg = json.dumps({"msg": {"cmd": "scan", "data": {"account_topic": "reserve"}}}).encode("utf-8")
        sock.sendto(scan_msg, (GOVEE_MULTICAST_ADDR, GOVEE_SCAN_PORT))

        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            remaining = max(0.05, deadline - time.monotonic())
            sock.settimeout(min(0.3, remaining))
            try:
                data, addr = sock.recvfrom(4096)
            except socket.timeout:
                if len(found) >= len(GOVEE_DEVICES):
                    break
                continue
            try:
                parsed = json.loads(data.decode("utf-8", errors="replace"))
                msg = parsed.get("msg") or {}
                if msg.get("cmd") != "scan":
                    continue
                d = msg.get("data") or {}
                dev_id = str(d.get("device") or "").upper()
                ip = str(d.get("ip") or addr[0])
                sku = str(d.get("sku") or "H6056")
                out_id = DEVICE_ID_TO_OUTPUT.get(dev_id)
                if out_id and ip:
                    found[out_id] = {
                        "ip": ip,
                        "device_id": dev_id,
                        "sku": sku,
                        "wifi_sw": str(d.get("wifiVersionSoft") or ""),
                    }
                    if len(found) >= len(GOVEE_DEVICES):
                        break
            except Exception:
                continue
    except OSError:
        pass
    finally:
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass

    if found:
        merged = load_cached_devices()
        merged.update(found)
        save_cached_devices(merged)
        return merged
    return load_cached_devices()


def split_rgb_and_brightness(rgb: tuple[int, int, int]) -> tuple[tuple[int, int, int], int]:
    """Trennt ein einzelnes kalibriertes RGB in normalisiertes RGB (max=255) + Helligkeit (1..100)."""
    r, g, b = max(0, min(255, int(rgb[0]))), max(0, min(255, int(rgb[1]))), max(0, min(255, int(rgb[2])))
    max_c = max(r, g, b)
    if max_c <= 0:
        return (0, 0, 0), 0
    bri_pct = max(1, min(100, int(round((max_c / 255.0) * 100.0))))
    scale = 255.0 / float(max_c)
    nr = max(0, min(255, int(round(r * scale))))
    ng = max(0, min(255, int(round(g * scale))))
    nb = max(0, min(255, int(round(b * scale))))
    return (nr, ng, nb), bri_pct


def normalize_segments_and_brightness(
    leds: list[tuple[int, int, int]],
    segment_count: int = GOVEE_SEGMENT_COUNT,
) -> tuple[tuple[tuple[int, int, int], ...], int]:
    """Normalisiert 1..N kalibrierte Segment-RGBs auf ein gemeinsames Hardware-Brightness-Level (1..100).

    Das hellste Segment nutzt volle 8-Bit-Auflösung (255), dunklere Segmente behalten ihre relative
    Abstufung und Govees Hardware-Dimmer übernimmt die Gesamthelligkeit flimmerfrei.
    """
    if not leds:
        return tuple([(0, 0, 0)] * segment_count), 0

    # Auf exakt segment_count Elemente bringen
    if len(leds) == 1:
        expanded = [leds[0]] * segment_count
    elif len(leds) < segment_count:
        expanded = list(leds) + [leds[-1]] * (segment_count - len(leds))
    else:
        expanded = list(leds[:segment_count])

    clamped = [
        (max(0, min(255, int(r))), max(0, min(255, int(g))), max(0, min(255, int(b))))
        for r, g, b in expanded
    ]
    peak = max(max(c) for c in clamped)
    if peak <= 0:
        return tuple([(0, 0, 0)] * segment_count), 0

    bri_pct = max(1, min(100, int(round((peak / 255.0) * 100.0))))
    scale = 255.0 / float(peak)
    norm_leds = tuple(
        (
            max(0, min(255, int(round(r * scale)))),
            max(0, min(255, int(round(g * scale)))),
            max(0, min(255, int(round(b * scale)))),
        )
        for r, g, b in clamped
    )
    return norm_leds, bri_pct


def make_ptreal_segment_frame(rgb: tuple[int, int, int], mask: int) -> str:
    """Erstellt einen Base64-codierten 20-Byte Govee ptReal Segment-Farb-Frame (0x33 0x05 0x15 0x01)."""
    pkt = bytearray(20)
    pkt[0] = 0x33
    pkt[1] = 0x05
    pkt[2] = 0x15
    pkt[3] = 0x01
    pkt[4] = rgb[0] & 0xFF
    pkt[5] = rgb[1] & 0xFF
    pkt[6] = rgb[2] & 0xFF
    pkt[12] = mask & 0xFF
    pkt[13] = (mask >> 8) & 0xFF
    xor = 0
    for byte in pkt[:19]:
        xor ^= byte
    pkt[19] = xor
    return base64.b64encode(bytes(pkt)).decode("ascii")


def build_ptreal_commands(norm_leds: tuple[tuple[int, int, int], ...]) -> list[str]:
    """Fasst identische Segmentfarben per Bitmaske zusammen -> minimal nötige ptReal-Frames."""
    color_masks: dict[tuple[int, int, int], int] = {}
    for idx, rgb in enumerate(norm_leds[:GOVEE_SEGMENT_COUNT]):
        color_masks[rgb] = color_masks.get(rgb, 0) | (1 << idx)
    return [make_ptreal_segment_frame(rgb, mask) for rgb, mask in color_masks.items()]


def _cloud_control(api_key: str, sku: str, device: str, cap_type: str, instance: str, value: Any) -> None:
    body = {
        "requestId": str(uuid.uuid4()),
        "payload": {
            "sku": sku,
            "device": device,
            "capability": {"type": cap_type, "instance": instance, "value": value},
        },
    }
    req = urllib.request.Request(
        GOVEE_CLOUD_URL,
        data=json.dumps(body).encode("utf-8"),
        headers={"Govee-API-Key": api_key, "Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=6) as resp:
        resp.read()


class GoveeLanClient:
    """Direkter, leichtgewichtiger UDP-Client für Govee H6056 Bars (Oben & Unten, bis 15 Segmente)."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._devices: dict[str, dict[str, Any]] = {}
        self._last_state: dict[str, tuple[int, int, tuple[tuple[int, int, int], ...]]] = {}
        self._load_initial_devices()

    def _load_initial_devices(self) -> None:
        cached = load_cached_devices()
        for out_id, spec in GOVEE_DEVICES.items():
            entry = dict(cached.get(out_id) or {})
            if not entry.get("ip"):
                entry["ip"] = spec["fallback_ip"]
            entry.setdefault("device_id", spec["device_id"])
            entry.setdefault("sku", spec["sku"])
            self._devices[out_id] = entry

    def get_ip(self, output_id: str) -> str | None:
        entry = self._devices.get(output_id)
        return entry.get("ip") if entry else None

    def get_device_info(self) -> dict[str, dict[str, Any]]:
        with self._lock:
            return {k: dict(v) for k, v in self._devices.items()}

    def ensure_discovered(self, force: bool = False, timeout: float = 1.2) -> dict[str, dict[str, Any]]:
        if not force and _cache_is_fresh():
            self._load_initial_devices()
            return self.get_device_info()
        found = discover_lan_devices(timeout=timeout)
        with self._lock:
            for out_id, info in found.items():
                if out_id in self._devices and info.get("ip"):
                    self._devices[out_id].update(info)
        return self.get_device_info()

    def _udp_send(self, ip: str, cmd: str, data: dict[str, Any]) -> None:
        payload = json.dumps({"msg": {"cmd": cmd, "data": data}}, separators=(",", ":")).encode("utf-8")
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            sock.sendto(payload, (ip, GOVEE_CTRL_PORT))
        finally:
            sock.close()

    def query_statuses(self, output_ids: list[str] | None = None, timeout: float = 0.65) -> dict[str, dict[str, Any]]:
        """Fragt devStatus für alle gewünschten Bars gleichzeitig ab (ein gemeinsamer Port-4002-Socket)."""
        targets = output_ids or list(GOVEE_DEVICES.keys())
        ip_to_out: dict[str, str] = {}
        for oid in targets:
            ip = self.get_ip(oid)
            if ip:
                ip_to_out[ip] = oid

        results: dict[str, dict[str, Any]] = {}
        if not ip_to_out:
            return results

        sock: socket.socket | None = None
        try:
            sock = _open_listen_socket(timeout=timeout)
            req = json.dumps({"msg": {"cmd": "devStatus", "data": {}}}, separators=(",", ":")).encode("utf-8")
            for ip in ip_to_out:
                sock.sendto(req, (ip, GOVEE_CTRL_PORT))

            deadline = time.monotonic() + timeout
            while len(results) < len(ip_to_out) and time.monotonic() < deadline:
                rem = max(0.03, deadline - time.monotonic())
                sock.settimeout(rem)
                try:
                    raw, addr = sock.recvfrom(4096)
                except socket.timeout:
                    break
                oid = ip_to_out.get(addr[0])
                if not oid:
                    continue
                try:
                    parsed = json.loads(raw.decode("utf-8", errors="replace"))
                    msg = parsed.get("msg") or {}
                    if msg.get("cmd") == "devStatus" and isinstance(msg.get("data"), dict):
                        results[oid] = msg["data"]
                except Exception:
                    continue
        except OSError:
            pass
        finally:
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass
        return results

    def reset_state_cache(self, output_id: str | None = None) -> None:
        with self._lock:
            if output_id is None:
                self._last_state.clear()
            else:
                self._last_state.pop(output_id, None)

    def set_device_leds(
        self,
        output_id: str,
        leds: list[tuple[int, int, int]],
        *,
        force_power_on: bool = False,
        force_resend: bool = False,
    ) -> bool:
        """Sendet 1..15 Segmentfarben + Helligkeit (oder Aus) an genau eine Govee-Bar über LAN UDP.

        - Bei 15 unterschiedlichen Segmentfarben: EIN einziges lokales ptReal-Paket (~510 Bytes).
        - Bei einfarbiger Ausgabe (alle 15 gleich): EIN kompaktes ptReal-Paket mit Maske 0x7FFF.
        """
        ip = self.get_ip(output_id)
        if not ip:
            return False

        norm_leds, bri_pct = normalize_segments_and_brightness(leds)
        desired_on = 0 if bri_pct == 0 else 1
        desired_state = (desired_on, bri_pct, norm_leds)

        with self._lock:
            prev = self._last_state.get(output_id)

        if not force_resend and not force_power_on and prev == desired_state:
            return True

        try:
            if desired_on == 0:
                if force_resend or prev is None or prev[0] != 0:
                    self._udp_send(ip, "turn", {"value": 0})
            else:
                sent_any = False
                if force_power_on or prev is None or prev[0] == 0:
                    self._udp_send(ip, "turn", {"value": 1})
                    sent_any = True
                if force_resend or force_power_on or prev is None or prev[2] != norm_leds:
                    if sent_any:
                        time.sleep(0.015)
                    cmds = build_ptreal_commands(norm_leds)
                    self._udp_send(ip, "ptReal", {"command": cmds})
                    sent_any = True
                if force_resend or force_power_on or prev is None or prev[1] != bri_pct:
                    if sent_any:
                        time.sleep(0.015)
                    self._udp_send(ip, "brightness", {"value": bri_pct})

            with self._lock:
                self._last_state[output_id] = desired_state
            return True
        except OSError:
            return False

    def set_device_rgb(
        self,
        output_id: str,
        rgb: tuple[int, int, int],
        *,
        force_power_on: bool = False,
        force_resend: bool = False,
    ) -> bool:
        """Komfort-Wrapper für einfarbige Steuerung (z. B. Blink-Identifizierung)."""
        return self.set_device_leds(
            output_id,
            [rgb] * GOVEE_SEGMENT_COUNT,
            force_power_on=force_power_on,
            force_resend=force_resend,
        )

    def _cloud_fallback_one(self, output_id: str, leds: list[tuple[int, int, int]], force_power_on: bool) -> bool:
        """Notfall-Fallback auf Govee Platform API als Ganz-Gerät (colorRgb, KEIN segmentedColorRgb!)."""
        env = _load_env()
        api_key = env.get("GOVEE_API_KEY", "")
        spec = GOVEE_DEVICES.get(output_id)
        if not api_key or not spec:
            return False
        device = env.get(spec["env_key"], spec["device_id"])
        sku = env.get("GOVEE_SKU", spec["sku"])
        # Mittleres Segment als repräsentative Ganz-Geräte-Farbe
        rep_rgb = leds[len(leds) // 2] if leds else (0, 0, 0)
        norm_rgb, bri_pct = split_rgb_and_brightness(rep_rgb)
        try:
            if bri_pct == 0:
                _cloud_control(api_key, sku, device, "devices.capabilities.on_off", "powerSwitch", 0)
                return True
            if force_power_on:
                _cloud_control(api_key, sku, device, "devices.capabilities.on_off", "powerSwitch", 1)
            rgb_int = (norm_rgb[0] << 16) | (norm_rgb[1] << 8) | norm_rgb[2]
            _cloud_control(api_key, sku, device, "devices.capabilities.color_setting", "colorRgb", rgb_int)
            _cloud_control(api_key, sku, device, "devices.capabilities.range", "brightness", bri_pct)
            return True
        except Exception:
            return False

    def apply_output_map(
        self,
        calibrated: dict[str, list[tuple[int, int, int]]],
        *,
        force_power_on: bool = False,
        force_resend: bool = False,
        respect_power_state: bool = False,
        allow_cloud_fallback: bool = True,
    ) -> dict[str, Any]:
        """Wendet govee_top & govee_sub (je 15 Segmente) parallel per LAN UDP ptReal an."""
        t0 = time.perf_counter()
        target_ids = [oid for oid in GOVEE_DEVICES if oid in calibrated and calibrated[oid]]
        if not target_ids:
            return {"ok": False, "applied": [], "skipped_off": [], "latency_ms": 0.0, "transport": "lan"}

        statuses: dict[str, dict[str, Any]] = {}
        if respect_power_state:
            statuses = self.query_statuses(target_ids, timeout=0.6)
            if not statuses:
                self.ensure_discovered(force=True, timeout=1.0)
                statuses = self.query_statuses(target_ids, timeout=0.6)

        applied: list[str] = []
        skipped_off: list[str] = []
        used_cloud = False

        def _worker(oid: str) -> tuple[str, str]:
            nonlocal used_cloud
            leds = calibrated[oid]
            if respect_power_state:
                st = statuses.get(oid)
                if st is not None and int(st.get("onOff", 1)) == 0:
                    return oid, "skipped_off"
                if st is None and allow_cloud_fallback:
                    ok_c = self._cloud_fallback_one(oid, leds, force_power_on=force_power_on)
                    if ok_c:
                        used_cloud = True
                        return oid, "applied"
                    return oid, "failed"

            ok = self.set_device_leds(oid, leds, force_power_on=force_power_on, force_resend=force_resend)
            if not ok and allow_cloud_fallback:
                ok = self._cloud_fallback_one(oid, leds, force_power_on=force_power_on)
                if ok:
                    used_cloud = True
            return oid, ("applied" if ok else "failed")

        with ThreadPoolExecutor(max_workers=len(target_ids)) as pool:
            for oid, status in pool.map(_worker, target_ids):
                if status == "applied":
                    applied.append(oid)
                elif status == "skipped_off":
                    skipped_off.append(oid)

        latency_ms = round((time.perf_counter() - t0) * 1000.0, 1)
        return {
            "ok": bool(applied or skipped_off),
            "applied": applied,
            "skipped_off": skipped_off,
            "latency_ms": latency_ms,
            "transport": "cloud-fallback" if used_cloud else "lan-ptreal",
        }


if __name__ == "__main__":
    devs = discover_lan_devices(timeout=1.5)
    print("Discovered Govee LAN devices:", json.dumps(devs, indent=2))
    client = GoveeLanClient()
    st = client.query_statuses()
    print("Status:", json.dumps(st, indent=2))
