pragma Singleton

import QtQuick
import Quickshell

// Script-backed module data. Lives in a singleton so each command runs once,
// not once per monitor.
Singleton {
    // Disabled along with their modules in Bar.qml
    // readonly property JsonPoll anki: JsonPoll {
    //     command: [Quickshell.shellPath("scripts/anki-status.sh")]
    //     interval: 300000
    // }

    // readonly property JsonPoll clamav: JsonPoll {
    //     command: [Quickshell.shellPath("scripts/clamav-status.sh")]
    //     interval: 1000
    // }
}
