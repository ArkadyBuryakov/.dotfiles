# jaeger

AI agents (Claude Code, codex, aider, …) running across all kitty OS windows:
project, git branch, live status, current task and workspace. Click a card to
jump to the agent — workspace, kitty OS window, tab and window. The agent whose
terminal window currently has focus gets a highlighted border.

It is a regular window (class `jaeger`) that lives as a tab of the sidebar
(`quickshell/Sidebar.qml`, `hypr/conf/sidebar.lua`): it docks there as it
opens, wherever it is started from.

Named after the mechs from Pacific Rim: you drift with your agents.

## How it works

- `scan.sh` — enumerates kitty instances from `hyprctl clients -j` (one kitty
  process per OS window), queries each over its remote-control socket
  (`unix:@mykitty-<pid>`), and picks windows whose foreground process is a
  known agent. Status comes from kitty's `program_status` (OSC 7501, emitted
  by Claude Code: `working` = busy, `blocked` = waiting, cleared = idle), with
  the terminal title as fallback (spinner prefix `⠂`/`◑` = busy, `✳` = idle),
  optionally overridden by hook state files.
- `focus.sh [--no-warp] <kitty_pid> <win_id> [hypr_address]` — hides a
  special workspace shown over the target window, focuses the window (to the
  right workspace), then `kitten @ focus-window` to select the exact
  tab/window; `focus_on_activate` makes Hyprland follow. `--no-warp` (used by
  a click in the panel) leaves the cursor where it is.
- `shell.qml` — Quickshell window (`//@ pragma AppId jaeger`): polls
  `scan.sh` every 1.5 s and rescans instantly on Hyprland window/workspace
  events. Closing the window quits it.
- `jaeger.sh [start|stop|restart]` — starts/stops the window. To also bring a
  running one into the sidebar, go through `require("conf/sidebar").summon`
  (what SUPER+Tab and the launcher entry do).
- `goto.sh <n>` — jump to the Nth agent (SUPER+ALT+1…9).
- `claude-hook.sh` — optional Claude Code hook for precise status
  (adds a "waiting for input" state that title parsing can't detect).

## Setup

```sh
sudo pacman -S quickshell
```

- Launcher entry: `applications/org.arkady.jaeger.desktop` (install with
  `applications/desktop_symlinks.sh`), "Jaeger" in rofi.
- `hypr/conf/sidebar.lua`: `jaeger` is in `AUTODOCK`.

## Optional: precise status via Claude Code hooks

Add to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "~/.config/hypr/scripts/jaeger/claude-hook.sh" }] }],
    "Notification":     [{ "hooks": [{ "type": "command", "command": "~/.config/hypr/scripts/jaeger/claude-hook.sh" }] }],
    "Stop":             [{ "hooks": [{ "type": "command", "command": "~/.config/hypr/scripts/jaeger/claude-hook.sh" }] }],
    "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "~/.config/hypr/scripts/jaeger/claude-hook.sh" }] }]
  }
}
```

Card colors: yellow = busy, green = idle, red = waiting for input, gray = unknown.

## Requirements

- kitty with `allow_remote_control socket-only` and `listen_on unix:@mykitty`
- Hyprland with `focus_on_activate` enabled
- `quickshell`, `jq`
