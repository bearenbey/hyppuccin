#!/usr/bin/env -S python3 -B
"""Monitor settings for the control centre (ccpanel.py): read the outputs, apply a
mode / scale / VRR change live, and remember it.

  monitors.py            print the outputs and their current settings

Picks are saved as "<output> <mode> <scale> <vrr>" lines in
~/.local/state/rice/monitors; hyprland.lua reads them, so they survive reloads
and logins. Positions stay "auto" (as in hyprland.lua)."""
import json
import os
import subprocess
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

STATE = os.path.join(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state")),
                     "rice", "monitors")
SCALES = (1, 1.25, 1.5, 2)


def _mode(w, h, hz):
    return f"{w}x{h}@{hz:.2f}"


def parse_mode(s):
    """"1920x1080@119.88Hz" -> (1920, 1080, 119.88)"""
    res, hz = s.removesuffix("Hz").split("@")
    w, h = res.split("x")
    return int(w), int(h), float(hz)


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
    r = subprocess.run(["hyprctl", "eval", lua], capture_output=True, text=True, timeout=10)
    return None if r.stdout.strip() == "ok" else (r.stdout or r.stderr).strip()[:120] or "hyprctl failed"


def saved():
    out = {}
    try:
        for line in open(STATE):
            p = line.split()
            if len(p) == 4:
                out[p[0]] = {"mode": p[1], "scale": p[2], "vrr": p[3] == "1"}
    except OSError:
        pass
    return out


def save(name, mode, scale, vrr):
    s = saved()
    s[name] = {"mode": mode, "scale": fmt_scale(scale), "vrr": vrr}
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    write_atomic(STATE, "".join(f"{n} {v['mode']} {v['scale']} {1 if v['vrr'] else 0}\n" for n, v in s.items()))


if __name__ == "__main__":
    for o in outputs():
        print(f"{o['name']:8} {'off' if o['disabled'] else o['mode']:20} scale {fmt_scale(o['scale'])}"
              f"  vrr {'on' if o['vrr'] else 'off'}  {o['desc']}")
