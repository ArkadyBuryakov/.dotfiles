pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Notifications

// The notification daemon (org.freedesktop.Notifications).
//
// A notification pops up (NotificationPopups.qml) for a while, then stays in
// the notification center (NotificationCenter.qml). It is not closed as its
// popup goes: to the app it is still there, so its action still works from
// the center (opening the very chat it is about). It leaves the center when
// clicked, dismissed, or taken back by the app.
//
// Messages with category "system" (volume, VPN, switches: notify-send -c
// system) are no notifications at all: they replace one another in place in
// the on-screen display (Osd.qml) and are not kept.
//
// The list is mirrored in XDG_RUNTIME_DIR (messages stay off the disk), so
// that it outlives a restart of qs. The apps' actions do not: those entries
// go to the window of the app instead (scripts/notification-click.sh).
Singleton {
    id: root

    // Entry objects, newest first
    property var entries: []
    // What the center lists
    readonly property var items: entries.filter(e => !e.fleeting)
    // On screen, oldest first
    readonly property var popups: entries.filter(e => e.popup).slice(0, 5).reverse()

    // Do not disturb: straight to the center, without popping up
    property bool dnd: false

    // The center's window is wanted
    property bool shown: false
    // For relative times: ticks while the window is up
    property real now: Date.now()

    // On-screen display: what it says, and whether it is up
    property var osd: ({ summary: "", body: "", value: -1, critical: false })
    property bool osdShown: false

    readonly property int popupTime: 10000
    readonly property int securityTime: 30000
    readonly property int osdTime: 1200
    readonly property int maxEntries: 200

    property bool restored: false
    property int lastKey: 0

    component Entry: QtObject {
        id: entry

        required property int key
        // The app's notification while it is open, else null (from before qs
        // was restarted)
        property Notification live: null
        // Its id, for as long as this qs runs
        property int nid: 0
        property string appName: ""
        property string appIcon: ""
        property string desktopEntry: ""
        property string summary: ""
        property string body: ""
        property string category: ""
        property bool critical: false
        property bool hasDefault: false
        // Asked not to be kept (the transient hint)
        property bool fleeting: false
        // Progress, 0 to 100 (the value hint), or -1
        property real value: -1
        // ms since epoch it came in
        property real time: 0
        // ms to pop up for (0: until clicked)
        property int timeout: root.popupTime
        property bool popup: false
        // The mouse is on the popup, which holds it
        property bool held: false

        function read() {
            const n = live;
            if (!n)
                return;
            nid = n.id;
            appName = n.appName;
            appIcon = root.iconName(n);
            desktopEntry = n.desktopEntry;
            summary = n.summary;
            body = n.body;
            category = n.hints["category"] ?? "";
            critical = n.urgency === NotificationUrgency.Critical;
            hasDefault = n.actions.some(a => a.identifier === "default");
            fleeting = n.transient;
            value = n.hints["value"] ?? -1;
            timeout = n.expireTimeout >= 0 ? n.expireTimeout : category === "security" ? root.securityTime : root.popupTime;
        }

        // The app replaced it: show it again, as new
        function replaced() {
            if (!live)
                return;
            read();
            time = Date.now();
            root.entries = [entry].concat(root.entries.filter(e => e !== entry));
            root.pop(entry);
            root.save();
        }

        readonly property Timer timer: Timer {
            interval: entry.timeout
            running: entry.popup && !entry.held && entry.timeout > 0
            onTriggered: root.hide(entry)
        }

        readonly property Connections connections: Connections {
            target: entry.live
            // Once for all that changed
            function onSummaryChanged() { Qt.callLater(entry.replaced); }
            function onBodyChanged() { Qt.callLater(entry.replaced); }
            function onHintsChanged() { Qt.callLater(entry.replaced); }
            function onActionsChanged() { Qt.callLater(entry.replaced); }
            function onClosed() { root.forget(entry); }
        }
    }

    Component {
        id: entryComponent
        Entry {}
    }

    NotificationServer {
        keepOnReload: true
        persistenceSupported: true
        bodySupported: true
        bodyMarkupSupported: true
        actionsSupported: true
        imageSupported: true

        onNotification: n => {
            // Not tracked: closed as soon as this returns
            if (n.hints["category"] === "system") {
                root.message(n.summary, n.body, n.hints["value"] ?? -1, n.urgency === NotificationUrgency.Critical);
                return;
            }
            n.tracked = true;

            // Still open from before a config reload
            const known = n.lastGeneration ? root.entries.find(e => e.nid === n.id) : undefined;
            if (known) {
                known.live = n;
                return;
            }

            const entry = entryComponent.createObject(root, { key: ++root.lastKey, live: n, time: Date.now() });
            entry.read();
            root.entries = [entry].concat(root.entries);
            if (!n.lastGeneration)
                root.pop(entry);
            for (const old of root.entries.slice(root.maxEntries))
                root.dismiss(old);
            root.save();
        }
    }

    function pop(entry) {
        if (dnd) {
            hide(entry);
            return;
        }
        entry.popup = true;
        entry.timer.restart();
    }

    // Off the screen; it stays in the center, unless it asked not to
    function hide(entry) {
        entry.popup = false;
        entry.held = false;
        if (entry.fleeting)
            dismiss(entry);
    }

    function hidePopups() {
        for (const entry of entries.filter(e => e.popup))
            hide(entry);
    }

    // Gone for good, and the app is told
    function dismiss(entry) {
        const live = entry.live;
        forget(entry);
        live?.dismiss();
    }

    function forget(entry) {
        if (!entries.includes(entry))
            return;
        entries = entries.filter(e => e !== entry);
        entry.live = null;
        // Its delegates let go of it first
        entry.destroy(1000);
        save();
    }

    function clear() {
        for (const entry of entries)
            dismiss(entry);
    }

    // A click, on the popup or in the center: the default action, or a "Show
    // in folder" one, or else the file it is about
    function activate(entry) {
        if (entry.category === "security") {
            hide(entry);
            Quickshell.execDetached(["kitty", "-T", "Antivirus", "/etc/clamav/threat-manager.sh"]);
            return;
        }
        const details = JSON.stringify({
            app: entry.appName,
            entry: entry.desktopEntry,
            icon: entry.appIcon,
            summary: entry.summary,
            body: entry.body
        });
        const script = Quickshell.shellPath("scripts/notification-click.sh");
        const actions = entry.live?.actions ?? [];
        const action = actions.find(a => a.identifier === "default") ?? actions.find(a => /^((show|open) (in|containing) (folder|file manager)$|reveal)/i.test(a.identifier) || /^((show|open) (in|containing) (folder|file manager)$|reveal)/i.test(a.text));
        if (action) {
            // Apps cannot always raise their window themselves
            if (action.identifier === "default")
                Quickshell.execDetached([script, "after-action", details, Hyprland.activeToplevel?.address ?? ""]);
            entry.popup = false;
            // Closes it as well, unless the app wants it to stay
            action.invoke();
        } else if (entry.hasDefault) {
            Quickshell.execDetached([script, "window", details]);
            dismiss(entry);
        } else {
            Quickshell.execDetached([script, "file", details]);
            hide(entry);
        }
    }

    // Say something in the on-screen display, over what it says now
    function message(summary, body, value, critical) {
        osd = { summary, body: body ?? "", value: value ?? -1, critical: critical ?? false };
        osdShown = true;
        osdTimer.restart();
    }

    Timer {
        id: osdTimer
        interval: root.osdTime
        onTriggered: root.osdShown = false
    }

    function toggleDnd() {
        dnd = !dnd;
        if (dnd)
            hidePopups();
        message(dnd ? "\u{F009B}  Do not disturb: ON" : "\u{F009A}  Do not disturb: OFF");
        save();
    }

    // Open the center: its window docks into the sidebar of the focused
    // monitor as it opens (hypr/conf/sidebar.lua AUTODOCK); once open, it is
    // brought over there.
    function open() {
        now = Date.now();
        if (!shown) {
            shown = true;
            return;
        }
        Quickshell.execDetached(["hyprctl", "eval", "require('conf/sidebar').summon('org.quickshell', nil, 'Notifications')"]);
    }

    // Time a notification came in, as a short label ("" if unknown)
    function when(entry, now) {
        const at = entry.time;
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

    // Body without its markup
    function plain(text) {
        return text.replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, "\"").replace(/&apos;|&#39;/g, "'").replace(/&amp;/g, "&").trim();
    }

    // Body for Text.StyledText: bold, italic and underlined only (an <img>
    // would be fetched)
    function rich(text) {
        return text.trim().replace(/<(?!\/?[biu]>)[^>]*>/gi, "").replace(/\n/g, "<br>");
    }

    function escaped(text) {
        return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    // Image source for what it was sent with: an avatar, a picture, an icon.
    // Without any, Quickshell gives the icon of the app, which does not count.
    function picture(entry) {
        const image = entry.live?.image ?? "";
        if (image && !image.startsWith("image://icon/"))
            return image;
        DesktopEntries.applications.values;
        const own = entry.desktopEntry ? DesktopEntries.byId(entry.desktopEntry)?.icon : "";
        return entry.appIcon === own ? "" : appIcon(entry.appIcon, "");
    }

    // The same, or else the icon of the app
    function icon(entry) {
        return picture(entry) || appIcon("", entry.desktopEntry);
    }

    // Name or path of its icon: notify-send -i gives it as its image, which is
    // otherwise a picture that only lasts as long as the notification
    function iconName(n) {
        const image = n.image.replace(/^image:\/\/icon\//, "");
        return n.appIcon || (image.startsWith("image:") ? "" : image);
    }

    // For an app icon: a path, an icon name, or the icon of the desktop entry
    function appIcon(icon, desktopEntry) {
        // Looked at so that bindings follow: the entries are still being read
        // when the first notification comes in
        DesktopEntries.applications.values;
        const name = icon || (desktopEntry ? DesktopEntries.byId(desktopEntry)?.icon ?? "" : "");
        if (!name)
            return "";
        if (name.startsWith("/"))
            return "file://" + name;
        if (name.startsWith("file://"))
            return name;
        return Quickshell.iconPath(name, true);
    }

    function save() {
        if (restored)
            Qt.callLater(write);
    }

    function write() {
        file.setText(JSON.stringify({
            pid: Quickshell.processId,
            dnd,
            entries: items.map(e => ({
                nid: e.nid,
                appName: e.appName,
                appIcon: e.appIcon,
                desktopEntry: e.desktopEntry,
                summary: e.summary,
                body: e.body,
                category: e.category,
                critical: e.critical,
                hasDefault: e.hasDefault,
                time: e.time
            }))
        }));
    }

    // Blocks, so that it is done before the server hands over what was open
    // before a config reload
    FileView {
        id: file
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/quickshell-notifications.json"
        blockLoading: true
        printErrors: false
    }

    Component.onCompleted: {
        try {
            const state = JSON.parse(file.text());
            // Ids start over with qs
            const same = state.pid === Quickshell.processId;
            dnd = state.dnd;
            entries = state.entries.map(e => entryComponent.createObject(root, Object.assign({}, e, { key: ++lastKey, nid: same ? e.nid : 0 })));
        } catch (e) {
            // First start of the session
        }
        restored = true;
    }

    Timer {
        interval: 30000
        running: root.shown
        repeat: true
        onTriggered: root.now = Date.now()
    }

    IpcHandler {
        target: "notifications"

        function open(): void {
            root.open();
        }
        function toggleDnd(): void {
            root.toggleDnd();
        }
        // Takes the popups off the screen
        function hidePopups(): void {
            root.hidePopups();
        }
        // By the id notify-send -p prints
        function dismiss(id: int): void {
            const entry = root.entries.find(e => e.nid === id);
            if (entry)
                root.dismiss(entry);
        }
    }
}
