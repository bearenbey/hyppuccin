"""Wi-Fi & VPN and Bluetooth: the live system through the bar drawers' state readers
and actions (netpanel, btpanel)."""
import btpanel
import netpanel
import wifi as NET
from panel import C, S, Gtk, hbox, in_terminal, label, sh, switch, vbox

from core import live_refresh
from ui import empty, errors, group, live_page, pill, row, value


def wifi_build(d):
    info, p = d["info"], d["pending"]
    box = vbox()
    active = d["active"]
    cur = next((n for n in d["nets"] if n[0] == "yes"), None)
    if not active:
        state = ("Offline", "Wi-Fi is off" if not d["radio"] else "Not connected")
    elif d["eth"]:
        state = (active[3] or "Wired", f"Ethernet · {active[0]}")
    else:
        state = (active[3], f"Wi-Fi · {NET.band(cur[3])} · {cur[2]}% · {cur[5]}" if cur else "Wi-Fi")
    rows = [row(state[0], state[1], switch(d["radio"], netpanel.set_radio),
                icon="\U000F05A9" if active else "\U000F05AA", icon_color=C["teal"] if active else C["red"], hero=True)]
    if info:
        rows += [row("IP address", None, value(info["ip"])), row("Gateway", None, value(info["gw"]))]
        if info["dns"]:
            rows.append(row("DNS", None, value(info["dns"])))
        rows.append(row("Speed", None, value(f"{netpanel.DOWN} {info['down']}   {netpanel.UP} {info['up']}", mono=True)))
    box.append(group("Connection", *rows))

    if d["vpn_profiles"]:
        up = {v["name"]: v for v in d["vpns"]}
        rows = []
        for name in d["vpn_profiles"]:
            v, pend = up.get(name), p.get(name)
            sub = pend or (f"{v['kind']} · {v['ip']}" if v and v.get("ip") else (v["kind"] if v else "Off"))
            sw = switch(bool(v), lambda on, n=name: netpanel.nm(n, "connection", "up" if on else "down", "id", n,
                                                                done_msg="Connecting…" if on else "Disconnecting…"))
            sw.set_sensitive(not pend)
            rows.append(row(name, sub, sw, icon="\U000F0582", icon_color=C["teal"] if v else None, active=bool(v)))
        box.append(group("VPN", *rows))

    if d["radio"]:
        rows = []
        for n in d["nets"][:25]:
            on, ssid, sig = n[0] == "yes", n[1], int(n[2] or 0)
            secured = bool(n[6]) and n[6] != "--"
            known = ssid in d["known"]
            pend = p.get(ssid)
            sub = pend or " · ".join(x for x in ("Connected" if on else "Saved" if known else "",
                                                 "secured" if secured else "open", f"{sig}%") if x)
            sub = sub[:1].upper() + sub[1:]   # sentence case: "Secured · 80%" when it's first
            action = label("Connected", "ok") if on else pill(
                "Connect", lambda s_=ssid, sec=secured, k=known: netpanel.connect(s_, sec, k, d["saved"].get(s_)),
                sensitive=not pend)
            rows.append(row(ssid, sub, action, icon=NET.sig_icon(sig), icon_color=C["teal"] if on else None,
                            active=on))
        box.append(group("Networks", *(rows or [empty("No networks found")])))
    box.append(hbox(pill("\U000F0450  Rescan", lambda: (sh("nmcli", "dev", "wifi", "rescan"),
                                                       live_refresh(delay=3000))),
                    Gtk.Box(hexpand=True), pill("Advanced (nmtui)", lambda: in_terminal("nmtui")),
                    spacing=S, margin_top=S))
    if (e := errors(d)):
        box.append(e)
    return box


def bt_build(d):
    box = vbox()
    if not d["adapter"]:
        box.append(group(None, row("No Bluetooth adapter", "No controller found", icon="\U000F00B2")))
        return box
    on = d["powered"]
    conn = [x for x in d["devices"] if x["connected"]]
    head = row(d["alias"], (f"{len(conn)} connected" if conn else "Nothing connected") if on else "Off",
               switch(on, btpanel.power), icon="\U000F00AF" if on else "\U000F00B2",
               icon_color=C["teal"] if on else C["muted"], hero=True)
    box.append(group("Adapter", head))
    rows = []
    for x in d["devices"]:
        pend = d["pending"].get(x["mac"])
        sub = pend or " · ".join(s_ for s_ in ("Connected" if x["connected"] else "", x["kind"],
                                               f"battery {x['battery']}%" if x["battery"] is not None else "") if s_)
        sub = sub[:1].upper() + sub[1:]   # sentence case: "Keyboard · battery 80%" when it's first
        act = pill("Disconnect" if x["connected"] else "Connect",
                   lambda m=x["mac"], c=x["connected"]: btpanel.bt(m, "disconnect" if c else "connect", m,
                                                                  msg="Disconnecting…" if c else "Connecting…"),
                   sensitive=on and not pend)
        rows.append(row(x["name"], sub, act, icon=x["icon"], icon_color=C["teal"] if x["connected"] else None,
                        active=x["connected"]))
    box.append(group("Paired devices", *(rows or [empty("No paired devices")])))
    if on:   # pairing needs Bluetooth on (Offer only what works), as in the drawer
        box.append(hbox(Gtk.Box(hexpand=True), pill("\U000F0415  Pair a device…", btpanel.pair), margin_top=S))
    if (e := errors(d)):
        box.append(e)
    return box


wifi_page = live_page("Wi-Fi & VPN", "NetworkManager connections.", netpanel.get, wifi_build)
bluetooth_page = live_page("Bluetooth", "Paired devices. Connect, disconnect or pair a new one.", btpanel.get,
                           bt_build, 3000)
