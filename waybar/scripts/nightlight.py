#!/usr/bin/env -S python3 -B
"""Waybar night light (hyprsunset).

  nightlight.py icon|text   -> JSON for Waybar
  nightlight.py toggle      -> on/off
  nightlight.py warmer      -> -250K (only while on)
  nightlight.py cooler      -> +250K (only while on)

The chosen temperature is remembered between toggles and reboots.
"""
import os
import subprocess
import sys
import time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

STATE = os.path.join(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state")), "nightlight-temp")
DEFAULT, MIN, MAX, STEP = 4000, 2500, 6000, 250
SIGNAL = 9
ON, OFF = "\U000F0594", "\U000F0599"       # moon / sun


def temp():
    try:
        t = int(open(STATE).read())
        return min(MAX, max(MIN, t))
    except (OSError, ValueError):
        return DEFAULT


def running():
    return subprocess.run(["pgrep", "-x", "hyprsunset"], capture_output=True).returncode == 0


def refresh():
    bar_signal(SIGNAL)


def save(t):
    """Remember the temperature (also used by nightpanel.py)."""
    write_atomic(STATE, str(t))


def adjust(delta):
    if not running():
        return
    t = min(MAX, max(MIN, temp() + delta))
    save(t)
    subprocess.run(["hyprctl", "hyprsunset", "temperature", str(t)], capture_output=True)
    refresh()


def toggle(on=None):
    """Turn hyprsunset on/off (on=None: flip it) at the saved temperature."""
    if on is None:
        on = not running()
    if not on:
        subprocess.run(["pkill", "-x", "hyprsunset"])
    else:
        subprocess.Popen(["hyprsunset", "-t", str(temp())], stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)


def feel(t):
    return ("candlelight" if t <= 3000 else "warm" if t <= 4000 else "soft" if t <= 5000 else "barely tinted")


def view():
    """(icon, text, class) for the bar (bard.py publishes it)."""
    on = running()
    t = temp()
    return ON if on else OFF, f"{t}K" if on else "Off", "on" if on else "off"


def show(mode):
    emit(mode, *view())


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "icon"
    if cmd == "toggle":
        toggle()
        time.sleep(0.2)
        refresh()
    elif cmd == "warmer":
        adjust(-STEP)
    elif cmd == "cooler":
        adjust(+STEP)
    else:
        show(cmd)
