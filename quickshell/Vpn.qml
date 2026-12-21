pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// VPN profiles and whether each is up: NetworkManager's, plus Cloudflare WARP,
// which NetworkManager does not know about. Polled, as quickshell's Networking
// module does not cover VPNs.
Singleton {
    id: root

    property var nmConnections: []
    // WARP's profile, or null when warp-cli is missing, warp-svc is not running
    // or there is no registration
    property var warp: null

    // [{ name, active, connecting, warp }]
    readonly property var connections: warp ? nmConnections.concat([warp]) : nmConnections
    readonly property var active: connections.filter(c => c.active)

    // Bring a profile up or down; the toggle script reports the outcome as a notification
    function toggle(name) {
        const script = warp && warp.name === name ? "toggle_warp.sh" : "toggle_vpn.sh";
        Quickshell.execDetached(["sh", "-c", `exec ~/.config/hypr/scripts/${script} "$1"`, "sh", name]);
        settle.restart();
    }

    Process {
        id: list
        command: ["nmcli", "-t", "-f", "TYPE,ACTIVE,NAME", "connection", "show"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.nmConnections = text.split("\n").map(line => line.match(/^(vpn|wireguard):(yes|no):(.*)$/)).filter(m => m)
                    .map(m => ({ name: m[3].replace(/\\(.)/g, "$1"), active: m[2] === "yes", connecting: false, warp: false }));
            }
        }
    }

    // Prints the registration and status JSON, one per line, or nothing
    Process {
        id: warpQuery
        command: ["sh", "-c", `command -v warp-cli >/dev/null && systemctl is-active -q warp-svc || exit 0
reg=$(warp-cli -j --accept-tos registration show 2>/dev/null) || exit 0
st=$(warp-cli -j --accept-tos status 2>/dev/null) || exit 0
printf '%s\\n%s\\n' "$(echo "$reg" | tr -d '\\n')" "$(echo "$st" | tr -d '\\n')"`]
        stdout: StdioCollector {
            onStreamFinished: {
                const [reg, st] = text.trim().split("\n");
                try {
                    const org = (JSON.parse(reg).account || {}).organization;
                    const status = JSON.parse(st).status;
                    root.warp = {
                        name: org ? `WARP (${org})` : "Cloudflare WARP",
                        active: status === "Connected",
                        connecting: status === "Connecting",
                        warp: true
                    };
                } catch (e) {
                    root.warp = null;
                }
            }
        }
    }

    function refresh() {
        list.running = true;
        warpQuery.running = true;
    }

    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    // Pick up the result of a toggle sooner than the next poll
    Timer {
        id: settle
        interval: 1500
        onTriggered: root.refresh()
    }
}
