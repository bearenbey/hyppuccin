#!/usr/bin/env -S python3 -B
"""Waybar notifications module (swaync). Usage: notif.py icon|text

Follows `swaync-client -swb` and re-emits each update with a tooltip (the only
bar module that has one), so the count and do-not-disturb state change instantly.
"""
import json
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

MODE = sys.argv[1] if len(sys.argv) > 1 else "icon"
BELL, NEW, DND = "\U000F009A", "\U000F116B", "\U000F009B"


def render(state):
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
    emit(MODE, icon, text, alt, L)


proc = follow("swaync-client", "-swb")
for line in proc.stdout:
    try:
        render(json.loads(line))
    except (json.JSONDecodeError, ValueError):
        continue
