"""Controls save to rice.toml when touched (DESIGN.md: changes apply at once): a
switch, a dropdown and a spin button, each read back from the file; a text field
on Enter (the second clock's time zone and name); the bar's Visible icons, at once.
argv: TREE. Part of ./test settings."""
import tomllib

import gtk_common as G
from gtk_common import Gtk, check, walk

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


G.app(steps)
