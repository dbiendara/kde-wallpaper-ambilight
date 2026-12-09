#!/usr/bin/env bash
set -euo pipefail

STATE_FILE="$HOME/.cache/current-sync-wallpaper.txt"
REJECT_DIR="/home/dennis/Bilder/Wallpaper/_aussortiert"

if [ ! -f "$STATE_FILE" ]; then
  notify-send -a "Wallpaper" -i dialog-warning -t 2500 "Aussortieren" "Kein aktuelles Sync-Wallpaper bekannt." 2>/dev/null || true
  exit 1
fi

CURRENT="$(cat "$STATE_FILE" 2>/dev/null || true)"
if [ -z "$CURRENT" ] || [ ! -f "$CURRENT" ]; then
  notify-send -a "Wallpaper" -i dialog-warning -t 2500 "Aussortieren" "Datei nicht gefunden: $CURRENT" 2>/dev/null || true
  exit 1
fi

mkdir -p "$REJECT_DIR"
BASE="$(basename "$CURRENT")"
TARGET="$REJECT_DIR/$BASE"
if [ -e "$TARGET" ]; then
  TARGET="$REJECT_DIR/$(date +%s)-$BASE"
fi

mv "$CURRENT" "$TARGET"
notify-send -a "Wallpaper" -i user-trash -t 2500 "Wallpaper aussortiert" "$BASE → _aussortiert/" 2>/dev/null || true

# Sofort auf das nächste Wallpaper weiterschalten
exec /home/dennis/scripts/next-wallpaper.sh
