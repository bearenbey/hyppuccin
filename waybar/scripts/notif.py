#!/usr/bin/env -S python3 -B
"""Waybar notifications module (swaync), run by bard.py; `notif.py icon|text`
prints it once.

Follows `swaync-client -swb` and re-publishes each update with a tooltip (the only
status item that has one), so the count and do-not-disturb state change instantly.
"""
import json
import sys
from contextlib import closing

from common import FG, MUTED, RED, TEAL, YELLOW, arg, emit, esc, lines, span, trunc
from theme import FONT_MONO

SIGNAL = 21
BELL, NEW, DND = "\U000F009A", "\U000F116B", "\U000F009B"
W = 40  # tooltip width in monospace cells


# ── Tooltip markup ──

def mono(markup):
    return f"<span font_family='{FONT_MONO}'>{markup}</span>"


def gap():
    return span(" ", size="4000")


def section(icon, label):
    return (span(f"{icon} ", MUTED) + span("&gt; ", TEAL, weight="bold")
            + span(esc(label.upper()), TEAL, size="small", weight="bold", letter_spacing="2400")
            + span("_", TEAL, weight="bold"))


def hero(big, big_color, sub=""):
    """Big headline value + subtitle."""
    line = span(esc(big), big_color, size="x-large", weight="bold")
    if sub:
        line += "   " + span(esc(sub), FG, weight="bold")
    return line


def kv(key, value, vcolor=FG):
    """Monospace row: muted key, right-aligned value."""
    v = trunc(value, W - len(key) - 2)
    pad = max(1, W - len(key) - len(v))
    return mono(span(esc(key), MUTED) + " " * pad + span(esc(v), vcolor))


def hints(*pairs):
    """Footer like:  [click] panel   [right] do not disturb"""
    parts = [span(f"[{esc(k)}]", TEAL) + " " + span(esc(v), MUTED) for k, v in pairs]
    return span("   ".join(parts), size="small")


# ── The module ──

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

    tip = [section(icon, "Notifications"), gap(), head, gap(),
           kv("Do not disturb", "on" if dnd else "off", YELLOW if dnd else FG)]
    if inhibited:
        tip.append(kv("Popups", "held by an app", MUTED))
    tip += [gap(), hints(("click", "panel"), ("right", "turn off DND" if dnd else "do not disturb"))]
    return icon, text, alt, tip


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
        sys.exit("notif.py: no state from swaync-client")
    emit(arg(), *first)
