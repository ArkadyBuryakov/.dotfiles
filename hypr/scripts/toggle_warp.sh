#!/bin/bash
# Connect or disconnect Cloudflare WARP and report the outcome as a notification,
# like toggle_vpn.sh does for NetworkManager profiles. $1 is the label to show.

name="${1:-Cloudflare WARP}"

status() { warp-cli -j --accept-tos status 2>/dev/null | sed -n 's/.*"status": *"\([^"]*\)".*/\1/p'; }

notify() { notify-send -c system -u "$3" -i network-vpn "$1" "$2"; }

if [ "$(status)" = "Disconnected" ]; then
  warp-cli --accept-tos connect >/dev/null || { notify "VPN \"$name\" - INACTIVE" "Unable to activate connection" critical; exit 1; }
  # connect returns at once; wait for the tunnel to come up
  for _ in $(seq 20); do
    [ "$(status)" = "Connected" ] && { notify "VPN \"$name\" - ACTIVE" "Connection was successfully activated" normal; exit 0; }
    sleep 0.5
  done
  notify "VPN \"$name\" - $(status | tr '[:lower:]' '[:upper:]')" "Unable to activate connection" critical
  exit 1
else
  warp-cli --accept-tos disconnect >/dev/null && [ "$(status)" = "Disconnected" ] \
    && notify "VPN \"$name\" - INACTIVE" "Connection was successfully deactivated" normal \
    || { notify "VPN \"$name\" - ACTIVE" "Unable to deactivate connection" critical; exit 1; }
fi
