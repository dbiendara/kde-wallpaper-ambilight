#!/usr/bin/env python3
"""Schaltet die Inaktiv-Transparenz gezielt NUR für das aktuell fokussierte Fenster an/aus (Meta+T)."""

import configparser
import hashlib
import subprocess
import tempfile
import time
from pathlib import Path

RULES_FILE = Path.home() / ".config/kwinrulesrc"


def get_active_window() -> tuple[str, str]:
    """Liest resourceClass und caption des aktiven Fensters über ein minimales KWin-Skript aus."""
    marker = f"WINPIN_{int(time.time() * 1000)}"
    js = (
        "const w = workspace.activeWindow;\n"
        "if (w) {\n"
        f'  console.info("{marker}|" + (w.resourceClass || "") + "|" + (w.caption || ""));\n'
        "}\n"
    )
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as tf:
        tf.write(js)
        js_path = tf.name

    try:
        res = subprocess.run(
            [
                "qdbus6",
                "org.kde.KWin",
                "/Scripting",
                "loadScript",
                js_path,
                marker,
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        script_id = res.stdout.strip()
        subprocess.run(
            ["qdbus6", "org.kde.KWin", f"/Scripting/Script{script_id}", "run"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        time.sleep(0.15)
        subprocess.run(
            ["qdbus6", "org.kde.KWin", "/Scripting", "unloadScript", marker],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        j = subprocess.run(
            ["journalctl", "--user", "-n", "30", "--no-pager", "-o", "cat"],
            capture_output=True,
            text=True,
        )
        for line in reversed(j.stdout.splitlines()):
            if f"{marker}|" in line:
                payload = line.split(f"{marker}|", 1)[1]
                parts = payload.split("|", 1)
                if len(parts) == 2:
                    return parts[0].strip(), parts[1].strip()
    finally:
        Path(js_path).unlink(missing_ok=True)
    return "", ""


def notify(title: str, body: str) -> None:
    glass = Path("/home/dennis/scripts/glass-osd.sh")
    if glass.is_file():
        icon = "◉" if ("100" in title or "Blickdicht" in title or "Pin" in title) else "◎"
        subprocess.run([str(glass), icon, title, body], stderr=subprocess.DEVNULL)
        return
    subprocess.run(
        ["notify-send", "-a", "KWin", "-i", "preferences-desktop-effects", "-t", "2000", title, body],
        stderr=subprocess.DEVNULL,
    )


def clear_keep_above_active() -> None:
    """Setzt keepAbove am aktiven Fenster explizit zurück, nachdem die KWin-Regel entfernt wurde."""
    marker = f"WINUNPIN_{int(time.time() * 1000)}"
    js = "const w = workspace.activeWindow;\nif (w) { w.keepAbove = false; }\n"
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as tf:
        tf.write(js)
        js_path = tf.name
    try:
        res = subprocess.run(
            ["qdbus6", "org.kde.KWin", "/Scripting", "loadScript", js_path, marker],
            capture_output=True, text=True, check=True,
        )
        script_id = res.stdout.strip()
        subprocess.run(
            ["qdbus6", "org.kde.KWin", f"/Scripting/Script{script_id}", "run"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        time.sleep(0.1)
        subprocess.run(
            ["qdbus6", "org.kde.KWin", "/Scripting", "unloadScript", marker],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass
    finally:
        Path(js_path).unlink(missing_ok=True)


def main() -> None:
    wmclass, caption = get_active_window()
    if not wmclass and not caption:
        notify("Fenster-Transparenz", "Kein aktives Fenster erkannt.")
        return

    key_hash = hashlib.md5(f"{wmclass}|{caption}".encode("utf-8")).hexdigest()[:10]
    rule_id = f"pin-opaque-{key_hash}"
    short_title = (caption[:45] + "…") if len(caption) > 46 else (caption or wmclass)

    cfg = configparser.RawConfigParser(strict=False)
    cfg.optionxform = str
    if RULES_FILE.exists():
        cfg.read(RULES_FILE, encoding="utf-8")
    if not cfg.has_section("General"):
        cfg.add_section("General")

    order = [x.strip() for x in cfg.get("General", "Order", fallback="").split(",") if x.strip()]

    removed = False
    if rule_id in order or cfg.has_section(rule_id):
        # Ausnahme entfernen -> Fenster wird wieder normal transparent & abgedunkelt wenn inaktiv
        order = [x for x in order if x != rule_id]
        cfg.remove_section(rule_id)
        removed = True
        action_msg = f"Wieder transparent & gedimmt:\n{short_title}"
    else:
        # Ausnahme hinzufügen -> NUR dieses eine Fenster bleibt 100 % blickdicht & hell (DimKeepAbove=false)
        order.insert(0, rule_id)
        cfg.add_section(rule_id)
        cfg.set(rule_id, "Description", f"Blickdicht & hell fixiert: {short_title}")
        cfg.set(rule_id, "opacityinactive", "100")
        cfg.set(rule_id, "opacityinactiverule", "2")
        cfg.set(rule_id, "above", "true")
        cfg.set(rule_id, "aboverule", "2")
        if wmclass:
            cfg.set(rule_id, "wmclass", wmclass)
            cfg.set(rule_id, "wmclassmatch", "1")
        if caption:
            cfg.set(rule_id, "title", caption)
            cfg.set(rule_id, "titlematch", "1")
        action_msg = f"100 % hell & blickdicht fixiert:\n{short_title}"

    cfg.set("General", "Order", ",".join(order))
    with RULES_FILE.open("w", encoding="utf-8") as f:
        cfg.write(f, space_around_delimiters=False)

    subprocess.run(["qdbus6", "org.kde.KWin", "/KWin", "reconfigure"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if removed:
        clear_keep_above_active()
    notify("Fenster-Fokus", action_msg)


if __name__ == "__main__":
    main()
