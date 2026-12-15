#!/usr/bin/env bash
set -euo pipefail

FLAG_FILE="$HOME/.cache/govee-sync-enabled"

if [ -f "$FLAG_FILE" ]; then
  rm -f "$FLAG_FILE"
  /home/dennis/scripts/glass-osd.sh "○" "Govee Sync: AUS" "Manuelle Lichtszenen bleiben erhalten" 2>/dev/null || true
else
  mkdir -p "$(dirname "$FLAG_FILE")"
  touch "$FLAG_FILE"
  /home/dennis/scripts/glass-osd.sh "✦" "Govee Sync: AN" "Übernehme aktuelles Wallpaper…" 2>/dev/null || true
  /home/dennis/scripts/sync-govee-bars.py --init &
fi
