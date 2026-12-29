#!/usr/bin/env bash
#
# Switch to the window of a process, wherever it is: focus.sh <pid>
# A page cannot raise its own window, so the window manager is asked:
# Hyprland or Plasma 6 (KWin). Does nothing under any other.

pid="${1:?usage: focus.sh <pid>}"
[[ "$pid" =~ ^[0-9]+$ ]] || exit 1

if [[ -n "$HYPRLAND_INSTANCE_SIGNATURE" ]]; then
  address="$(hyprctl clients -j | jq -r --argjson pid "$pid" 'map(select(.pid == $pid)) | first | .address // empty')"
  [[ -n "$address" ]] && exec ~/.config/hypr/scripts/jaeger/focus.sh --window "$address"
elif [[ "$XDG_CURRENT_DESKTOP" == *KDE* ]]; then
  # KWin only does this from a script of its own, loaded over D-Bus. Setting
  # activeWindow also switches the virtual desktop and unminimizes.
  name="mdpreview-focus-$$"
  script="$(mktemp --suffix=.js)"
  scripting=(busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting)
  trap '"${scripting[@]}" unloadScript s "$name" >/dev/null 2>&1; rm -f "$script"' EXIT
  cat >"$script" <<JS
const target = workspace.windowList().find(w => w.pid === $pid && w.normalWindow);
if (target)
    workspace.activeWindow = target;
JS
  # Answers "i <id>"
  read -r _ id < <("${scripting[@]}" loadScript ss "$script" "$name")
  [[ "$id" =~ ^[0-9]+$ ]] || exit 1
  busctl --user call org.kde.KWin "/Scripting/Script$id" org.kde.kwin.Script run >/dev/null
fi
