#!/usr/bin/env -S python3 -B
"""Waybar network module, run by bard.py; `wifi.py icon|text` prints it once.
(the nmcli readers are also netpanel.py's)"""
import re
import time

from common import arg, cmd_out, emit, esc, read, watch

SIGNAL = 18
ICONS = ["\U000F092F", "\U000F091F", "\U000F0922", "\U000F0925", "\U000F0928"]
_counted = {}   # device → (rx bytes, tx bytes, when) at the last rates() call


def split(line):
    """The fields of an `nmcli -t` line (":" separated, "\\:" inside a field)."""
    return [f.replace("\\:", ":") for f in re.split(r"(?<!\\):", line)]


def sig_icon(s):
    return ICONS[min(4, int(s) // 20)]


def band(freq):
    """nmcli's FREQ ("5955 MHz") as the band people know. 6 GHz starts at 5925 MHz, so
    the first digit can't tell 5 from 6 GHz."""
    mhz = int(m[0]) if (m := re.match(r"\d+", freq)) else 0
    return "6 GHz" if mhz >= 5925 else "5 GHz" if mhz >= 4900 else "2.4 GHz"


def human(bps):
    for unit in ("B/s", "kB/s", "MB/s", "GB/s"):
        if bps < 1000:
            return f"{bps:.0f} {unit}" if unit == "B/s" else f"{bps:.1f} {unit}"
        bps /= 1000
    return f"{bps:.1f} TB/s"


def rates(dev):
    """(down, up) bytes per second on `dev` since the previous call (netpanel.py)."""
    rx = read(f"/sys/class/net/{dev}/statistics/rx_bytes", int)
    tx = read(f"/sys/class/net/{dev}/statistics/tx_bytes", int)
    if rx is None or tx is None:
        return 0, 0
    now = time.monotonic()
    p, _counted[dev] = _counted.get(dev), (rx, tx, now)
    if not p:
        return 0, 0
    dt = max(now - p[2], 0.1)
    return (rx - p[0]) / dt, (tx - p[1]) / dt


def vpns(details=True):
    """Active VPN connections (WireGuard and NetworkManager VPN plugins like OpenVPN).
    details=False gives only name/dev/kind (no extra nmcli calls), for the bar."""
    out = []
    for line in cmd_out("nmcli", "-t", "-f", "NAME,TYPE,DEVICE", "connection", "show", "--active").splitlines():
        name, ctype, dev = (split(line) + ["", "", ""])[:3]
        if ctype not in ("wireguard", "vpn"):
            continue
        v = {"name": name, "dev": dev, "kind": "WireGuard" if ctype == "wireguard" else "VPN"}
        if not details:
            out.append(v)
            continue
        if ctype == "wireguard":
            info = cmd_out("nmcli", "-t", "-g", "IP4.ADDRESS,IP4.DNS", "dev", "show", dev).splitlines()
            v["ip"] = info[0].split("/")[0] if info else ""
            v["dns"] = ", ".join(x for x in info[1:] if x)
            # Only the endpoint and allowed-ips are read; keys are never shown
            peers = cmd_out("nmcli", "-g", "wireguard.peers", "connection", "show", name).replace("\\:", ":")
            m = re.search(r"endpoint=([^\s,]+)", peers)
            v["endpoint"] = m.group(1).rsplit(":", 1)[0] if m else ""
            v["full"] = "0.0.0.0/0" in peers or "::/0" in peers
        else:
            info = cmd_out("nmcli", "-t", "-g", "IP4.ADDRESS,IP4.DNS,VPN.TYPE", "connection", "show", name).splitlines()
            v["ip"] = info[0].split("/")[0] if info else ""
            v["dns"] = info[1] if len(info) > 1 else ""
            v["kind"] = (info[2].rsplit(".", 1)[-1].capitalize() if len(info) > 2 and info[2] else "VPN")
            v["endpoint"], v["full"] = "", None
        out.append(v)
    return out


def links():
    """(wifi, ethernet): the connected device rows [DEVICE, TYPE, STATE, CONNECTION] or None."""
    devs = [d for d in map(split, cmd_out("nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "dev").splitlines())
            if len(d) >= 4]
    wifi = next((d for d in devs if d[1] == "wifi" and d[2] == "connected"), None)
    eth = next((d for d in devs if d[1] == "ethernet" and d[2] == "connected"), None)
    return wifi, eth


def networks():
    """Visible Wi-Fi networks [ACTIVE, SSID, SIGNAL, FREQ, CHAN, RATE, SECURITY], one per
    SSID: the active access point first, then the strongest."""
    rows = map(split, cmd_out("nmcli", "-t", "-f", "ACTIVE,SSID,SIGNAL,FREQ,CHAN,RATE,SECURITY",
                              "dev", "wifi", "list", "--rescan", "no").splitlines())
    rows = [r[:7] for r in rows if len(r) >= 7 and r[1] and r[2].isdigit()]
    rows.sort(key=lambda r: (r[0] != "yes", -int(r[2])))
    nets, seen = [], set()
    for r in rows:
        if r[1] not in seen:
            seen.add(r[1])
            nets.append(r)
    return nets


def view():
    """(icon, text, class) for the bar."""
    wifi, eth = links()
    if eth:
        icon, text, cls = "\U000F0200", "Wired", "ethernet"
    elif wifi:
        cur = next((n for n in networks() if n[0] == "yes"), None)
        icon, text, cls = sig_icon(int(cur[2] or 0) if cur else 0), wifi[3], "wifi"
    else:
        icon, text, cls = "\U000F092E", "Offline", "disconnected"

    tunnels = vpns(details=False)
    if tunnels:
        name = tunnels[0]["name"]
        text = f"{text}  \U000F0582 {name}" if eth or wifi else f"\U000F0582 {name}"
        cls = [cls, "vpn"]
    return icon, esc(text), cls


def run(show):
    """bard.py: nmcli monitor reports connects, disconnects and VPNs; the
    signal-strength icon has no event, so it is also refreshed every 30 s."""
    watch(["nmcli", "monitor"], lambda: show(*view()), every=30)


if __name__ == "__main__":
    emit(arg(), *view())
