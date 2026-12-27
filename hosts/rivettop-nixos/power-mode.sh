# The power mode follows the charger: balanced on it, power-saver on battery. udev runs this at every
# word of the charger, a repeated one too, so it acts only when the charger came or went since the last
# time: a mode chosen by hand in between stays until then.
supply=${SUPPLY:-/sys/class/power_supply}
last=${RUNTIME_DIRECTORY:-/run/power-mode}/charger
now=$(cat "$supply/ACAD/online")
[ "$now" = "$(cat "$last" 2>/dev/null || true)" ] && exit 0
if [ "$now" = 1 ]; then mode=balanced; else mode=power-saver; fi
powerprofilesctl set "$mode"
printf '%s\n' "$now" >"$last"
echo "charger $now: $mode"
