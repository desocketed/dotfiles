# Move each named workspace to the monitor workspaces.kdl gives it. niri reads that only when it creates
# a workspace, so the open ones stay where they were after a change. Run by every home switch; without a
# running niri it does nothing. A monitor that is not connected is left alone: niri sees to those.
PATH=$PATH:/run/wrappers/bin:$HOME/.nix-profile/bin:/usr/local/bin:/usr/bin:/run/current-system/sw/bin

# A switch over SSH or from a console has no NIRI_SOCKET
if [ ! -S "${NIRI_SOCKET:-}" ]; then
  NIRI_SOCKET=$(find "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" -maxdepth 1 -name 'niri.*.sock' 2>/dev/null | head -n1) || true
  [ -S "$NIRI_SOCKET" ] || exit 0
  export NIRI_SOCKET
fi
workspaces=$(timeout 5 niri msg --json workspaces 2>/dev/null) || exit 0
outputs=$(timeout 5 niri msg --json outputs 2>/dev/null) || exit 0

awk -F'"' '/^[[:space:]]*workspace "/ { w = $2 } /^[[:space:]]*open-on-output "/ { print w "\t" $2 }' \
  "$HOME/.config/niri/mine/workspaces.kdl" |
  while IFS=$'\t' read -r name target; do
    # A target is a connector, or make, model and serial
    want=$(jq -r --arg t "$target" '.[] | select(.name == $t or "\(.make) \(.model) \(.serial // "Unknown")" == $t) | .name' <<<"$outputs")
    now=$(jq -r --arg n "$name" '.[] | select(.name == $n) | .output // empty' <<<"$workspaces")
    if [ -n "$want" ] && [ -n "$now" ] && [ "$now" != "$want" ]; then
      echo "workspace $name: $now -> $want"
      timeout 5 niri msg action move-workspace-to-monitor --reference "$name" "$want" </dev/null
    fi
  done
