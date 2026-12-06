"""Undo in every place Settings offers it (DESIGN.md → The kit → Undo): the change is
made, the line offers Undo, the button or Ctrl + Z puts it back exactly, and a deleted
row's line takes its place. argv: TREE [--shots DIR]. Part of ./test settings."""
import hashlib
import os
import sys
import tomllib
from pathlib import Path

import gtk_common as G
from gtk_common import Gdk, Graphene, Gtk, button, buttons, check, lines_shown, walk

import pages.user as user_page

TREE = G.TREE
SHOTS = Path(sys.argv[sys.argv.index("--shots") + 1]) if "--shots" in sys.argv else None
STATE, DATA = Path(os.environ["XDG_STATE_HOME"]), Path(os.environ["XDG_DATA_HOME"])
THEME = TREE / "themes/hyppuccin-test.toml"
APP = DATA / "applications/rice-custom-hyppuccin-test.desktop"
DISPLAY = "Test Display T1"
MOUSE = "Hyppuccin Test Mouse"   # tests/settings.py TEST_MICE: not connected
FACE = DATA.parent / "face.png"   # tests/settings.py face_png(): the picture the User page shows here
_account = user_page.account


def account():
    """This user, with the scratch picture as ~/.face: the test never touches yours."""
    pw, full, _face = _account()
    return pw, full, FACE


user_page.account = account

# Home cleanup reads a stand-in home, pacman.log and package list: two removed apps,
# each with what it left. Your own home folder is never looked at, let alone moved.
import cleanup  # noqa: E402  (tools/cleanup.py, as the page has it)
CLEAN = DATA.parent / "cleanup"
CLEAN_HOME = CLEAN / "home"
CLEANED = [CLEAN_HOME / ".config/hyppuccin-test-app/settings.ini", CLEAN_HOME / ".cache/hyppuccin-test-app/cache",
           CLEAN_HOME / ".local/state/hyppuccin-test-apprc"]
for f in [*CLEANED, CLEAN_HOME / ".config/hyppuccin-test-old/x"]:
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_text(f"{f.name}\n")
(CLEAN / "local").mkdir(exist_ok=True)
(CLEAN / "pacman.log").write_text("[2026-12-01T10:00:00+0000] [ALPM] removed hyppuccin-test-app (1.0-1)\n"
                                  "[2026-12-01T10:00:00+0000] [ALPM] removed hyppuccin-test-old (1.0-1)\n")
cleanup.LOG, cleanup.LOCAL_DB = CLEAN / "pacman.log", CLEAN / "local"
cleanup.home = lambda: CLEAN_HOME
cleanup.places = lambda: [CLEAN_HOME / d for d in (".config", ".cache", ".local/share", ".local/state")]


def lead():
    return tomllib.loads((TREE / "rice.toml").read_text())


def sha(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest() if Path(p).exists() else None


def ctrl_z(win):
    return win._on_key(None, Gdk.KEY_z, 0, Gdk.ModifierType.CONTROL_MASK)


def page(win):
    return win.stack.get_visible_child()


def line_label(win):
    return next((w for w in walk(page(win)) if isinstance(w, Gtk.Label) and w.has_css_class("found")
                 and w.get_mapped() and w.get_label()), None)


def row_of(w):
    """The row (class row) a widget is in."""
    while w and not w.has_css_class("row"):
        w = w.get_parent()
    return w


def row_titled(win, title):
    """The row on screen whose title is `title`."""
    return next((row_of(w) for w in walk(page(win)) if isinstance(w, Gtk.Label) and w.has_css_class("rtitle")
                 and w.get_label() == title and w.get_mapped()), None)


def title_of(r):
    lab = next((w for w in walk(r) if isinstance(w, Gtk.Label) and w.has_css_class("rtitle")), None)
    return lab.get_label() if lab else None


def neighbours(r):
    """The titles of the rows just above and below r (None at an end). Pages that
    redraw a list build new boxes, so a place is told by its neighbours."""
    def near(step):
        w = step(r)
        while w and not w.has_css_class("row"):
            w = step(w)
        return title_of(w) if w else None
    return near(Gtk.Widget.get_prev_sibling), near(Gtk.Widget.get_next_sibling)


def line_row(win):
    lab = line_label(win)
    r = lab and lab.get_parent().get_parent()   # label → line → its row (ui.in_place)
    return r if r and r.has_css_class("row") else None


def in_place_of(win, was):
    """Whether the status line is a row between the same neighbours as the row that went."""
    r = line_row(win)
    now = neighbours(r) if r else None
    return now == was and any(was), f"between {now}, the row was between {was}"   # any: a place to tell


def scroll_to(win, widget):
    sw = page(win)
    adj = sw.get_vadjustment()
    ok, pt = widget.compute_point(sw.get_child(), Graphene.Point().init(0, 0))
    if ok:   # pt is in the view as scrolled now
        adj.set_value(max(0, adj.get_value() + pt.y - sw.get_height() / 3))


def shot(win, name, near=None):
    """With --shots: scroll near the widget, then a PNG (a frame later, so the scroll is drawn)."""
    if SHOTS:
        SHOTS.mkdir(parents=True, exist_ok=True)
        if near is not None:
            scroll_to(win, near)
        yield 250
        G.shot(win, SHOTS / f"{name}.png")


def steps(win):
    # ── Shortcuts: a shortcut back to its default; Reset all ──
    def desk():
        d = lead()["shortcuts"]["desktop"]
        return d["terminal"], d["file_manager"]
    mine = (["Super + T", "Super + Q"], "Super + Shift + F")
    win.show_page("shortcuts")
    yield 500
    check("shortcuts: a changed shortcut has its back-to-default button",
          (b := button(page(win), tooltip="Back to Super + Q")))
    b.emit("clicked")
    yield 300
    check("shortcuts: back to default, in rice.toml", desk() == ("Super + Q", mine[1]), desk())
    check("shortcuts: its line offers Undo", lines_shown(page(win))[:1] and lines_shown(page(win))[0][1],
          lines_shown(page(win)))
    check("shortcuts: Ctrl + Z is handled", ctrl_z(win) is True)
    yield 300
    check("shortcuts: Ctrl + Z put it back", desk() == mine, desk())
    check("shortcuts: no Undo after undoing", not G.undo_offered(page(win)))
    check("shortcuts: Ctrl + Z with nothing to undo does nothing", ctrl_z(win) is False)
    button(page(win), "Reset all").emit("clicked")
    yield 300
    check("shortcuts: Reset all puts every shortcut at its default",
          desk() == ("Super + Q", "Super + E"), desk())
    yield from shot(win, "shortcuts-reset")
    check("shortcuts: Undo is there", (u := button(page(win), "Undo")))
    u.emit("clicked")
    yield 300
    check("shortcuts: Undo put every shortcut back", desk() == mine, desk())
    button(page(win), "Reset all").emit("clicked")
    yield 200
    button(page(win), "Reset all").emit("clicked")
    yield 200
    check("shortcuts: Reset all with nothing to reset offers no Undo", not G.undo_offered(page(win)))

    # ── Theme maker: delete a theme made in Settings ──
    win.show_page("thememaker")
    yield 500
    dd = next(w for w in walk(page(win)) if isinstance(w, Gtk.DropDown) and w.get_model().get_n_items() > 3)
    names = [dd.get_model().get_string(i) for i in range(dd.get_model().get_n_items())]
    dd.set_selected(names.index(THEME.stem))
    yield 300
    before = sha(THEME)
    check("theme maker: Delete is offered for a theme made here", (d := button(page(win), "Delete this theme")))
    d.emit("clicked")
    yield 300
    check("theme maker: the file is gone", not THEME.exists())
    dd = next(w for w in walk(page(win)) if isinstance(w, Gtk.DropDown) and w.get_model().get_n_items() > 3)
    listed = [dd.get_model().get_string(i) for i in range(dd.get_model().get_n_items())]
    check("theme maker: it left the list, which starts from your theme",
          THEME.stem not in listed and dd.get_selected_item().get_string() == lead()["theme"])
    check("theme maker: its line offers Undo", G.undo_offered(page(win)), lines_shown(page(win)))
    yield from shot(win, "thememaker-deleted")
    check("theme maker: Ctrl + Z is handled", ctrl_z(win) is True)
    yield 300
    check("theme maker: the file is back, the same bytes", sha(THEME) == before)
    dd = next(w for w in walk(page(win)) if isinstance(w, Gtk.DropDown) and w.get_model().get_n_items() > 3)
    check("theme maker: it's picked again", dd.get_selected_item().get_string() == THEME.stem)

    # ── Input devices: remove a keyboard layout ──
    win.show_page("input")
    yield 500
    remove = buttons(page(win), tooltip="Remove")[0]   # the first layout's
    first = row_of(remove)
    was = neighbours(first)
    remove.emit("clicked")
    yield 300
    check("layouts: removed from rice.toml", lead()["input"]["layouts"] == ["tr"], lead()["input"]["layouts"])
    check("layouts: the line takes its place", *in_place_of(win, was))
    yield from shot(win, "layout-removed", line_label(win))
    button(page(win), "Undo").emit("clicked")
    yield 300
    check("layouts: Undo puts it back first", lead()["input"]["layouts"] == ["us", "tr"], lead()["input"]["layouts"])
    check("layouts: the line goes", not lines_shown(page(win)))

    # ── Launcher: delete an entry made in Settings ──
    win.show_page("launcher")
    yield 800
    r = row_titled(win, "Hyppuccin test app")
    check("launcher: the entry is listed", r)
    was = neighbours(r)
    before = sha(APP)
    button(r, tooltip="Delete this entry").emit("clicked")
    yield 600
    check("launcher: the file is gone", not APP.exists())
    check("launcher: the line takes its place", *in_place_of(win, was))
    yield from shot(win, "launcher-deleted", line_label(win))
    check("launcher: Ctrl + Z is handled", ctrl_z(win) is True)
    yield 600
    check("launcher: the file is back, the same bytes", sha(APP) == before)
    check("launcher: listed again, the line gone", row_titled(win, "Hyppuccin test app")
          and not any(t for t, _ in lines_shown(page(win))))

    # ── Launcher: take an app out of the launcher (your entry's NoDisplay) ──
    r = row_titled(win, "Hyppuccin test app")
    was = neighbours(r)
    before = sha(APP)
    button(r, "Remove").emit("clicked")
    yield 600
    check("launcher: Remove hides the entry", "NoDisplay=true" in APP.read_text(), APP.read_text()[:200])
    check("launcher: Remove's line takes its place", *in_place_of(win, was))
    check("launcher: the line offers Undo", G.undo_offered(page(win)), lines_shown(page(win)))
    button(page(win), "Undo").emit("clicked")
    yield 600
    check("launcher: Undo writes the entry back, the same bytes", sha(APP) == before)
    check("launcher: back in the launcher, the line gone", row_titled(win, "Hyppuccin test app")
          and not any(t for t, _ in lines_shown(page(win))))

    # ── Launcher, your order: type a place, Enter moves the app there ──
    def places():
        """[(title, place field)] of the apps in the launcher, top to bottom."""
        return [(title_of(row_of(w)), w) for w in walk(page(win))
                if isinstance(w, Gtk.Entry) and w.has_css_class("mono") and w.get_mapped()]
    check("launcher: places only in your order (shipped: most used first)",
          lead()["launcher"]["sort"] != "custom" and not places(), lead()["launcher"]["sort"])
    sort = next((w for w in walk(row_titled(win, "Drawer order")) if isinstance(w, Gtk.DropDown)), None)
    sort.set_selected(2)   # Your order
    yield 600
    before = places()
    check("launcher: your order gives each app its place, 1 up", len(before) > 1 and [w.get_text() for _, w in before]
          == [str(n) for n in range(1, len(before) + 1)], [w.get_text() for _, w in before])
    titles = [t for t, _ in before]
    check("launcher: the entry has a place", "Hyppuccin test app" in titles, titles)
    n = titles.index("Hyppuccin test app")
    to = 1 if n > 0 else len(before)   # somewhere else
    r = row_titled(win, "Hyppuccin test app")
    was = neighbours(r)
    field = before[n][1]
    field.set_text("x")
    check("launcher: a place takes digits only", field.get_text() == "", field.get_text())
    field.set_text(str(to))
    field.emit("activate")
    yield 600
    now = [t for t, _ in places()]
    check("launcher: Enter moves the app to that place", now.index("Hyppuccin test app") == to - 1, now)
    check("launcher: saved as your order", lead()["launcher"]["order"].index("rice-custom-hyppuccin-test") == to - 1,
          lead()["launcher"]["order"])
    check("launcher: its old place says where it went", *in_place_of(win, was))
    check("launcher: the line offers Undo", G.undo_offered(page(win)), lines_shown(page(win)))
    yield from shot(win, "launcher-moved", line_label(win))
    check("launcher: Ctrl + Z is handled", ctrl_z(win) is True)
    yield 600
    check("launcher: Undo puts the order back, the line gone", [t for t, _ in places()] == [t for t, _ in before]
          and not any(t for t, _ in lines_shown(page(win))), [t for t, _ in places()])

    # ── Displays: forget a remembered display ──
    mons = STATE / "rice/monitors"
    before = mons.read_text()
    win.show_page("displays")
    for _ in range(30):   # the live view fetches in the background
        yield 300
        if row_titled(win, DISPLAY):
            break
    r = row_titled(win, DISPLAY)
    check("displays: the remembered display is listed", r)
    was = neighbours(r)
    button(r, "Forget").emit("clicked")
    yield 800
    check("displays: forgotten", DISPLAY not in mons.read_text())
    check("displays: the line takes its place", *in_place_of(win, was))
    yield from shot(win, "display-forgotten", line_label(win))
    win.show_page("shortcuts")   # the pages cross-fade: Displays is still on screen
    check("displays: Ctrl + Z right after going to another page does nothing",
          ctrl_z(win) is False and DISPLAY not in mons.read_text())
    yield 500
    check("displays: …nor once that page is shown", ctrl_z(win) is False and DISPLAY not in mons.read_text())
    win.show_page("displays")
    yield 500
    check("displays: Ctrl + Z back on the page is handled", ctrl_z(win) is True)
    yield 800
    check("displays: remembered again, the same line", mons.read_text() == before, mons.read_text())

    # ── Bar: Show all ──
    win.show_page("bar")
    yield 500
    before = lead()["bar"]["collapsed"]
    show_all = button(page(win), "Show all")
    if check("bar: Show all is there, with icons behind ‹ (else it proves nothing)", show_all and before, before):
        show_all.emit("clicked")
        yield 300
        check("bar: Show all brings every icon into view", lead()["bar"]["collapsed"] == [],
              lead()["bar"]["collapsed"])
        check("bar: its line offers Undo", G.undo_offered(page(win)), lines_shown(page(win)))
        check("bar: Ctrl + Z is handled", ctrl_z(win) is True)
        yield 300
        check("bar: the same icons are behind ‹ again", lead()["bar"]["collapsed"] == before,
              lead()["bar"]["collapsed"])
        check("bar: Show all works again, the Undo gone", show_all.get_sensitive() and not G.undo_offered(page(win)),
              lines_shown(page(win)))

    # ── Input devices: forget a mouse that isn't connected ──
    def mice():
        return lead()["input"].get("mice", {})
    win.show_page("input")
    yield 500
    was_set = mice().get(MOUSE)
    r = row_titled(win, MOUSE)
    if check("mice: the mouse that isn't connected is listed, with its settings", r and was_set):
        was = neighbours(r)
        button(r, "Forget").emit("clicked")
        yield 300
        check("mice: its settings left rice.toml", MOUSE not in mice(), mice())
        check("mice: the line takes its place", *in_place_of(win, was))
        yield from shot(win, "mouse-forgotten", line_label(win))
        if (u := button(page(win), "Undo")):
            u.emit("clicked")
        yield 300
        check("mice: Undo brings its settings back", mice().get(MOUSE) == was_set, mice().get(MOUSE))
        check("mice: listed again, the line gone", row_titled(win, MOUSE) and not lines_shown(page(win)))

    # ── User: remove your picture (the scratch one: see account()) ──
    win.show_page("user")
    yield 500
    before = sha(FACE)
    remove = button(page(win), "Remove")
    shown = [w.get_file().get_path() for w in walk(page(win)) if isinstance(w, Gtk.Picture) and w.get_file()]
    if check("user: the page shows the scratch picture (never your own), with Remove",
             before and str(FACE) in shown and remove, shown):
        remove.emit("clicked")
        yield 500
        check("user: the picture is gone", not FACE.exists())
        check("user: its line offers Undo", G.undo_offered(page(win)), lines_shown(page(win)))
        check("user: Ctrl + Z is handled", ctrl_z(win) is True)
        yield 500
        check("user: the picture is back, the same bytes", sha(FACE) == before)
        check("user: Remove is offered again, the line gone", button(page(win), "Remove")
              and not lines_shown(page(win)))

    # ── Home cleanup: what a removed app left goes to the Trash, and comes back ──
    win.show_page("cleanup")
    yield 1500   # it looks in the background
    r = row_titled(win, "hyppuccin-test-app")
    check("cleanup: the removed app is listed, with the day it went",
          r and any(isinstance(w, Gtk.Label) and w.get_label() == "Removed on 1 Dec 2026" for w in walk(r)))
    before = {f: sha(f) for f in CLEANED}
    if check("cleanup: the app's row has Move to Trash", r and button(r, tooltip="Move to Trash")):
        button(r, tooltip="Move to Trash").emit("clicked")
        yield 1500
        trashed = sorted(os.listdir(DATA / "Trash/files")) if (DATA / "Trash/files").is_dir() else []
        check("cleanup: what it left is in the Trash, nothing of it where it was",
              not any(f.exists() for f in CLEANED) and len(trashed) == 3, trashed)
        check("cleanup: the line takes the app's place, above the other app",
              line_row(win) and neighbours(line_row(win)) == (None, "hyppuccin-test-old")
              and not row_titled(win, "hyppuccin-test-app"), line_row(win) and neighbours(line_row(win)))
        check("cleanup: the line offers Undo", G.undo_offered(page(win)), lines_shown(page(win)))
        yield from shot(win, "cleanup-moved", line_label(win))
        check("cleanup: Ctrl + Z is handled", ctrl_z(win) is True)
        yield 1500
        check("cleanup: everything is back, the same bytes, the Trash empty again",
              {f: sha(f) for f in CLEANED} == before and not os.listdir(DATA / "Trash/files"))
        check("cleanup: listed again, the line gone", row_titled(win, "hyppuccin-test-app")
              and not any(t for t, _ in lines_shown(page(win))))

    # ── With --shots: a light theme and larger text ──
    if SHOTS:
        import panel
        from ui import css
        other = next(t for t in sorted((TREE / "themes").glob("*.toml"))
                     if tomllib.loads(t.read_text()).get("variant") == "light")
        panel.C.clear()
        panel.C.update(tomllib.loads(other.read_text())["colors"])
        win.style.load_from_string(panel.base_css() + css())
        for p in list(win.built):
            win.forget(p)
        win.show_page("input")
        yield 500
        buttons(page(win), tooltip="Remove")[0].emit("clicked")
        yield 300
        yield from shot(win, "light-layout-removed")
        G.larger_text(win)   # as ./test settings measures it: 125%
        yield 300
        yield from shot(win, "light-larger-text")
        win.show_page("cleanup")
        yield 1500
        yield from shot(win, "light-larger-cleanup")


G.app(steps)
