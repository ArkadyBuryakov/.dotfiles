import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Wayland

// System menu: tray apps (StatusNotifierItems such as MEGAsync, Telegram) on
// top, session actions below. Tray row: click activates the app, right click
// opens its own menu.
Module {
    id: root

    readonly property var actions: [
        { icon: "\u{F033E}", text: "Lock", command: "loginctl lock-session" },
        { icon: "\u{F04B2}", text: "Suspend", command: "systemctl suspend" },
        { icon: "\u{F0904}", text: "Hibernate", command: "systemctl hybrid-sleep" },
        { icon: "\u{F0343}", text: "Logout", command: "loginctl terminate-user $USER" },
        { icon: "\u{F0709}", text: "Reboot", command: "systemctl reboot" },
        { icon: "\u{F0425}", text: "Shutdown", command: "systemctl poweroff" },
    ]

    // Referenced here, not only inside the menu, so qs registers the tray
    // watcher at startup and apps can find a tray before the menu is opened.
    readonly property var trayItems: SystemTray.items.values

    function trayTitle(item) {
        // Some apps put status lines in the tooltip ("MEGA 6.7.0\nUp to date")
        return (item.tooltipTitle || item.title || item.id).split("\n")[0];
    }

    // The app's own menu, anchored below this button on the bar. Shown from the
    // bar window, since this popup closes first.
    function showTrayMenu(item) {
        Popups.close();
        const pos = root.mapToItem(null, 0, root.height);
        item.display(root.QsWindow.window, pos.x, pos.y);
    }

    name: "power"
    // Coffee cup while "Keep awake" is on, so it is not left on unnoticed
    text: KeepAwake.enabled ? "\u{F0176}" : "\u{F0906}"

    // One per bar, so the inhibition holds while any monitor is connected
    IdleInhibitor {
        enabled: KeepAwake.enabled
        window: root.QsWindow.window
    }

    menu: ColumnLayout {
        spacing: 2

        Heading {
            visible: root.trayItems.length > 0
            Layout.leftMargin: Theme.padding
            text: "Apps"
        }

        Repeater {
            model: root.trayItems

            Rectangle {
                id: trayRow

                required property SystemTrayItem modelData
                readonly property bool navigable: true

                // As a left click: the app's menu if that is all it has
                function activate() {
                    const item = modelData;
                    if (item.onlyMenu && item.hasMenu) {
                        root.showTrayMenu(item);
                        return;
                    }
                    Popups.close();
                    item.activate();
                }

                Layout.fillWidth: true
                Layout.preferredWidth: 180
                implicitHeight: Theme.rowHeight
                color: Popups.cursor === trayRow ? Theme.accent : "transparent"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.padding
                    anchors.rightMargin: Theme.padding
                    spacing: Theme.padding

                    Item {
                        Layout.preferredWidth: 18
                        Layout.preferredHeight: 18

                        Image {
                            anchors.centerIn: parent
                            width: 16
                            height: 16
                            sourceSize.width: 32
                            sourceSize.height: 32
                            source: trayRow.modelData.icon
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.trayTitle(trayRow.modelData)
                        elide: Text.ElideRight
                    }
                }

                MouseArea {
                    id: trayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onContainsMouseChanged: Popups.hover(trayRow, containsMouse)
                    onClicked: event => {
                        const item = trayRow.modelData;
                        if (event.button === Qt.RightButton) {
                            root.showTrayMenu(item);
                        } else if (event.button === Qt.MiddleButton) {
                            Popups.close();
                            item.secondaryActivate();
                        } else {
                            trayRow.activate();
                        }
                    }
                }
            }
        }

        // Divider in the frame's border style, running across the popup's
        // padding so it meets the border on both sides.
        Item {
            visible: root.trayItems.length > 0
            Layout.fillWidth: true
            Layout.topMargin: 4
            Layout.bottomMargin: 4
            implicitHeight: Theme.borderWidth

            Rectangle {
                x: -Theme.popupPadding
                width: parent.width + 2 * Theme.popupPadding
                height: parent.height
                color: Theme.accent
            }
        }

        // The whole row flips the switch; the menu stays open
        Rectangle {
            id: keepAwakeRow

            readonly property bool navigable: true

            function activate() {
                KeepAwake.enabled = !KeepAwake.enabled;
            }

            Layout.fillWidth: true
            Layout.preferredWidth: 180
            implicitHeight: Theme.rowHeight
            color: Popups.cursor === keepAwakeRow ? Theme.accent : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.padding
                anchors.rightMargin: Theme.padding
                spacing: Theme.padding

                Label {
                    Layout.preferredWidth: 18
                    horizontalAlignment: Text.AlignHCenter
                    text: "\u{F0176}"
                }
                Label {
                    Layout.fillWidth: true
                    text: "Keep awake"
                }
                Toggle {
                    navigable: false
                    checked: KeepAwake.enabled
                }
            }

            // Above the switch, so its own click handler never sees the click
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onContainsMouseChanged: Popups.hover(keepAwakeRow, containsMouse)
                onClicked: keepAwakeRow.activate()
            }
        }

        Repeater {
            model: root.actions

            MenuItem {
                required property var modelData

                Layout.preferredWidth: 180
                icon: modelData.icon
                text: modelData.text
                onClicked: {
                    Popups.close();
                    Quickshell.execDetached(["sh", "-c", modelData.command]);
                }
            }
        }
    }
}
