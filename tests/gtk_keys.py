"""Real key presses, sent by Hyprland to this test's window only: typing in a text
field and Ctrl + Z undoes the typing first; the next Ctrl + Z is the page's Undo.
A harmless F24 goes first; nothing else is sent unless it reached this window.
argv: TREE. Part of ./test settings."""
import json
import os
import subprocess
import tomllib

import gtk_common as G
from gtk_common import Gdk, Gtk, check, walk

TREE = G.TREE
seen = []   # keys this window received


def desktop_keys():
    """The desktop's two shortcuts the test changed (tests/settings.py CUSTOM)."""
    d = tomllib.loads((TREE / "rice.toml").read_text())["shortcuts"]["desktop"]
    return d["terminal"], d["file_manager"]


DEFAULT = ("Super + Q", "Super + E")


def hypr(*args):
    return subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=5).stdout


def address():
    return next((c["address"] for c in json.loads(hypr("clients", "-j") or "[]") if c["pid"] == os.getpid()), None)


def send(mods, key):
    """One key press to this window, by its address."""
    addr = address()
    if addr:
        hypr("dispatch", f"hl.dsp.send_shortcut({{ mods = '{mods}', key = '{key}', window = 'address:{addr}' }})")
    return bool(addr)


def steps(win):
    spy = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
    spy.connect("key-pressed", lambda _c, kv, _code, _st: seen.append(kv) and False)
    win.add_controller(spy)
    win.show_page("shortcuts")
    yield 600
    page = win.stack.get_visible_child()
    reset = next(w for w in walk(page) if isinstance(w, Gtk.Button) and w.get_label() == "Reset all")
    search = next(w for w in walk(page) if isinstance(w, Gtk.SearchEntry))
    before = desktop_keys()
    if not check("there are changed shortcuts to reset (else the rest proves nothing)", before != DEFAULT, before):
        return
    reset.emit("clicked")
    yield 300
    search.grab_focus()
    yield 200
    send("", "F24")   # nothing uses it
    yield 400
    if not check("a key sent to this window arrives (else nothing more is sent)", Gdk.KEY_F24 in seen, seen):
        return
    send("", "a")
    send("", "b")
    yield 400
    check("typing reaches the search field", search.get_text() == "ab", repr(search.get_text()))
    send("CTRL", "z")
    yield 400
    check("Ctrl + Z in the field undoes the typing", search.get_text() == "", repr(search.get_text()))
    check("…and leaves the reset alone", desktop_keys() == DEFAULT, desktop_keys())
    send("CTRL", "z")
    yield 500
    check("the next Ctrl + Z, with nothing left to undo in the field, is the page's Undo",
          desktop_keys() == before, desktop_keys())
    check("…and the Undo offer is gone", not G.undo_offered(page))
    reset.emit("clicked")
    yield 300
    reset.grab_focus()
    send("CTRL", "z")
    yield 400
    check("off the field, Ctrl + Z is the page's Undo at once", desktop_keys() == before, desktop_keys())
    send("CTRL", "z")
    yield 400
    check("Ctrl + Z with nothing to undo changes nothing", desktop_keys() == before and search.get_text() == "")


G.app(steps)
