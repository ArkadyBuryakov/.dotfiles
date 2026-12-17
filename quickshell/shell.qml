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

    // Notification center, docked into the sidebar while open
    LazyLoader {
        active: Notifications.shown

        NotificationCenter {}
    }
}
