#!/usr/bin/env -S python3 -B
"""Monitor settings for the settings app (rice-settings → Displays): read the
outputs, apply a mode / scale / VRR change live, and remember it.

  monitors.py            print the outputs and their current settings

Picks are saved as "<screen>\t<mode>\t<scale>\t<vrr>" lines in
~/.local/state/rice/monitors; hyprland.lua reads them, so they survive reloads
and logins. <screen> is the monitor itself ("desc:<make model serial>"), so its
settings follow it to any port and another monitor in that port starts fresh;
the laptop's own panel is kept by its port (eDP-1). Older files have
"<port> <mode> <scale> <vrr>" lines, which still load. Positions stay "auto"."""
import json
import os
import subprocess

from common import STATE_DIR, cmd_out, read, write_atomic

STATE = os.path.join(STATE_DIR, "rice", "monitors")
SCALES = (1, 1.25, 1.5, 2)


def _mode(w, h, hz):
    return f"{w}x{h}@{hz:.2f}"


def parse_mode(s):
    """"1920x1080@119.88Hz" -> (1920, 1080, 119.88)"""
    res, hz = s.removesuffix("Hz").split("@")
    w, h = res.split("x")
    return int(w), int(h), float(hz)


def key(name, description):
    """What a screen's settings are kept under: the monitor ("desc:…"), the laptop
    panel by its port."""
    return name if name.startswith("eDP") or not description else f"desc:{description}"


def kind(name):
    """How a screen is connected, in words."""
    if name.startswith("eDP"):
        return "Laptop screen"
    if name.startswith("HDMI"):
        return "HDMI"
    if name.startswith("DP"):
        return "DisplayPort / USB-C"
    return name.split("-")[0]


def outputs():
    """Every output Hyprland knows (also disabled ones), with its current mode, the
    modes it offers (best first) and its scale / VRR."""
    try:
        mons = json.loads(cmd_out("hyprctl", "monitors", "all", "-j") or "[]")
    except ValueError:
        return []
    out = []
    for m in mons:
        modes = sorted({parse_mode(s) for s in m.get("availableModes", [])},
                       key=lambda x: (x[0] * x[1], x[2]), reverse=True)
        cur = (m["width"], m["height"], m["refreshRate"])
        # the reported rate (144.00301) is the nearest offered one (144.00)
        same = [x for x in modes if x[:2] == cur[:2]]
        if same:
            cur = min(same, key=lambda x: abs(x[2] - cur[2]))
        out.append({"name": m["name"], "desc": f"{m.get('make', '')} {m.get('model', '')}".strip() or m["description"],
                    "key": key(m["name"], m.get("description", "")), "kind": kind(m["name"]),
                    "disabled": m.get("disabled", False), "mode": _mode(*cur), "res": cur[:2], "hz": cur[2],
                    "modes": [_mode(*x) for x in modes], "scale": round(m.get("scale", 1), 2),
                    "vrr": bool(m.get("vrr")), "focused": m.get("focused", False)})
    return out


def fmt_scale(s):
    return f"{float(s):g}"


def apply(name, mode, scale, vrr):
    """Change an output now (hyprland.lua isn't touched; save() makes it stick)."""
    lua = (f'hl.monitor({{ output = "{name}", mode = "{mode}", position = "auto", '
           f'scale = "{fmt_scale(scale)}", vrr = {1 if vrr else 0} }})')
    try:
        r = subprocess.run(["hyprctl", "eval", lua], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError) as e:
        return str(e)[:120]
    return None if r.stdout.strip() == "ok" else (r.stdout or r.stderr).strip()[:120] or "hyprctl failed"


def saved():
    """{screen: {"mode", "scale", "vrr"}} as saved by save() (screen: see key())."""
    out = {}
    for line in (read(STATE) or "").splitlines():
        p = line.split("\t") if "\t" in line else line.split()   # tabs: a description has spaces
        if len(p) == 4:
            out[p[0]] = {"mode": p[1], "scale": p[2], "vrr": p[3] == "1"}
    return out


def _write(s):
    write_atomic(STATE, "".join(f"{k}\t{v['mode']}\t{v['scale']}\t{1 if v['vrr'] else 0}\n" for k, v in s.items()))


def save(screen, mode, scale, vrr, at=None):
    """at: where a screen that isn't saved goes in the file (Settings' Undo of
    forget() puts it back in its place); else it goes last."""
    s = saved()
    v = {"mode": mode, "scale": fmt_scale(scale), "vrr": vrr}
    if at is not None and screen not in s:
        items = list(s.items())
        items.insert(min(at, len(items)), (screen, v))
        s = dict(items)
    else:
        s[screen] = v
    _write(s)


def forget(screen):
    s = saved()
    if s.pop(screen, None):
        _write(s)


if __name__ == "__main__":
    for o in outputs():
        print(f"{o['name']:8} {'off' if o['disabled'] else o['mode']:20} scale {fmt_scale(o['scale'])}"
              f"  vrr {'on' if o['vrr'] else 'off'}  {o['desc']}")
