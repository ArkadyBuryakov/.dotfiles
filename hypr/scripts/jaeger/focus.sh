#!/bin/bash

# jaeger: navigate to an agent — switch hyprland workspace, focus the kitty
# os window, select its tab and activate the kitty window running the agent.
#
# Usage: focus.sh [--no-warp] <kitty_pid> <kitty_window_id> [hypr_address]
#        focus.sh [--no-warp] --window <hypr_address>
#
# --window only goes to a Hyprland window, of any app (quickshell/scripts/notification-click.sh).
# --no-warp leaves the cursor where it is (a click in the panel) instead of
# moving it to the agent's window.

no_warp=false
if [ "$1" = "--no-warp" ]; then
  no_warp=true
  shift
fi

if [ "$#" -lt 2 ]; then
  echo "Usage: $0 [--no-warp] <kitty_pid> <kitty_window_id> [hypr_address]"
  echo "       $0 [--no-warp] --window <hypr_address>"
  exit 1
fi

if [ "$1" = "--window" ]; then
  kitty_pid=
  win_id=
  hypr_address="$2"
else
  kitty_pid="$1"
  win_id="$2"
  hypr_address="$3"
fi

if $no_warp; then
  # Only for this jump: the cursor still follows focus everywhere else. Kept
  # on a little after kitty's request to be focused, which warps as well.
  saved=$(hyprctl -j getoption cursor:no_warps | jq -r .bool)
  hyprctl eval 'hl.config({ cursor = { no_warps = true } })' >/dev/null
  trap 'sleep 0.3; hyprctl eval "hl.config({ cursor = { no_warps = $saved } })" >/dev/null' EXIT
fi

# Get to the right workspace first (handles special workspaces deterministically)
if [ -n "$hypr_address" ]; then
  # Focusing a window on the regular workspace under an open special one
  # leaves the special on top (Hyprland only switches workspace when the
  # target is on neither), so hide that special first
  read -r monitor special < <(
    jq -rn --arg a "$hypr_address" \
      --argjson clients "$(hyprctl -j clients)" --argjson monitors "$(hyprctl -j monitors)" '
      ($clients[] | select(.address == $a and (.workspace.name | startswith("special:") | not))) as $w
      | $monitors[] | select(.id == $w.monitor and .specialWorkspace.name != "")
      | "\(.name) \(.specialWorkspace.name | ltrimstr("special:"))"'
  )
  if [ -n "$special" ]; then
    hyprctl dispatch "hl.dsp.focus({ monitor = \"$monitor\" })" >/dev/null
    hyprctl dispatch "hl.dsp.workspace.toggle_special(\"$special\")" >/dev/null
  fi
  hyprctl dispatch "hl.dsp.focus({ window = \"address:$hypr_address\" })" >/dev/null
fi

[ -n "$kitty_pid" ] || exit 0

# Focus the exact kitty window: selects tab + window and activates the os
# window; focus_on_activate makes hyprland follow if the address above was
# a different os window of the same kitty instance.
kitten @ --to "unix:@mykitty-$kitty_pid" focus-window --match "id:$win_id"
