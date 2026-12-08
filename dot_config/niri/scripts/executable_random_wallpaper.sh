#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Configuration
# ============================================================

NIRI_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/niri"

SMART_SHUFFLE="$NIRI_DIR/scripts/smart_shuffle.sh"
SET_WALLPAPER="$NIRI_DIR/scripts/set_wallpaper.sh"

WALLPAPER_DIR="$HOME/Pictures/Wallpapers"

# ============================================================
# Notification
# ============================================================

notify_error() {
  notify-send \
    -a "Niri Wallpaper" \
    -u critical \
    -i dialog-error \
    -t 3000 \
    "Wallpaper Error" "$1"
}

# ============================================================
# Select Random Wallpaper
# ============================================================

if ! random_image=$("$SMART_SHUFFLE" "$WALLPAPER_DIR"); then
  notify_error "Failed to select random wallpaper"
  exit 1
fi

if [[ -z "$random_image" || ! -f "$random_image" ]]; then
  notify_error "Invalid wallpaper path: $random_image"
  exit 1
fi

# ============================================================
# Apply Wallpaper
# ============================================================

if ! "$SET_WALLPAPER" "$random_image"; then
  notify_error "Failed to set wallpaper: ${random_image##*/}"
  exit 1
fi
