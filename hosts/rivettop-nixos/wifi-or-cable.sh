# NetworkManager runs this at every link's up and down ($1 the device, $2 the event). Wi-Fi leaves
# the network while a cable is connected and joins again when the last cable goes: with both on the
# one network, name lookups got lost, first in the containers (2026-12-24). Only the devices are
# told, not the Wi-Fi switch, which NetworkManager would remember after a boot without the cable.
case ${2:-} in up | down) ;; *) exit 0 ;; esac
devices=$(nmcli -t -f DEVICE,TYPE,STATE device)
wifi=$(printf '%s\n' "$devices" | sed -n 's/^\([^:]*\):wifi:.*/\1/p')
if printf '%s\n' "$devices" | grep -q '^[^:]*:ethernet:connected$'; then
	for d in $wifi; do
		nmcli device set "$d" autoconnect no
		if printf '%s\n' "$devices" | grep -q "^$d:wifi:connect"; then nmcli --wait 5 device disconnect "$d"; fi
	done
else
	for d in $wifi; do nmcli device set "$d" autoconnect yes; done
fi
exit 0
