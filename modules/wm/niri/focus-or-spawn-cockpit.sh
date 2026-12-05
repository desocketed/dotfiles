#!/usr/bin/env sh
# Focus the Homun cockpit frame, or open one with `homun emacs` (the one entry point; it follows
# `homun editor use`). Titles: "Homun Neomacs" (neomacs) or "Homun cockpit" (gnu).
set -eu

id=$(niri msg --json windows | jq -r '[.[] | select(.title == "Homun Neomacs" or .title == "Homun cockpit")][0].id // empty')

if [ -z "$id" ]; then
  exec "$HOME/.local/bin/homun" emacs
fi

niri msg action focus-window --id "$id"
