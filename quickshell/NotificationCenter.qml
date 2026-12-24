import QtQuick
import QtQuick.Layouts
import Quickshell

// The notification center (see Notifications.qml): a regular window, titled
// "Notifications", that the sidebar docks as it opens. Click a notification
// for its action (or the file it is about), middle click or x to dismiss it.
// Closing the window (SUPER+Q) only hides it until it is opened again.
FloatingWindow {
    id: window

    title: "Notifications"
    implicitWidth: 400
    implicitHeight: 600
    color: Theme.popupBg

    onVisibleChanged: {
        if (!visible)
            Notifications.shown = false;
    }

    // Square glyph button in the header and on the cards
    component Glyph: Rectangle {
        id: glyph

        property alias icon: label.text
        property alias iconColor: label.color

        signal clicked

        implicitWidth: 24
        implicitHeight: 24
        color: mouse.containsMouse ? Theme.surface : "transparent"

        Label {
            id: label
            anchors.centerIn: parent
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: glyph.clicked()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.popupPadding
        spacing: Theme.popupPadding

        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Heading {
                Layout.leftMargin: 2
                text: "Notifications"
            }
            Heading {
                Layout.fillWidth: true
                text: Notifications.items.length || ""
            }
            Glyph {
                icon: Notifications.dnd ? "\u{F009B}" : "\u{F009A}"
                iconColor: Notifications.dnd ? Theme.warning : Theme.text
                onClicked: Notifications.toggleDnd()
            }
            Glyph {
                icon: "\u{F05E9}"
                onClicked: Notifications.clear()
            }
        }

        Label {
            visible: Notifications.items.length === 0
            // Takes the space the hidden list leaves, or the layout spreads
            // it around the label and pushes it down
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: 20
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignTop
            color: Theme.dim
            text: Notifications.dnd ? "No notifications (do not disturb is on)" : "No notifications"
            wrapMode: Text.WordWrap
        }

        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: Notifications.items.length > 0
            model: ScriptModel {
                values: Notifications.items
            }
            spacing: 4
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
                id: card

                required property var modelData
                readonly property string body: Notifications.plain(modelData.body)
                readonly property string time: Notifications.when(modelData, Notifications.now)
                readonly property string iconSource: Notifications.icon(modelData)

                width: ListView.view.width
                height: content.implicitHeight + 2 * Theme.popupPadding
                color: hover.hovered ? Theme.surface : Theme.popupBg
                border.width: Theme.borderWidth
                // On screen still, or urgent: in the colours of the popup
                border.color: modelData.critical ? Theme.alert : modelData.popup ? Theme.accent : Theme.grey

                HoverHandler {
                    id: hover
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: event => {
                        if (event.button === Qt.MiddleButton)
                            Notifications.dismiss(card.modelData);
                        else
                            Notifications.activate(card.modelData);
                    }
                }

                ColumnLayout {
                    id: content

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Theme.popupPadding
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Image {
                            visible: card.iconSource !== "" && status === Image.Ready
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16
                            sourceSize.width: 32
                            sourceSize.height: 32
                            source: card.iconSource
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            smooth: true
                        }
                        Label {
                            Layout.fillWidth: true
                            text: card.modelData.appName || card.modelData.desktopEntry
                            color: Theme.dim
                            font.pixelSize: Theme.fontSize - 2
                            elide: Text.ElideRight
                        }
                        Label {
                            text: card.time
                            color: Theme.dim
                            font.pixelSize: Theme.fontSize - 2
                            visible: text !== ""
                        }
                        // Kept in place (not hidden) so the row does not
                        // jump on hover
                        Glyph {
                            implicitWidth: 18
                            implicitHeight: 18
                            opacity: hover.hovered ? 1 : 0
                            icon: "\u{F0156}"
                            onClicked: Notifications.dismiss(card.modelData)
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        text: Notifications.plain(card.modelData.summary)
                        font.bold: true
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        text: card.body
                        wrapMode: Text.Wrap
                        maximumLineCount: 6
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                }
            }
        }
    }
}
