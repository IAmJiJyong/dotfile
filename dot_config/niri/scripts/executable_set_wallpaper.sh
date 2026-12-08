#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Configuration
# ============================================================

NIRI_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/niri"

CURRENT_THEME="$NIRI_DIR/.current_theme"
CURRENT_WALLPAPER="$NIRI_DIR/.current_wallpaper"
CURRENT_SOURCE="$NIRI_DIR/.current_wallpaper_source"

CONVERTED_WALLPAPER="$NIRI_DIR/wallpaper.png"

DEFAULT_THEME="default"

mkdir -p "$NIRI_DIR"

# ============================================================
# Notification
# ============================================================

notify() {
  local urgency="$1"
  local title="$2"
  local message="$3"
  local icon="${4:-dialog-information}"

  command -v notify-send >/dev/null || return 0

  notify-send \
    -a "Niri Wallpaper" \
    -u "$urgency" \
    -i "$icon" \
    -t 3000 \
    -h string:x-canonical-private-synchronous:wallpaper \
    "$title" "$message" || true
}

# ============================================================
# Theme
# ============================================================

get_current_theme() {
  if [[ -s "$CURRENT_THEME" ]]; then
    local theme
    theme=$(<"$CURRENT_THEME")
    printf '%s\n' "${theme:-$DEFAULT_THEME}"
  else
    printf '%s\n' "$DEFAULT_THEME"
  fi
}

# ============================================================
# Set Wallpaper
# ============================================================

set_wallpaper() {
  local source="$1"
  local theme image
  local temp_image=""
  local temp_link=""

  if ! source=$(realpath -e -- "$source"); then
    notify critical "Wallpaper Error" \
      "Image not found" "dialog-error"
    return 1
  fi

  if [[ ! -f "$source" ]]; then
    notify critical "Wallpaper Error" \
      "Invalid image" "dialog-error"
    return 1
  fi

  theme=$(get_current_theme)
  image="$source"

  # ========================================================
  # Gowall
  # ========================================================

  if [[ "$theme" != "$DEFAULT_THEME" ]]; then

    temp_image=$(mktemp "$NIRI_DIR/.wallpaper.XXXXXXXX.png")

    if ! gowall convert "$source" - -t "$theme" >"$temp_image"; then
      rm -f -- "$temp_image"

      notify critical "Gowall Error" \
        "Failed to convert wallpaper" "dialog-error"
      return 1
    fi

    if [[ ! -s "$temp_image" ]]; then
      rm -f -- "$temp_image"

      notify critical "Gowall Error" \
        "Converted image is empty" "dialog-error"
      return 1
    fi

    # Keep only one converted wallpaper
    mv -f -- "$temp_image" "$CONVERTED_WALLPAPER"
    image="$CONVERTED_WALLPAPER"
  fi

  # ========================================================
  # Awww
  # ========================================================

  if ! awww img "$image" \
    --transition-type fade \
    --transition-duration 1; then

    notify critical "Wallpaper Error" \
      "Failed to apply wallpaper" "dialog-error"
    return 1
  fi

  # ========================================================
  # Save Wallpaper
  # ========================================================

  # Remember original image for future theme changes
  ln -sfnT -- "$source" "$CURRENT_SOURCE"

  # Update displayed wallpaper symlink
  temp_link=$(mktemp "$NIRI_DIR/.current_wallpaper.XXXXXXXX")
  rm -f -- "$temp_link"
  ln -s -- "$image" "$temp_link"
  mv -fT -- "$temp_link" "$CURRENT_WALLPAPER"
  sleep 1

  # ========================================================
  # Wallust
  # ========================================================

  wallust_status="Updated"

  if ! wallust -s run "$CURRENT_WALLPAPER" >/dev/null 2>&1; then
    wallust_status="Skipped (failed)"
  fi

  # ========================================================
  # Notification
  # ========================================================

  notify normal "Wallpaper Updated" \
    "Image: ${source##*/}
Theme: $theme
Wallust: $wallust_status" \
    "$CURRENT_WALLPAPER"
}

# ============================================================
# Restore Wallpaper
# ============================================================

restore_wallpaper() {
  if [[ ! -f "$CURRENT_SOURCE" ]]; then
    notify critical "Wallpaper Error" \
      "No saved wallpaper source" "dialog-error"
    return 1
  fi

  set_wallpaper "$CURRENT_SOURCE"
}

# ============================================================
# Main
# ============================================================

case "${1:-}" in
--restore)
  restore_wallpaper
  ;;
--current)
  readlink -f "$CURRENT_WALLPAPER"
  ;;
--source)
  readlink -f "$CURRENT_SOURCE"
  ;;
--theme)
  get_current_theme
  ;;
--help | -h | "")
  printf 'Usage: %s <image>|--restore|--current|--source|--theme\n' "$0"
  ;;
*)
  set_wallpaper "$1"
  ;;
esac
