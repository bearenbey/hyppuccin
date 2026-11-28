#!/usr/bin/env -S python3 -B
"""Waybar battery module (follows udev), run by bard.py; `battery.py icon|text` prints
it once. (state() and look() are also batterypanel.py's)"""
import glob
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

SIGNAL = 20
ICONS = ["\U000F008E", "\U000F007A", "\U000F007B", "\U000F007C", "\U000F007D", "\U000F007E",
         "\U000F007F", "\U000F0080", "\U000F0081", "\U000F0082", "\U000F0079"]
CHARGING, PLUGGED, NONE = "\U000F0084", "\U000F06A5", "\U000F0091"
WARN, CRIT = 25, 10


def read(path, cast=str):
    try:
        return cast(open(path).read().strip())
    except (OSError, ValueError):
        return None


def hm(hours):
    m = round(hours * 60)
    return f"{m // 60}h {m % 60:02d}m" if m >= 60 else f"{m} min"


def state():
    """Battery readings as a dict, or None without a battery. Also used by batterypanel.py."""
    bat = next(iter(sorted(glob.glob("/sys/class/power_supply/BAT*"))), None)
    if not bat:
        return None
    ac = any(read(f, int) == 1 for f in glob.glob("/sys/class/power_supply/A*/online"))
    cap = read(f"{bat}/capacity", int) or 0
    status = read(f"{bat}/status") or "Unknown"

    # Energy (µWh/µW) or charge (µAh/µA × V) — drivers expose one or the other
    volt = (read(f"{bat}/voltage_now", int) or 0) / 1e6
    if read(f"{bat}/energy_now", int) is not None:
        now, full, design = (read(f"{bat}/{k}", int) or 0 for k in ("energy_now", "energy_full", "energy_full_design"))
        now, full, design = now / 1e6, full / 1e6, design / 1e6                  # Wh
        watts = (read(f"{bat}/power_now", int) or 0) / 1e6
    else:
        now, full, design = ((read(f"{bat}/{k}", int) or 0) / 1e6 * volt
                             for k in ("charge_now", "charge_full", "charge_full_design"))
        watts = (read(f"{bat}/current_now", int) or 0) / 1e6 * volt
    return {
        "path": bat, "ac": ac, "cap": cap, "status": status, "now": now, "full": full,
        "design": design, "watts": watts,
        "health": round(full / design * 100) if design else None,
        "cycles": read(f"{bat}/cycle_count", int),
        "limit": read(f"{bat}/charge_control_end_threshold", int),
        "model": " ".join(filter(None, (read(f"{bat}/manufacturer"), read(f"{bat}/model_name")))),
        "charging": status == "Charging",
        "holding": ac and status in ("Not charging", "Full"),
    }


# power-profiles-daemon modes, in drawer order: (name, pill label)
PROFILES = [("power-saver", "Saver"), ("balanced", "Balanced"), ("performance", "Performance")]


def profile():
    """Active power profile, or None without power-profiles-daemon."""
    return cmd_out("powerprofilesctl", "get").strip() or None


def look(st):
    """(icon, colour role, css class, subtitle) for a state()."""
    cap = st["cap"]
    if st["charging"]:
        return CHARGING, "green", "charging", "charging"
    if st["holding"]:
        return PLUGGED, "green", "plugged", ("plugged in · full" if st["status"] == "Full" else "plugged in · holding")
    color = "red" if cap <= CRIT else "yellow" if cap <= WARN else "teal"
    cls = "critical" if cap <= CRIT else "warning" if cap <= WARN else "discharging"
    return ICONS[min(10, cap // 10)], color, cls, "on battery"


def view():
    """(icon, text, class) for the bar."""
    st = state()
    if not st:
        return NONE, "", "none"
    icon, _, cls, _ = look(st)
    return icon, f"{st['cap']}%", cls


def run(show):
    """bard.py: udev reports plugging/unplugging the charger at once; the percentage
    is also re-read every minute, as not every battery driver sends events for it."""
    watch(["udevadm", "monitor", "--udev", "--subsystem-match=power_supply"],
          lambda: show(*view()), every=60)


if __name__ == "__main__":
    emit(sys.argv[1] if len(sys.argv) > 1 else "icon", *view())
