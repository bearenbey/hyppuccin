#!/usr/bin/env -S python3 -B
"""Bluetooth drawer: adapter on/off, paired devices (click to connect/disconnect)
with battery levels. Opened by clicking the bar's Bluetooth module."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (run_live, Jobs, header, section, hero, vbox, item, item_list, button, footer,
                   switch, label, in_terminal, C, S)

import os
import shlex
import bluetooth as B  # adapter() and devices() are shared with the bar module

jobs = Jobs()


def get():
    a = B.adapter()
    if not a:
        return {"adapter": False}
    devices = sorted(B.devices(), key=lambda d: (not d["connected"], d["name"].lower()))
    if not all(x["trusted"] for x in devices):
        B.trust_paired(devices)  # e.g. paired outside the drawer
    return {"adapter": True, **a, "devices": devices, **jobs.state()}


def bt_failed(r):
    """bluetoothctl often exits 0 and prints "Failed to …" instead."""
    if r.returncode != 0 or "Failed" in r.stdout:
        return next((line for line in r.stdout.splitlines() if "Failed" in line or "Error" in line),
                    "Bluetooth command failed")
    return None


def bt(mac, *args, msg):
    jobs.run(mac, ["bluetoothctl", *args], msg, timeout=30, failed=bt_failed)


def power(state):
    bt("adapter", "power", "on" if state else "off", msg="")


def pair():
    # trust whatever got paired once the bluetoothctl shell is closed
    in_terminal("sh", "-c", f"bluetoothctl; {shlex.quote(os.path.abspath(B.__file__))} trust")


def build(d):
    if not d["adapter"]:
        return vbox(header("\U000F00B2", "Bluetooth"), hero("No adapter", "no Bluetooth controller found", C["muted"]))
    on = d["powered"]
    box = vbox(header("\U000F00AF" if on else "\U000F00B2", "Bluetooth", switch(on, power)))
    conn = [x for x in d["devices"] if x["connected"]]
    box.append(hero(d["alias"], (f"{len(conn)} connected" if conn else "nothing connected") if on else "off",
                    C["teal"] if on else C["muted"]))

    box.append(section("Paired devices"))
    rows = []
    for x in d["devices"]:
        p = d["pending"].get(x["mac"])
        sub = p or (("connected · " if x["connected"] else "") + x["kind"])
        right = f"{x['battery']}%" if x["battery"] is not None else ""
        click = None
        if on and not p:
            click = (lambda m=x["mac"], c=x["connected"]:
                     bt(m, "disconnect" if c else "connect", m,
                        msg="disconnecting…" if c else "connecting…"))
        rows.append(item(x["icon"], x["name"], sub, right, active=x["connected"], on_click=click,
                         tooltip=("Disconnect" if x["connected"] else "Connect") if click else None,
                         icon_color=None if x["connected"] else C["muted"]))
    box.append(item_list(rows, "No paired devices"))
    if not on and d["devices"]:
        box.append(label("Turn Bluetooth on to connect.", "muted", margin_top=S))
    if d["error"]:
        box.append(label(d["error"], "note", wrap=True))
    box.append(footer(right=[button("\U000F0415  Pair a new device…", pair)]))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 3000)
