#!/usr/bin/env bash
# The remembered sink appears while the daemon still writes the stand-in's name to the loopbacks'
# streams: the events of those writes come after the ones for the remembered sink, and are not moves
# in a mixer (it went back and forth hundreds of times a second, 2026-12-24). A private PipeWire,
# as in route.sh. Run: nix shell nixpkgs#pipewire nixpkgs#wireplumber -c tests/echo.sh
set -eu
daemon=$(realpath "${1:-target/debug/novamix-daemon}")
dir=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null; echo "logs: $dir"' EXIT
export XDG_CONFIG_HOME=$dir/config XDG_DATA_HOME=$dir/data XDG_STATE_HOME=$dir/state
export XDG_RUNTIME_DIR=$dir/run DBUS_SESSION_BUS_ADDRESS=disabled:
mkdir -m 700 "$XDG_RUNTIME_DIR"
mkdir -p "$XDG_CONFIG_HOME/pipewire/pipewire.conf.d" "$XDG_STATE_HOME/novamix" "$dir/slow"
echo 'context.objects = [ { factory = adapter args = { factory.name = support.null-audio-sink node.name = "standin" media.class = Audio/Sink audio.position = [ FL FR ] priority.session = 1000 } } ]' \
	> "$XDG_CONFIG_HOME/pipewire/pipewire.conf.d/sinks.conf"
echo headset > "$XDG_STATE_HOME/novamix/upstream"
# Slow writes, so that the sink appears during them every time; no default sink yet, as at login
printf '#!/bin/sh\nsleep 0.2\nexec %s "$@"\n' "$(command -v pw-metadata)" > "$dir/slow/pw-metadata"
printf '#!/bin/sh\nexit 3\n' > "$dir/slow/wpctl"
chmod +x "$dir"/slow/*

pipewire > "$dir/pw.log" 2>&1 &
sleep 1
wireplumber > "$dir/wp.log" 2>&1 &
sleep 2
PATH=$dir/slow:$PATH "$daemon" > "$dir/daemon.log" 2>&1 &
for _ in $(seq 50); do grep -q "set property.*target" "$dir/daemon.log" && break; sleep 0.1; done
pw-loopback -n late --capture-props='media.class=Audio/Sink node.name=headset priority.session=2000' -P standin > "$dir/late.log" 2>&1 &
sleep 8

grep -q "upstream is standin" "$dir/daemon.log" || { echo "FAIL it did not start on the stand-in"; exit 1; }
grep -q "the remembered sink headset is back" "$dir/daemon.log" || { echo "FAIL the headset was not seen to come back"; exit 1; }
moves=$(grep -c "upstream set from the mixer" "$dir/daemon.log" || true)
[ "$moves" = 0 ] || { echo "FAIL $moves moves that nobody made"; exit 1; }
[ "$(cat "$XDG_STATE_HOME/novamix/upstream")" = headset ] || { echo "FAIL the remembered sink was changed"; exit 1; }
echo "ok   the daemon's own late events move nothing"
