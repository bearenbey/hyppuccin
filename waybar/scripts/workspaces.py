#!/usr/bin/env -S python3 -B
"""Waybar workspace buttons that show and switch each workspace's tiling layout.

  workspaces.py watch     -> follow Hyprland's event socket and keep one JSON file per
                             button up to date in $XDG_RUNTIME_DIR/rice-ws/ (1..10,
                             special), signalling Waybar when one changes. bard.py runs
                             this (run()); the command is for testing.
  workspaces.py click N   -> another workspace: go there. The active one: move it to
                             the next layout in rice.toml [tiling.colors] and save it.
  workspaces.py next      -> move the active workspace to its next layout (SUPER+T)
  workspaces.py special   -> show / hide the scratchpad (special:magic)

Each button (custom/ws#N) just `cat`s its file on signal 13, so ten buttons cost one
Python process instead of ten. A button's classes are its layout name, plus
"active" / "occupied" / "empty"; waybar/theme.css.tmpl colours them by layout.
Picks are saved as "<workspace> <layout>" lines in $XDG_STATE_HOME/rice/workspace-layouts,
which hyprland.lua reads into its workspace rules, so they survive reloads and logins.
"""
import json
import os
import select
import socket
import subprocess
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import RUNTIME_DIR, STATE_DIR, bar_signal, read, write_atomic  # noqa: E402
from theme import TILING_DEFAULT, TILINGS  # noqa: E402

SIGNAL = 13
OUT = f"{RUNTIME_DIR}/rice-ws"
STATE = os.path.join(STATE_DIR, "rice", "workspace-layouts")
ALWAYS = range(1, 6)     # shown even when empty (the old persistent-workspaces)
ALL = range(1, 11)
SPECIAL = "magic"
SPECIAL_ICON = "\U000F0831"   # 󰠱
EVENTS = {"workspace", "workspacev2", "focusedmon", "focusedmonv2", "createworkspace",
          "createworkspacev2", "destroyworkspace", "destroyworkspacev2", "moveworkspace",
          "moveworkspacev2", "openwindow", "closewindow", "movewindow", "movewindowv2",
          "activespecial", "activespecialv2", "configreloaded", "urgent"}


def hypr(*args):
    try:
        return json.loads(subprocess.run(["hyprctl", *args, "-j"], capture_output=True,
                                         text=True, timeout=3).stdout or "null")
    except Exception:
        return None


def hypr_batch(*queries):
    """Several `hyprctl -j` queries in one process: [workspaces, activeworkspace, …]."""
    try:
        out = subprocess.run(["hyprctl", "--batch", ";".join(f"j/{q}" for q in queries)],
                             capture_output=True, text=True, timeout=3).stdout
        dec, pos, res = json.JSONDecoder(), 0, []
        while len(res) < len(queries):
            while pos < len(out) and out[pos].isspace():
                pos += 1
            obj, pos = dec.raw_decode(out, pos)
            res.append(obj)
        return res
    except Exception:
        return [hypr(q) for q in queries]   # fall back to one call each


def saved():
    """{workspace: layout} picked by the user (the others use TILING_DEFAULT)."""
    out = {}
    for line in (read(STATE) or "").splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1] in TILINGS:
            out[parts[0]] = parts[1]
    return out


def save(ws, layout):
    picks = saved()
    if layout == TILING_DEFAULT:
        picks.pop(str(ws), None)
    else:
        picks[str(ws)] = layout
    write_atomic(STATE, "".join(f"{k} {v}\n" for k, v in sorted(picks.items(), key=lambda kv: int(kv[0]))))


def layout_of(ws, workspaces=None):
    """The workspace's layout: Hyprland's if it exists, else what it will be created with."""
    for w in workspaces if workspaces is not None else hypr("workspaces") or []:
        if w.get("id") == ws:
            return w.get("tiledLayout") or TILING_DEFAULT
    return saved().get(str(ws), TILING_DEFAULT)


_last = {}   # button → the line last written to its file


def render():
    """Rewrite the button files; signal Waybar if any changed."""
    workspaces, act, monitors = hypr_batch("workspaces", "activeworkspace", "monitors")
    workspaces = workspaces or []
    active = (act or {}).get("id")
    by_id = {w["id"]: w for w in workspaces if "id" in w}
    special_shown = any((m.get("specialWorkspace") or {}).get("name") == f"special:{SPECIAL}"
                        for m in monitors or [] if m.get("focused"))
    files = {}
    for n in ALL:
        w = by_id.get(n)
        if not w and n not in ALWAYS:
            files[str(n)] = {"text": ""}
            continue
        layout = layout_of(n, workspaces)
        cls = [layout, "active" if n == active else "occupied" if w and w.get("windows") else "empty"]
        files[str(n)] = {"text": str(n), "class": cls}
    files["special"] = ({"text": SPECIAL_ICON, "class": ["special"]} if special_shown else {"text": ""})

    changed = False
    for name, data in files.items():
        line = json.dumps(data) + "\n"
        if _last.get(name) != line:
            write_atomic(f"{OUT}/{name}.json", line)
            _last[name] = line
            changed = True
    if changed:
        bar_signal(SIGNAL)


def run():
    """Follow Hyprland's event socket until Hyprland goes away (bard.py retries)."""
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.connect(f"{RUNTIME_DIR}/hypr/{sig}/.socket2.sock")
        render()
        buf = b""
        while True:
            data = sock.recv(65536)
            if not data:
                return   # Hyprland went away
            buf += data
            *events, buf = buf.split(b"\n")   # "name>>data" lines; buf keeps a partial one
            if not any(e.split(b">>", 1)[0].decode(errors="replace") in EVENTS for e in events):
                continue
            while select.select([sock], [], [], 0.05)[0]:   # merge a burst into one render
                more = sock.recv(65536)
                if not more:
                    return
                buf = (buf + more).rsplit(b"\n", 1)[-1]
            render()


def click(ws):
    active = (hypr("activeworkspace") or {}).get("id")
    if active != ws:
        subprocess.run(["hyprctl", "dispatch", f"hl.dsp.focus({{ workspace = {ws} }})"],
                       stdout=subprocess.DEVNULL)
        return
    cycle(ws)


def cycle(ws):
    cur = layout_of(ws)
    nxt = TILINGS[(TILINGS.index(cur) + 1) % len(TILINGS)] if cur in TILINGS else TILINGS[0]
    save(ws, nxt)
    subprocess.run(["hyprctl", "eval", f'hl.workspace_rule({{ workspace = "{ws}", layout = "{nxt}" }})'],
                   stdout=subprocess.DEVNULL)
    render()   # no Hyprland event for a layout change


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "watch"
    if cmd == "watch":
        run()
    elif cmd == "click" and len(sys.argv) > 2:
        click(int(sys.argv[2]))
    elif cmd == "next":
        ws = (hypr("activeworkspace") or {}).get("id")
        if isinstance(ws, int) and ws > 0:   # not on the scratchpad
            cycle(ws)
    elif cmd == "special":
        subprocess.run(["hyprctl", "dispatch", f'hl.dsp.workspace.toggle_special("{SPECIAL}")'],
                       stdout=subprocess.DEVNULL)
    else:
        sys.exit(__doc__)
