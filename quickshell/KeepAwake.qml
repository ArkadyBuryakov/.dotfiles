pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// "Keep awake" switch from the power menu. Idle timers (hypridle's lock,
// screen off and suspend) are held off by an IdleInhibitor in each bar's
// Power module; closing the lid is held off here by a logind inhibitor lock
// for as long as systemd-inhibit runs. Resets to off when qs restarts.
// Hotkey: `qs ipc call keepawake toggle` (hypr/conf/key_bindings.lua).
Singleton {
    id: root

    property bool enabled: false

    onEnabledChanged: Quickshell.execDetached(["notify-send", "-c", "system", enabled ? "\u{F0176}  Keep awake: ON" : "\u{F04B2}  Keep awake: OFF"])

    IpcHandler {
        target: "keepawake"

        function toggle(): void {
            root.enabled = !root.enabled;
        }
    }

    // Holds the lock on `cat` reading a pipe from qs rather than on `sleep
    // infinity`: if qs dies (crash, restart) the pipe closes, cat exits and
    // the lock goes with it instead of outliving qs as an orphan.
    Process {
        running: root.enabled
        stdinEnabled: true
        command: ["systemd-inhibit", "--what=handle-lid-switch", "--who=quickshell", "--why=Keep awake", "--mode=block", "cat"]
    }
}
