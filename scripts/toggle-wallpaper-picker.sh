#!/usr/bin/env bash
set -euo pipefail

if ! systemctl --user is-active --quiet wallpaper-picker.service; then
  systemctl --user start wallpaper-picker.service
  sleep 0.6
fi
exec quickshell ipc -c wallpaper-picker call picker toggle
