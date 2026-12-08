#!/usr/bin/env bash

set -Eeuo pipefail

# ============================================================
# Configuration
# ============================================================

HISTORY_LIMIT="${HISTORY_LIMIT:-50}"
MAX_WEIGHT="${MAX_WEIGHT:-100}"

wallpaper_dir="$HOME/Pictures/Wallpapers/"
refresh=false

cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/random_wallpaper"
history_file="$cache_dir/history"
lock_file="$cache_dir/lock"

# ============================================================
# Error Handling / Notification
# ============================================================

notify_error() {
  local message="$1"

  printf 'Error: %s\n' "$message" >&2

  if command -v notify-send >/dev/null 2>&1; then
    notify-send \
      --app-name="Random Wallpaper" \
      --urgency=critical \
      --icon=dialog-error \
      "Wallpaper Error" \
      "$message" 2>/dev/null || true
  fi
}

die() {
  local message="$1"
  local exit_code="${2:-1}"

  notify_error "$message"
  exit "$exit_code"
}

on_error() {
  local exit_code="$1"
  local line_number="$2"
  local command="$3"

  trap - ERR

  notify_error "Script execution failed

Line: $line_number
Command: $command
Exit code: $exit_code"

  exit "$exit_code"
}

trap 'on_error "$?" "$LINENO" "$BASH_COMMAND"' ERR

# ============================================================
# Arguments
# ============================================================

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] [WALLPAPER_DIR]

Options:
  --refresh    Rescan wallpapers and update history
  -h, --help   Show this help message

Environment:
  HISTORY_LIMIT   Recently used wallpaper exclusion (default: 50)
  MAX_WEIGHT      Maximum selection weight (default: 100)
EOF
}

while (($# > 0)); do
  case "$1" in
  --refresh)
    refresh=true
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  -*)
    die "Unknown option: $1"
    ;;
  *)
    wallpaper_dir="$1"
    ;;
  esac

  shift
done

# ============================================================
# Validate Configuration
# ============================================================

if [[ ! "$HISTORY_LIMIT" =~ ^[0-9]+$ ]] ||
  [[ ! "$MAX_WEIGHT" =~ ^[0-9]+$ ]] ||
  ((10#$MAX_WEIGHT < 1)); then
  die "Invalid HISTORY_LIMIT or MAX_WEIGHT"
fi

# Normalize validated integers
HISTORY_LIMIT=$((10#$HISTORY_LIMIT))
MAX_WEIGHT=$((10#$MAX_WEIGHT))

[[ -d "$wallpaper_dir" ]] ||
  die "Wallpaper directory does not exist: $wallpaper_dir"

for cmd in fd shuf od flock mktemp; do
  command -v "$cmd" >/dev/null 2>&1 ||
    die "Required command not found: $cmd"
done

mkdir -p "$cache_dir"

# ============================================================
# Lock
# ============================================================

exec 9>"$lock_file"
flock -x 9

# ============================================================
# Functions
# ============================================================

scan_wallpapers() {
  local -n result=$1
  local tmp_file

  tmp_file=$(mktemp "${cache_dir}/scan.XXXXXX")

  if ! fd . "$wallpaper_dir" \
    --type f \
    --absolute-path \
    --ignore-case \
    --print0 \
    -e jpg -e jpeg -e png -e gif \
    -e bmp -e tiff -e webp \
    -e svg -e heic >"$tmp_file"; then

    rm -f "$tmp_file"
    die "Failed to scan wallpapers: $wallpaper_dir"
  fi

  mapfile -d '' -t result <"$tmp_file"

  rm -f "$tmp_file"
}

shuffle_wallpapers() {
  local -n result=$1
  local tmp_file

  ((${#result[@]} > 0)) || return 0

  tmp_file=$(mktemp "${cache_dir}/shuffle.XXXXXX")

  if ! printf '%s\0' "${result[@]}" |
    shuf -z >"$tmp_file"; then

    rm -f "$tmp_file"
    die "Failed to shuffle wallpapers"
  fi

  local -a shuffled=()

  mapfile -d '' -t shuffled <"$tmp_file"

  rm -f "$tmp_file"

  result=("${shuffled[@]}")
}

save_history() {
  local tmp_file

  tmp_file=$(mktemp "${history_file}.XXXXXX")

  printf '%s\0' "${history[@]}" >"$tmp_file"

  mv -f "$tmp_file" "$history_file"
}

# ============================================================
# Load History
# ============================================================

history=()

if [[ -f "$history_file" ]]; then
  mapfile -d '' -t history <"$history_file"
fi

# ============================================================
# Initialize / Refresh History
# ============================================================

if [[ ! -f "$history_file" || "$refresh" == true ]]; then

  wallpapers=()
  scan_wallpapers wallpapers

  total=${#wallpapers[@]}

  if ((total == 0)); then
    die "No wallpapers found in $wallpaper_dir"
  fi

  # ----------------------------------------------------------
  # Build current wallpaper index
  # ----------------------------------------------------------

  declare -A available=()

  for wallpaper in "${wallpapers[@]}"; do
    available["$wallpaper"]=1
  done

  # ----------------------------------------------------------
  # Preserve existing wallpapers
  # ----------------------------------------------------------

  declare -A existing=()
  preserved=()

  for wallpaper in "${history[@]}"; do
    if [[ -n "${available[$wallpaper]+x}" &&
      -z "${existing[$wallpaper]+x}" ]]; then

      preserved+=("$wallpaper")
      existing["$wallpaper"]=1
    fi
  done

  # ----------------------------------------------------------
  # Find new wallpapers
  # ----------------------------------------------------------

  new_wallpapers=()

  for wallpaper in "${wallpapers[@]}"; do
    if [[ -z "${existing[$wallpaper]+x}" ]]; then
      new_wallpapers+=("$wallpaper")
    fi
  done

  added=${#new_wallpapers[@]}
  removed=$((${#history[@]} - ${#preserved[@]}))

  shuffle_wallpapers new_wallpapers

  # ----------------------------------------------------------
  # Merge History
  # ----------------------------------------------------------

  history=(
    "${new_wallpapers[@]}"
    "${preserved[@]}"
  )

  save_history

  if [[ "$refresh" == true ]]; then
    printf 'Wallpaper history refreshed\n' >&2
    printf '  Total:   %d\n' "${#history[@]}" >&2
    printf '  Added:   %d\n' "$added" >&2
    printf '  Removed: %d\n' "$removed" >&2
    exit 0
  fi
fi

# ============================================================
# Calculate Weights
# ============================================================

total=${#history[@]}

if ((total == 0)); then
  die "No wallpapers available"
fi

exclude_limit=$HISTORY_LIMIT

if ((exclude_limit >= total)); then
  exclude_limit=$((total - 1))
fi

candidates=()
weights=()
total_weight=0
missing_count=0

for ((i = 0; i < total; i++)); do

  wallpaper="${history[i]}"

  # ----------------------------------------------------------
  # Skip missing files
  # ----------------------------------------------------------

  if [[ ! -f "$wallpaper" ]]; then
    ((missing_count += 1))
    continue
  fi

  age=$((total - 1 - i))

  # ----------------------------------------------------------
  # Skip recently used wallpapers
  # ----------------------------------------------------------

  if ((age < exclude_limit)); then
    continue
  fi

  # ----------------------------------------------------------
  # Calculate weight
  # ----------------------------------------------------------

  weight=$((1 + age / 20))

  if ((weight > MAX_WEIGHT)); then
    weight=$MAX_WEIGHT
  fi

  candidates+=("$wallpaper")
  weights+=("$weight")

  ((total_weight += weight))
done

# ============================================================
# Validate Candidates
# ============================================================

if ((missing_count > 0)); then
  printf 'Warning: %d missing wallpaper(s). Run --refresh.\n' \
    "$missing_count" >&2
fi

if ((${#candidates[@]} == 0)); then
  die "No eligible wallpapers.

Total history: $total
Excluded recent: $exclude_limit
Missing files: $missing_count

Try running with --refresh."
fi

if ((total_weight <= 0)); then
  die "Invalid total selection weight: $total_weight"
fi

# The random generator below uses an unsigned 32-bit value.
if ((total_weight > 4294967296)); then
  die "Total weight exceeds the random generator range"
fi

# ============================================================
# Weighted Random Selection
# ============================================================

random_value=$(od -An -N4 -tu4 /dev/urandom)
random_value=${random_value//[[:space:]]/}

[[ "$random_value" =~ ^[0-9]+$ ]] ||
  die "Failed to generate random number"

target=$((random_value % total_weight))

selected=""

for ((i = 0; i < ${#candidates[@]}; i++)); do

  weight=${weights[i]}

  if ((target < weight)); then
    selected="${candidates[i]}"
    break
  fi

  target=$((target - weight))
done

# ============================================================
# Validate Selection
# ============================================================

if [[ -z "$selected" ]]; then
  die "Failed to select wallpaper.

Candidates: ${#candidates[@]}
Total weight: $total_weight
Random value: $random_value"
fi

if [[ ! -f "$selected" ]]; then
  die "Selected wallpaper does not exist:

$selected"
fi

# ============================================================
# Update History
# ============================================================

new_history=()

for wallpaper in "${history[@]}"; do
  if [[ "$wallpaper" != "$selected" ]]; then
    new_history+=("$wallpaper")
  fi
done

# Move selected wallpaper to the end
new_history+=("$selected")

history=("${new_history[@]}")

save_history

# ============================================================
# Output
# ============================================================

printf '%s\n' "$selected"
