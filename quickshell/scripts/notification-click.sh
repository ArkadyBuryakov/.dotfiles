#!/usr/bin/env bash
#
# What a click on a notification does beyond invoking its action (see activate
# in Notifications.qml). <details> is JSON: app, entry (desktop entry), icon,
# summary, body.
#
# notification-click.sh window <details>
#   Its app no longer knows of it (qs was restarted since): go to the window
#   it came from.
# notification-click.sh after-action <details> <active window>
#   Its default action was just invoked. Apps cannot always raise their window
#   on their own: if the focus is still where it was a moment later, on a
#   window that is not the app's, go to the app's window.
# notification-click.sh file <details>
#   It has no action: reveal the file or directory it refers to, if any,
#   selected, in the file manager. Looked up in the body first (e.g. "... saved
#   to /path/shot.png"), then in the icon, which screenshot tools set to the
#   image itself. Icons are only trusted under $HOME outside dot-directories,
#   so app icons and cached avatars (/usr/share, ~/.cache, /tmp) don't count as
#   "files".

mode="${1:?usage: notification-click.sh window|after-action|file <details>}"
n="${2:?no details}"
before="${3#0x}"

JAEGER="$HOME/.config/hypr/scripts/jaeger"

field() { jq -r --arg f "$1" '.[$f] // ""' <<<"$n"; }

# Focus the window a notification came from:
# - Claude Code ("Claude Code · <task>", the task cut short with an ellipsis):
#   the kitty window and tab of the agent on that task. Not just any kitty
#   window if it is gone.
# - A web app or site (Chromium puts its host first in the body): the app
#   window of that host.
# - Otherwise the app's window, the last one used if it has several; an app
#   without one (closed to the tray) is launched, which brings it up.
go_to_window() {
  local summary app entry agent address
  summary="$(field summary)"
  app="$(field app)"
  entry="$(field entry)"

  if [[ "$summary" == "Claude Code"* ]]; then
    agent="$("$JAEGER/scan.sh" | jq -r --arg s "$summary" '
      ($s | ltrimstr("Claude Code") | ltrimstr(" · ")) as $task
      | ($task | rtrimstr("…")) as $start
      | map(select(.agent == "claude"))
      | (if $task == "" then map(select(.task == ""))
         elif $task == $start then map(select(.task == $task))
         else map(select(.task | startswith($start))) end)
      | first // empty
      | "\(.kitty_pid) \(.kitty_win_id) \(.hypr_address // "")"')"
    [[ -n "$agent" ]] || return 1
    # shellcheck disable=SC2086 # three words
    "$JAEGER/focus.sh" --no-warp $agent
    return 0
  fi

  local host file dir wmclass=
  host="$(field body | sed -e 's/<[^>]*>//g' | head -n 1 | grep -oE '^[a-z0-9.-]+\.[a-z0-9.-]+$')"
  if [[ -n "$entry" ]]; then
    for dir in "${XDG_DATA_HOME:-$HOME/.local/share}" /usr/local/share /usr/share; do
      file="$dir/applications/$entry.desktop"
      [[ -f "$file" ]] || continue
      wmclass="$(sed -n 's/^StartupWMClass=//p' "$file" | head -n 1)"
      break
    done
  fi

  address="$(hyprctl clients -j | jq -r \
    --arg host "$host" --arg entry "$entry" --arg app "$app" --arg wmclass "$wmclass" '
    ([$entry, $wmclass, $app] | map(select(. != "") | ascii_downcase)) as $names
    | sort_by(.focusHistoryID)
    | (map(select($host != "" and (.class | startswith("chrome-" + $host + "__"))))
       + map(select((.class, .initialClass | ascii_downcase) as $c | $names | index($c))))
    | first | .address // empty')"
  if [[ -n "$address" ]]; then
    "$JAEGER/focus.sh" --no-warp --window "$address"
  elif [[ -n "$launch" && -n "$entry" && "$entry" != kitty ]]; then
    gtk-launch "$entry" >/dev/null 2>&1
  else
    return 1
  fi
}

case "$mode" in
window)
  launch=1
  go_to_window || notify-send -c system "Could not find its window"
  exit 0
  ;;
after-action)
  # kitty raises the right one of its windows itself
  [[ "$(field entry)" == kitty ]] && exit 0
  sleep 0.6
  active="$(hyprctl activewindow -j | jq -r '.address // ""')"
  [[ -n "$before" && "${active#0x}" == "$before" ]] || exit 0
  launch=
  go_to_window
  exit 0
  ;;
esac

# Strip markup/entities and pull out absolute or ~/ paths (optionally file://).
# Paths may contain spaces, so each match runs to the end of the line and is
# then shortened word by word until it names something that exists.
candidates() {
  local p
  jq -r '.body // ""' <<<"$n" |
    sed -e 's/<[^>]*>/ /g' -e 's/&amp;/\&/g' -e 's/&lt;/</g' -e 's/&gt;/>/g' |
    grep -oE '(file://)?(~|/)[^"'"'"'<>]+' |
    sed -e 's|^file://||' -e "s|^~|$HOME|" |
    while IFS= read -r p; do
      while :; do
        p="$(sed -e 's/[[:space:].,;:!?)]*$//' <<<"$p")"
        [[ -e "$p" ]] && { printf '%s\n' "$p"; break; }
        [[ "$p" == *[[:space:]]* ]] || break
        p="${p% *}"
      done
    done

  local icon
  icon="$(jq -r '.icon // ""' <<<"$n")"
  icon="${icon#file://}"
  [[ "$icon" == "$HOME"/* && "$icon" != "$HOME"/.* ]] && printf '%s\n' "$icon"
}

while IFS= read -r path; do
  [[ -e "$path" ]] || continue
  # in a new window (FileManager1.ShowItems would add a tab to an open one)
  reveal "$path" &
  exit 0
done < <(candidates)
