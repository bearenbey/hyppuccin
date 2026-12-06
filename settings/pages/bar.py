"""Bar: Waybar's size, clock (and the clock drawer's second clock) and which items
show (rice.toml [bar])."""
import zoneinfo

from panel import Gtk, hbox, label, switch

from core import lead, plural, save
from ui import dropdown, group, message, page, pill, row, spin, toggle

# the time zones named after a city (Asia/Tokyo), not the old aliases (Japan, Etc/GMT-9)
REGIONS = ("Africa", "America", "Antarctica", "Arctic", "Asia", "Atlantic", "Australia", "Europe",
           "Indian", "Pacific")

BAR_ITEMS = [   # (rice.toml name, icon, title), status icons in bar order
    ("health", "\U000F05F6", "System health"), ("upd", "\U000F06B0", "Updates"),
    ("idle", "\U000F04B3", "Keep awake"), ("night", "\U000F0594", "Night light"),
    ("bright", "\U000F00DF", "Brightness"), ("audio", "\U000F057E", "Volume"),
    ("net", "\U000F05A9", "Network"), ("bt", "\U000F00AF", "Bluetooth"),
    ("bat", "\U000F0079", "Battery"), ("notif", "\U000F009A", "Notifications"),
]
OTHER_ITEMS = [("media", "\U000F075A", "Now playing"), ("weather", "\U000F0590", "Weather"),
               ("tray", "\U000F0BAC", "Tray (app icons)")]
STATUS = [n for n, _, _ in BAR_ITEMS]
MODES = [("show", "Show"), ("collapsed", "Behind ‹"), ("hidden", "Hide")]


def city_of(zone):
    """"Asia/Tokyo" → "Tokyo" (as the clock drawer names it)."""
    return zone.rsplit("/", 1)[-1].replace("_", " ")


def time_zones():
    """[(zone, as shown)] A to Z by city: ("Asia/Tokyo", "Tokyo (Asia)")."""
    out = [(z, f"{city_of(z)} ({z.rsplit('/', 1)[0].replace('_', ' ')})")
           for z in zoneinfo.available_timezones() if z.split("/")[0] in REGIONS and "/" in z]
    return sorted(out, key=lambda zn: zn[1])


def second_clock(b):
    """The clock drawer's second clock: a time zone (searchable; "None" for none) and
    the name it's shown with."""
    zone = b.get("second_clock", "")
    name = Gtk.Entry(text=b.get("second_clock_name", ""), placeholder_text=city_of(zone) if zone else "",
                     width_chars=14, sensitive=bool(zone))
    name.connect("activate", lambda e: save("bar", "second_clock_name", e.get_text().strip()))

    def pick(z):
        save("bar", "second_clock", z)
        name.set_sensitive(bool(z))
        name.set_placeholder_text(city_of(z) if z else "")
    zones = time_zones()
    dd = dropdown([""] + [z for z, _ in zones], zone, pick, names=["None"] + [n for _, n in zones],
                  search=True, em=16)
    dd.set_search_match_mode(Gtk.StringFilterMatchMode.SUBSTRING)   # "okyo" finds Tokyo
    return (row("Second clock", "Under your time in the clock drawer", dd),
            row("Its name", "Press Enter to save. Left empty, it takes the city's name", name))


def bar_page(_win):
    L = lead()
    b = L["bar"]
    # syncing: the spin button is being set to match, which isn't a change of its own
    st = {"hidden": list(b.get("hidden", [])), "collapsed": list(b.get("collapsed", [])), "syncing": False}
    segs = {}
    summary = label("", "rsub", wrap=True)
    line, say = message(xalign=0)   # Show all's Undo, under Visible icons

    def mode(name):
        return "hidden" if name in st["hidden"] else "collapsed" if name in st["collapsed"] else "show"

    def write():
        order = STATUS + [n for n, _, _ in OTHER_ITEMS]
        save("bar", "hidden", [n for n in order if n in st["hidden"]])
        save("bar", "collapsed", [n for n in STATUS if n in st["collapsed"]])
        refresh()

    def set_mode(name, m):
        say("")
        for k in ("hidden", "collapsed"):
            if name in st[k]:
                st[k].remove(name)
        if m != "show":
            st[m].append(name)
        write()

    def only_first(n):
        """Keep the first n shown icons in view, the rest behind ‹ (hidden ones stay hidden)."""
        if st["syncing"]:
            return
        say("")
        shown = [x for x in STATUS if x not in st["hidden"]]
        st["collapsed"] = shown[n:]
        write()

    def show_all():
        before = list(st["collapsed"])
        st["collapsed"].clear()
        write()
        say("\U000F012C  Every icon is in view now.", undo=lambda: put_back(before))

    def put_back(before):
        """The Undo of Show all: those icons behind ‹ again."""
        st["collapsed"] = list(before)
        write()
        return f"\U000F012C  {plural(len(before), 'icon')} behind ‹ again."

    def refresh():
        for name, btns in segs.items():
            for m, btn in btns.items():
                (btn.add_css_class if mode(name) == m else btn.remove_css_class)("on")
        vis = [n for n in STATUS if mode(n) == "show"]
        more = [n for n in STATUS if mode(n) == "collapsed"]
        summary.set_label(f"{len(vis)} always visible" + (f", {len(more)} behind ‹"
                                                          if more else ", nothing collapsed"))
        st["syncing"] = True   # the spin button shows how many are in view now
        n_spin.set_range(0, len([n for n in STATUS if n not in st["hidden"]]))
        n_spin.set_value(len(vis))
        st["syncing"] = False
        all_btn.set_sensitive(bool(more))

    def segmented(name):
        btns = {}
        box = hbox(spacing=0)
        box.add_css_class("linked")
        for m, text in MODES:
            btns[m] = pill(text, lambda m=m: set_mode(name, m))
            box.append(btns[m])
        segs[name] = btns
        return box

    status_rows = [row(title, None, segmented(name), icon=icon) for name, icon, title in BAR_ITEMS]
    n_spin = Gtk.SpinButton.new_with_range(0, len(STATUS), 1)   # the first n in view, at once
    n_spin.connect("value-changed", lambda w: only_first(int(w.get_value())))
    all_btn = pill("Show all", show_all)
    quick = row("Visible icons", None, n_spin, all_btn)
    quick.get_first_child().append(summary)   # under the row's title
    quick.get_first_child().append(line)

    def show_other(name, on):
        say("")
        if on and name in st["hidden"]:
            st["hidden"].remove(name)
        elif not on and name not in st["hidden"]:
            st["hidden"].append(name)
        write()

    others = [row(title, None, switch(name not in st["hidden"], lambda on, n=name: show_other(n, on)), icon=icon)
              for name, icon, title in OTHER_ITEMS]
    refresh()
    return page(
        "Bar", "Waybar at the top of the screen (rice.toml [bar] and [font] size).",
        group("Size",
              row("Height", "px", spin("bar", "height", b["height"], 22, 48)),
              row("Text size", "Base size in px of all hyppuccin's own text", spin("font", "size", L["font"]["size"], 10, 18))),
        group("Clock",
              row("24-hour clock", "Off: 03:05 PM", toggle("bar", "clock_24h", b["clock_24h"])),
              row("Show seconds", None, toggle("bar", "clock_seconds", b["clock_seconds"])),
              *second_clock(b)),
        group("Status icons", quick, *status_rows),
        label("“Behind ‹” icons wait behind a ‹ button in the bar. Click it to slide them out, "
              "and again to hide them.", "hint", wrap=True),
        group("Other items", *others),
    )
