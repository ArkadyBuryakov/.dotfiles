#!/usr/bin/env bash
#
# Run XDG autostart entries (~/.config/autostart, /etc/xdg/autostart) under
# Hyprland.
#
# systemd-xdg-autostart-generator already turns every entry into an
# app-*@autostart.service unit, honouring Hidden=, TryExec= and (through an
# ExecCondition) OnlyShowIn=/NotShowIn= against XDG_CURRENT_DESKTOP. But the
# xdg-desktop-autostart.target that pulls them in has RefuseManualStart=yes and
# is only started by session managers (GNOME, Plasma, uwsm), so nothing starts
# them here. Start the units the target wants directly.
#
# To keep an entry from starting, override it in ~/.config/autostart with the
# same file name and Hidden=true.

# The units run with the systemd user environment, not Hyprland's: import the
# variables they need. XDG_CURRENT_DESKTOP is also what ExecCondition compares
# OnlyShowIn/NotShowIn against. The hl.env() variables (hypr/conf/visuals.lua)
# are passed on to everything these apps launch; without QT_QPA_PLATFORM, a
# Qt5 app opened from them (e.g. VLC from MEGAsync's file manager) falls back
# to XWayland.
systemctl --user import-environment XDG_CURRENT_DESKTOP WAYLAND_DISPLAY \
  QT_QPA_PLATFORM QT_QPA_PLATFORMTHEME QT_WAYLAND_DISABLE_WINDOWDECORATION \
  HYPRCURSOR_THEME HYPRCURSOR_SIZE XCURSOR_THEME XCURSOR_SIZE

# Regenerate units, so entries added since boot are picked up
systemctl --user daemon-reload

# Tray apps need the StatusNotifierWatcher (Quickshell) to register their icon
for _ in $(seq 30); do
  busctl --user status org.kde.StatusNotifierWatcher >/dev/null 2>&1 && break
  sleep 1
done

wants="${XDG_RUNTIME_DIR:-/run/user/$UID}/systemd/generator.late/xdg-desktop-autostart.target.wants"
units=()
for u in "$wants"/*.service; do
  [[ -e "$u" ]] && units+=("${u##*/}")
done
(( ${#units[@]} )) || exit 0

systemctl --user start --no-block -- "${units[@]}"
