"""Bar: Waybar's size, clock and which items show (rice.toml [bar])."""
from panel import Gtk, hbox, label, switch

from core import lead, save
from ui import group, page, pill, row, spin, toggle

BAR_ITEMS = [   # (rice.toml name, icon, title), status icons in bar order
    ("health", "\U000F04C5", "System health"), ("upd", "\U000F06B0", "Updates"),
    ("idle", "\U000F0176", "Keep awake"), ("night", "\U000F0594", "Night light"),
    ("bright", "\U000F00DF", "Brightness"), ("audio", "\U000F057E", "Volume"),
    ("net", "\U000F05A9", "Network"), ("bt", "\U000F00AF", "Bluetooth"),
    ("bat", "\U000F0079", "Battery"), ("notif", "\U000F009A", "Notifications"),
]
OTHER_ITEMS = [("media", "\U000F075A", "Now playing"), ("weather", "\U000F0590", "Weather"),
               ("tray", "\U000F0BAC", "Tray (app icons)")]
STATUS = [n for n, _, _ in BAR_ITEMS]
MODES = [("show", "Show"), ("collapsed", "Behind ‹"), ("hidden", "Hide")]


def bar_page(_win):
    L = lead()
    b = L["bar"]
    st = {"hidden": list(b.get("hidden", [])), "collapsed": list(b.get("collapsed", []))}
    segs = {}
    summary = label("", "rsub", wrap=True)

    def mode(name):
        return "hidden" if name in st["hidden"] else "collapsed" if name in st["collapsed"] else "show"

    def write():
        order = STATUS + [n for n, _, _ in OTHER_ITEMS]
        save("bar", "hidden", [n for n in order if n in st["hidden"]])
        save("bar", "collapsed", [n for n in STATUS if n in st["collapsed"]])
        refresh()

    def set_mode(name, m):
        for k in ("hidden", "collapsed"):
            if name in st[k]:
                st[k].remove(name)
        if m != "show":
            st[m].append(name)
        write()

    def only_first(n):
        """Keep the first n shown icons in view, the rest behind ‹ (hidden ones stay hidden)."""
        shown = [x for x in STATUS if x not in st["hidden"]]
        st["collapsed"] = shown[n:]
        write()

    def show_all():
        st["collapsed"].clear()
        write()

    def refresh():
        for name, btns in segs.items():
            for m, btn in btns.items():
                (btn.add_css_class if mode(name) == m else btn.remove_css_class)("on")
        vis = [n for n in STATUS if mode(n) == "show"]
        more = [n for n in STATUS if mode(n) == "collapsed"]
        summary.set_label(f"{len(vis)} always visible" + (f", {len(more)} behind ‹ (click it to show them)"
                                                          if more else ", nothing collapsed"))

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
    n_spin = Gtk.SpinButton.new_with_range(0, len(STATUS), 1)
    n_spin.set_value(len([n for n in STATUS if mode(n) == "show"]))
    quick = row("Visible icons", None, n_spin,
                pill("Show only these first", lambda: only_first(int(n_spin.get_value()))),
                pill("Show all", show_all))
    quick.get_first_child().append(summary)   # under the row's title

    def show_other(name, on):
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
              row("Text size", "px; also the bar's drawers", spin("font", "size", L["font"]["size"], 10, 18))),
        group("Clock",
              row("24-hour clock", "Off: 03:05 PM", toggle("bar", "clock_24h", b["clock_24h"])),
              row("Show seconds", None, toggle("bar", "clock_seconds", b["clock_seconds"]))),
        group("Status icons", quick, *status_rows),
        label("“Behind ‹” icons wait behind a ‹ button in the bar; click it to slide them out, "
              "click again to tuck them away.", "hint", wrap=True),
        group("Other items", *others),
    )
