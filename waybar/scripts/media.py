#!/usr/bin/env -S python3 -B
"""Waybar now-playing module (playerctl) and its control buttons.

  media.py main               -> the track in the bar, once (bard.py follows the players)
  media.py prev|play|next     -> one control button (empty when nothing is playing)
  media.py ctl <action>       -> previous / play-pause / next on the chosen player

The chosen player is the first one that's playing, else the first one paused.
"""
import json
import os
import subprocess
import sys
import time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

SIGNAL = 14          # the control buttons
MAIN_SIGNAL = 22     # custom/media (bard.py publishes it)
MAXLEN = 35
SEP = "\x1f"
FIELDS = ["status", "playerName", "title", "artist", "album", "position", "mpris:length", "volume"]
# Same music note for every player (add "name": glyph entries here for per-player icons)
ICONS = {"default": "\U000F0388"}
PLAY, PAUSE, PREV, NEXT = "\U000F040A", "\U000F03E4", "\U000F04AE", "\U000F04AD"


def player():
    """The chosen player (see above), or None."""
    found = {}
    for p in cmd_out("playerctl", "-l").split():
        found.setdefault(cmd_out("playerctl", "-p", p, "status").strip(), p)
    return found.get("Playing") or found.get("Paused")


def state(p=None, fields=FIELDS):
    """Metadata of player p (default: player()) as a dict, plus "player"; None if nothing plays."""
    p = p or player()
    if not p:
        return None
    vals = cmd_out("playerctl", "-p", p, "metadata", "--format", SEP.join("{{%s}}" % f for f in fields))
    vals = vals.rstrip("\n").split(SEP)
    if len(vals) != len(fields):
        return None
    s = dict(zip(fields, vals, strict=True))
    s["player"] = p
    return s


def main_view(s):
    if not s:
        return {"text": "", "class": "stopped"}
    icon = ICONS.get(s["playerName"].lower(), ICONS["default"])
    playing = s["status"] == "Playing"
    title, artist = s["title"] or "Unknown title", s["artist"]
    line = trunc(f"{title} - {artist}" if artist and artist not in title else title, MAXLEN)
    ic = span(icon, TEAL if playing else MUTED)
    text = f"{ic}  {esc(line)}" if playing else f"{ic}  <i>{esc(line)}</i>"
    return {"text": text, "class": "playing" if playing else "paused"}


def emit_json(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def run(show):
    """bard.py: follow every player. playerctl prints a line when one appears, quits,
    changes track or plays/pauses (not as the position moves), so this costs nothing
    idle. The control buttons are run-once modules, re-run by signal when their look
    changes."""
    last = [None]

    def render():
        out = main_view(state())
        show(out["text"], out["text"], out["class"])
        if out["class"] != last[0]:     # stopped / playing / paused: what the buttons show
            bar_signal(SIGNAL)          # also on the first render: state may have changed while restarting
            last[0] = out["class"]

    watch(["playerctl", "-a", "--follow", "metadata", "--format", "{{playerName}} {{status}} {{title}} {{artist}}"],
          render, every=60)


def button(kind):
    s = state()
    if not s:
        emit_json({"text": "", "class": "stopped"})
        return
    playing = s["status"] == "Playing"
    glyph, tip = {"prev": (PREV, "Previous"), "next": (NEXT, "Next"),
                  "play": (PAUSE if playing else PLAY, "Pause" if playing else "Play")}[kind]
    emit_json({"text": glyph, "tooltip": tip, "class": "playing" if playing else "paused"})


def ctl(action):
    p = player()
    if p:
        subprocess.run(["playerctl", "-p", p, action])
        time.sleep(0.15)
        bar_signal(SIGNAL)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "main"
    if cmd == "main":
        emit_json(main_view(state()))
    elif cmd in ("prev", "play", "next"):
        button(cmd)
    elif cmd == "ctl" and len(sys.argv) > 2:
        ctl(sys.argv[2])
