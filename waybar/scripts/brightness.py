#!/usr/bin/env -S python3 -B
"""Waybar brightness module for the screen in use, whichever it is: an external
monitor over DDC/CI (ddcutil; its I²C bus found with `ddcutil detect`), or else the
laptop panel's backlight (brightnessctl, through logind: no root needed).

  brightness.py icon|text    -> JSON for Waybar (reads a cached value; DDC is slow)
  brightness.py up|down      -> ±STEP
  brightness.py preset       -> cycle 25 → 50 → 75 → 100
  brightness.py sync         -> look for the screen again and re-read its real value
  brightness.py dim|restore  -> hypridle: down to DIM_LEVEL while idle, then back

Changes show in the bar at once; the writes happen behind a lock so fast scrolling
only sends the latest value instead of queueing dozens of slow DDC writes.
"""
import fcntl
import glob
import hashlib
import json
import os
import re
import sys
import time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

STEP = 5
PRESETS = (25, 50, 75, 100)
DIM_LEVEL = 10            # brightness while idle-dimmed (hypridle, rice.toml [idle] dim)
SIGNAL = 11
MAX_AGE = 300             # re-read from the screen at most every 5 min (picks up OSD changes)

CACHE = f"{RUNTIME_DIR}/brightness.json"              # {"screen": key(), "value": %} for the bar
TARGET = f"{RUNTIME_DIR}/brightness.target"           # the newest value waiting to be written
LOCK = f"{RUNTIME_DIR}/brightness.lock"               # held while talking to the screen
STATE_LOCK = f"{RUNTIME_DIR}/brightness.state"        # held briefly around cache/target updates
DIMMED = f"{RUNTIME_DIR}/brightness.dimmed"           # {"screen", "value"} to restore, while idle-dimmed
DETECTED = f"{RUNTIME_DIR}/ddc-displays.json"         # `ddcutil detect`, until what's plugged in changes

ICONS = ["\U000F00DE", "\U000F00DF", "\U000F00E0"]   # low / mid / high


# ── Which screen ───────────────────────────────────────

def _plugged():
    """The external screens plugged in, {port: EDID hash}: swapping one monitor for
    another on the same port counts as a change too."""
    out = {}
    for d in glob.glob("/sys/class/drm/card*-*"):
        port = os.path.basename(d).split("-", 1)[1]   # card1-DP-2 → DP-2
        if port.startswith("eDP") or read(f"{d}/status") != "connected":
            continue
        try:
            with open(f"{d}/edid", "rb") as f:
                out[port] = hashlib.sha1(f.read()).hexdigest()[:12]
        except OSError:
            out[port] = ""
    return out


def ddc_displays():
    """{port: [i2c bus, "Make Model"]} of the external screens that answer over DDC/CI.
    `ddcutil detect` takes ~0.5 s, so its answer is kept until what's plugged in changes."""
    plugged = _plugged()
    try:
        cached = json.loads(read(DETECTED) or "")
        if cached["plugged"] == plugged:
            return cached["displays"]
    except (ValueError, KeyError, TypeError):
        pass
    displays = {}
    for block in cmd_out("ddcutil", "detect", "--brief", timeout=20).split("\n\n"):
        bus = re.search(r"I2C bus:\s*/dev/i2c-(\d+)", block)
        port = re.search(r"DRM connector:\s*card\d+-(\S+)", block)
        model = re.search(r"Monitor:\s*([^:\n]*):([^:\n]*)", block)
        if bus and port and not block.lstrip().startswith("Invalid display"):
            name = " ".join(x.strip() for x in model.groups() if x.strip()) if model else ""
            displays[port[1]] = [bus[1], name or port[1]]
    write_atomic(DETECTED, json.dumps({"plugged": plugged, "displays": displays}))
    return displays


def backlight():
    """The laptop panel's backlight device (/sys/class/backlight), or None."""
    devs = sorted(os.listdir("/sys/class/backlight")) if os.path.isdir("/sys/class/backlight") else []
    return devs[0] if devs else None


def screen():
    """The screen whose brightness this module shows, or None: an external one that's
    on and answers over DDC/CI (the focused one first), else the laptop panel's
    backlight while the panel is on.
    {"kind": "ddc"|"backlight", "name", "port", "bus"|"device"}"""
    try:
        mons = json.loads(cmd_out("hyprctl", "monitors", "-j") or "[]")   # the ones that are on
    except ValueError:
        mons = []
    mons.sort(key=lambda m: not m.get("focused"))
    ddc = ddc_displays() if any(not m["name"].startswith("eDP") for m in mons) else {}
    for m in mons:
        if m["name"] in ddc:
            bus, name = ddc[m["name"]]
            return {"kind": "ddc", "name": name, "port": m["name"], "bus": bus}
    panel = next((m["name"] for m in mons if m["name"].startswith("eDP")), None)
    if panel and (dev := backlight()):
        return {"kind": "backlight", "name": "Laptop screen", "port": panel, "device": dev}
    return None


def key(s):
    return s and (f"ddc:{s['bus']}" if s["kind"] == "ddc" else f"backlight:{s['device']}")


# ── Reading and writing it ─────────────────────────────

def ddc(s, *args):
    """ddcutil's stdout for screen s, or "" if it failed (monitor off or not answering)."""
    return cmd_out("ddcutil", "--bus", s["bus"], "--noverify", "--sleep-multiplier", "0.5", *args, timeout=10)


def read_now(s):
    """Screen s's real brightness in %, or None."""
    if s["kind"] == "ddc":
        parts = ddc(s, "getvcp", "10", "--brief").split()   # VCP 10 C <cur> <max>
        if len(parts) >= 5 and parts[3].isdigit():
            return round(int(parts[3]) * 100 / max(int(parts[4]), 1))
        return None
    cur = read(f"/sys/class/backlight/{s['device']}/brightness", int)
    top = read(f"/sys/class/backlight/{s['device']}/max_brightness", int)
    return round(cur * 100 / top) if cur is not None and top else None


def write_now(s, v):
    if s["kind"] == "ddc":
        ddc(s, "setvcp", "10", str(v))
    else:   # never 0: a backlight at 0 is a black screen
        cmd_out("brightnessctl", "-q", "-d", s["device"], "set", f"{max(v, 1)}%", timeout=5)


def cached(s=None):
    """The bar's value for screen s (default: the one in use), or None."""
    try:
        c = json.loads(read(CACHE) or "")
    except ValueError:
        return None
    v = c.get("value") if c.get("screen") == key(s or screen()) else None
    return v if isinstance(v, int) and 0 <= v <= 100 else None


def _remember(s, v):
    write_atomic(CACHE, json.dumps({"screen": key(s), "value": v}))


def lock(path, block=False):
    """The open lock file, holding an exclusive flock (the caller closes it), or None
    when it's taken and block=False."""
    fd = open(path, "w")  # noqa: SIM115 (handed to the caller)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | (0 if block else fcntl.LOCK_NB))
        return fd
    except BlockingIOError:
        fd.close()
        return None


def sync(s, block=False):
    """Read screen s's real brightness into the cache (block: wait for a change that's
    talking to the screen instead of giving up)."""
    fd = lock(LOCK, block)
    if not fd:
        return
    try:
        v = read_now(s)
        if v is not None:
            _remember(s, v)
    finally:
        fd.close()


def resync():
    """Look for the screen again (something was plugged in or out), read its real
    brightness, update the bar."""
    remove(CACHE)
    if (s := screen()):
        sync(s)
    bar_signal(SIGNAL)


def icon(v):
    return ICONS[2] if v is None else ICONS[0] if v < 34 else ICONS[1] if v < 67 else ICONS[2]


def change(s, fn):
    """Update screen s's value with fn(current) and show it at once, then write it.
    Only one process talks to the screen; the others just leave the newest value in
    TARGET for it to pick up."""
    with open(STATE_LOCK, "w") as st:
        fcntl.flock(st, fcntl.LOCK_EX)
        cur = cached(s)
        if cur is None:
            return
        v = max(0, min(100, fn(cur)))
        _remember(s, v)
        write_atomic(TARGET, str(v))
        fd = lock(LOCK)
    bar_signal(SIGNAL)
    if not fd:
        return
    try:
        while True:
            t = read(TARGET, int)
            if t is None:
                return
            write_now(s, t)
            with open(STATE_LOCK, "w") as st:
                fcntl.flock(st, fcntl.LOCK_EX)
                if read(TARGET, int) == t:
                    os.remove(TARGET)
                    fd.close()   # release while still holding the state lock
                    return
    finally:
        fd.close()


def dim():
    """Idle (hypridle): keep the brightness to come back to, and turn it down."""
    if os.path.exists(DIMMED) or not (s := screen()):
        return
    with lock(LOCK, block=True):
        cur = read_now(s)
        if cur is None:
            return
        write_atomic(DIMMED, json.dumps({"screen": key(s), "value": cur}))
        if cur > DIM_LEVEL:
            write_now(s, DIM_LEVEL)


def restore():
    """Back from idle: the brightness from before, on the screen it was dimmed on."""
    try:
        d = json.loads(read(DIMMED) or "")
    except ValueError:
        d = None
    remove(DIMMED)
    s = screen()
    if d and s and key(s) == d.get("screen"):
        with lock(LOCK, block=True):
            write_now(s, d["value"])
        _remember(s, d["value"])
        bar_signal(SIGNAL)


def view():
    """(icon, text, class) for the bar. Reads the screen when the cached value is
    missing or old (not while idle-dimmed); bard.py is the only caller."""
    s = screen()
    if not s:
        return ICONS[2], "--", "offline"   # no screen with adjustable brightness
    v = cached(s)
    try:
        stale = time.time() - os.path.getmtime(CACHE) > MAX_AGE
    except OSError:
        stale = True
    if (v is None or stale) and not os.path.exists(DIMMED):
        sync(s, block=True)
        v = cached(s)
    if v is None:
        return ICONS[2], "--", "offline"   # monitor not answering over DDC/CI
    return icon(v), f"{v}%", "low" if v < 34 else ""


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "icon"
    if cmd == "sync":
        resync()
    elif cmd == "dim":
        dim()
    elif cmd == "restore":
        restore()
    elif cmd in ("up", "down", "preset"):
        s = screen()
        if not s:
            return
        if cached(s) is None:
            sync(s)
        step = {"up": lambda c: c + STEP, "down": lambda c: c - STEP,
                "preset": lambda c: next((p for p in PRESETS if p > c), PRESETS[0])}[cmd]
        change(s, step)
    else:
        emit(cmd, *view())


if __name__ == "__main__":
    main()
