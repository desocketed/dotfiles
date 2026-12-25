# A new terminal in the directory of the focused window: of Emacs the top of the project it shows
# (emacs-dir), of a terminal its own directory, of anything else the home directory.
bin=$HOME/.config/niri/bin
PATH=$PATH:$HOME/.nix-profile/bin   # emacs-dir, and niri where the compositor's PATH lacks it
dir=
win=$(niri msg --json focused-window 2>/dev/null || true)
app=$(jq -r '.app_id // empty' <<<"$win" 2>/dev/null || true)
pid=$(jq -r '.pid // empty' <<<"$win" 2>/dev/null || true)

# One WezTerm process has many windows and panes: it knows which one has the focus
wezterm_dir() {
	export WEZTERM_UNIX_SOCKET=${XDG_RUNTIME_DIR:-}/wezterm/gui-sock-$pid
	pane=$(timeout 0.5 "$bin/wezterm" cli list-clients --format json | jq '.[0].focused_pane_id')
	timeout 0.5 "$bin/wezterm" cli list --format json |
		jq -r --argjson p "$pane" '.[] | select(.pane_id == $p) | .cwd | sub("^file://[^/]*"; "") | @text' |
		python3 -I -c 'import sys, urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()))'
}

if [ -n "$pid" ]; then
	case $app in
	emacs | neomacs*) dir=$(emacs-dir "$pid" || true) ;;
	org.wezfurlong.wezterm) dir=$(wezterm_dir 2>/dev/null || true) ;;
	foot | kitty)
		child=$(pgrep -o -P "$pid" || true)
		[ -z "$child" ] || dir=$(readlink "/proc/$child/cwd" || true)
		;;
	esac
fi
unset WEZTERM_UNIX_SOCKET
[ -n "$dir" ] && [ -d "$dir" ] || dir=$HOME
exec "$bin/wezterm" start --cwd "$dir"
