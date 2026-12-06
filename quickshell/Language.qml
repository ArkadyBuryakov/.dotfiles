import QtQuick
import QtQuick.Layouts

// Keyboard layout. Click: layout selector. Right click: next layout.
Module {
    id: root

    name: "keyboard"
    text: Keyboard.layout

    onRightClicked: Keyboard.next()

    menu: ColumnLayout {
        spacing: 2

        Heading {
            Layout.leftMargin: Theme.padding
            Layout.bottomMargin: 4
            text: "Keyboard layout"
        }
        Repeater {
            model: Keyboard.layouts

            MenuItem {
                required property int index
                required property string modelData
                readonly property string language: Qt.locale(modelData).nativeLanguageName

                Layout.preferredWidth: 200
                // A blank, not "", keeps the icon slot so the names line up
                icon: index === Keyboard.index ? "\u{F012C}" : " "
                iconColor: Theme.good
                // "русский" -> "Русский"; the code itself if Qt has no name for it
                text: language ? language[0].toUpperCase() + language.slice(1) : modelData
                detail: modelData
                onClicked: {
                    Keyboard.select(index);
                    Popups.close();
                }
            }
        }
    }
}
