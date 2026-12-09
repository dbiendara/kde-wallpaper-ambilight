#!/usr/bin/env bash
set -euo pipefail

BACKUP_DIR="/home/dennis/backups/kde-plasma-backup-2026-12-08"

if [ ! -d "$BACKUP_DIR/config" ]; then
  echo "FEHLER: Backup-Verzeichnis nicht gefunden: $BACKUP_DIR" >&2
  command -v kdialog >/dev/null && kdialog --error "Backup nicht gefunden:\n$BACKUP_DIR" || true
  exit 1
fi

# Bestaetigungsdialog fuer 1-Klick-Start (ueberspringbar mit --force)
if [[ "${1:-}" != "--force" ]] && command -v kdialog >/dev/null && [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
  if ! kdialog --title "KDE Plasma Rollback" --yesno "Möchtest du dein vollständiges KDE-Plasma-Backup vom 08.12.2026 wiederherstellen?\n\nAlle Ricing-Änderungen (Panels, Krohnkite, Klassy, Material You, Shortcuts) werden auf den Originalzustand zurückgesetzt."; then
    exit 0
  fi
fi

echo "==> Stoppe optionale Ricing-Hintergrunddienste..."
systemctl --user stop kde-material-you-colors.service 2>/dev/null || true
systemctl --user disable kde-material-you-colors.service 2>/dev/null || true
systemctl --user stop vicinae.service 2>/dev/null || true
systemctl --user disable vicinae.service 2>/dev/null || true
systemctl --user stop wallpaper-sync.timer 2>/dev/null || true
systemctl --user disable wallpaper-sync.timer 2>/dev/null || true
pkill -f kde-material-you-colors 2>/dev/null || true
pkill -x vicinae 2>/dev/null || true

echo "==> Entferne eventuell neu angelegte Ricing-Configs & Units..."
rm -rf "$HOME/.config/kde-material-you-colors" "$HOME/.config/vicinae"
rm -f "$HOME/.config/klassyrc" "$HOME/.config/vivaldi-stable.conf"
rm -f "$HOME/.config/autostart/kde-material-you-colors.desktop" "$HOME/.config/autostart/vicinae.desktop"
rm -f "$HOME/.config/systemd/user/kde-material-you-colors.service" \
      "$HOME/.config/systemd/user/wallpaper-sync.service" \
      "$HOME/.config/systemd/user/wallpaper-sync.timer"
rm -f "$HOME/.local/share/applications/next-wallpaper.desktop" \
      "$HOME/.local/share/applications/vicinae-toggle.desktop" \
      "$HOME/.local/share/applications/toggle-inactive-opacity.desktop" \
      "$HOME/.cache/current-sync-wallpaper.txt"
systemctl --user daemon-reload 2>/dev/null || true
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
gdbus call --session --dest org.kde.kglobalaccel --object-path /kglobalaccel \
  --method org.kde.KGlobalAccel.unregister "vicinae.desktop" "toggle" >/dev/null 2>&1 || true
gdbus call --session --dest org.kde.kglobalaccel --object-path /kglobalaccel \
  --method org.kde.KGlobalAccel.unregister "toggle-inactive-opacity.desktop" "_launch" >/dev/null 2>&1 || true

echo "==> Stelle ~/.config Dateien wieder her..."
for item in "$BACKUP_DIR/config/"*; do
  base="$(basename "$item")"
  if [ -d "$item" ]; then
    rm -rf "$HOME/.config/$base"
    cp -a "$item" "$HOME/.config/$base"
  else
    cp -a "$item" "$HOME/.config/$base"
  fi
done

echo "==> Stelle ~/.local/share Ordner wieder her..."
for item in "$BACKUP_DIR/local_share/"*; do
  base="$(basename "$item")"
  rm -rf "$HOME/.local/share/$base"
  cp -a "$item" "$HOME/.local/share/$base"
done

echo "==> Lade KWin, Farbschema und Plasma Shell neu..."
plasma-apply-colorscheme BreezeDark >/dev/null 2>&1 || true
qdbus6 org.kde.KWin /KWin reconfigure 2>/dev/null || true
systemctl --user restart plasma-plasmashell.service 2>/dev/null || (kquitapp6 plasmashell 2>/dev/null; sleep 1; nohup plasmashell >/dev/null 2>&1 &)

echo "==> Rollback abgeschlossen!"
if command -v kdialog >/dev/null && [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
  kdialog --title "KDE Plasma Rollback" --msgbox "Das KDE-Plasma-Backup wurde erfolgreich wiederhergestellt!\n\nWichtig: Bitte einmal kurz Ab- und wieder Anmelden, damit kwin_wayland auch alle ursprünglichen Tastaturkürzel aus kglobalshortcutsrc komplett neu einliest."
fi
