#!/usr/bin/env -S python3 -B
"""Waybar night light (hyprsunset).

  nightlight.py icon|text   -> JSON for Waybar
  nightlight.py toggle      -> on/off
  nightlight.py warmer      -> -250K (only while on)
  nightlight.py cooler      -> +250K (only while on)

The chosen temperature is remembered between toggles and reboots.
"""
import contextlib
import os
import time

from common import STATE_DIR, arg, bar_signal, cmd_out, emit, kill, pids_of, read, spawn, write_atomic

STATE = os.path.join(STATE_DIR, "rice", "nightlight-temp")
OLD_STATE = os.path.join(STATE_DIR, "nightlight-temp")   # where it was until 2.2: moved on first read
DEFAULT, MIN, MAX, STEP = 4000, 2500, 6000, 250
SIGNAL = 9
ON, OFF = "\U000F0594", "\U000F0599"       # moon / sun


def temp():
    """The saved temperature (K)."""
    if not os.path.exists(STATE) and os.path.exists(OLD_STATE):
        with contextlib.suppress(OSError):
            os.makedirs(os.path.dirname(STATE), exist_ok=True)
            os.replace(OLD_STATE, STATE)
    t = read(STATE, int)
    return DEFAULT if t is None else min(MAX, max(MIN, t))


def running():
    return bool(pids_of("hyprsunset"))


def save(t):
    """Remember the temperature (also used by nightpanel.py)."""
    write_atomic(STATE, str(t))


def adjust(delta):
    if not running():
        return
    t = min(MAX, max(MIN, temp() + delta))
    save(t)
    cmd_out("hyprctl", "hyprsunset", "temperature", str(t))
    bar_signal(SIGNAL)


def toggle(on=None):
    """Turn hyprsunset on/off (on=None: flip it) at the saved temperature."""
    pids = pids_of("hyprsunset")
    if on is None:
        on = not pids
    if not on:
        kill(pids)
    elif not pids:   # never a second one
        spawn("hyprsunset", "-t", str(temp()))


def feel(t):
    return ("Candlelight" if t <= 3000 else "Warm" if t <= 4000 else "Soft" if t <= 5000 else "Barely tinted")


def view():
    """(icon, text, class) for the bar (bard.py publishes it)."""
    on = running()
    t = temp()
    return ON if on else OFF, f"{t}K" if on else "Off", "on" if on else "off"


if __name__ == "__main__":
    cmd = arg()
    if cmd == "toggle":
        toggle()
        time.sleep(0.2)
        bar_signal(SIGNAL)
    elif cmd == "warmer":
        adjust(-STEP)
    elif cmd == "cooler":
        adjust(+STEP)
    else:
        emit(cmd, *view())
