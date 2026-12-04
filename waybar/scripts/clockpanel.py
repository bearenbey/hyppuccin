#!/usr/bin/env -S python3 -B
"""Clock drawer: drops down under the bar's clock (its on-click; run again to close).

Local time, named after the system's time zone, with the second clock beside it
(rice.toml [bar] second_clock, Settings → Desktop → Bar), and a month calendar with
ISO week numbers below. Calendar: scroll, ‹ › or ←/→ to change month; click the
month title (or press t / Home) for today.
"""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import C, SIZE, XS, S, L, GLib, Gtk, Gdk, label, card, hbox, vbox, run

import calendar
import os
import tomllib
from datetime import date, datetime
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

RICE_TOML = os.path.join(os.path.dirname(os.path.realpath(__file__)), "../../rice.toml")

# Text, colours and the "today" mark are kit classes; only the calendar grid's own
# layout is here (DESIGN.md → The kit).
CSS = f"""
.cal-head {{ margin: {L}px 0 {XS}px 0; }}
.cal label {{ min-height: {SIZE['control']}px; }}
.cal .wk   {{ border-right: 1px solid {C['border']}; }}
"""


def fmt_offset(tz):
    """'+2h' / '−1h30' relative to local time, 'same time', or 'local' (tz None)."""
    if tz is None:
        return "local"
    local = datetime.now().astimezone().utcoffset()
    diff = int((datetime.now(tz).utcoffset() - local).total_seconds() // 60)
    if diff == 0:
        return "same time"
    h, m = divmod(abs(diff), 60)
    return ("+" if diff > 0 else "−") + f"{h}h" + (f"{m:02d}" if m else "")


def city_of(zone):
    """"Europe/London" → "London", "America/Argentina/Buenos_Aires" → "Buenos Aires"."""
    return zone.rsplit("/", 1)[-1].replace("_", " ")


def zones():
    """[(name, time zone or None for local time)]: here, then the second clock if set."""
    here = os.path.realpath("/etc/localtime").partition("/zoneinfo/")[2]
    out = [(city_of(here) if here else "Local time", None)]
    try:
        with open(RICE_TOML, "rb") as f:
            bar = tomllib.load(f).get("bar", {})
    except (OSError, ValueError):
        bar = {}
    second = str(bar.get("second_clock") or "").strip()
    if second:
        try:
            ZoneInfo(second)
            out.append((str(bar.get("second_clock_name") or "").strip() or city_of(second), second))
        except (ZoneInfoNotFoundError, ValueError):
            pass   # not a time zone: Settings only offers real ones
    return out


class Zone(Gtk.Box):
    """A city's card: its time (seconds smaller), the date there, the offset."""

    def __init__(self, city, tzname):
        super().__init__(hexpand=True)
        self.tz = ZoneInfo(tzname) if tzname else None
        self.off = label("", "text-small", "muted", xalign=1)
        self.time = label("", "text-display", "bold", "bright", "mono")
        self.secs = label("", "bold", "muted", "mono", valign=Gtk.Align.END, margin_bottom=XS)
        self.sub = label("", "text-small", "subtle")
        c = card(hbox(label(city.upper(), "caption", hexpand=True), self.off),
                 hbox(self.time, self.secs, spacing=XS), self.sub, hexpand=True)
        c.add_css_class("zone")
        self.append(c)

    def tick(self):
        now = datetime.now(self.tz) if self.tz else datetime.now()
        self.time.set_label(now.strftime("%H:%M"))
        self.secs.set_label(now.strftime("%S"))
        self.sub.set_label(now.strftime("%A, %-d %B"))
        self.off.set_label(fmt_offset(self.tz))


class Calendar(Gtk.Box):
    """Month grid, Monday first, ISO week numbers on the left."""

    def __init__(self):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        t = date.today()
        self.year, self.month = t.year, t.month

        head = Gtk.Box()
        head.add_css_class("cal-head")
        prev, nxt = Gtk.Button(label="‹"), Gtk.Button(label="›")
        self.month_label = label("", "text-large", "bold", "bright", xalign=0.5)   # the button's own colour would win
        self.title = Gtk.Button(child=self.month_label, hexpand=True, tooltip_text="Back to today")
        for b in (prev, self.title, nxt):
            b.add_css_class("flat")
            head.append(b)
        prev.connect("clicked", lambda *_: self.shift(-1))
        nxt.connect("clicked", lambda *_: self.shift(1))
        self.title.connect("clicked", lambda *_: self.go_today())

        self.grid = Gtk.Grid(column_homogeneous=True)
        self.grid.add_css_class("cal")
        self.append(head)
        self.append(self.grid)

        scroll = Gtk.EventControllerScroll.new(Gtk.EventControllerScrollFlags.VERTICAL
                                               | Gtk.EventControllerScrollFlags.DISCRETE)
        scroll.connect("scroll", lambda _c, _dx, dy: self.shift(1 if dy > 0 else -1) or True)
        self.add_controller(scroll)
        self.render()

    def go_today(self):
        t = date.today()
        self.year, self.month = t.year, t.month
        self.render()

    def shift(self, n):
        y, m = divmod(self.year * 12 + self.month - 1 + n, 12)
        self.year, self.month = y, m + 1
        self.render()

    def put(self, text, col, row, *classes):
        self.grid.attach(label(text, "mono", *classes, xalign=0.5), col, row, 1, 1)

    def render(self):
        while (child := self.grid.get_first_child()):
            self.grid.remove(child)
        today = date.today()
        self.month_label.set_label(date(self.year, self.month, 1).strftime("%B %Y"))

        self.put("wk", 0, 0, "text-small", "muted")
        for i, name in enumerate(calendar.day_abbr):  # Mon … Sun
            self.put(name[:2], i + 1, 0, "text-small", "bold", "teal")

        weeks = calendar.Calendar(firstweekday=0).monthdatescalendar(self.year, self.month)
        while len(weeks) < 6:  # constant height
            last = weeks[-1][-1]
            weeks.append([date.fromordinal(last.toordinal() + i + 1) for i in range(7)])
        this_week = today.isocalendar()[:2]
        for r, week in enumerate(weeks, start=1):
            wk = week[0].isocalendar()
            self.put(str(wk[1]), 0, r, "wk", "text-small", *(["accent", "bold"] if wk[:2] == this_week else ["muted"]))
            for c, d in enumerate(week):
                cls = []
                if d.month != self.month:
                    cls.append("disabled")
                elif d == today:
                    cls.append("chosen")
                elif c >= 5:
                    cls.append("subtle")
                self.put(str(d.day), c + 1, r, *cls)


cal = None


def build(_win):
    global cal
    cards = [Zone(city, tz) for city, tz in zones()]
    cal = Calendar()
    box = vbox(hbox(*cards, spacing=S, homogeneous=True), cal)
    box.set_size_request(SIZE["drawer"], -1)

    state = {"day": date.today()}

    def tick():
        for z in cards:
            z.tick()
        if date.today() != state["day"]:  # midnight: move the "today" mark
            state["day"] = date.today()
            cal.render()
        return True

    def start():
        tick()
        GLib.timeout_add(1000, tick)
        return False

    tick()
    GLib.timeout_add(1000 - datetime.now().microsecond // 1000, start)
    return box


def on_key(keyval):
    if keyval in (Gdk.KEY_Left, Gdk.KEY_Page_Up):
        cal.shift(-1)
    elif keyval in (Gdk.KEY_Right, Gdk.KEY_Page_Down):
        cal.shift(1)
    elif keyval in (Gdk.KEY_Home, Gdk.KEY_t):
        cal.go_today()
    else:
        return False
    return True


if __name__ == "__main__":
    run(build, CSS, on_key)
