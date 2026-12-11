#!/usr/bin/env python3
"""Wendet die zentralen Fensterregeln aus ~/.config/kde-window-rules.toml auf
Krohnkite (~/.config/kwinrc) und KWin-Fensterregeln (~/.config/kwinrulesrc) an.

Verwendung:
  apply-window-rules.py          Regeln anwenden & KWin live neu laden
  apply-window-rules.py --list   Offene Fenster mit exakter wmclass & Titel anzeigen
"""

import configparser
import re
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

CONFIG_FILE = Path.home() / ".config/kde-window-rules.toml"
KWINRC_FILE = Path.home() / ".config/kwinrc"
KWINRULES_FILE = Path.home() / ".config/kwinrulesrc"


def list_open_windows() -> None:
    """Listet alle offenen KWin-Fenster mit resourceClass & caption auf."""
    marker = f"WINLIST_{int(time.time() * 1000)}"
    js = (
        "for (const w of workspace.windowList()) {\n"
        "  if (w.normalWindow || w.dialog) {\n"
        f'    print("{marker}|" + (w.resourceClass || "") + "|" + (w.resourceName || "") + "|" + (w.caption || ""));\n'
        "  }\n"
        "}\n"
    )
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as tf:
        tf.write(js)
        js_path = tf.name
    try:
        res = subprocess.run(
            ["qdbus6", "org.kde.KWin", "/Scripting", "loadScript", js_path, marker],
            capture_output=True,
            text=True,
            check=True,
        )
        sid = res.stdout.strip()
        subprocess.run(
            ["qdbus6", "org.kde.KWin", f"/Scripting/Script{sid}", "run"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        time.sleep(0.2)
        subprocess.run(
            ["qdbus6", "org.kde.KWin", "/Scripting", "unloadScript", marker],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        j = subprocess.run(
            ["journalctl", "--user", "-u", "plasma-kwin_wayland.service", "-n", "120", "--no-pager", "-o", "cat"],
            capture_output=True,
            text=True,
        )
        rows = []
        for line in j.stdout.splitlines():
            if f"{marker}|" in line:
                parts = line.split(f"{marker}|", 1)[1].split("|", 2)
                if len(parts) == 3:
                    rows.append((parts[0].strip(), parts[1].strip(), parts[2].strip()))
        print(f"{'WMCLASS':<32} | {'NAME':<22} | TITEL")
        print("-" * 92)
        for cls, name, title in rows:
            print(f"{cls:<32} | {name:<22} | {title}")
    finally:
        Path(js_path).unlink(missing_ok=True)


def kwrite(file: Path, group: str, key: str, value: str) -> None:
    subprocess.run(
        ["kwriteconfig6", "--file", str(file), "--group", group, "--key", key, value],
        check=True,
    )


def update_user_opaque_rules(classes: list[str], titles: list[str]) -> None:
    cfg = configparser.RawConfigParser(strict=False)
    cfg.optionxform = str
    if KWINRULES_FILE.exists():
        cfg.read(KWINRULES_FILE, encoding="utf-8")
    if not cfg.has_section("General"):
        cfg.add_section("General")

    order = [x.strip() for x in cfg.get("General", "Order", fallback="").split(",") if x.strip()]

    def upsert_rule(rule_id: str, desc: str, key: str, items: list[str]) -> None:
        nonlocal order
        if not items:
            order = [x for x in order if x != rule_id]
            cfg.remove_section(rule_id)
            return
        if rule_id not in order:
            # Vor hyprland-inactive-opacity einfügen
            if "hyprland-inactive-opacity" in order:
                idx = order.index("hyprland-inactive-opacity")
                order.insert(idx, rule_id)
            else:
                order.insert(0, rule_id)
        if not cfg.has_section(rule_id):
            cfg.add_section(rule_id)
        pattern = "^(" + "|".join(re.escape(x) for x in items) + ")$" if key == "wmclass" else "(" + "|".join(re.escape(x) for x in items) + ")"
        cfg.set(rule_id, "Description", desc)
        cfg.set(rule_id, "opacityinactive", "100")
        cfg.set(rule_id, "opacityinactiverule", "2")
        cfg.set(rule_id, key, pattern)
        cfg.set(rule_id, f"{key}match", "3")  # 3 = Regex

    upsert_rule("user-opaque-classes", "Eigene Regeln (kde-window-rules.toml): Blickdichte Apps", "wmclass", classes)
    upsert_rule("user-opaque-titles", "Eigene Regeln (kde-window-rules.toml): Blickdichte Titel", "title", titles)

    cfg.set("General", "Order", ",".join(order))
    with KWINRULES_FILE.open("w", encoding="utf-8") as f:
        cfg.write(f, space_around_delimiters=False)


def main() -> None:
    if "--list" in sys.argv:
        list_open_windows()
        return

    if not CONFIG_FILE.is_file():
        print(f"Config-Datei nicht gefunden: {CONFIG_FILE}", file=sys.stderr)
        sys.exit(1)

    data = tomllib.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    floating = data.get("floating", {})
    ignore = data.get("ignore", {})
    opaque = data.get("opaque", {})

    f_classes = [str(x).strip() for x in floating.get("classes", []) if str(x).strip()]
    f_titles = [str(x).strip() for x in floating.get("titles", []) if str(x).strip()]
    i_classes = [str(x).strip() for x in ignore.get("classes", []) if str(x).strip()]
    i_titles = [str(x).strip() for x in ignore.get("titles", []) if str(x).strip()]
    o_classes = [str(x).strip() for x in opaque.get("classes", []) if str(x).strip()]
    o_titles = [str(x).strip() for x in opaque.get("titles", []) if str(x).strip()]

    # 1. Krohnkite Floating & Ignore Regeln schreiben
    kwrite(KWINRC_FILE, "Script-krohnkite", "floatingClass", ",".join(f_classes))
    kwrite(KWINRC_FILE, "Script-krohnkite", "floatingTitle", ",".join(f_titles))
    kwrite(KWINRC_FILE, "Script-krohnkite", "ignoreClass", ",".join(i_classes))
    kwrite(KWINRC_FILE, "Script-krohnkite", "ignoreTitle", ",".join(i_titles))

    # 2. Eigene Blickdicht-Regeln in kwinrulesrc aktualisieren
    update_user_opaque_rules(o_classes, o_titles)

    # 3. KWin neu laden UND Krohnkite sauber neu starten (Krohnkite liest floatingClass nur beim Start)
    subprocess.run(["qdbus6", "org.kde.KWin", "/KWin", "reconfigure"], check=False)
    subprocess.run(
        ["qdbus6", "org.kde.KWin", "/Scripting", "unloadScript", "krohnkite"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    time.sleep(0.2)
    subprocess.run(
        ["qdbus6", "org.kde.KWin", "/Scripting", "start"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )

    print(
        f"Fensterregeln übernommen: {len(f_classes)} Floating-Apps, {len(f_titles)} Floating-Titel, "
        f"{len(i_classes)} Ignore-Apps, {len(o_classes) + len(o_titles)} Opaque-Regeln."
    )
    subprocess.run(
        [
            "notify-send",
            "-a",
            "KWin",
            "-i",
            "preferences-system-windows",
            "-t",
            "2500",
            "Fensterregeln übernommen",
            f"{len(f_classes)} Floating-Apps · {len(f_titles)} Titel · {len(o_classes) + len(o_titles)} Opaque",
        ],
        stderr=subprocess.DEVNULL,
    )


if __name__ == "__main__":
    main()
