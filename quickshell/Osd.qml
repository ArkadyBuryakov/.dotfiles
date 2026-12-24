import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// On-screen display for system messages (volume, VPN, switches), at the
// bottom of the monitor that has the focus. There is one, and a new message
// only changes what it says: nothing closes or opens in between. The surface
// keeps its size for the same reason; just the frame in it follows the text.
PanelWindow {
    readonly property var message: Notifications.osd

    // Fixed when it comes up rather than following the focus around
    screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
    Component.onCompleted: screen = screen

    anchors.bottom: true
    margins.bottom: 60
    implicitWidth: 300
    implicitHeight: 160
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-osd"
    // Clicks go through
    mask: Region {}

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: text.implicitHeight + 16
        color: Theme.popupBg
        border.width: Theme.borderWidth
        border.color: message.critical ? Theme.alert : Theme.accent

        // Filled up to the value, if it has one
        Rectangle {
            x: Theme.borderWidth
            y: Theme.borderWidth
            width: (parent.width - 2 * Theme.borderWidth) * Math.max(0, Math.min(100, message.value)) / 100
            height: parent.height - 2 * Theme.borderWidth
            color: Theme.accent
        }

        NotificationText {
            id: text

            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignHCenter
            summary: message.summary
            body: Notifications.rich(message.body)
        }
    }
}
