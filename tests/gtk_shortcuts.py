"""Shortcuts in Settings: a click on a shortcut's keys, then key presses
through the window's key hook (the way Window passes every key to the page first).
One key (tmux), keys in a row (kitty, Neovim), Esc, Backspace, and a key another shortcut
has (taken at once, with Undo): each lands in rice.toml [shortcuts.APP], by name.
Hyprland's capture submap is a stand-in here, so the desktop never leaves its own keys.
argv: TREE. Part of ./test settings."""
import tomllib

import gtk_common as G
from gtk_common import Gdk, Gtk, button, check, walk

import pages.shortcuts as page_module

TREE = G.TREE
submaps = []
page_module.submap = submaps.append   # never Hyprland's real submap


def keys(app):
    return tomllib.loads((TREE / "rice.toml").read_text())["shortcuts"][app]


def page(win):
    return win.stack.get_visible_child()


def row_pill(win, title):
    """The (first) key pill of the row titled `title`."""
    for w in walk(page(win)):
        if isinstance(w, Gtk.Label) and w.has_css_class("rtitle") and w.get_label() == title:
            r = w
            while r and not r.has_css_class("row"):
                r = r.get_parent()
            return next(b for b in walk(r) if isinstance(b, Gtk.Button) and b.has_css_class("pill"))
    return None


def said(win):
    return " ".join(w.get_label() for w in walk(page(win))
                    if isinstance(w, Gtk.Label) and w.has_css_class("found") and w.get_mapped())


def press(win, keyval, state=0):
    return win.key_hook(keyval, 0, state)


def steps(win):
    # ── tmux: one key after the prefix ──
    win.show_page("tmux")
    yield 400
    row_pill(win, "New window").emit("clicked")
    yield 100
    check("tmux: a click starts the capture (Hyprland's capture submap)", submaps[-1:] == ["rice-capture"], submaps)
    check("tmux: …and the pill says so", row_pill(win, "New window").get_label() == "Press keys…",
          row_pill(win, "New window").get_label())
    check("tmux: the key is taken", press(win, Gdk.KEY_t) is True)
    yield 200
    check("tmux: saved under its name", keys("tmux")["new_window"] == "t", keys("tmux")["new_window"])
    check("tmux: the desktop gets its own keys back", submaps[-1:] == ["reset"], submaps)
    check("tmux: the line says what changed", "New window: t" in said(win), said(win))
    check("tmux: no capture, no key taken", press(win, Gdk.KEY_q) is False)

    row_pill(win, "New window").emit("clicked")
    yield 100
    press(win, Gdk.KEY_n)
    yield 300
    t = keys("tmux")
    check("tmux: a key another shortcut has is taken at once; that one is off now",
          t["new_window"] == "n" and t["next_window"] == "", (t["new_window"], t["next_window"]))
    check("tmux: …the line says where it came from", "taken from “Next window”" in said(win), said(win))
    check("tmux: …and offers Undo", G.undo_offered(page(win)), said(win))
    button(page(win), "Undo").emit("clicked")
    yield 300
    t = keys("tmux")
    check("tmux: Undo gives both their keys back", t["new_window"] == "t" and t["next_window"] == "n",
          (t["new_window"], t["next_window"]))
    check("tmux: …and the Undo is gone", not G.undo_offered(page(win)), said(win))
    row_pill(win, "Detach").emit("clicked")
    yield 100
    press(win, Gdk.KEY_Escape)
    yield 200
    check("tmux: Esc cancels", keys("tmux")["detach"] == "d" and submaps[-1:] == ["reset"], keys("tmux")["detach"])
    row_pill(win, "Detach").emit("clicked")
    yield 100
    press(win, Gdk.KEY_BackSpace)
    yield 200
    check("tmux: Backspace turns it off", keys("tmux")["detach"] == "", keys("tmux")["detach"])
    row_pill(win, "Find a window").emit("clicked")
    yield 100
    press(win, Gdk.KEY_percent, Gdk.ModifierType.SHIFT_MASK)
    yield 200
    t = keys("tmux")
    check("tmux: a key is what it types (Shift + 5 is %)", t["find_window"] == "%" and t["split_side"] == ""
          and "taken from “Split side by side”" in said(win), (t["find_window"], t["split_side"], said(win)))

    # ── kitty: keys in a row ──
    win.show_page("kitty")
    yield 400
    ctrl_shift = Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK
    row_pill(win, "Pick a path").emit("clicked")
    yield 100
    press(win, Gdk.KEY_P, ctrl_shift)
    press(win, Gdk.KEY_q)
    press(win, Gdk.KEY_g)
    yield 100
    check("kitty: the keys so far show on the pill", row_pill(win, "Pick a path").get_label() == "Ctrl + Shift + P, Q, G …",
          row_pill(win, "Pick a path").get_label())
    press(win, Gdk.KEY_Return)
    yield 200
    check("kitty: Enter saves them", keys("kitty")["pick_path"] == "Ctrl + Shift + P Q G", keys("kitty")["pick_path"])
    row_pill(win, "Pick a line").emit("clicked")
    yield 100
    press(win, Gdk.KEY_P, ctrl_shift)
    for kv in (Gdk.KEY_x, Gdk.KEY_BackSpace, Gdk.KEY_z):
        press(win, kv)
    yield 1600   # saved a moment after the last key
    check("kitty: Backspace takes back the last key; a pause saves", keys("kitty")["pick_line"] == "Ctrl + Shift + P Z",
          keys("kitty")["pick_line"])
    row_pill(win, "New tab").emit("clicked")
    yield 100
    press(win, Gdk.KEY_t, Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK)
    yield 1600
    check("kitty: modifiers and a key, saved after a moment", keys("kitty")["new_tab"] == "Ctrl + Alt + T",
          keys("kitty")["new_tab"])

    # ── Neovim: no key until you give one; a letter is what it types ──
    win.show_page("nvim")
    yield 400
    check("Neovim: hyppuccin's commands are listed with no key", row_pill(win, "New note").get_label() == "Off"
          and keys("nvim")["new_note"] == "", row_pill(win, "New note").get_label())
    row_pill(win, "New note").emit("clicked")
    yield 100
    check("Neovim: the capture says a key Neovim uses does this instead", "Neovim uses" in said(win), said(win))
    press(win, Gdk.KEY_backslash)
    press(win, Gdk.KEY_n)
    yield 1600
    check("Neovim: \\ then n, saved after a moment", keys("nvim")["new_note"] == "\\ n", keys("nvim")["new_note"])
    check("…shown the way it's typed", row_pill(win, "New note").get_label() == "\\ n", row_pill(win, "New note").get_label())
    row_pill(win, "Today's note").emit("clicked")
    yield 100
    press(win, Gdk.KEY_backslash)
    press(win, Gdk.KEY_N, Gdk.ModifierType.SHIFT_MASK)
    yield 1600
    check("Neovim: Shift + n is N, another key than n", keys("nvim")["today"] == "\\ N" and keys("nvim")["new_note"] == "\\ n",
          (keys("nvim")["today"], keys("nvim")["new_note"]))

    # ── the desktop: modifiers and a key, a drag ──
    win.show_page("shortcuts")
    yield 400
    row_pill(win, "Close window").emit("clicked")
    yield 100
    press(win, Gdk.KEY_x, Gdk.ModifierType.SUPER_MASK)
    yield 200
    check("desktop: Super + X", keys("desktop")["close_window"] == "Super + X", keys("desktop")["close_window"])
    check("desktop: back-to-default is offered", button(page(win), tooltip="Back to Super + C"))
    row_pill(win, "Drag to move").emit("clicked")
    yield 100
    check("desktop: a drag shortcut asks for a click", "click" in said(win), said(win))
    check("desktop: …and keys don't change it", press(win, Gdk.KEY_y, Gdk.ModifierType.SUPER_MASK) is True
          and keys("desktop")["drag_move"] == "Super + LeftButton", keys("desktop")["drag_move"])
    press(win, Gdk.KEY_Escape)
    yield 200
    check("every capture ended with the desktop's keys back", submaps[-1:] == ["reset"], submaps)


G.app(steps)
