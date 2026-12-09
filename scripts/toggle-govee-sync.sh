#!/usr/bin/env bash
set -euo pipefail

FLAG_FILE="$HOME/.cache/govee-sync-enabled"

if [ -f "$FLAG_FILE" ]; then
  rm -f "$FLAG_FILE"
  notify-send -a "Govee Sync" -i preferences-desktop-color -t 2200 "Govee Wallpaper-Sync" "Deaktiviert (AUS) – manuelle Lichtszenen bleiben erhalten." 2>/dev/null || true
else
  mkdir -p "$(dirname "$FLAG_FILE")"
  touch "$FLAG_FILE"
  notify-send -a "Govee Sync" -i preferences-desktop-color -t 2200 "Govee Wallpaper-Sync" "Aktiviert (AN) – übernehme aktuelles Wallpaper…" 2>/dev/null || true
  /home/dennis/scripts/sync-govee-bars.py --init &
fi
