# 🎨 KDE Plasma 6 – Spatial Wallpaper Ambilight & Hyprland-Style Ricing

Ein modulares Skript- & Plasmoid-Bundle für **KDE Plasma 6 (Wayland / CachyOS)**, das bei jedem Wallpaper-Wechsel automatisch das gesamte Desktop- und Hardware-Setup synchronisiert:

* **Spatial 2D Wallpaper Ambilight (OpenRGB + Govee LAN):** Projiziert das aktuelle Wallpaper per direktem OpenRGB-TCP-SDK (`openrgb_calibration.py`, inkl. erzwungenem `UPDATEMODE(Direct)` nach S3-Standby) räumlich exakt auf alle RGB-Zonen im PC-Gehäuse (Lüfter, Mainboard-Header, RAM, LED-Strips), eine 88-Tasten-Tastatur (`Dark Project ALU87A`), die Maus (`Logitech G502`) sowie zwei 15-Segment-Govee-Bars (`H6056` via lokalem LAN-UDP `ptReal`). Bei Schwarz/Weiß-Wallpapern greift automatisch ein sattes **Orange / Bernstein-Gold / Glut-Rot**-Fallback.
* **Live-Farbkalibrator (Web-UI):** Interaktive Per-Ausgang-Kalibrierung (`openrgb-calibrator.py`) für Weißabgleich (R/G/B-Gain), Per-Kanal-Gamma, Helligkeit, Solo-Modus, Blink-Identifizierung und Wallpaper-Abtastzonen.
* **Dynamische Terminal- & Browser-Farben:** Aktualisiert bei jedem Wechsel automatisch **Starship** (`[palettes.material_you]`), **Fastfetch** (`config.jsonc`) und **Vivaldi** (`material-you.css`).
* **Synchroner Multi-Monitor-Wallpaper-Wechsler:** Setzt alle 30 Minuten (oder per Knopfdruck) synchron dasselbe Querformat-Wallpaper auf alle Monitore, ignoriert `Vertical-wallpapers` und `_aussortiert`, und ermöglicht 1-Klick-Aussortieren.
* **Per-Fenster-Transparenz-Toggle (`Meta + T`):** Fixiert gezielt das aktuell fokussierte Fenster auf 100 % blickdicht, während alle anderen inaktiven Fenster transparent bleiben.
* **Native Plasma-6.8-Plasmoids:** `de.dennis.activewindow` (Icon + Name des aktiven Programms) & `de.dennis.mediapill` (MPRIS-Medien-Pill mit Auto-Hide).

---

## 📁 Struktur

```text
├── scripts/
│   ├── sync-starship-colors.py      # OpenRGB/Govee Spatial 2D Ambilight + Starship + Fastfetch + Vivaldi/Obsidian/Spotify/btop/cava/SDDM + Quickshell Live-Reload
│   ├── openrgb_calibration.py       # Zero-Dependency OpenRGB TCP SDK Client & Per-Ausgang-Kalibrierung (inkl. Standby Direct-Mode-Fix)
│   ├── openrgb-calibrator.py        # Lokale Web-UI zur Live-Farb- & Zonen-Kalibrierung (OpenRGB + Govee)
│   ├── openrgb-calibrator-ui.html   # Frontend für den Live-Farbkalibrator
│   ├── govee_lan.py                 # Lokaler Govee LAN-UDP-Client (15-Segment ptReal)
│   ├── sync-govee-bars.py           # Sync-Wrapper für Govee Schreibtisch-Bars
│   ├── toggle-govee-sync.sh         # Schaltet Govee-Sync ein/aus
│   ├── toggle-trie-launcher.sh      # Togglet den Quickshell Trie App-Launcher (Alt+Space / Desktop-Mittelklick)
│   ├── toggle-wallpaper-picker.sh   # Togglet den Quickshell Radial-Wedge Wallpaper-Picker (Meta+Shift+W)
│   ├── wallpaper-picker-index.py    # Thumbnail-, Farb-Swatch- & Aussortier-Index für den Wallpaper-Picker
│   ├── next-wallpaper.sh            # Synchroner Multi-Monitor-Wallpaper-Wechsler
│   ├── reject-wallpaper.sh          # Verschiebt aktuelles Bild nach _aussortiert/ & wechselt weiter
│   ├── toggle-inactive-opacity.sh   # Per-Fenster-Transparenz-Toggle (Meta+T)
│   ├── kwin-effect-slider.sh        # Live-Regler für KWin-Effekte (Blur, Dim, Opacity)
│   └── restore-kde-backup.sh        # Ein-Klick-Rollback auf Original-KDE-Konfiguration
├── quickshell/
│   ├── trie-launcher/               # Node-Graph / Trie App-Launcher (Favoriten-Start, Strg+F, Live Material You)
│   ├── wallpaper-picker/            # Vollbild Radial-Wedge / Fan Wallpaper-Picker (FanWedge/FanHub/SpectrumRibbon + Shader)
│   ├── control-drawer/              # All-in-One Quickshell Control Center + Glass-OSD
│   └── screensaver/                 # Idle-Bildschirmschoner mit OpenRGB- & Govee-Dimming
├── plasma-plugins/
│   └── kando-middleclick/           # KWin/Plasma ContainmentActions-Plugin (Desktop-Mittelklick → Trie-Launcher)
├── plasmoids/
│   ├── de.dennis.activewindow/      # Plasma 6.8 Active-Window-Pill
│   └── de.dennis.mediapill/         # Plasma 6.8 MPRIS Media-Pill (Play/Pause, Scroll, Auto-Hide)
├── applications/
│   ├── trie-launcher.desktop        # Alt+Space
│   ├── vicinae-toggle.desktop       # Meta+Space
│   ├── wallpaper-picker.desktop     # Meta+Shift+W
│   └── next-wallpaper.desktop
├── dotfiles/
│   ├── starship.toml
│   ├── fastfetch/
│   ├── cava/config
│   ├── btop/btop.conf
│   ├── kde-material-you-colors/config.conf
│   └── kde/                         # kwinrc, kwinrulesrc, kglobalshortcutsrc, plasma-org.kde.plasma.desktop-appletsrc
├── systemd/
│   ├── kde-material-you-colors.service
│   ├── trie-launcher.service
│   ├── wallpaper-picker.service
│   ├── control-drawer.service
│   ├── screensaver.service
│   ├── wallpaper-sync.service
│   └── wallpaper-sync.timer
└── kde-material-you-colors.conf     # Beispiel-Config inkl. on_change_hook
```

### ⌨️ Wichtige Launcher- & Wallpaper-Shortcuts
* **`Alt + Space`** (oder Mittelklick auf den Desktop): **Trie App Launcher** (startet auf Favoriten, `Strg + F` oder `★` togglet Favorit)
* **`Meta + Space`**: **Vicinae**
* **`Meta + Shift + W`**: **Wallpaper Picker** (Radial Wedge / Fan, `F` Favorit, `S` Sortieren, `R` Zufall, `Entf` Aussortieren)
* **`Meta + T`**: Per-Fenster Blickdicht & Hell umschalten

---

## ⚙️ Voraussetzungen

* **KDE Plasma 6** (Wayland) + `kde-material-you-colors`
* **OpenRGB** im Server-Modus (`127.0.0.1:6742`)
* **Python 3** + `Pillow` (`python-pillow`)
* Optional: `starship`, `fastfetch`, `vivaldi` (Custom CSS via `vivaldi://experiments`)

## 🚀 Einrichtung

1. Skripte nach `~/scripts/` kopieren und ausführbar machen (`chmod +x ~/scripts/*.sh ~/scripts/*.py`).
2. Plasmoids nach `~/.local/share/plasma/plasmoids/` kopieren.
3. `kde-material-you-colors.conf` nach `~/.config/kde-material-you-colors/config.conf` kopieren (Pfad zu `sync-starship-colors.py` ggf. anpassen).
4. `systemd`-Units nach `~/.config/systemd/user/` kopieren und aktivieren:
   ```bash
   systemctl --user daemon-reload
   systemctl --user enable --now kde-material-you-colors.service wallpaper-sync.timer
   ```
