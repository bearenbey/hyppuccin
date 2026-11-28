#!/usr/bin/env -S python3 -B
"""Waybar notifications module (swaync), run by bard.py; `notif.py icon|text`
prints it once.

Follows `swaync-client -swb` and re-publishes each update with a tooltip (the only
bar module that has one), so the count and do-not-disturb state change instantly.
"""
import json
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

SIGNAL = 21
BELL, NEW, DND = "\U000F009A", "\U000F116B", "\U000F009B"


def view(state):
    """(icon, text, class, tooltip lines) for one swaync-client -swb update."""
    count = int(state.get("text") or 0)
    alt = state.get("alt", "none")
    dnd = alt.startswith("dnd")
    inhibited = "inhibited" in alt

    if dnd:
        icon, text = DND, "Silenced" if not count else f"{count} new"
        head = hero("Do not disturb", YELLOW, f"{count} waiting" if count else "nothing waiting")
    elif count:
        icon, text = NEW, f"{count} new"
        head = hero(str(count), RED, "new notification" + ("s" if count != 1 else ""))
    else:
        icon, text = BELL, "None"
        head = hero("All clear", TEAL, "no notifications")

    L = [section(icon, "Notifications"), gap(), head, gap(),
         kv("Do not disturb", "on" if dnd else "off", YELLOW if dnd else FG)]
    if inhibited:
        L.append(kv("Popups", "held by an app", MUTED))
    L += [gap(), hints(("click", "panel"), ("right", "turn off DND" if dnd else "do not disturb"))]
    return icon, text, alt, L


def updates():
    for line in lines("swaync-client", "-swb"):
        try:
            yield view(json.loads(line))
        except (json.JSONDecodeError, ValueError):
            continue


def run(show):
    """bard.py: show(*view(...)) for every swaync update."""
    for v in updates():
        show(*v)


if __name__ == "__main__":
    emit(sys.argv[1] if len(sys.argv) > 1 else "icon", *next(updates()))
