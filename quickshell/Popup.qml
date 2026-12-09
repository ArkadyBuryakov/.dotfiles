import QtQuick
import Quickshell

// Framed popup shown just below `target`, or with `sideways` to its left
// (falling back to its right where there is no room), level with it - for a
// menu row, the popup's first row lines up with it. `content` is instantiated
// only while the popup is open.
PopupWindow {
    id: root

    required property Item target
    property Component content: null
    property bool open: false
    property bool sideways: false
    // The instantiated content, while open
    readonly property Item item: loader.item
    // Has the keyboard focus
    readonly property bool focused: keyScope.Window.active

    // Distance from the bar. Hyprland itself keeps popups about as far from
    // the screen edge.
    readonly property int gap: 4
    // A menu row sits this far inside its popup's frame
    readonly property int rowInset: Theme.borderWidth + Theme.popupPadding

    anchor.item: target
    anchor.rect.x: sideways ? -rowInset - gap : (target?.width ?? 0) / 2
    anchor.rect.y: sideways ? -rowInset : (target?.height ?? 0) + gap
    anchor.rect.width: sideways ? (target?.width ?? 0) + 2 * (rowInset + gap) : 1
    anchor.edges: sideways ? Edges.Top | Edges.Left : Edges.Top
    anchor.gravity: sideways ? Edges.Bottom | Edges.Left : Edges.Bottom
    anchor.adjustment: sideways ? PopupAdjustment.FlipX | PopupAdjustment.SlideY : PopupAdjustment.SlideX

    visible: open && loader.status === Loader.Ready
    implicitWidth: frame.width
    implicitHeight: frame.height
    color: "transparent"

    Rectangle {
        id: frame

        readonly property int inset: Theme.borderWidth + Theme.popupPadding

        width: loader.implicitWidth + 2 * inset
        height: loader.implicitHeight + 2 * inset
        color: Theme.popupBg
        border.width: Theme.borderWidth
        border.color: Theme.accent

        // Holds the keyboard focus whenever the popup has it, and gets it
        // back when a focused field inside is hidden. Keys the content leaves
        // alone drive the menus (Popups.key).
        FocusScope {
            id: keyScope
            x: frame.inset
            y: frame.inset
            width: loader.implicitWidth
            height: loader.implicitHeight
            focus: true
            Keys.onPressed: event => Popups.key(event)

            Loader {
                id: loader
                active: root.open
                sourceComponent: root.content
            }
        }
    }
}
