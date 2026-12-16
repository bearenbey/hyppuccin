"""./test settings: Settings clicked through (about 80 s).

Each group gets a scratch copy of the project with its own state, a stand-in `rice`,
and a few things to work on (two changed shortcuts, a second keyboard layout, a
theme made in Settings, a launcher entry made in Settings, a remembered display, two
mice that aren't connected, two bar icons behind ‹, a picture standing in for ~/.face,
a stand-in home folder with what two removed apps left).
A Settings window opens on a hidden workspace (it never shows or takes focus; see
lib.HIDE_RULE), and the clicks are real button clicks; Ctrl + Z goes through the window's key handler. Each page is also shown
at the window's first size, where every subtitle must fit on one line. Needs Hyprland."""
import struct
import tomllib
import zlib
from pathlib import Path

import leadfile
import themekit
from lib import gtk_script, has_display, hide_test_windows, in_hyprland, own_dirs, scratch_tree

CUSTOM = {"terminal": ["Super + T", "Super + Q"], "file_manager": "Super + Shift + F"}   # [shortcuts.desktop]
TEST_THEME = "hyppuccin-test"
TEST_APP = "rice-custom-hyppuccin-test.desktop"
TEST_DISPLAY = "desc:Test Display T1"
TEST_MICE = ("Hyppuccin Test Mouse", "Hyppuccin Test Mouse 2")   # [input.mice], not connected
COLLAPSED = ["night", "bright"]   # [bar] collapsed: icons behind ‹


def face_png():
    """A 1 × 1 PNG: the user picture the Undo test removes and puts back (gtk_undo.py
    shows Settings this one, never your own ~/.face)."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\x00\xff\x80\x00")) + chunk(b"IEND", b""))


def ready(g, ctx):
    """A scratch tree with the things to work on, and its environment; None (skipped) without Hyprland."""
    if not (has_display() and in_hyprland()):
        g.skip("needs a Hyprland session")
        return None, None
    if not g.check("Hyprland keeps the test windows out of sight", hide_test_windows(),
                   "hyprctl eval didn't take the rule; no window opens on your screen"):
        return None, None
    base = ctx.base
    tree = scratch_tree(base / "tree")
    env = own_dirs(base)
    lead = tree / "rice.toml"
    leadfile.set_keys(lead, "shortcuts.desktop", CUSTOM)
    leadfile.set_key(lead, "input", "layouts", ["us", "tr"])
    leadfile.set_key(lead, "bar", "collapsed", COLLAPSED)
    mice = {m: {"sensitivity": 0.5, "accel": "flat", "names": [m]} for m in TEST_MICE}
    try:
        leadfile.set_keys(lead, "input.mice", mice)
    except KeyError:   # a rice.toml without the section yet
        leadfile.set_section(lead, "input.mice", mice)
    (base / "face.png").write_bytes(face_png())
    state = Path(env["XDG_STATE_HOME"]) / "rice"
    state.mkdir(parents=True, exist_ok=True)
    (state / "monitors").write_text(f"{TEST_DISPLAY}\t1920x1080@60.00\t1\t0\n"   # forgotten, then back
                                    "desc:Test Display T2\t2560x1440@144.00\t1.25\t0\n")  # its neighbour
    current = tomllib.loads(lead.read_text())["theme"]
    (tree / "themes" / f"{TEST_THEME}.toml").write_text(
        themekit.MADE_MARK + "\n" + (tree / "themes" / f"{current}.toml").read_text())
    apps = Path(env["XDG_DATA_HOME"]) / "applications"
    apps.mkdir(parents=True, exist_ok=True)
    (apps / TEST_APP).write_text("[Desktop Entry]\nType=Application\nName=Hyppuccin test app\nExec=true\n"
                                 "Icon=application-x-executable\nTerminal=false\nX-Rice-Custom=true\n")
    return tree, env


def undo(g, ctx):
    tree, env = ready(g, ctx)
    if tree:
        gtk_script(g, "gtk_undo.py", tree, env, *(["--shots", ctx.shots] if ctx.shots else []), log=ctx.log)


def saving(g, ctx):
    tree, env = ready(g, ctx)
    if tree:
        gtk_script(g, "gtk_saving.py", tree, env, log=ctx.log)


def keys(g, ctx):
    tree, env = ready(g, ctx)
    if tree:
        gtk_script(g, "gtk_keys.py", tree, env, log=ctx.log)


def shortcut_keys(g, ctx):
    tree, env = ready(g, ctx)
    if tree:
        gtk_script(g, "gtk_shortcuts.py", tree, env, log=ctx.log)


def words(g, ctx):
    tree, env = ready(g, ctx)
    if tree:
        gtk_script(g, "gtk_words.py", tree, env, log=ctx.log)


GROUPS = [
    ("Undo, in each place it's offered", undo),
    ("Changes save to rice.toml", saving),
    ("Real key presses: typing, Ctrl + Z", keys),
    ("Shortcuts: new keys for the desktop, kitty, tmux and Neovim", shortcut_keys),
    ("Subtitles fit on one line", words),
]
