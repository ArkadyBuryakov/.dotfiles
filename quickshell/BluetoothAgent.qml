pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// BlueZ pairing agent. Quickshell.Bluetooth has none, and without one
// bluetoothd turns down every pairing that needs the user (confirming a
// passkey, typing a PIN on a keyboard). scripts/bt-agent.py registers the
// agent and hands its requests over here; BluetoothPairing.qml shows them.
// The agent lives as long as qs: when qs goes, its stdin closes and it exits.
Singleton {
    id: root

    // Request waiting on the user, as bt-agent.py sends it:
    //   { id, type, device, name, icon, passkey?, entered?, uuid? }
    // type: confirm | authorize | service | pin | passkey (answer with
    // accept/reject), display (a code to type on the device; nothing to answer)
    property var request: null
    readonly property bool needsAnswer: request !== null && request.type !== "display"

    function accept(value) {
        answer(true, value ?? "");
    }

    function reject() {
        if (request?.type === "display")
            request = null;
        else
            answer(false, "");
    }

    function answer(accepted, value) {
        if (!request)
            return;
        agent.write(JSON.stringify({ id: request.id, accept: accepted, value: value }) + "\n");
        request = null;
    }

    // The device on show paired or went away: the code is no longer needed
    function settled(device) {
        if (request?.device === device)
            request = null;
    }

    Process {
        id: agent

        running: true
        stdinEnabled: true
        command: ["python3", Quickshell.shellPath("scripts/bt-agent.py")]

        stdout: SplitParser {
            onRead: line => {
                let message;
                try {
                    message = JSON.parse(line);
                } catch (e) {
                    return;
                }
                if (message.type === "cancel") {
                    if (root.request?.id === message.id || root.request?.type === "display")
                        root.request = null;
                } else {
                    // A newer request supersedes an unanswered one: BlueZ
                    // keeps only one outstanding
                    if (root.needsAnswer)
                        root.answer(false, "");
                    root.request = message;
                }
            }
        }
        stderr: SplitParser {
            onRead: line => console.log(line)
        }

        // Crashed or bluetoothd's bus dropped it: try again shortly
        onExited: {
            root.request = null;
            restart.start();
        }
    }

    Timer {
        id: restart
        interval: 5000
        onTriggered: agent.running = true
    }
}
