#!/bin/bash

yazi-quick-open() {
  local tmp
  tmp="$(mktemp)"

  yazi --chooser-file="$tmp"

  if [[ -s "$tmp" ]]; then
    local file
    file="$(head -n 1 "$tmp")"
    echo "$file"

    if [[ -d "$file" ]]; then
      setsid -f ghostty --working-directory="$file" >/dev/null 2>&1
    else
      setsid -f xdg-open "$file" >/dev/null 2>&1
    fi
  fi

  rm -f "$tmp"
}

yazi-quick-open
