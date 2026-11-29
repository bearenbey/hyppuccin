#!/usr/bin/env -S python3 -B
"""Network drawer (NetworkManager): connection details, live speed, VPN toggles,
Wi-Fi on/off and nearby networks (click to connect).
Opened by clicking the bar's network module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (live, run_live, Jobs, header, section, hero, kv, vbox, item, item_list, scrolled,
                   button, footer, switch, label, sh, in_terminal, C)

from common import cmd_out
import wifi as N  # links(), networks(), vpns() … are shared with the bar module

jobs = Jobs()   # name -> "connecting…" / "disconnecting…" while nmcli works
_ssid_of = {}   # saved Wi-Fi profile name → its SSID (a profile can be named anything)


def profile_ssid(name):
    """The SSID a saved Wi-Fi profile connects to (asked once per profile)."""
    if name not in _ssid_of:
        _ssid_of[name] = cmd_out("nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", name).strip() or name
    return _ssid_of[name]


def get():
    wifi, eth = N.links()
    active = eth or wifi
    radio = cmd_out("nmcli", "radio", "wifi").strip() == "enabled"
    nets = N.networks()

    profiles = list(map(N.split, cmd_out("nmcli", "-t", "-f", "NAME,TYPE", "connection", "show").splitlines()))
    # SSID → saved profile; matched by SSID, not by the profile's name ("Home 1" for "MyWifi")
    saved = {profile_ssid(p[0]): p[0] for p in profiles if len(p) > 1 and p[1] == "802-11-wireless"}
    vpn_profiles = [p[0] for p in profiles if len(p) > 1 and p[1] in ("wireguard", "vpn")]

    info = {}
    if active:
        out = N.split(cmd_out("nmcli", "-t", "-g", "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS", "dev", "show",
                          active[0]).replace("\n", ":"))
        info = {"ip": (out + [""])[0].split("/")[0], "gw": (out + ["", ""])[1],
                "dns": ", ".join(x for x in out[2:] if x)}
        down, up = N.rates(active[0])
        info["down"], info["up"] = N.human(down), N.human(up)
    return {"active": active, "eth": bool(eth), "radio": radio, "nets": nets, "known": sorted(saved), "saved": saved,
            "vpn_profiles": vpn_profiles, "vpns": N.vpns(), "info": info, **jobs.state()}


def nm(name, *args, done_msg="working…"):
    """Run nmcli in the background, marking `name` as pending until it finishes."""
    jobs.run(name, ["nmcli", *args], done_msg)


def connect(ssid, secured, known, profile=None):
    if known:
        nm(ssid, "connection", "up", "id", profile or ssid, done_msg="connecting…")
    elif not secured:
        nm(ssid, "device", "wifi", "connect", ssid, done_msg="connecting…")
    else:  # needs a password: nmtui asks for it
        in_terminal("nmtui-connect", ssid)


def set_radio(state):
    sh("nmcli", "radio", "wifi", "on" if state else "off")
    live.refresh(delay=800)


def current(d):
    """The hero for the connection in use."""
    active = d["active"]
    if not active:
        return hero("Offline", "Wi-Fi off" if not d["radio"] else "not connected", C["red"])
    if d["eth"]:
        return hero(active[3] or "Wired", f"Ethernet · {active[0]}", C["teal"])
    sub = "Wi-Fi"
    cur = next((n for n in d["nets"] if n[0] == "yes"), None)
    if cur:
        band = "5 GHz" if cur[3].startswith("5") else "6 GHz" if cur[3].startswith("6") else "2.4 GHz"
        sub = f"Wi-Fi · {band} · {cur[2]}% · {cur[5]}"
    return hero(active[3], sub, C["teal"])


def vpn_rows(d):
    up = {v["name"]: v for v in d["vpns"]}
    rows = []
    for name in d["vpn_profiles"]:
        v = up.get(name)
        p = d["pending"].get(name)
        sub = p or (f"{v['kind']} · {v['ip']}" if v and v["ip"] else (v["kind"] if v else "off"))
        rows.append(item("\U000F0582", name, sub, "connected" if v else "", active=bool(v),
                         on_click=None if p else (lambda n=name, on=bool(v):
                                                  nm(n, "connection", "down" if on else "up", "id", n,
                                                     done_msg="disconnecting…" if on else "connecting…")),
                         tooltip="Disconnect" if v else "Connect"))
    return rows


def wifi_rows(d):
    rows = []
    for n in d["nets"][:20]:
        on = n[0] == "yes"
        secured = bool(n[6]) and n[6] != "--"
        known = n[1] in d["known"]
        sig = int(n[2] or 0)
        p = d["pending"].get(n[1])
        sub = p or ("connected" if on else ("saved" if known else ("secured" if secured else "open")))
        right = ("\U000F033E  " if secured else "") + f"{sig}%"
        rows.append(item(N.sig_icon(sig), n[1], sub, right, active=on,
                         on_click=None if on or p else (lambda s=n[1], sec=secured, k=known:
                                                        connect(s, sec, k, d["saved"].get(s))),
                         tooltip=None if on else ("Connect" if known or not secured
                                                  else "Connect (asks for the password)")))
    return rows


def build(d):
    info = d["info"]
    box = vbox(header("\U000F05A9", "Network", switch(d["radio"], set_radio)), current(d))
    if info:
        box.append(vbox(kv("IP address", info["ip"]), kv("Gateway", info["gw"]),
                        kv("DNS", info["dns"]) if info["dns"] else None,
                        kv("Speed", f"⇣ {info['down']}   ⇡ {info['up']}", C["green"]), margin_top=8))
    if d["vpn_profiles"]:
        box.append(section("VPN"))
        box.append(item_list(vpn_rows(d)))
    if d["radio"]:
        box.append(section("Wi-Fi networks"))
        box.append(scrolled(item_list(wifi_rows(d), "No networks found"), 230))
    if d["error"]:
        box.append(label(d["error"], "note", wrap=True))

    box.append(footer(button("\U000F0450  Rescan", lambda: (sh("nmcli", "dev", "wifi", "rescan"),
                                                           live.refresh(delay=3000))),
                      right=[button("\U000F0493  nmtui", lambda: in_terminal("nmtui"))]))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 2000, 380)
