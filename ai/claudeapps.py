"""What the two Claude apps (claude-chat, claude-code) share.

Unofficial: part of this desktop setup, not made by or affiliated with Anthropic.
"""
import contextlib
import json
import os
import subprocess
import sys
from pathlib import Path

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, Gtk  # noqa: E402

# The kit (waybar/scripts/kit.py: the design values and the stylesheet of Settings and
# the drawers) and the theme it reads (theme.py, written by `rice apply`)
sys.path.insert(0, str(Path(os.path.realpath(__file__)).parent.parent / "waybar/scripts"))
from kit import base_css  # noqa: E402

# Settings' AI page reads and writes these files too (zoom, text size)
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "rice"

# Ctrl + one of these keys: zoom by this step; 0 is back to 100 %
ZOOM_KEYS = {Gdk.KEY_equal: 0.1, Gdk.KEY_plus: 0.1, Gdk.KEY_KP_Add: 0.1,
             Gdk.KEY_minus: -0.1, Gdk.KEY_KP_Subtract: -0.1,
             Gdk.KEY_0: 0, Gdk.KEY_KP_0: 0}


def zoomed(value, step, lowest):
    """value after a ZOOM_KEYS step, kept within lowest … 2.5."""
    return 1.0 if not step else max(lowest, min(2.5, round(value + step, 2)))


def load_state(path):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def save_state(path, st):
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(st))
    except OSError:
        pass


def spawn(*argv):
    """Start a helper and forget it: no terminal (started from Hyprland, stdin is the
    login console, and a child touching it can get this app stopped), its own session."""
    with contextlib.suppress(OSError):   # not installed: nothing to do
        subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)


def open_link(uri):
    """Hand a link to the normal browser / mail app. Only web and mail links: a page
    or a program's output must never get to launch some other local handler
    (file://, custom schemes)."""
    if uri.split(":", 1)[0] in ("http", "https", "mailto"):
        spawn("xdg-open", uri)


def rgba(hexstr, alpha=1.0):
    c = Gdk.RGBA()
    c.parse(hexstr)
    c.alpha = alpha
    return c


def style(app_css=""):
    """Style the app like Settings and the drawers: the kit's stylesheet (with the
    window surface, class root), then the app's own few rules. Once GTK is up (startup)."""
    prov = Gtk.CssProvider()
    prov.load_from_string(base_css() + app_css)
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), prov, Gtk.STYLE_PROVIDER_PRIORITY_USER)
