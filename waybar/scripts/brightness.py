#!/usr/bin/env -S python3 -B
"""Waybar brightness module for the external monitor (DDC/CI via ddcutil).

  brightness.py icon|text   -> JSON for Waybar (reads a cached value; DDC is slow)
  brightness.py up|down     -> ±STEP
  brightness.py preset      -> cycle 25 → 50 → 75 → 100
  brightness.py sync        -> re-read the real value from the monitor

Changes show in the bar at once; the DDC writes happen behind a lock so fast
scrolling only sends the latest value instead of queueing dozens of slow writes.
"""
import fcntl
import os
import re
import subprocess
import sys
import time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

MONITOR, OUTPUT = "External monitor", "DP-2"
DDC_DIM = os.path.expanduser("~/.config/hypr/scripts/ddc-dim.sh")


def _dim_setting(name, default):
    """BUS= / DIM= from ddc-dim.sh (hypridle's dimmer), so they are set in one place."""
    try:
        m = re.search(rf"^{name}=(\d+)", open(DDC_DIM).read(), re.M)
        return m.group(1) if m else default
    except OSError:
        return default


BUS = _dim_setting("BUS", "4")      # `ddcutil detect` → the monitor's I²C bus
DIM_LEVEL = int(_dim_setting("DIM", "10"))
STEP = 5
PRESETS = (25, 50, 75, 100)
SIGNAL = 11
MAX_AGE = 300             # re-read from the monitor at most every 5 min (picks up OSD changes)

RUN = RUNTIME_DIR
CACHE = f"{RUN}/ddc-brightness"
TARGET = f"{RUN}/ddc-brightness.target"
LOCK = f"{RUN}/ddc-brightness.lock"        # held while talking to the monitor
STATE_LOCK = f"{RUN}/ddc-brightness.state"  # held briefly around cache/target updates
DIMMED = f"{RUN}/ddc-dim.brightness"   # written by ddc-dim.sh while idle-dimmed

ICONS = ["\U000F00DE", "\U000F00DF", "\U000F00E0"]   # low / mid / high


def ddc(*args):
    return subprocess.run(["ddcutil", "--bus", BUS, "--noverify", "--sleep-multiplier", "0.5", *args],
                          capture_output=True, text=True, timeout=10).stdout


def read_file(path):
    try:
        v = int(open(path).read().strip())
        return v if 0 <= v <= 100 else None
    except (OSError, ValueError):
        return None


def write_file(path, v):
    write_atomic(path, str(v))


def lock(path, block=False):
    fd = open(path, "w")
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | (0 if block else fcntl.LOCK_NB))
        return fd
    except BlockingIOError:
        fd.close()
        return None


def sync(block=False):
    """Read the monitor's real brightness into the cache (block: wait for a change
    that's talking to the monitor instead of giving up)."""
    fd = lock(LOCK, block)
    if not fd:
        return
    try:
        parts = ddc("getvcp", "10", "--brief").split()   # VCP 10 C <cur> <max>
        if len(parts) >= 5 and parts[3].isdigit():
            write_file(CACHE, round(int(parts[3]) * 100 / max(int(parts[4]), 1)))
    finally:
        fd.close()


def refresh():
    bar_signal(SIGNAL)


def resync():
    """Forget the cached value, read the real one from the monitor, update the bar."""
    try:
        os.remove(CACHE)
    except OSError:
        pass
    sync()
    refresh()


def icon(v):
    return ICONS[2] if v is None else ICONS[0] if v < 34 else ICONS[1] if v < 67 else ICONS[2]


def change(fn):
    """Update the value with fn(current) and show it at once, then push it to the
    monitor. Only one process talks to the monitor; the others just leave the
    newest value in TARGET for it to pick up."""
    with open(STATE_LOCK, "w") as st:
        fcntl.flock(st, fcntl.LOCK_EX)
        cur = read_file(CACHE)
        if cur is None:
            return
        v = max(0, min(100, fn(cur)))
        write_file(CACHE, v)
        write_file(TARGET, v)
        fd = lock(LOCK)
    refresh()
    if not fd:
        return
    try:
        while True:
            t = read_file(TARGET)
            if t is None:
                return
            ddc("setvcp", "10", str(t))
            with open(STATE_LOCK, "w") as st:
                fcntl.flock(st, fcntl.LOCK_EX)
                if read_file(TARGET) == t:
                    os.remove(TARGET)
                    fd.close()   # release while still holding the state lock
                    return
    finally:
        fd.close()


def view():
    """(icon, text, class) for the bar; bard.py is the only caller that reads the
    monitor here, so the two bar halves no longer race for the DDC lock."""
    v = read_file(CACHE)
    try:
        stale = time.time() - os.path.getmtime(CACHE) > MAX_AGE
    except OSError:
        stale = True
    if (v is None or stale) and not os.path.exists(DIMMED):
        sync(block=True)
        v = read_file(CACHE)
    if v is None:
        return ICONS[2], "--", "offline"   # monitor not answering over DDC/CI
    return icon(v), f"{v}%", "low" if v < 34 else ""


def show(mode):
    emit(mode, *view())


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "icon"
    cur = read_file(CACHE)
    if cmd in ("up", "down", "preset") and cur is None:
        sync()
        cur = read_file(CACHE)
        if cur is None:
            return
    if cmd == "up":
        change(lambda c: c + STEP)
    elif cmd == "down":
        change(lambda c: c - STEP)
    elif cmd == "preset":
        change(lambda c: next((p for p in PRESETS if p > c), PRESETS[0]))
    elif cmd == "sync":
        resync()
    else:
        show(cmd)


if __name__ == "__main__":
    main()
