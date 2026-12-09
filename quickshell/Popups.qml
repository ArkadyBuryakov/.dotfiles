pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Tracks the one open module menu, and lets menus be driven from outside:
//   qs ipc call bar toggle <module name>   open/close a menu
//   qs ipc call bar peek <module name>     show/hide a hover card
//   qs ipc call bar close
// Requests go to the bar on the focused monitor.
//
// While a menu is open (or a module is selected from the keyboard) the bar
// takes the keyboard, see key():
//   Esc                close
//   Up/Down, k/j       move through the menu's rows
//   Space/Enter        activate the row (or the selected module)
//   Menu, Shift+Enter  the row's secondary action, if it has one (secondary())
// A module can open a second menu beside its own (Module.subMenuItem, Power's
// app menus, opening to the left). While it is open the keys act in it:
//   Left/h             enter the highlighted submenu (opensSubmenu)
//   Right/l, Esc,      back out (its back()), finally returning to the main
//   Backspace          menu
//   Left/Right, h/l    move to the neighbouring module: open its menu, or
//                      select it and show its hover card if it has none
Singleton {
    id: root

    // The Module whose menu is open
    property var active: null
    // Module selected from the keyboard that has no menu; its card is shown
    property var selected: null
    // Highlighted row in the open menu (an item with `navigable: true`)
    property Item cursor: null

    signal request(string name, bool menu)

    onActiveChanged: cursor = null

    function toggle(module) {
        select(null);
        active = active === module ? null : module;
    }

    function close() {
        select(null);
        active = null;
    }

    function select(module) {
        if (selected)
            selected.peeked = false;
        selected = module;
        if (module)
            module.peeked = true;
    }

    // The mouse moving over a row takes the highlight along
    function hover(item, inside) {
        if (inside)
            cursor = item;
        else if (cursor === item)
            cursor = null;
    }

    // Visible, enabled items of `item`'s subtree marked `navigable`, in
    // reading order: depth first, siblings by position. Positions are only
    // compared between siblings, since list delegates are not kept in model
    // order and those scrolled out of view overlap the rows after the list.
    function rows(item) {
        const found = [];
        const walk = it => {
            if (!it.visible || !it.enabled)
                return;
            if (it.navigable === true)
                found.push(it);
            const children = [];
            for (let i = 0; i < it.children.length; i++)
                children.push(it.children[i]);
            children.sort((a, b) => a.y - b.y || a.x - b.x);
            children.forEach(walk);
        };
        if (item)
            walk(item);
        return found;
    }

    // Scroll the enclosing list, if any, so that `item` is in view
    function reveal(item) {
        for (let p = item.parent; p; p = p.parent) {
            if (p.contentItem !== undefined && p.contentY !== undefined && p.flickableDirection !== undefined) {
                const y = item.mapToItem(p.contentItem, 0, 0).y;
                if (y < p.contentY)
                    p.contentY = y;
                else if (y + item.height > p.contentY + p.height)
                    p.contentY = y + item.height - p.height;
                return;
            }
        }
    }

    function moveCursor(step) {
        const list = rows(active?.subMenuItem ?? active?.menuItem ?? null);
        if (list.length === 0)
            return;
        const i = list.indexOf(cursor);
        cursor = list[i < 0 ? (step > 0 ? 0 : list.length - 1) : (i + step + list.length) % list.length];
        reveal(cursor);
    }

    // Next/previous visible module on the same bar row, wrapping around
    function moveModule(step) {
        const current = active ?? selected;
        if (!current?.parent)
            return;
        const modules = [];
        const children = current.parent.children;
        for (let i = 0; i < children.length; i++) {
            if (children[i].barModule === true && children[i].visible)
                modules.push(children[i]);
        }
        const i = modules.indexOf(current);
        if (modules.length < 2 || i < 0)
            return;
        const next = modules[(i + step + modules.length) % modules.length];
        if (next.menu) {
            select(null);
            active = next;
        } else {
            active = null;
            select(next);
        }
    }

    // Key press reaching the bar or an open menu
    function key(event) {
        if (!active && !selected)
            return;
        // Leave shortcuts with Super/Ctrl/Alt to the compositor and apps
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
            return;
        const sub = active?.subMenuItem ?? null;
        if (sub) {
            switch (event.key) {
            case Qt.Key_Escape:
            case Qt.Key_Backspace:
            case Qt.Key_Right:
            case Qt.Key_L:
                sub.back();
                event.accepted = true;
                return;
            case Qt.Key_Left:
            case Qt.Key_H:
                if (cursor?.opensSubmenu)
                    cursor.activate();
                event.accepted = true;
                return;
            }
        }
        switch (event.key) {
        case Qt.Key_Escape:
            close();
            break;
        case Qt.Key_Menu:
            cursor?.secondary?.();
            break;
        case Qt.Key_Down:
        case Qt.Key_J:
            moveCursor(1);
            break;
        case Qt.Key_Up:
        case Qt.Key_K:
            moveCursor(-1);
            break;
        case Qt.Key_Right:
        case Qt.Key_L:
            moveModule(1);
            break;
        case Qt.Key_Left:
        case Qt.Key_H:
            moveModule(-1);
            break;
        case Qt.Key_Space:
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (active && cursor && (event.modifiers & Qt.ShiftModifier) && cursor.secondary)
                cursor.secondary();
            else if (active && cursor)
                cursor.activate();
            else if (selected)
                selected.clicked();
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    IpcHandler {
        target: "bar"

        function toggle(name: string): void {
            root.request(name, true);
        }
        function peek(name: string): void {
            root.request(name, false);
        }
        function close(): void {
            root.close();
        }
    }
}
