import QtQuick

// On/off switch
Rectangle {
    id: root

    property bool checked: false
    // Keyboard navigation (Popups.key); off where the row around it handles it
    property bool navigable: true

    signal toggled

    function activate() {
        toggled();
    }

    implicitWidth: 34
    implicitHeight: 16
    color: checked ? Theme.accent : Theme.surface
    border.width: Popups.cursor === root ? 2 : 1
    border.color: Popups.cursor === root ? Theme.text : Theme.accent

    Rectangle {
        x: root.checked ? parent.width - width - 3 : 3
        anchors.verticalCenter: parent.verticalCenter
        width: 10
        height: 10
        color: Theme.text
    }

    MouseArea {
        anchors.fill: parent
        onClicked: root.toggled()
    }
}
