#!/usr/bin/env -S python3 -B
"""Waybar audio module. Usage: audio.py icon|text (state() is also audiopanel.py's)"""
import json
import os
import re
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

MODE = sys.argv[1] if len(sys.argv) > 1 else "icon"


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
    return "󰕿" if v < 34 else "󰖀" if v < 67 else "󰕾"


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


def render():
    st = state()
    sink, src = st["sink"], st["src"]
    if not sink:
        emit(MODE, "󰝟", "no audio", "muted")
        return
    v, muted = vol(sink), sink["mute"]
    icon = "󰝟" if muted else out_icon(v)
    if "bluez" in sink["name"]:
        icon += "󰂯"
    text = ("muted" if muted else f"{v}%") + ("  󰍭" if src and src["mute"] else "")
    emit(MODE, icon, text, "muted" if muted else "")


if __name__ == "__main__":
    render()
    proc = follow("pactl", "subscribe")
    for line in proc.stdout:
        if any(k in line for k in ("sink", "source", "server")):
            render()
