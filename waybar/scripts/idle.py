#!/usr/bin/env -S python3 -B
"""Waybar "keep awake" module: holds a systemd idle inhibitor, which hypridle honours.

  idle.py icon|text   -> JSON for Waybar
  idle.py toggle      -> on (until turned off) / off
  idle.py hour        -> on for 1 hour (restarts the timer if already on)
"""
import os
import re
import subprocess
import sys
import time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

SIGNAL = 12
WHO = "Waybar keep-awake"
UNTIL = f"{RUNTIME_DIR}/idle-inhibit.until"
HYPRIDLE = os.path.expanduser("~/.config/hypr/hypridle.conf")
ON, OFF = "\U000F0176", "\U000F0FAA"      # coffee / coffee-off


def pids():
    """Our systemd-inhibit processes. Matched via /proc rather than `pgrep -f`, which
    would also match the other half of the drawer's pgrep running at the same time."""
    out = []
    for p in os.listdir("/proc"):
        if not p.isdigit():
            continue
        try:
            argv = open(f"/proc/{p}/cmdline", "rb").read().split(b"\0")
        except OSError:
            continue
        if argv and argv[0].endswith(b"systemd-inhibit") and f"--who={WHO}".encode() in argv:
            out.append(p)
    return out


def stop():
    for p in pids():
        subprocess.run(["kill", p])
    try:
        os.remove(UNTIL)
    except OSError:
        pass


def start(seconds=None):
    stop()
    subprocess.Popen(["systemd-inhibit", "--what=idle", f"--who={WHO}", "--why=Turned on from Waybar",
                      "sleep", str(seconds) if seconds else "infinity"],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    if seconds:   # "<end time> <duration>": the drawer highlights the duration it was started with
        write_atomic(UNTIL, f"{int(time.time() + seconds)} {int(seconds)}")


def _timer():
    try:
        parts = open(UNTIL).read().split()
        return int(parts[0]), int(parts[1]) if len(parts) > 1 else None
    except (OSError, ValueError, IndexError):
        return None, None


def until():
    """When the keep-awake timer ends (epoch seconds), or None."""
    return _timer()[0]


def duration():
    """The duration (seconds) the running timer was started with, or None."""
    return _timer()[1]


def stages():
    """(label, minutes) for each hypridle listener, in order (idlepanel.py)."""
    try:
        conf = open(HYPRIDLE).read()
    except OSError:
        return []
    out = []
    for timeout, cmd in re.findall(r"listener\s*\{[^}]*?timeout\s*=\s*(\d+)[^}]*?on-timeout\s*=\s*([^\n]+)", conf):
        label = ("Dim" if "dim" in cmd or "brightness" in cmd else "Lock" if "lock" in cmd
                 else "Screen off" if "dpms" in cmd else "Suspend" if "suspend" in cmd else "Run")
        out.append((label, int(timeout) // 60))
    return out


def others():
    """Other apps currently holding an idle inhibitor (e.g. a video player)."""
    out = []
    for line in cmd_out("systemd-inhibit", "--list", "--no-pager", "--no-legend").splitlines():
        parts = line.split(None, 7)
        if len(parts) >= 6 and "idle" in parts[5].split(":") and not line.startswith("Waybar"):
            out.append(parts[0])
    return out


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


def show(mode):
    emit(mode, *view())


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "icon"
    if cmd == "toggle":
        stop() if pids() else start()
        time.sleep(0.2)
        bar_signal(SIGNAL)
    elif cmd == "hour":
        start(3600)
        time.sleep(0.2)
        bar_signal(SIGNAL)
    else:
        show(cmd)
