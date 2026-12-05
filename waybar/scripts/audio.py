#!/usr/bin/env -S python3 -B
"""Waybar audio module, run by bard.py; `audio.py icon|text` prints it once.
(state() is also audiopanel.py's)"""
import json
import re

from common import arg, cmd_out, emit, watch

SIGNAL = 17


def short(desc):
    d = re.sub(r"\s*\[[^\]]*\]", "", desc)
    for junk in ("High Definition Audio Controller ", "Chipset Family HD Audio ", "700 Series "):
        d = d.replace(junk, "")
    return d.strip()


def vol(obj):
    v = obj.get("volume", {})
    return round(sum(int(c["value_percent"].rstrip("%")) for c in v.values()) / len(v)) if v else 0


def pj(*args):
    try:
        return json.loads(cmd_out("pactl", "-f", "json", *args) or "[]")
    except json.JSONDecodeError:
        return []


def out_icon(v):
    return "\U000F057F" if v < 34 else "\U000F0580" if v < 67 else "\U000F057E"


def state(apps=False):
    """Sinks, sources (without monitors), the default of each, and with apps=True
    the playing streams."""
    sinks = pj("list", "sinks")
    sources = [s for s in pj("list", "sources") if not s["name"].endswith(".monitor")]
    dsink = cmd_out("pactl", "get-default-sink").strip()
    dsrc = cmd_out("pactl", "get-default-source").strip()
    return {
        "sinks": sinks, "sources": sources,
        "sink": next((s for s in sinks if s["name"] == dsink), sinks[0] if sinks else None),
        "src": next((s for s in sources if s["name"] == dsrc), sources[0] if sources else None),
        "inputs": pj("list", "sink-inputs") if apps else [],
    }


def view():
    """(icon, text, class) for the bar."""
    st = state()
    sink, src = st["sink"], st["src"]
    if not sink:
        return "\U000F075F", "No audio", "muted"
    v, muted = vol(sink), sink["mute"]
    icon = "\U000F075F" if muted else out_icon(v)
    if "bluez" in sink["name"]:
        icon += "\U000F00AF"
    text = ("Muted" if muted else f"{v}%") + ("  \U000F036D" if src and src["mute"] else "")
    return icon, text, "muted" if muted else ""


def run(show):
    """bard.py: show(*view()) now and on every sink/source/server event."""
    watch(["pactl", "subscribe"], lambda: show(*view()),
          wanted=lambda text: any(k in text for k in ("sink", "source", "server")), settle=0.05)


if __name__ == "__main__":
    emit(arg(), *view())
