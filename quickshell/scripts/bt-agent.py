#!/usr/bin/env python3
"""BlueZ pairing agent for the Quickshell bar (BluetoothAgent.qml).

Quickshell.Bluetooth does not implement org.bluez.Agent1, and without an
agent bluetoothd refuses every pairing that needs the user: passkey
confirmation (game controllers, phones), PIN/passkey entry (keyboards).

Runs as a child of Quickshell and talks to it in JSON lines:
  stdout  {"id": 3, "type": "confirm", "device": "/org/bluez/hci0/dev_..",
           "name": "Xbox Wireless Controller", "passkey": "123456"}
          type: confirm | authorize | service | pin | passkey | display | cancel
          (display: also "entered", keys typed so far; no reply expected)
  stdin   {"id": 3, "accept": true, "value": "0000"}
"""

import json
import os
import random
import sys

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

BUS = "org.bluez"
AGENT_PATH = "/org/quickshell/BluetoothAgent"
CAPABILITY = "KeyboardDisplay"


class Rejected(dbus.DBusException):
    _dbus_error_name = "org.bluez.Error.Rejected"


class Canceled(dbus.DBusException):
    _dbus_error_name = "org.bluez.Error.Canceled"


def pin_code(value):
    value = str(value)
    if not 1 <= len(value) <= 16:
        raise ValueError(value)
    return value


def emit(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


class Agent(dbus.service.Object):
    def __init__(self, bus):
        super().__init__(bus, AGENT_PATH)
        self.bus = bus
        self.next_id = 1
        # id -> (on_accept(value), on_reject())
        self.pending = {}

    def device_info(self, path):
        try:
            props = dbus.Interface(self.bus.get_object(BUS, path), "org.freedesktop.DBus.Properties")
            info = props.GetAll("org.bluez.Device1")
        except dbus.DBusException:
            return {"name": str(path), "icon": ""}
        return {
            "name": str(info.get("Alias") or info.get("Name") or info.get("Address") or path),
            "icon": str(info.get("Icon", "")),
        }

    def ask(self, kind, device, reply, error, convert=None, **extra):
        rid = self.next_id
        self.next_id += 1

        def accept(value):
            if convert is None:
                reply()
            else:
                try:
                    reply(convert(value))
                except (TypeError, ValueError):
                    error(Rejected("Invalid value"))

        self.pending[rid] = (accept, lambda: error(Rejected("Rejected by user")))
        emit({"id": rid, "type": kind, "device": str(device), **self.device_info(device), **extra})

    def answer(self, message):
        handlers = self.pending.pop(message.get("id"), None)
        if handlers is None:
            return
        accept, reject = handlers
        if message.get("accept"):
            accept(message.get("value", ""))
        else:
            reject()

    def drop_all(self):
        for _, reject in self.pending.values():
            reject()
        self.pending.clear()

    @dbus.service.method("org.bluez.Agent1", in_signature="", out_signature="")
    def Release(self):
        self.drop_all()

    @dbus.service.method("org.bluez.Agent1", in_signature="", out_signature="")
    def Cancel(self):
        # BlueZ cancels the one request it has outstanding
        for rid in list(self.pending):
            self.pending.pop(rid)
            emit({"id": rid, "type": "cancel"})

    @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="s",
                         async_callbacks=("reply", "error"))
    def RequestPinCode(self, device, reply, error):
        info = self.device_info(device)
        if "keyboard" in info["icon"]:
            # Legacy keyboards: the host picks the PIN, the user types it on
            # the keyboard followed by Enter
            pin = "%06d" % random.randint(0, 999999)
            emit({"id": 0, "type": "display", "device": str(device), **info, "passkey": pin, "entered": -1})
            reply(pin)
            return
        self.ask("pin", device, reply, error, convert=pin_code)

    @dbus.service.method("org.bluez.Agent1", in_signature="os", out_signature="")
    def DisplayPinCode(self, device, pincode):
        emit({"id": 0, "type": "display", "device": str(device), **self.device_info(device),
              "passkey": str(pincode), "entered": -1})

    @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="u",
                         async_callbacks=("reply", "error"))
    def RequestPasskey(self, device, reply, error):
        self.ask("passkey", device, reply, error, convert=lambda v: dbus.UInt32(int(v)))

    @dbus.service.method("org.bluez.Agent1", in_signature="ouq", out_signature="")
    def DisplayPasskey(self, device, passkey, entered):
        emit({"id": 0, "type": "display", "device": str(device), **self.device_info(device),
              "passkey": "%06d" % passkey, "entered": int(entered)})

    @dbus.service.method("org.bluez.Agent1", in_signature="ou", out_signature="",
                         async_callbacks=("reply", "error"))
    def RequestConfirmation(self, device, passkey, reply, error):
        self.ask("confirm", device, reply, error, passkey="%06d" % passkey)

    @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="",
                         async_callbacks=("reply", "error"))
    def RequestAuthorization(self, device, reply, error):
        self.ask("authorize", device, reply, error)

    @dbus.service.method("org.bluez.Agent1", in_signature="os", out_signature="",
                         async_callbacks=("reply", "error"))
    def AuthorizeService(self, device, uuid, reply, error):
        self.ask("service", device, reply, error, uuid=str(uuid))


def main():
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    agent = Agent(bus)
    loop = GLib.MainLoop()

    def register():
        try:
            manager = dbus.Interface(bus.get_object(BUS, "/org/bluez"), "org.bluez.AgentManager1")
            manager.RegisterAgent(AGENT_PATH, CAPABILITY)
            manager.RequestDefaultAgent(AGENT_PATH)
            print("bt-agent: registered", file=sys.stderr, flush=True)
        except dbus.DBusException as e:
            print(f"bt-agent: cannot register: {e}", file=sys.stderr, flush=True)

    # bluetoothd forgets agents when it restarts
    def owner_changed(name, old, new):
        if name == BUS:
            agent.drop_all()
            if new:
                register()

    bus.add_signal_receiver(owner_changed, "NameOwnerChanged", "org.freedesktop.DBus",
                            arg0=BUS)
    register()

    buffered = b""

    def on_stdin(fd, condition):
        nonlocal buffered
        chunk = os.read(fd, 4096)
        if not chunk:
            # Quickshell went away
            loop.quit()
            return False
        buffered += chunk
        *lines, buffered = buffered.split(b"\n")
        for line in lines:
            try:
                agent.answer(json.loads(line))
            except (ValueError, AttributeError):
                pass
        return True

    GLib.io_add_watch(0, GLib.PRIORITY_DEFAULT, GLib.IO_IN | GLib.IO_HUP, on_stdin)
    loop.run()


if __name__ == "__main__":
    main()
