import QtQuick
import Quickshell

// One bar per monitor; bars come and go with the outputs.
ShellRoot {
    Variants {
        model: Quickshell.screens

        Bar {}
    }

    Variants {
        model: Quickshell.screens

        SidebarPanel {}
    }

    Variants {
        model: Quickshell.screens

        SidebarBackdrop {}
    }

    // Bluetooth pairing prompt (BluetoothAgent.qml runs the pairing agent)
    LazyLoader {
        active: BluetoothAgent.request !== null

        BluetoothPairing {}
    }

    // Notification center, docked into the sidebar while open
    LazyLoader {
        active: Notifications.shown

        NotificationCenter {}
    }
}
