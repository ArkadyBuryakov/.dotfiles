#!/bin/bash

# jaeger: launcher for the quickshell agent window (class "jaeger"), which the
# sidebar docks as a tab as it opens (hypr/conf/sidebar.lua AUTODOCK).
#
# Usage: jaeger.sh [start|stop|restart]   (default: start)
#   start   - open the window if it is not running
#   stop    - close it
#   restart - stop + start (needed to pick up shell.qml changes)
#
# To bring a running one into the sidebar as well, go through the sidebar:
#   hyprctl eval "require('conf/sidebar').summon('jaeger', '~/.config/hypr/scripts/jaeger/jaeger.sh')"
# (what SUPER+Tab and the launcher entry do).

DIR=$(dirname "$(readlink -f "$0")")
QML="$DIR/shell.qml"

is_running() {
  pgrep -f "quickshell -p $QML" >/dev/null
}

launch() {
  setsid quickshell -p "$QML" >/dev/null 2>&1 &
}

case "${1:-start}" in
start)
  is_running || launch
  ;;
stop)
  pkill -f "quickshell -p $QML"
  ;;
restart)
  pkill -f "quickshell -p $QML"
  launch
  ;;
*)
  echo "Usage: $0 [start|stop|restart]"
  exit 1
  ;;
esac
