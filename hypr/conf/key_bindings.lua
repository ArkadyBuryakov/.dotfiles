-- ##############################################################################
-- Hotkeys
-- ##############################################################################

local roles = require("conf/roles")
local sidebar = require("conf/sidebar")
local workspaces = require("conf/workspaces")

local mainMod = "SUPER"

-- Default programs
local terminal = "kitty"
local fileManager = "kitty yazi"
local guiFileManager = "nautilus --new-window"
local menu = "rofi"

-- A window docked as a sidebar stays put: binds that would move or resize it
-- do nothing while it is focused (see conf/sidebar.lua)
local unless_docked = sidebar.unless_docked

-- Equivalent of the old `bindp`: bypasses app requests to inhibit keybinds
local function bindp(keys, dispatcher, opts)
	opts = opts or {}
	opts.dont_inhibit = true
	return hl.bind(keys, dispatcher, opts)
end

-- Example binds, see https://wiki.hypr.land/Configuring/Basics/Binds/ for more
bindp(mainMod .. " + T", hl.dsp.exec_cmd(terminal))
bindp(mainMod .. " + Q", hl.dsp.window.close())
bindp(mainMod .. " + SHIFT + F", hl.dsp.exec_cmd(fileManager))
bindp(mainMod .. " + F", hl.dsp.exec_cmd(guiFileManager))
bindp(mainMod .. " + B", hl.dsp.exec_cmd("zen-browser"))
bindp(mainMod .. " + SHIFT + B", hl.dsp.exec_cmd("zen-browser --private-window"))
bindp(mainMod .. " + ALT + B", hl.dsp.exec_cmd("chromium"))
-- Markdown previewer, starts with its project / file selector (bin/mdpreview)
bindp(mainMod .. " + M", hl.dsp.exec_cmd("mdpreview"))
-- Hands off to the running 1Password (started from XDG autostart)
bindp(mainMod .. " + slash", hl.dsp.exec_cmd("1password --quick-access"))
bindp(mainMod .. " + escape", hl.dsp.exec_cmd("loginctl lock-session"))
-- Power menu, driven by the keyboard while open (quickshell/Popups.qml)
bindp(mainMod .. " + SHIFT + escape", hl.dsp.exec_cmd("qs ipc call bar toggle power"))
-- No idle lock / screen off / suspend, lid close ignored (quickshell/KeepAwake.qml)
bindp(mainMod .. " + ALT + escape", hl.dsp.exec_cmd("qs ipc call keepawake toggle"))
bindp(mainMod .. " + V", hl.dsp.window.float({ action = "toggle" }))
bindp(mainMod .. " + SHIFT + V", unless_docked(hl.dsp.window.pin()))
-- SUPER + Tab or backslash opens / closes the sidebar, on the side it was last
-- on, as the key is let go. Held down, SUPER + left/h and right/l move its
-- inner edge instead of the focus (a right sidebar grows to the left, a left
-- one shrinks; see focus below), and letting go leaves it as it is.
-- SUPER + SHIFT + backslash puts the focused window into it / takes it out
-- (quickshell/Sidebar.qml)
-- No submap: Hyprland skips a release bind of another submap than the press
-- was in. The release binds pass the key on, or apps would never see Tab let go.
local SIDEBAR_STEP = 40
-- Tab / backslash is held down; resized: the edge moved meanwhile
local sidebar_held, sidebar_resized = false, false

local function sidebar_hold()
	sidebar_held, sidebar_resized = true, false
end

local function sidebar_release()
	if not sidebar_held then
		return
	end
	sidebar_held = false
	if not sidebar_resized then
		sidebar.toggle()
	end
end

for _, key in ipairs({ "Tab", "backslash" }) do
	bindp(mainMod .. " + " .. key, sidebar_hold)
	-- Let go with SUPER still down, or after it
	bindp(mainMod .. " + " .. key, sidebar_release, { release = true, non_consuming = true })
	bindp(key, sidebar_release, { release = true, ignore_mods = true, non_consuming = true })
end
bindp(mainMod .. " + SHIFT + backslash", sidebar.toggle_window)
bindp(
	-- By keycode: the SUPER_L keysym no longer matches (Hyprland 0.57.2)
	mainMod .. " + code:133",
	hl.dsp.exec_cmd("pkill " .. menu .. " || { ~/.config/rofi/scan-projects.sh; " .. menu .. " -show drun; }"),
	{ release = true }
)
-- bindp(mainMod .. " + W", hl.dsp.layout("togglesplit")) -- dwindle
bindp(mainMod .. " + G", function()
	hl.dispatch(hl.dsp.group.toggle())
	workspaces.refresh_smart_gaps()
end)
bindp(mainMod .. " + SHIFT + G", hl.dsp.group.lock({ action = "toggle" }))
-- Also steps through the tabs of the sidebar
bindp(mainMod .. " + bracketleft", function()
	sidebar.cycle(-1)
end)
bindp(mainMod .. " + bracketright", function()
	sidebar.cycle(1)
end)
-- Also moves the current tab of the sidebar along its tabs
bindp(mainMod .. " + SHIFT + bracketleft", function()
	sidebar.shift(-1)
end)
bindp(mainMod .. " + SHIFT + bracketright", function()
	sidebar.shift(1)
end)
bindp("f11", hl.dsp.window.fullscreen())
bindp(mainMod .. " + R", function()
	roles.reassign_workspaces()
end)
bindp(mainMod .. " + N", hl.dsp.exec_cmd('~/.config/hypr/scripts/toggle_vpn.sh "Personal DE"'))
bindp(mainMod .. " + SHIFT + N", hl.dsp.exec_cmd('~/.config/hypr/scripts/toggle_vpn.sh "Personal RU"'))
bindp(mainMod .. " + D", hl.dsp.exec_cmd("qs ipc call notifications toggleDnd"))
bindp(mainMod .. " + SHIFT + D", hl.dsp.exec_cmd("qs ipc call notifications hidePopups"))
for i = 1, 9 do
	bindp(mainMod .. " + ALT + " .. i, hl.dsp.exec_cmd("~/.config/hypr/scripts/jaeger/goto.sh " .. i))
end

-- Screenshots and screencasts
-- Area captures go through the vendored grimblast-sharp: stock `grim -g` blurs
-- free-region shots on fractionally scaled outputs (crops from the raw buffer
-- instead). Window/output captures are already pixel-perfect with stock grimblast.
-- Every capture is `copysave`: copied to the clipboard AND written to $shotDir.
local shotDir = "$HOME/Pictures/Screenshots"
local shot = "mkdir -p " .. shotDir .. " && XDG_SCREENSHOTS_DIR=" .. shotDir .. " "
bindp("Print", hl.dsp.exec_cmd(shot .. "~/.config/hypr/scripts/grimblast-sharp --notify --freeze copysave area"))
bindp("SHIFT + Print", hl.dsp.exec_cmd(shot .. "grimblast --notify --cursor copysave output"))
bindp(
	mainMod .. " + P",
	hl.dsp.exec_cmd(shot .. "~/.config/hypr/scripts/grimblast-sharp --notify --freeze copysave area")
)
bindp(mainMod .. " + CTRL + P", hl.dsp.exec_cmd(shot .. "grimblast --notify --cursor copysave active"))
bindp(mainMod .. " + SHIFT + P", hl.dsp.exec_cmd(shot .. "grimblast --notify --cursor copysave output"))
bindp(mainMod .. " + ALT + P", hl.dsp.exec_cmd("pkill kooha || kooha"))
bindp(mainMod .. " + A", hl.dsp.exec_cmd("pkill swappy || ~/.config/hypr/scripts/image-annotation.sh"))

-- Special Keys
bindp("xf86monbrightnessup", function()
	hl.dispatch(hl.dsp.dpms({ action = "enable" }))
	hl.dispatch(hl.dsp.exec_cmd("brightnessctl set 10%+"))
end)
bindp("xf86monbrightnessdown", hl.dsp.exec_cmd("brightnessctl set 10%-"))
bindp("code:123", hl.dsp.exec_cmd("~/.config/hypr/scripts/volume.sh up"), { locked = true, repeating = true })
bindp("code:122", hl.dsp.exec_cmd("~/.config/hypr/scripts/volume.sh down"), { locked = true, repeating = true })
bindp("xf86audiomute", hl.dsp.exec_cmd("~/.config/hypr/scripts/volume.sh toggle"), { locked = true })
bindp("xf86audiomicmute", hl.dsp.exec_cmd("~/.config/hypr/scripts/volume.sh mic"), { locked = true })
-- Media keys (keyboard and Bluetooth headsets via AVRCP); locked so they keep
-- working on the lock screen
bindp("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
bindp("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
bindp("XF86AudioStop", hl.dsp.exec_cmd("playerctl stop"), { locked = true })
bindp("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
bindp("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
-- The same from the keyboard: SUPER + ALT + arrows / hjkl, space plays / pauses
local volume = "~/.config/hypr/scripts/volume.sh "
for _, key in ipairs({ "left", "h" }) do
	bindp(mainMod .. " + ALT + " .. key, hl.dsp.exec_cmd("playerctl previous"), { locked = true })
end
for _, key in ipairs({ "right", "l" }) do
	bindp(mainMod .. " + ALT + " .. key, hl.dsp.exec_cmd("playerctl next"), { locked = true })
end
for _, key in ipairs({ "up", "k" }) do
	bindp(mainMod .. " + ALT + " .. key, hl.dsp.exec_cmd(volume .. "up"), { locked = true, repeating = true })
end
for _, key in ipairs({ "down", "j" }) do
	bindp(mainMod .. " + ALT + " .. key, hl.dsp.exec_cmd(volume .. "down"), { locked = true, repeating = true })
end
bindp(mainMod .. " + ALT + space", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
bindp(mainMod .. " + SHIFT + f23", hl.dsp.exec_cmd('zen-browser --new-window "https://claude.ai/new"'))

-- Move focus with mainMod + arrow keys
-- Goes through conf/sidebar.lua so that a docked window can be reached too
-- With SUPER + Tab / backslash held, left and right move the sidebar edge
local function focus(direction)
	local dx = ({ left = -SIDEBAR_STEP, right = SIDEBAR_STEP })[direction]
	return function()
		if sidebar_held and dx then
			sidebar_resized = true
			sidebar.nudge(dx)
		else
			sidebar.focus(direction)
		end
	end
end
-- Moving goes through it as well: towards the sidebar from the outermost
-- position takes a window into it, the other way takes it out
local function move(direction)
	return function()
		sidebar.move(direction)
	end
end
bindp(mainMod .. " + h", focus("left"))
bindp(mainMod .. " + l", focus("right"))
bindp(mainMod .. " + k", focus("up"))
bindp(mainMod .. " + j", focus("down"))
bindp(mainMod .. " + SHIFT + h", move("left"))
bindp(mainMod .. " + SHIFT + l", move("right"))
bindp(mainMod .. " + SHIFT + k", move("up"))
bindp(mainMod .. " + SHIFT + j", move("down"))
bindp(mainMod .. " + left", focus("left"))
bindp(mainMod .. " + right", focus("right"))
bindp(mainMod .. " + up", focus("up"))
bindp(mainMod .. " + down", focus("down"))
bindp(mainMod .. " + SHIFT + left", move("left"))
bindp(mainMod .. " + SHIFT + right", move("right"))
bindp(mainMod .. " + SHIFT + up", move("up"))
bindp(mainMod .. " + SHIFT + down", move("down"))

-- Switch workspaces with mainMod + [1-9]
-- Move active window to a workspace with mainMod + SHIFT + [1-9]
local navigate = "~/.config/hypr/scripts/navigate.sh"
for i = 1, 9 do
	bindp(mainMod .. " + " .. i, hl.dsp.exec_cmd(navigate .. " workspace " .. i .. " false"))
	bindp(mainMod .. " + CTRL + " .. i, hl.dsp.exec_cmd(navigate .. " workspace " .. i .. " true"))
	bindp(mainMod .. " + SHIFT + " .. i, unless_docked(hl.dsp.exec_cmd(navigate .. " movetoworkspace " .. i .. " false")))
	bindp(mainMod .. " + CTRL + SHIFT + " .. i, unless_docked(hl.dsp.exec_cmd(navigate .. " movetoworkspace " .. i .. " true")))
end

bindp(mainMod .. " + 0", hl.dsp.exec_cmd('notify-send "Copied hex value: $(hyprpicker -a)"'))
-- Workspace 10 is the projector (conf/roles.lua): send a window there without
-- following it, or jump there
bindp(mainMod .. " + SHIFT + 0", unless_docked(hl.dsp.window.move({ workspace = 10, follow = false })))
bindp(mainMod .. " + CTRL + 0", hl.dsp.focus({ workspace = 10 }))

-- Special workspaces
bindp(mainMod .. " + S", hl.dsp.workspace.toggle_special("magic"))
bindp(mainMod .. " + SHIFT + S", unless_docked(hl.dsp.window.move({ workspace = "special:magic" })))
bindp(mainMod .. " + C", hl.dsp.workspace.toggle_special("config"))
bindp(mainMod .. " + SHIFT + C", unless_docked(hl.dsp.window.move({ workspace = "special:config" })))

-- Scroll through existing workspaces
-- A docked window moves its sidebar to that side of the monitor instead
local function to_workspace(side, offset)
	return sidebar.to_side(side, hl.dsp.window.move({ workspace = offset }))
end
bindp(mainMod .. " + CTRL + l", hl.dsp.focus({ workspace = "+1" }))
bindp(mainMod .. " + CTRL + h", hl.dsp.focus({ workspace = "-1" }))
bindp(mainMod .. " + CTRL + SHIFT + l", to_workspace("right", "+1"))
bindp(mainMod .. " + CTRL + SHIFT + h", to_workspace("left", "-1"))
bindp(mainMod .. " + CTRL + right", hl.dsp.focus({ workspace = "+1" }))
bindp(mainMod .. " + CTRL + left", hl.dsp.focus({ workspace = "-1" }))
bindp(mainMod .. " + CTRL + SHIFT + right", to_workspace("right", "+1"))
bindp(mainMod .. " + CTRL + SHIFT + left", to_workspace("left", "-1"))

-- Scroll through existing monitors
-- A docked window moves into the sidebar of the other monitor
local function to_monitor(offset)
	return function()
		sidebar.move_to_monitor(offset)
	end
end
bindp(mainMod .. " + CTRL + k", hl.dsp.focus({ monitor = "+1" }))
bindp(mainMod .. " + CTRL + j", hl.dsp.focus({ monitor = "-1" }))
bindp(mainMod .. " + CTRL + SHIFT + k", to_monitor(1))
bindp(mainMod .. " + CTRL + SHIFT + j", to_monitor(-1))
bindp(mainMod .. " + CTRL + up", hl.dsp.focus({ monitor = "+1" }))
bindp(mainMod .. " + CTRL + down", hl.dsp.focus({ monitor = "-1" }))
bindp(mainMod .. " + CTRL + SHIFT + up", to_monitor(1))
bindp(mainMod .. " + CTRL + SHIFT + down", to_monitor(-1))

-- Move/resize windows with mainMod + LMB/RMB and dragging
-- Dropped on an open sidebar a window goes into it, and a docked one dragged
-- out leaves it
bindp(mainMod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
bindp(mainMod .. " + mouse:272", sidebar.grab)
-- Whatever is held by then: the button may well outlast the modifier
bindp("mouse:272", sidebar.drop, { release = true, ignore_mods = true, non_consuming = true })
bindp(mainMod .. " + ALT + mouse:272", unless_docked(hl.dsp.window.resize()), { mouse = true })
