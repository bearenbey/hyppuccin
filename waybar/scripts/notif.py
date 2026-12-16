#!/usr/bin/env -S python3 -B
"""Waybar notifications module (swaync), run by bard.py; `notif.py icon|text`
prints it once.

Follows `swaync-client -swb` and re-publishes each update, so the count and
do-not-disturb state change instantly. Like every status item it has no tooltip:
the text slides out on hover, and a click opens the notification centre.
"""
import json
import sys
from contextlib import closing

from common import arg, emit, lines

SIGNAL = 21
BELL, NEW, DND = "\U000F009A", "\U000F116B", "\U000F009B"


def view(state):
    """(icon, text, class) for one swaync-client -swb update."""
    count = int(state.get("text") or 0)
    alt = state.get("alt", "none")
    if alt.startswith("dnd"):
        return DND, f"{count} new" if count else "Silenced", alt
    if count:
        return NEW, f"{count} new", alt
    return BELL, "None", alt


def updates():
    """view() of every swaync-client -swb update, until it ends."""
    with closing(lines("swaync-client", "-swb")) as stream:
        for line in stream:
            try:
                state = json.loads(line)
                if isinstance(state, dict):
                    yield view(state)
            except ValueError:   # a line that isn't JSON, a count that isn't a number
                continue


def run(show):
    """bard.py: show(*view(...)) for every swaync update."""
    with closing(updates()) as stream:   # stops swaync-client at once, also when show() fails
        for v in stream:
            show(*v)


if __name__ == "__main__":
    with closing(updates()) as stream:
        first = next(stream, None)
    if not first:
        sys.exit("notif.py: swaync didn't answer. Start it (systemctl --user start swaync), then try again.")
    emit(arg(), *first)
