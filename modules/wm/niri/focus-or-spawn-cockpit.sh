#!/usr/bin/env sh
# Focus the Neomoon frame, or open one. Fast path: neomacsclient straight to the
# daemon's socket (no launcher, no podman exec); fallback: `neom emacs`.
set -eu

id=$(niri msg --json windows | jq -r '[.[] | select(.title == "Homun Neomacs" or .title == "Homun cockpit")][0].id // empty')

if [ -n "$id" ]; then
  exec niri msg action focus-window --id "$id"
fi

socket="$HOME/claude/.services/claude-neomacs/socket"
if command -v neomacsclient >/dev/null && [ -S "$socket" ] &&
  neomacsclient -s "$socket" -n -c -F '((name . "Homun Neomacs") (title . "Homun Neomacs"))'; then
  exit 0
fi

# The launcher is `neom` since the Neomoon rename; `homun` is the old alias
for cmd in "$HOME/.local/bin/neom" "$HOME/.local/bin/homun"; do
  [ -x "$cmd" ] && exec "$cmd" emacs
done
exec neom emacs
