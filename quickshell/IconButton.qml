import QtQuick

// Square glyph button for popup rows and headers
Rectangle {
    id: root

    property alias icon: label.text
    property alias iconColor: label.color

    // Keyboard navigation (Popups.key)
    readonly property bool navigable: true
    readonly property bool highlighted: Popups.cursor === root

    signal clicked

    function activate() {
        clicked();
    }

    implicitWidth: Theme.rowHeight
    implicitHeight: Theme.rowHeight
    color: highlighted ? Theme.accent : "transparent"

    Label {
        id: label
        anchors.centerIn: parent
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        onContainsMouseChanged: Popups.hover(root, containsMouse)
        onClicked: root.clicked()
    }
}
