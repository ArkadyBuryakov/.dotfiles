import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// Notifications as they come in, stacked in the bottom right corner of the
// monitor that has the focus, the newest at the bottom. Click for the action,
// middle click to dismiss, right click to put all of them away (they stay in
// the center).
//
// The surface spans the height of the monitor and never changes size, so
// that nothing jumps as popups come and go; only the cards take the mouse.
PanelWindow {
    id: window

    // Fixed when the first popup comes up rather than following the focus
    screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
    Component.onCompleted: screen = screen

    anchors {
        top: true
        bottom: true
        right: true
    }
    implicitWidth: 340
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-notifications"
    mask: Region {
        item: stack
    }

    Column {
        id: stack

        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 14
        anchors.bottomMargin: 14
        width: 300
        spacing: 4

        Repeater {
            model: ScriptModel {
                values: Notifications.popups
            }

            delegate: Rectangle {
                id: card

                required property var modelData

                width: stack.width
                height: Math.max(text.implicitHeight, image.visible ? image.height : 0) + 16
                color: Theme.popupBg
                border.width: Theme.borderWidth
                border.color: modelData.critical ? Theme.alert : Theme.accent

                Rectangle {
                    x: Theme.borderWidth
                    y: Theme.borderWidth
                    width: (parent.width - 2 * Theme.borderWidth) * Math.max(0, Math.min(100, card.modelData.value)) / 100
                    height: parent.height - 2 * Theme.borderWidth
                    color: Theme.accent
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: card.modelData.held = containsMouse
                    onClicked: event => {
                        if (event.button === Qt.RightButton)
                            Notifications.hidePopups();
                        else if (event.button === Qt.MiddleButton)
                            Notifications.dismiss(card.modelData);
                        else
                            Notifications.activate(card.modelData);
                    }
                }

                Image {
                    id: image

                    // Never blown up
                    readonly property real shrink: Math.min(1, 64 / Math.max(implicitWidth, implicitHeight, 1))
                    readonly property bool themed: source.toString().startsWith("image://icon/")

                    x: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: implicitWidth * shrink
                    height: implicitHeight * shrink
                    visible: status === Image.Ready
                    source: Notifications.picture(card.modelData)
                    // Theme icons have no size of their own
                    sourceSize: themed ? Qt.size(64, 64) : undefined
                    mipmap: true
                }

                NotificationText {
                    id: text

                    anchors.left: parent.left
                    anchors.leftMargin: image.visible ? 8 + image.width + 6 : 8
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    summary: card.modelData.summary
                    body: Notifications.rich(card.modelData.body)
                }
            }
        }
    }
}
