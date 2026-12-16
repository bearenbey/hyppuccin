#!/usr/bin/env -S python3 -B
"""Waybar "keep awake" module: holds a systemd idle inhibitor, which hypridle honours.

  idle.py icon|text   -> JSON for Waybar
  idle.py toggle      -> on (until turned off) / off
  idle.py hour        -> on for 1 hour (restarts the timer if already on)
"""
import json
import os
import re
import time

from common import RUNTIME_DIR, arg, bar_signal, cmd_out, emit, kill, pids_of, read, remove, spawn, write_atomic

SIGNAL = 12
WHO = "Waybar keep-awake"
UNTIL = f"{RUNTIME_DIR}/idle-inhibit.until"
HYPRIDLE = os.path.expanduser("~/.config/hypr/hypridle.conf")
ON, OFF = "\U000F04B3", "\U000F04B2"      # md-sleep_off (kept awake) / md-sleep; coffee is hyppuccin's own
LISTENER = re.compile(r"listener\s*\{[^}]*?timeout\s*=\s*(\d+)[^}]*?on-timeout\s*=\s*([^\n]+)")


def pids():
    """Pids of our systemd-inhibit, found in /proc by its --who= (no pgrep process)."""
    return pids_of("systemd-inhibit", f"--who={WHO}")


def stop():
    kill(pids())
    remove(UNTIL)


def start(seconds=None):
    """Keep awake for `seconds`, or until stop()."""
    stop()
    spawn("systemd-inhibit", "--what=idle", f"--who={WHO}", "--why=Turned on from Waybar",
          "sleep", str(seconds) if seconds else "infinity")
    if seconds:   # "<end time> <duration>": the drawer highlights the duration it was started with
        write_atomic(UNTIL, f"{int(time.time() + seconds)} {int(seconds)}")


def _timer():
    """(end, duration) of the running timer, or (None, None)."""
    try:
        parts = (read(UNTIL) or "").split()
        return int(parts[0]), int(parts[1]) if len(parts) > 1 else None
    except (ValueError, IndexError):
        return None, None


def until():
    """When the keep-awake timer ends (epoch seconds), or None."""
    return _timer()[0]


def duration():
    """The duration (seconds) the running timer was started with, or None."""
    return _timer()[1]


def stages():
    """(label, minutes) for each hypridle listener, in order (idlepanel.py)."""
    out = []
    for timeout, cmd in LISTENER.findall(read(HYPRIDLE) or ""):
        label = ("Dim" if "dim" in cmd or "brightness" in cmd else "Lock" if "lock" in cmd
                 else "Screen off" if "dpms" in cmd else "Suspend" if "suspend" in cmd else "Run")
        out.append((label, int(timeout) // 60))
    return out


def others():
    """Other apps currently holding an idle inhibitor (e.g. a video player). Read as
    JSON: in the plain table, a name with a space ("Realtime Kit") shifts every column."""
    try:
        held = json.loads(cmd_out("systemd-inhibit", "--list", "--json=short", "--no-pager") or "[]")
        return [i["who"] for i in held if "idle" in i["what"].split(":") and i["who"] != WHO]
    except (ValueError, TypeError, KeyError, AttributeError):
        return []


def status():
    """(active, end): whether keep-awake is on, and when it stops (None = until turned
    off). An expired timer is cleaned up here."""
    active = bool(pids())
    end = until() if active else None
    if end and end <= time.time():
        stop()
        active, end = False, None
    return active, end


def view():
    """(icon, text, class) for the bar (bard.py publishes it; `idle.py icon` prints it)."""
    active, end = status()
    if not active:
        return OFF, "Off", "deactivated"
    return ON, f"{(end - time.time()) / 60:.0f}m" if end else "On", "activated"


if __name__ == "__main__":
    cmd = arg()
    if cmd == "toggle":
        stop() if pids() else start()
        time.sleep(0.2)
        bar_signal(SIGNAL)
    elif cmd == "hour":
        start(3600)
        time.sleep(0.2)
        bar_signal(SIGNAL)
    else:
        emit(cmd, *view())
