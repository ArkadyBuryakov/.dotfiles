import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Wayland

// Pairing prompt for BluetoothAgent's request, in the middle of the monitor
// that had the focus when it came in. Takes the keyboard while it wants an
// answer: Enter accepts, Esc turns the pairing down.
PanelWindow {
    id: root

    readonly property var request: BluetoothAgent.request
    readonly property string type: request?.type ?? ""
    readonly property bool asksValue: type === "pin" || type === "passkey"
    readonly property BluetoothDevice device: Bluetooth.devices.values.find(d => d.dbusPath === request?.device) ?? null

    function accept() {
        if (!asksValue)
            BluetoothAgent.accept("");
        else if (value.acceptableInput)
            BluetoothAgent.accept(value.text);
    }

    function cancel() {
        // A code on show has no request to turn down: stop the pairing itself
        if (type === "display")
            device?.cancelPair();
        BluetoothAgent.reject();
    }

    // Fixed when the prompt comes up rather than following the focus around
    screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
    Component.onCompleted: screen = screen

    implicitWidth: frame.width
    implicitHeight: frame.height
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-bluetooth-pairing"
    WlrLayershell.keyboardFocus: BluetoothAgent.needsAnswer ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // A code to type on the device is done with once the pairing ends
    Connections {
        target: root.device
        function onPairingChanged() {
            if (root.type === "display" && !root.device.pairing)
                BluetoothAgent.settled(root.device.dbusPath);
        }
        function onPairedChanged() {
            if (root.type === "display" && root.device.paired)
                BluetoothAgent.settled(root.device.dbusPath);
        }
    }

    Rectangle {
        id: frame

        readonly property int inset: Theme.borderWidth + 2 * Theme.popupPadding

        width: content.implicitWidth + 2 * inset
        height: content.implicitHeight + 2 * inset
        color: Theme.popupBg
        border.width: Theme.borderWidth
        border.color: Theme.accent

        FocusScope {
            id: keys

            anchors.fill: parent
            focus: true
            Keys.onReturnPressed: root.accept()
            Keys.onEnterPressed: root.accept()
            Keys.onEscapePressed: root.cancel()

            ColumnLayout {
                id: content

                x: frame.inset
                y: frame.inset
                width: 340
                spacing: 10

                Heading {
                    text: "Bluetooth pairing"
                }
                Label {
                    Layout.fillWidth: true
                    text: (root.request?.icon ?? "").includes("keyboard") ? "\u{F030C}  " + (root.request?.name ?? "")
                        : (root.request?.icon ?? "").includes("gaming") ? "\u{F0297}  " + (root.request?.name ?? "")
                        : "\u{F00AF}  " + (root.request?.name ?? "")
                    font.bold: true
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    color: Theme.dim
                    text: root.type === "confirm" ? "Pair with this device? If it shows a code, check that it matches."
                        : root.type === "authorize" ? "The device asks to pair."
                        : root.type === "service" ? "The device asks to use a service:\n" + (root.request?.uuid ?? "")
                        : root.type === "pin" ? "Enter the device's PIN (often 0000 or 1234)."
                        : root.type === "passkey" ? "Enter the passkey shown on the device."
                        : root.type === "display" ? "Type this code on the device, then press Enter on it."
                        : ""
                }

                // Code to compare or to type
                Row {
                    Layout.alignment: Qt.AlignHCenter
                    visible: root.type === "confirm" || root.type === "display"
                    spacing: 6

                    Repeater {
                        model: (root.request?.passkey ?? "").split("")

                        Label {
                            required property string modelData
                            required property int index

                            text: modelData
                            font.pixelSize: 28
                            font.bold: true
                            // Keys typed on the device so far
                            color: index < (root.request?.entered ?? -1) ? Theme.good : Theme.text
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Theme.rowHeight
                    visible: root.asksValue
                    color: Theme.surface

                    TextInput {
                        id: value

                        anchors.fill: parent
                        anchors.leftMargin: Theme.padding
                        anchors.rightMargin: Theme.padding
                        verticalAlignment: TextInput.AlignVCenter
                        clip: true
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: Theme.fontSize
                        focus: root.asksValue
                        maximumLength: root.type === "passkey" ? 6 : 16
                        validator: RegularExpressionValidator {
                            regularExpression: root.type === "passkey" ? /[0-9]{1,6}/ : /.{1,16}/
                        }
                        onAccepted: root.accept()
                        Keys.onEscapePressed: root.cancel()

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: value.text === ""
                            text: root.type === "passkey" ? "Passkey, then Enter" : "PIN, then Enter"
                            color: Theme.dim
                        }
                    }
                }

                RowLayout {
                    Layout.alignment: Qt.AlignRight
                    spacing: 4

                    MenuItem {
                        Layout.fillWidth: false
                        text: root.type === "display" ? "Cancel pairing" : root.type === "service" ? "Deny" : "Cancel"
                        onClicked: root.cancel()
                    }
                    MenuItem {
                        Layout.fillWidth: false
                        visible: root.type !== "display"
                        color: Theme.accent
                        text: root.type === "service" ? "Allow" : "Pair"
                        onClicked: root.accept()
                    }
                }
            }
        }
    }
}
