#!/usr/bin/env -S python3 -B
"""Waybar now-playing module (playerctl) and its control buttons.

  media.py main               -> the track in the bar, once (bard.py follows the players)
  media.py prev|play|next     -> one control button (empty when nothing is playing)
  media.py ctl <action>       -> previous / play-pause / next on the chosen player

The chosen player is the first one that's playing, else the first one paused.
"""
import subprocess
import sys
import time

from common import MUTED, TEAL, arg, bar_signal, cmd_out, emit, esc, span, trunc, watch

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
    """(text, class) of custom/media for a state()."""
    if not s:
        return "", "stopped"
    icon = ICONS.get(s["playerName"].lower(), ICONS["default"])
    playing = s["status"] == "Playing"
    title, artist = s["title"] or "Unknown title", s["artist"]
    line = trunc(f"{title} - {artist}" if artist and artist not in title else title, MAXLEN)
    ic = span(icon, TEAL if playing else MUTED)
    text = f"{ic}  {esc(line)}"   # paused: the icon and the text go muted (style.css), no italic (DESIGN.md → Type)
    return text, "playing" if playing else "paused"


def run(show):
    """bard.py: follow every player. playerctl prints a line when one appears, quits,
    changes track or plays/pauses (not as the position moves), so this costs nothing
    idle. The control buttons are run-once modules, re-run by signal when their look
    changes."""
    last = [None]

    def render():
        text, cls = main_view(state())
        show(text, text, cls)
        if cls != last[0]:              # stopped / playing / paused: what the buttons show
            bar_signal(SIGNAL)          # also on the first render: state may have changed while restarting
            last[0] = cls

    watch(["playerctl", "-a", "--follow", "metadata", "--format", "{{playerName}} {{status}} {{title}} {{artist}}"],
          render, every=60)


def button(kind):
    """Print one control button (empty while nothing plays)."""
    s = state()
    if not s:
        emit("text", "", "", "stopped")
        return
    playing = s["status"] == "Playing"
    glyph, tip = {"prev": (PREV, "Previous"), "next": (NEXT, "Next"),
                  "play": (PAUSE if playing else PLAY, "Pause" if playing else "Play")}[kind]
    emit("text", "", glyph, "playing" if playing else "paused", [tip])


def ctl(action):
    p = player()
    if p:
        subprocess.run(["playerctl", "-p", p, action])
        time.sleep(0.15)
        bar_signal(SIGNAL)


if __name__ == "__main__":
    cmd = arg("main")
    if cmd == "main":
        emit("text", "", *main_view(state()))
    elif cmd in ("prev", "play", "next"):
        button(cmd)
    elif cmd == "ctl" and len(sys.argv) > 2:
        ctl(sys.argv[2])
    elif cmd in ("-h", "--help"):
        print(__doc__.strip())
    else:   # an unknown command, or ctl without an action: the usage, exit status 2
        print(__doc__.strip(), file=sys.stderr)
        sys.exit(2)
