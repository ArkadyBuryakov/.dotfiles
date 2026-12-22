-- ##############################################################################
-- Main configuration file for Hyprland
-- ##############################################################################

require("conf/autostart")
require("conf/visuals")
require("conf/monitors")
require("conf/workspaces")
require("conf/input")
require("conf/sidebar")
require("conf/key_bindings")
require("conf/windows")
require("conf/general")

-- Settings for this machine only, kept out of the repo (gitignored), loaded
-- last so they can add to or override the above
if package.searchpath("local", package.path) then
	require("local")
end
