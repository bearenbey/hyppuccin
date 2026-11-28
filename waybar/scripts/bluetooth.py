#!/usr/bin/env -S python3 -B
"""Waybar bluetooth module, run by bard.py; `bluetooth.py icon|text` prints it once.
(adapter() and devices() are also btpanel.py's). `bluetooth.py trust` trusts every
paired device."""
import os
import re
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

SIGNAL = 19
DEV_ICONS = {
    "input-keyboard": ("󰌌", "keyboard"), "input-mouse": ("󰍽", "mouse"),
    "input-gaming": ("󰊴", "controller"), "audio-headset": ("󰋎", "headset"),
    "audio-headphones": ("󰋋", "headphones"), "audio-card": ("󰓃", "speaker"),
    "phone": ("󰏲", "phone"), "computer": ("󰌢", "computer"),
}


def adapter():
    """{"powered", "alias"}, or None without a Bluetooth controller."""
    show = cmd_out("bluetoothctl", "show")
    if not show.lstrip().startswith("Controller"):   # "No default controller available", or nothing
        return None
    m = re.search(r"Alias: (.+)", show) or re.search(r"Name: (.+)", show)
    return {"powered": "Powered: yes" in show, "alias": m.group(1) if m else "Bluetooth"}


def devices(which="Paired"):
    """Paired (or "Connected") devices in bluetoothctl's order, connected ones first."""
    out = []
    for line in cmd_out("bluetoothctl", "devices", which).splitlines():
        m = re.match(r"Device (\S+) (.+)", line)
        if not m:
            continue
        info = cmd_out("bluetoothctl", "info", m.group(1))
        b = re.search(r"Battery Percentage: \S+ \((\d+)\)", info)
        ic = re.search(r"Icon: (\S+)", info)
        glyph, kind = DEV_ICONS.get(ic.group(1) if ic else "", ("󰂯", "device"))
        out.append({"mac": m.group(1), "name": m.group(2), "kind": kind, "icon": glyph,
                    "connected": "\tConnected: yes" in info,
                    "trusted": "\tTrusted: yes" in info,
                    "battery": int(b.group(1)) if b else None})
    out.sort(key=lambda d: not d["connected"])
    return out


def trust_paired(devs=None):
    """Trust paired devices that aren't yet. Without trust, bluetoothd refuses a
    device that reconnects on its own (earbuds out of the case: "a2dp auth_cb()
    Access denied") unless an agent happens to be running."""
    for d in devices() if devs is None else devs:
        if not d["trusted"]:
            cmd_out("bluetoothctl", "trust", d["mac"])


def view():
    """(icon, text, class) for the bar."""
    a = adapter()
    if not a:
        return "󰂲", "No adapter", "disabled"
    if not a["powered"]:
        return "󰂲", "Off", "off"
    conn = devices("Connected")
    if not conn:
        return "󰂯", "On", "on"
    d = conn[0]
    text = trunc(d["name"], 16) + (f" {d['battery']}%" if d["battery"] is not None else "")
    if len(conn) > 1:
        text += f" +{len(conn) - 1}"
    return "󰂱", esc(text), "connected"


# D-Bus properties that change what the bar shows (scans add lots of other noise)
EVENTS = ("'Powered'", "'Connected'", "'Percentage'", "'Alias'", "InterfacesRemoved", "NameOwnerChanged")



def run(show):
    """bard.py: re-read on the BlueZ D-Bus events above (and every 2 min)."""
    watch(["gdbus", "monitor", "--system", "--dest", "org.bluez"], lambda: show(*view()),
          wanted=lambda text: any(k in text for k in EVENTS), every=120)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "icon"
    if mode == "trust":
        trust_paired()
    else:
        emit(mode, *view())
