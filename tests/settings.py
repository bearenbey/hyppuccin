"""./test settings: Settings clicked through (about 20 s).

Each group gets a scratch copy of the project with its own state, a stand-in `rice`,
and a few things to work on (two changed shortcuts, a second keyboard layout, a
theme made in Settings, a launcher entry made in Settings, a remembered display).
A Settings window opens nearly invisible and floating, and the clicks are real
button clicks; Ctrl+Z goes through the window's key handler. Each page is also shown
at the window's first size, where every subtitle must fit on one line. Needs Hyprland."""
import json
import tomllib
from pathlib import Path

import leadfile
import themekit
from lib import gtk_script, has_display, in_hyprland, own_dirs, scratch_tree

KEYBINDS = [   # what hyprland.lua writes for Settings → Keyboard, in miniature
    {"default": "SUPER + Return", "desc": "Apps|Terminal", "fixed": False},
    {"default": "SUPER + E", "desc": "Apps|File manager", "fixed": False},
    {"default": "SUPER + Q", "desc": "Windows|Close window", "fixed": False},
    {"default": "SUPER + mouse:272", "desc": "Windows|Move with the mouse", "fixed": True},
]
CUSTOM = {"SUPER + Return": "SUPER + T", "SUPER + E": "SUPER + SHIFT + F"}
TEST_THEME = "hyppuccin-test"
TEST_APP = "rice-custom-hyppuccin-test.desktop"
TEST_DISPLAY = "desc:Test Display T1"


def ready(g, ctx):
    """A scratch tree with the things to work on, and its environment; None (skipped) without Hyprland."""
    if not (has_display() and in_hyprland()):
        g.skip("needs a Hyprland session")
        return None, None
    base = ctx.base
    tree = scratch_tree(base / "tree")
    env = own_dirs(base)
    lead = tree / "rice.toml"
    leadfile.set_section(lead, "keybinds", CUSTOM)
    leadfile.set_key(lead, "input", "layouts", ["us", "tr"])
    state = Path(env["XDG_STATE_HOME"]) / "rice"
    state.mkdir(parents=True, exist_ok=True)
    (state / "keybinds.json").write_text(json.dumps(KEYBINDS))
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


def words(g, ctx):
    tree, env = ready(g, ctx)
    if tree:
        gtk_script(g, "gtk_words.py", tree, env, log=ctx.log)


GROUPS = [
    ("Undo, in each place it's offered", undo),
    ("Changes save to rice.toml", saving),
    ("Real key presses: typing, Ctrl+Z", keys),
    ("Subtitles fit on one line", words),
]
