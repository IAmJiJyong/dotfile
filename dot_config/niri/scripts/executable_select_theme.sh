#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Configuration
# ============================================================

NIRI_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/niri"

CURRENT_THEME="$NIRI_DIR/.current_theme"
# EXAMPLE_IMAGE="$NIRI_DIR/theme-example.png"
EXAMPLE_IMAGE="/home/iamjijyong/Pictures/Wallpapers/walls/unsorted/a_bowl_of_colorful_macaroons.jpg"
PREVIEW_DIR="$NIRI_DIR/theme-previews"

SET_WALLPAPER="$NIRI_DIR/scripts/set_wallpaper.sh"
ROFI_CONFIG="$HOME/.config/rofi/config-wallpaper.rasi"

# Available Gowall themes
THEMES=("default" $(gowall list))

mkdir -p "$PREVIEW_DIR"

# ============================================================
# Notification
# ============================================================

notify_error() {
  notify-send \
    -a "Niri Theme" \
    -u critical \
    -i dialog-error \
    "Theme Error" "$1"
}

# ============================================================
# Current Theme
# ============================================================

get_current_theme() {
  if [[ -s "$CURRENT_THEME" ]]; then
    cat "$CURRENT_THEME"
  else
    printf 'default\n'
  fi
}

# ============================================================
# Generate Preview
# ============================================================

generate_preview() {
  local theme="$1"
  local output="$PREVIEW_DIR/$theme.png"
  local temp

  # Use cache when preview is up to date.
  if [[ "${REFRESH:-0}" != 1 &&
    -s "$output" &&
    ! "$EXAMPLE_IMAGE" -nt "$output" ]]; then
    return 0
  fi

  temp=$(mktemp "$PREVIEW_DIR/.preview.XXXXXXXX.png")

  if [[ "$theme" == "default" ]]; then
    if ! cp -- "$EXAMPLE_IMAGE" "$temp"; then
      rm -f -- "$temp"
      return 1
    fi
  else
    if ! gowall convert "$EXAMPLE_IMAGE" - \
      -t "$theme" >"$temp"; then
      rm -f -- "$temp"
      return 1
    fi
  fi

  if [[ ! -s "$temp" ]]; then
    rm -f -- "$temp"
    return 1
  fi

  mv -f -- "$temp" "$output"
}

# ============================================================
# Generate All Previews
# ============================================================

generate_all_previews() {
  local theme

  for theme in "${THEMES[@]}"; do
    if ! generate_preview "$theme"; then
      printf 'Failed to generate: %s\n' "$theme" >&2
    fi
  done
}

# ============================================================
# Rofi Menu
# ============================================================

menu() {
  local theme
  local current
  local preview

  current=$(get_current_theme)

  for theme in "${THEMES[@]}"; do
    preview="$PREVIEW_DIR/$theme.png"

    if [[ "$theme" == "$current" ]]; then
      printf '● %s' "$theme"
    else
      printf '  %s' "$theme"
    fi

    if [[ -s "$preview" ]]; then
      printf '\0icon\x1f%s' "$preview"
    fi

    printf '\n'
  done
}

# ============================================================
# Select Theme
# ============================================================

select_theme() {
  local index selected previous_theme

  if ! index=$(
    menu | rofi \
      -i \
      -dmenu \
      -no-custom \
      -show-icons \
      -format i \
      -p "Theme" \
      -config "$ROFI_CONFIG"
  ); then
    return 0
  fi

  [[ "$index" =~ ^[0-9]+$ ]] || return 0

  index=$((10#$index))

  if ((index >= ${#THEMES[@]})); then
    notify_error "Invalid theme selection"
    return 1
  fi

  selected="${THEMES[index]}"
  previous_theme=$(get_current_theme)

  if [[ "$selected" == "$previous_theme" ]]; then
    return 0
  fi

  # Update theme
  printf '%s\n' "$selected" >"$CURRENT_THEME"

  # Apply new theme to current wallpaper
  if ! "$SET_WALLPAPER" --restore; then

    # Restore previous theme
    printf '%s\n' "$previous_theme" >"$CURRENT_THEME"

    # Best effort: reapply previous wallpaper theme
    "$SET_WALLPAPER" --restore || true

    notify_error "Failed to apply theme: $selected"
    return 1
  fi
}

# ============================================================
# Main
# ============================================================

if [[ ! -f "$EXAMPLE_IMAGE" ]]; then
  notify_error "Example image not found: $EXAMPLE_IMAGE"
  exit 1
fi

case "${1:-}" in
--refresh)
  REFRESH=1
  generate_all_previews
  ;;
--generate)
  generate_all_previews
  ;;
--help | -h)
  printf '%s\n' \
    "Usage: $0 [--refresh|--generate]"
  ;;
"")
  generate_all_previews
  select_theme
  ;;
*)
  printf 'Unknown option: %s\n' "$1" >&2
  exit 1
  ;;
esac
