"""Controls save to rice.toml when touched (DESIGN.md: changes apply at once): a
switch, a dropdown and a spin button, each read back from the file; a text field
on Enter (the second clock's time zone and name); the bar's Visible icons, at once.
Then bugs fixed in a refactor, each with a check that fails if it comes back: the
weather units in the city check, the theme maker's Save, the launcher's drawer order.
argv: TREE. Part of ./test settings."""
import re
import tomllib

import gtk_common as G
from gtk_common import Gtk, button, check, walk

from pages.bar import STATUS

TREE = G.TREE


def lead():
    return tomllib.loads((TREE / "rice.toml").read_text())


def control(win, title, kind):
    """The control of type `kind` in the row titled `title` on the visible page."""
    for w in walk(win.stack.get_visible_child()):
        if isinstance(w, Gtk.Label) and w.has_css_class("rtitle") and w.get_label() == title:
            r = w
            while r and not r.has_css_class("row"):
                r = r.get_parent()
            return next((c for c in walk(r) if isinstance(c, kind)), None) if r else None
    return None


def row_titled(win, title):
    """The row titled `title` on the visible page."""
    for w in walk(win.stack.get_visible_child()):
        if isinstance(w, Gtk.Label) and w.has_css_class("rtitle") and w.get_label() == title:
            while w and not w.has_css_class("row"):
                w = w.get_parent()
            return w
    return None


def theme_list(win):
    """The theme maker's list of themes, and the one picked."""
    dd = next(w for w in walk(win.stack.get_visible_child())
              if isinstance(w, Gtk.DropDown) and w.get_model().get_n_items() > 3)
    return [dd.get_model().get_string(i) for i in range(dd.get_model().get_n_items())], \
        dd.get_selected_item().get_string()


def use_theme(name):
    """rice.toml's theme (its first line `theme = …`), as `rice theme` would set it."""
    lead_file = TREE / "rice.toml"
    lead_file.write_text(re.sub(r'(?m)^theme\s*=\s*"[^"]*"', f'theme = "{name}"', lead_file.read_text(), count=1))


def steps(win):
    win.show_page("a11y")
    yield 400
    sw = control(win, "Reduce motion", Gtk.Switch)
    check("Accessibility: the Reduce motion switch is there", sw)
    was = bool(lead().get("accessibility", {}).get("reduce_motion", False))
    sw.set_active(not was)
    yield 300
    check("a switch saves", lead().get("accessibility", {}).get("reduce_motion") is (not was),
          lead().get("accessibility"))
    sw.set_active(was)
    yield 300
    check("…and saves again when switched back", lead()["accessibility"]["reduce_motion"] is was)

    win.show_page("weather")
    yield 400
    dd = control(win, "Units", Gtk.DropDown)
    check("Weather: the Units dropdown is there", dd)
    units = lead()["weather"]["units"]
    other = "imperial" if units == "metric" else "metric"
    dd.set_selected(["metric", "imperial"].index(other))
    yield 300
    check("a dropdown saves", lead()["weather"]["units"] == other, lead()["weather"])
    import weather as W   # the city check's line (°C or °F) once kept the units it started with
    check("…and the city check's line takes the new units at once", W.IMPERIAL is (other == "imperial"),
          W.IMPERIAL)

    win.show_page("input")
    yield 400
    spin = control(win, "Repeat speed", Gtk.SpinButton)
    check("Input devices: the Repeat speed spin button is there", spin)
    spin.set_value(spin.get_value() + 1)
    yield 300
    check("a spin button saves", lead()["input"]["repeat_rate"] == int(spin.get_value()), lead()["input"])

    win.show_page("bar")
    yield 400
    dd, name = control(win, "Second clock", Gtk.DropDown), control(win, "Its name", Gtk.Entry)
    check("Bar: the second clock's time zone and name are there", dd and name)
    zones = [dd.get_model().get_string(i) for i in range(dd.get_model().get_n_items())]
    check("…the time zones, by city, after None", zones[0] == "None" and "Tokyo (Asia)" in zones
          and "London (Europe)" in zones and not any(z.startswith(("Etc", "GMT", "Japan")) for z in zones), zones[:3])
    dd.set_selected(zones.index("Tokyo (Asia)"))
    yield 300
    check("a time zone saves", lead()["bar"].get("second_clock") == "Asia/Tokyo", lead()["bar"])
    check("…and the name field offers its city", name.get_sensitive() and name.get_placeholder_text() == "Tokyo",
          name.get_placeholder_text())
    name.set_text("Kyoto")
    name.emit("activate")
    yield 300
    check("a text field saves on Enter", lead()["bar"].get("second_clock_name") == "Kyoto", lead()["bar"])
    dd.set_selected(0)
    yield 300
    check("None: no second clock, and no name to give", lead()["bar"].get("second_clock") == ""
          and not name.get_sensitive(), lead()["bar"])

    icons = control(win, "Visible icons", Gtk.SpinButton)
    check("Bar: the Visible icons spin button is there", icons)
    in_view = [n for n in STATUS if n not in lead()["bar"].get("hidden", [])]
    n = 2 if icons.get_value() != 2 else 3
    icons.set_value(n)
    yield 300
    check(f"Visible icons applies at once: the first {n} in view, the rest behind ‹",
          lead()["bar"]["collapsed"] == in_view[n:] and int(icons.get_value()) == n,
          (lead()["bar"]["collapsed"], icons.get_value()))

    # ── Theme maker: Save once left the page's own list without the new theme, and
    # saving over the theme in use didn't redraw the desktop in it ──
    import pages.thememaker as TM
    switched = []
    TM.switch_theme = lambda _win, name, _page: switched.append(name)   # what `rice theme` would do
    win.show_page("thememaker")
    yield 500
    title = control(win, "Name", Gtk.Entry)
    title.set_text("Saved here")
    yield 200
    button(win.stack.get_visible_child(), "Save").emit("clicked")
    yield 400
    listed, picked = theme_list(win)
    check("Theme maker: Save lists the new theme at once, picked", "saved-here" in listed and picked == "saved-here",
          (picked, len(listed)))
    check("…and leaves the desktop's theme as it is", not switched, switched)
    in_use = lead()["theme"]
    use_theme("saved-here")
    button(win.stack.get_visible_child(), "Save").emit("clicked")
    yield 400
    check("Theme maker: saved over the theme in use, the desktop is redrawn in it", switched == ["saved-here"],
          switched)
    use_theme(in_use)

    # ── Launcher: a change on the page (an app removed) once left the drawer's order as it was ──
    import pages.launcher as LP
    order = LP.apps_filter().ORDER
    win.show_page("launcher")
    yield 800
    sort = control(win, "Drawer order", Gtk.DropDown)
    sort.set_selected(list(LP.LAUNCHER_SORTS).index("name"))
    yield 400
    app = " rice-custom-hyppuccin-test.desktop\n"
    check("Launcher: A to Z writes the drawer's order, with every app shown",
          order.exists() and app in order.read_text(), order.read_text()[:120] if order.exists() else "no file")
    r = row_titled(win, "Hyppuccin test app")
    remove = r and button(r, "Remove")
    check("Launcher: the test app's row offers Remove", remove)
    remove.emit("clicked")
    yield 600
    check("Launcher: an app removed leaves the drawer's order at once",
          order.exists() and app not in order.read_text(), order.read_text()[:120] if order.exists() else "no file")


G.app(steps)
