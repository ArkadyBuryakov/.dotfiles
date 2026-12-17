import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Wayland

// System menu: toggles and shortcuts (Keep awake, Notifications, Agents) on
// top, tray apps (StatusNotifierItems such as MEGAsync, Telegram) below them,
// session actions at the bottom. Tray row: click activates the app, middle click
// is its secondary action, right click (or Menu / Shift+Enter) opens the
// app's own menu in a popup to the left of this one.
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

    // App menu on display, as a stack: [{ title, menu }], submenus on top
    property var trayMenus: []
    readonly property var trayMenu: trayMenus.length > 0 ? trayMenus[trayMenus.length - 1] : null
    // Tray row the app menu belongs to; the popup lines up with it
    property Item trayRow: null

    function trayTitle(item) {
        // Some apps put status lines in the tooltip ("MEGA 6.7.0\nUp to date")
        return (item.tooltipTitle || item.title || item.id).split("\n")[0];
    }

    function openTrayMenu(item, row) {
        if (!item.hasMenu)
            return;
        trayRow = row;
        trayMenus = [{ title: trayTitle(item), menu: item.menu }];
    }

    // Back out of a submenu, or close the app menu and put the keyboard
    // cursor back on its tray row
    function trayBack() {
        if (trayMenus.length > 1) {
            trayMenus = trayMenus.slice(0, -1);
            return;
        }
        trayMenus = [];
        Popups.cursor = trayRow;
    }

    name: "power"
    // Coffee cup while "Keep awake" is on, so it is not left on unnoticed
    text: KeepAwake.enabled ? "\u{F0176}" : "\u{F0906}"

    subMenuItem: trayPopup.item
    extraGrabWindows: [trayPopup]
    extraFocused: trayPopup.focused

    onMenuOpenChanged: {
        if (!menuOpen)
            trayMenus = [];
    }

    // One per bar, so the inhibition holds while any monitor is connected
    IdleInhibitor {
        enabled: KeepAwake.enabled
        window: root.QsWindow.window
    }

    // Divider in the frame's border style, running across the popup's
    // padding so it meets the border on both sides.
    component Divider: Item {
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

    menu: ColumnLayout {
        spacing: 2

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

        MenuItem {
            Layout.preferredWidth: 180
            icon: Notifications.dnd ? "\u{F009B}" : "\u{F009A}"
            text: "Notifications"
            detail: Notifications.items.length || ""
            onClicked: {
                Popups.close();
                Notifications.open();
            }
        }

        MenuItem {
            Layout.preferredWidth: 180
            icon: "\u{F1897}"
            text: "Agents"
            onClicked: {
                Popups.close();
                Quickshell.execDetached(["hyprctl", "eval", "require('conf/sidebar').summon('jaeger', '~/.config/hypr/scripts/jaeger/jaeger.sh')"]);
            }
        }

        Divider {}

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
                        root.openTrayMenu(item, trayRow);
                        return;
                    }
                    Popups.close();
                    item.activate();
                }

                // As a right click (Popups.key: Menu, Shift+Enter)
                function secondary() {
                    root.openTrayMenu(modelData, trayRow);
                }

                Layout.fillWidth: true
                Layout.preferredWidth: 180
                implicitHeight: Theme.rowHeight
                color: Popups.cursor === trayRow || root.trayRow === trayRow && root.trayMenu ? Theme.accent : "transparent"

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
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onContainsMouseChanged: Popups.hover(trayRow, containsMouse)
                    onClicked: event => {
                        if (event.button === Qt.RightButton) {
                            trayRow.secondary();
                        } else if (event.button === Qt.MiddleButton) {
                            Popups.close();
                            trayRow.modelData.secondaryActivate();
                        } else {
                            trayRow.activate();
                        }
                    }
                }
            }
        }

        Divider {
            visible: root.trayItems.length > 0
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

    // The app's menu (DBusMenu), drawn by us rather than as a platform popup
    // so it looks like the rest and works from the keyboard. Submenus replace
    // it in place, with a back button.
    Popup {
        id: trayPopup

        target: root.trayRow ?? root
        sideways: true
        open: root.menuOpen && root.trayMenu !== null && root.trayRow !== null

        content: ColumnLayout {
            // Popups.key: Esc, Backspace, Right/l
            function back() {
                root.trayBack();
            }

            spacing: 2

            QsMenuOpener {
                id: opener
                menu: root.trayMenu?.menu ?? null
            }

            RowLayout {
                Layout.preferredWidth: 280
                Layout.bottomMargin: 4
                spacing: 0

                IconButton {
                    visible: root.trayMenus.length > 1
                    icon: "\u{F0141}"
                    onClicked: root.trayBack()
                }
                Heading {
                    Layout.fillWidth: true
                    Layout.leftMargin: root.trayMenus.length > 1 ? 4 : Theme.padding
                    text: root.trayMenu?.title ?? ""
                    elide: Text.ElideRight
                }
            }

            Repeater {
                model: opener.children

                Item {
                    id: entry

                    required property QsMenuEntry modelData
                    readonly property int button: modelData.buttonType
                    readonly property bool checked: modelData.checkState === Qt.Checked

                    Layout.fillWidth: true
                    // Long entries are cut short rather than widening the menu
                    implicitWidth: Math.min(row.implicitWidth, 360)
                    implicitHeight: modelData.isSeparator ? 9 : row.implicitHeight

                    Rectangle {
                        visible: entry.modelData.isSeparator
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 1
                        color: Theme.grey
                    }

                    MenuItem {
                        id: row

                        // Popups.key: Left/h enters a submenu, like a click
                        readonly property bool opensSubmenu: entry.modelData.hasChildren

                        visible: !entry.modelData.isSeparator
                        enabled: entry.modelData.enabled
                        opacity: enabled ? 1 : 0.4
                        width: parent.width
                        icon: entry.button === QsMenuButtonType.CheckBox ? (entry.checked ? "\u{F0132}" : "\u{F0131}")
                            : entry.button === QsMenuButtonType.RadioButton ? (entry.checked ? "\u{F043E}" : "\u{F043D}")
                            : " "
                        // Drop the "_" mnemonic markers ("_Quit" -> "Quit", "__" -> "_")
                        text: entry.modelData.text.replace(/_(.)/g, "$1")
                        detail: opensSubmenu ? "\u{F0141}" : ""
                        onClicked: {
                            if (opensSubmenu) {
                                root.trayMenus = root.trayMenus.concat([{ title: text, menu: entry.modelData }]);
                            } else {
                                entry.modelData.triggered();
                                Popups.close();
                            }
                        }
                    }
                }
            }
        }
    }
}
