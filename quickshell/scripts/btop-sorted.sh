#!/bin/bash
# Open btop with the process list sorted by the given key: "cpu lazy", "memory", ...
#
# btop has no flag for this, only the proc_sorting setting, so it is started
# on a throwaway copy of the main config with that setting replaced. btop saves
# its state to the config it was started with, which leaves the main one alone.
#
# The copy lives in its own XDG_CONFIG_HOME rather than being passed with -c:
# under -c btop ignores user themes and falls back to the default colors.

sorting="${1:?usage: btop-sorted.sh <proc_sorting value>}"
main_dir="${XDG_CONFIG_HOME:-$HOME/.config}/btop"
xdg="${XDG_RUNTIME_DIR:-/tmp}/btop-${sorting%% *}"
mkdir -p "$xdg/btop"
ln -sfn "$main_dir/themes" "$xdg/btop/themes"

# Without a main config btop starts from its defaults
{ cat "$main_dir/btop.conf" 2>/dev/null || btop --default-config; } |
  sed '/^proc_sorting = /d' >"$xdg/btop/btop.conf"
echo "proc_sorting = \"$sorting\"" >>"$xdg/btop/btop.conf"

XDG_CONFIG_HOME="$xdg" exec btop
