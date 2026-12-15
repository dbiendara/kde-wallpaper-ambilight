#!/usr/bin/env bash
set -euo pipefail

WALL_DIR="/home/dennis/Bilder/Wallpaper"
STATE_FILE="$HOME/.cache/current-sync-wallpaper.txt"

mapfile -t IMAGES < <(find "$WALL_DIR" -type f \
  ! -path '*/.git/*' \
  ! -ipath '*/vertical*' \
  ! -ipath '*/_aussortiert*' \
  \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | sort)

if [ "${#IMAGES[@]}" -eq 0 ]; then
  echo "Keine Wallpaper in $WALL_DIR gefunden." >&2
  exit 1
fi

# Optional explizites Bild als 1. Argument, sonst zufaellig (nicht das aktuelle)
if [ -n "${1:-}" ] && [ -f "$1" ]; then
  SELECTED="$1"
else
  CURRENT=""
  [ -f "$STATE_FILE" ] && CURRENT="$(cat "$STATE_FILE" 2>/dev/null || true)"
  CANDIDATES=()
  for img in "${IMAGES[@]}"; do
    if [ "$img" != "$CURRENT" ] || [ "${#IMAGES[@]}" -eq 1 ]; then
      CANDIDATES+=("$img")
    fi
  done
  SELECTED="${CANDIDATES[$((RANDOM % ${#CANDIDATES[@]}))]}"
fi

mkdir -p "$(dirname "$STATE_FILE")"
printf '%s\n' "$SELECTED" > "$STATE_FILE"

# Synchron auf ALLE Monitore als org.kde.image setzen
IMG_URI="file://${SELECTED}"
qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "
var allDesktops = desktops();
for (var i = 0; i < allDesktops.length; i++) {
    var d = allDesktops[i];
    d.wallpaperPlugin = 'org.kde.image';
    d.currentConfigGroup = ['Wallpaper', 'org.kde.image', 'General'];
    d.writeConfig('Image', '${IMG_URI}');
    d.writeConfig('FillMode', 2);
}
" >/dev/null

# kde-material-you-colors explizit mit der neuen Datei synchronisieren
if systemctl --user is-active --quiet kde-material-you-colors.service; then
  systemctl --user restart kde-material-you-colors.service
else
  /usr/bin/kde-material-you-colors --file "$SELECTED" --dark --klassy-windeco-outline --konsole-blur --konsole-opacity-dark 25 --titlebar-opacity-override --titlebar-opacity-dark 85 --once-after-change >/dev/null 2>&1 || true
fi

# 30-Minuten-Timer sauber auf volle 30 Min. zurücksetzen (sofern aktiv)
if systemctl --user is-active --quiet wallpaper-sync.timer; then
  systemctl --user restart wallpaper-sync.timer >/dev/null 2>&1 || true
fi

echo "Sync-Wallpaper gesetzt: $(basename "$SELECTED")"
