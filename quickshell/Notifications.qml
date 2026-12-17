pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Notification center data. Mako stays the notification daemon (popups,
// modes, mako/on-click.sh); this mirrors what it holds: the notifications on
// screen and its history (mako/config max-history), refreshed whenever mako
// announces a change over D-Bus.
//
// Mako does not keep the time a notification came in, so it is noted here as
// it shows up, and kept in the state file with what the center has cleared.
// Mako numbers notifications afresh when it restarts: the state is only good
// for the mako process it was written for.
//
// The center itself is a regular window (NotificationCenter.qml) that the
// sidebar docks as it opens (hypr/conf/sidebar.lua AUTODOCK).
Singleton {
    id: root

    // As makoctl list -j / history -j have them
    property var active: []
    property var history: []
    property var modes: []
    readonly property bool dnd: modes.includes("do-not-disturb")

    // Notification id -> ms since epoch it was first seen (0: before the
    // center was there to see it)
    property var seen: ({})
    // Ids up to this one were cleared all at once
    property int cleared: 0
    // Ids taken out one by one
    property var hidden: []
    // Mako process the above belong to
    property int pid: 0
    property bool restored: false

    // Everything the center lists, newest first, each with live: whether it
    // is still on screen (actions work) or in the history only. System
    // notifications (volume, DND switches: mako/config category=system) are
    // left out.
    readonly property var items: active.map(n => Object.assign({}, n, { live: true })).concat(history.map(n => Object.assign({}, n, { live: false }))).filter(n => n.id > cleared && !hidden.includes(n.id) && n.category !== "system").sort((a, b) => b.id - a.id)

    // The window is wanted
    property bool shown: false
    // For relative times: ticks while the window is up
    property real now: Date.now()

    // Open the center: its window docks into the sidebar of the focused
    // monitor as it opens; once open, it is brought over there.
    function open() {
        now = Date.now();
        if (!shown) {
            shown = true;
            return;
        }
        Quickshell.execDetached(["hyprctl", "eval", "require('conf/sidebar').summon('org.quickshell', nil, 'Notifications')"]);
    }

    function toggleDnd() {
        Quickshell.execDetached(["sh", "-c", "$HOME/.config/hypr/scripts/toggle_dnd.sh"]);
    }

    // As a click on the popup: its default action, or the file it is about
    // (mako/on-click.sh). From the history only the file is left: the app
    // no longer listens for the action.
    function invoke(n) {
        const args = [Quickshell.env("HOME") + "/.config/mako/on-click.sh", String(n.id)];
        Quickshell.execDetached(n.live ? args : args.concat(["--history"]));
    }

    function dismiss(n) {
        if (n.live)
            Quickshell.execDetached(["makoctl", "dismiss", "--no-history", "-n", String(n.id)]);
        hidden = hidden.concat([n.id]);
        save();
    }

    function clear() {
        Quickshell.execDetached(["makoctl", "dismiss", "--all", "--no-history"]);
        cleared = items.reduce((max, n) => Math.max(max, n.id), cleared);
        hidden = [];
        save();
    }

    // Time a notification came in, as a short label ("" if unknown)
    function when(n, now) {
        const at = seen[n.id] ?? 0;
        if (!at)
            return "";
        const minutes = Math.floor((now - at) / 60000);
        if (minutes < 1)
            return "now";
        if (minutes < 60)
            return `${minutes}m`;
        const date = new Date(at);
        const today = new Date(now).toDateString() === date.toDateString();
        return Qt.formatDateTime(date, today ? "HH:mm" : "d MMM HH:mm");
    }

    // Body without its markup (mako takes a little HTML)
    function plain(text) {
        return (text ?? "").replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, "\"").replace(/&apos;|&#39;/g, "'").replace(/&amp;/g, "&").trim();
    }

    // Image source for the app icon: a path, an icon name, or the icon of the
    // app's desktop entry
    function icon(n) {
        let name = n.app_icon ?? "";
        if (!name && n.desktop_entry)
            name = DesktopEntries.byId(n.desktop_entry)?.icon ?? "";
        if (!name)
            return "";
        if (name.startsWith("/"))
            return "file://" + name;
        if (name.startsWith("file://"))
            return name;
        return Quickshell.iconPath(name, true);
    }

    function save() {
        if (!restored)
            return;
        state.pid = pid;
        state.seen = seen;
        state.cleared = cleared;
        state.hidden = hidden;
        file.writeAdapter();
    }

    function update(data) {
        const now = Date.now();
        // Mako restarted (or the first time ever): its ids start over
        const fresh = data.pid !== pid;
        if (fresh) {
            pid = data.pid;
            cleared = 0;
            hidden = [];
        }
        const ids = data.active.concat(data.history).map(n => n.id);
        const times = {};
        for (const id of ids)
            times[id] = seen[id] ?? (fresh && !data.active.some(n => n.id === id) ? 0 : now);
        seen = times;
        hidden = hidden.filter(id => ids.includes(id));
        active = data.active;
        history = data.history;
        modes = data.modes.filter(mode => mode !== "");
        save();
    }

    function refresh() {
        if (restored && !fetch.running)
            fetch.running = true;
        else if (restored)
            again.restart();
    }

    // Changes that came in during a fetch
    Timer {
        id: again
        interval: 100
        onTriggered: root.refresh()
    }

    Process {
        id: fetch
        command: ["sh", "-c", "jq -n --argjson pid \"$(pidof -s mako || echo 0)\" --argjson active \"$(makoctl list -j)\" --argjson history \"$(makoctl history -j)\" --arg modes \"$(makoctl mode)\" '{ $pid, $active, $history, modes: ($modes | split(\"\\n\")) }'"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.update(JSON.parse(text));
                } catch (e) {
                    // mako not running: keep what there is
                }
            }
        }
    }

    // Mako's own signals: its list of notifications on screen and its modes
    // change (a notification comes, goes into the history, DND switches)
    Process {
        id: monitor
        running: root.restored
        command: ["gdbus", "monitor", "--session", "--dest", "org.freedesktop.Notifications"]
        stdout: SplitParser {
            onRead: debounce.restart()
        }
        // Gone with mako's bus name, or never started
        onRunningChanged: {
            if (!running && root.restored)
                restart.start();
        }
    }

    Timer {
        id: debounce
        interval: 50
        onTriggered: root.refresh()
    }

    Timer {
        id: restart
        interval: 2000
        onTriggered: {
            monitor.running = true;
            root.refresh();
        }
    }

    Timer {
        interval: 30000
        running: root.shown
        repeat: true
        onTriggered: root.now = Date.now()
    }

    function restore() {
        if (restored)
            return;
        pid = state.pid;
        seen = state.seen ?? {};
        cleared = state.cleared;
        hidden = state.hidden ?? [];
        restored = true;
        refresh();
    }

    FileView {
        id: file
        path: Quickshell.statePath("notifications.json")
        blockLoading: true
        printErrors: false
        onLoaded: root.restore()
        onLoadFailed: root.restore()

        JsonAdapter {
            id: state
            property int pid: 0
            property var seen: ({})
            property int cleared: 0
            property var hidden: []
        }
    }

    Component.onCompleted: {
        if (file.loaded)
            restore();
    }

    IpcHandler {
        target: "notifications"

        function open(): void {
            root.open();
        }
    }
}
