import QtQuick
import Quickshell
import Quickshell.Hyprland

// A bar item: a text label, with an optional hover card (`card`, or plain
// `tooltip` text) and an optional click menu. Hidden while its text is empty.
Item {
    id: root

    // Name for `qs ipc call bar toggle|peek <name>`
    property string name: ""
    property alias text: label.text
    property alias color: label.color
    property string tooltip: ""
    property Component card: null
    // Opened by a left click, which then no longer emits clicked()
    property Component menu: null

    readonly property bool menuOpen: Popups.active === root
    // Picked from the keyboard while it has no menu (see Popups.key)
    readonly property bool selected: Popups.selected === root
    // The open menu's content
    readonly property Item menuItem: menuPopup.item
    // Marks the bar items Left/Right step through
    readonly property bool barModule: true
    // A second popup the menu opens beside itself (Power: an app's menu):
    // its content while open, its window for the focus grab, and whether it
    // has the keyboard
    property Item subMenuItem: null
    property var extraGrabWindows: []
    property bool extraFocused: false
    property bool peeked: false

    signal clicked
    signal rightClicked
    signal scrolled(bool up)

    visible: text !== ""
    implicitWidth: label.implicitWidth + 2 * Theme.padding
    implicitHeight: Theme.barHeight

    onVisibleChanged: {
        if (!visible && (menuOpen || selected))
            Popups.close();
    }
    Component.onDestruction: {
        if (menuOpen || selected)
            Popups.close();
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.accent
        visible: root.menuOpen || root.selected
    }

    Text {
        id: label
        anchors.centerIn: parent
        color: Theme.fg
        font.family: Theme.font
        font.pixelSize: Theme.fontSize
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: event => {
            root.peeked = false;
            if (event.button === Qt.RightButton)
                root.rightClicked();
            else if (root.menu)
                Popups.toggle(root);
            else
                root.clicked();
        }
        onWheel: event => root.scrolled(event.angleDelta.y > 0)
        onContainsMouseChanged: {
            if (!containsMouse && !root.selected)
                root.peeked = false;
        }
    }

    Timer {
        interval: 400
        running: mouse.containsMouse && !root.peeked
        onTriggered: root.peeked = true
    }

    Popup {
        target: root
        open: root.peeked && Popups.active === null && (root.card !== null || root.tooltip !== "")
        content: root.card ?? textCard
    }

    Component {
        id: textCard

        Label {
            text: root.tooltip
        }
    }

    Popup {
        id: menuPopup
        target: root
        open: root.menuOpen
        content: root.menu
    }

    // Closes the menu on a click anywhere else. The bar is part of the grab so
    // that clicking a module still reaches it, to close this menu or swap it
    // for another. The grab also moves the keyboard focus to the bar or the
    // menu, for Popups.key.
    HyprlandFocusGrab {
        id: grab
        active: (root.menuOpen || root.selected) && !keyboardGuard.rearming
        windows: [menuPopup, root.QsWindow.window].concat(root.extraGrabWindows)
        onCleared: {
            if (root.menuOpen || root.selected)
                Popups.close();
        }
    }

    // Hyprland drops the keyboard from a live grab on some focus changes it
    // does not check against the grab (seen when a notification comes in),
    // leaving the menu open but deaf to keys. A new grab takes the keyboard
    // back. A few tries per loss, so a grab that cannot get it does not keep
    // bouncing the focus around.
    Timer {
        id: keyboardGuard

        property bool rearming: false
        property int tries: 0
        readonly property bool engaged: root.menuOpen || root.selected
        readonly property bool hasKeyboard: label.Window.active || menuPopup.focused || root.extraFocused

        interval: 300
        repeat: true
        running: engaged && !hasKeyboard && tries < 3
        onEngagedChanged: tries = 0
        onHasKeyboardChanged: {
            if (hasKeyboard)
                tries = 0;
        }
        onTriggered: {
            tries++;
            rearming = true;
            rearming = false;
        }
    }

    Connections {
        target: Popups
        function onRequest(name, menu) {
            if (name !== root.name || !Hyprland.monitorFor(root.QsWindow.window.screen)?.focused)
                return;
            if (menu)
                Popups.toggle(root);
            else
                root.peeked = !root.peeked;
        }
    }
}
