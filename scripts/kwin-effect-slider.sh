#!/usr/bin/env bash
# Steuert KDE KWin-Effekte (Blur, Abdunkeln, Inaktiv-Transparenz) per MIDI-Slider (midikontrol-rust).
# Verwendung:
#   kwin-effect-slider.sh blur <0..15>
#   kwin-effect-slider.sh dim <0..80>
#   kwin-effect-slider.sh opacity <40..100>
set -euo pipefail

MODE="${1:-}"
VAL="${2:-}"

if [ -z "$MODE" ] || [ -z "$VAL" ] || ! [[ "$VAL" =~ ^-?[0-9]+$ ]]; then
  echo "Usage: $0 {blur|dim|opacity} <int>" >&2
  exit 1
fi

clamp() {
  local v="$1" min="$2" max="$3"
  (( v < min )) && v="$min"
  (( v > max )) && v="$max"
  printf '%s' "$v"
}

case "$MODE" in
  blur)
    V="$(clamp "$VAL" 0 15)"
    if (( V == 0 )); then
      kwriteconfig6 --file "$HOME/.config/kwinrc" --group Plugins --key better_blur_dxEnabled false
      qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect better_blur_dx >/dev/null 2>&1 || true
    else
      kwriteconfig6 --file "$HOME/.config/kwinrc" --group Plugins --key better_blur_dxEnabled true
      kwriteconfig6 --file "$HOME/.config/kwinrc" --group Effect-better-blur-dx --key BlurStrength "$V"
      qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect better_blur_dx >/dev/null 2>&1 || true
      qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.reconfigureEffect better_blur_dx >/dev/null 2>&1 || true
    fi
    ;;

  dim)
    V="$(clamp "$VAL" 0 80)"
    if (( V == 0 )); then
      kwriteconfig6 --file "$HOME/.config/kwinrc" --group Plugins --key diminactiveEnabled false
      qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect diminactive >/dev/null 2>&1 || true
    else
      kwriteconfig6 --file "$HOME/.config/kwinrc" --group Plugins --key diminactiveEnabled true
      kwriteconfig6 --file "$HOME/.config/kwinrc" --group Effect-diminactive --key Strength "$V"
      qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect diminactive >/dev/null 2>&1 || true
      qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.reconfigureEffect diminactive >/dev/null 2>&1 || true
    fi
    ;;

  opacity)
    V="$(clamp "$VAL" 40 100)"
    kwriteconfig6 --file "$HOME/.config/kwinrulesrc" --group hyprland-inactive-opacity --key opacityinactive "$V"
    qdbus6 org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
    ;;

  *)
    echo "Unbekannter Modus: $MODE (erlaubt: blur, dim, opacity)" >&2
    exit 1
    ;;
esac
