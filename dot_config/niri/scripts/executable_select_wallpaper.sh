#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Configuration
# ============================================================

niri_dir="${XDG_CONFIG_HOME:-$HOME/.config}/niri"
wallpaper_dir="$HOME/Pictures/Wallpapers"
rofi_config="$HOME/.config/rofi/config-wallpaper.rasi"
set_wallpaper="$niri_dir/scripts/set_wallpaper.sh"

# ============================================================
# Notification
# ============================================================

notify_error() {
  notify-send \
    -a "Niri Wallpaper" \
    -u critical \
    -i dialog-error \
    "Wallpaper Error" "$1"
}

# ============================================================
# Load Wallpapers
# ============================================================

if [[ ! -d "$wallpaper_dir" ]]; then
  notify_error "Wallpaper directory not found"
  exit 1
fi

mapfile -d '' -t PICS < <(
  fd . "$wallpaper_dir" \
    -t f -i -0 -a \
    -e jpg -e jpeg -e png -e gif \
    -e bmp -e tiff -e webp \
    -e svg -e heic |
    LC_ALL=C sort -z
)

if ((${#PICS[@]} == 0)); then
  notify_error "No wallpapers found"
  exit 1
fi

# ============================================================
# Rofi Menu
# ============================================================

menu() {
  local pic_path relative_path display_name

  for pic_path in "${PICS[@]}"; do
    relative_path="${pic_path#"$wallpaper_dir"/}"
    display_name="${relative_path%.*}"

    # Avoid breaking Rofi's line-based entries.
    display_name="${display_name//$'\n'/ }"
    display_name="${display_name//$'\r'/ }"

    printf '%s\x00icon\x1f%s\n' \
      "$display_name" "$pic_path"
  done
}

# ============================================================
# Select Wallpaper
# ============================================================

main() {
  local index selected

  if ! index=$(
    menu | rofi \
      -i \
      -dmenu \
      -no-custom \
      -format i \
      -config "$rofi_config"
  ); then
    exit 0
  fi

  if [[ ! "$index" =~ ^[0-9]+$ ]]; then
    exit 0
  fi

  index=$((10#$index))

  if ((index >= ${#PICS[@]})); then
    notify_error "Invalid wallpaper selection"
    exit 1
  fi

  selected="${PICS[index]}"

  # ========================================================
  # Apply Wallpaper
  # ========================================================

  if ! "$set_wallpaper" "$selected"; then
    notify_error "Failed to set wallpaper: ${selected##*/}"
    exit 1
  fi
}

main
