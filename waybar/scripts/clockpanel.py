#!/usr/bin/env -S python3 -B
"""Clock drawer: drops down under the bar's clock (its on-click; run again to close).

Local time, named after the system's time zone: the drawer's one big value. The
second clock (rice.toml [bar] second_clock, Settings → Desktop → Bar) is a row below
it, and a month calendar with ISO week numbers comes last. Times follow the bar's
clock (rice.toml [bar] clock_24h). Calendar: scroll, the chevrons or ←/→ to change
month; click the month's name (or press Home) for today.
"""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import C, SIZE, XS, S, L, GLib, Gtk, Gdk, label, hbox, vbox, header, item, item_list, button, run

import calendar
import os
from datetime import date, datetime
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from common import bar_settings, time_format

BAR = bar_settings()
H24 = time_format(BAR) == "%H:%M"
HM = "%H:%M" if H24 else "%I:%M"   # hours and minutes; 12 hours add AM/PM after them
CLOCK, EARTH = "\U000F0954", "\U000F01E7"   # md-clock (as the bar's clock), md-earth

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
    second = str(BAR.get("second_clock") or "").strip()
    if second:
        try:
            ZoneInfo(second)
            out.append((str(BAR.get("second_clock_name") or "").strip() or city_of(second), second))
        except (ZoneInfoNotFoundError, ValueError):
            pass   # not a time zone: Settings only offers real ones
    return out


class Here(Gtk.Box):
    """The local time: the drawer's header (the city, the time zone's abbreviation) and
    its one big value, the time (seconds smaller), with the date under it."""

    def __init__(self, city):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        self.abbr = label("", "muted", xalign=1)
        self.time = label("", "text-display", "bold", "bright", "mono")
        self.secs = label("", "bold", "muted", "mono", valign=Gtk.Align.END, margin_bottom=XS)
        self.sub = label("", "hero-sub")
        for w in (header(CLOCK, city, self.abbr), hbox(self.time, self.secs, spacing=XS), self.sub):
            self.append(w)

    def tick(self):
        now = datetime.now().astimezone()
        self.time.set_label(now.strftime(HM))
        self.secs.set_label(now.strftime("%S" if H24 else "%S %p"))
        self.sub.set_label(now.strftime("%A, %-d %B"))
        self.abbr.set_label(now.strftime("%Z"))


class There(Gtk.Box):
    """The second clock: a row with the time there at title size (the local time is
    the one big value), the date there and the offset; redrawn when its minute changes."""

    def __init__(self, city, tzname):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, margin_top=S)
        self.city, self.tz, self.shown = city, ZoneInfo(tzname), None

    def tick(self):
        now = datetime.now(self.tz)
        shown = (now.strftime(HM if H24 else f"{HM} %p"), f"{now:%A, %-d %B} · {fmt_offset(self.tz)}")
        if shown == self.shown:
            return
        self.shown = shown
        if (child := self.get_first_child()):
            self.remove(child)
        self.append(item_list([item(EARTH, self.city, shown[1],
                                    label(shown[0], "text-title", "bold", "bright", "mono", xalign=1))]))


class Calendar(Gtk.Box):
    """Month grid, Monday first, ISO week numbers on the left."""

    def __init__(self):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        t = date.today()
        self.year, self.month = t.year, t.month

        head = Gtk.Box()
        head.add_css_class("cal-head")
        self.month_label = label("", "text-large", "bold", "bright", xalign=0.5)   # the button's own colour would win
        self.title = Gtk.Button(child=self.month_label, hexpand=True)   # back to today
        self.title.add_css_class("flat")
        self.title.connect("clicked", lambda *_: self.go_today())
        for b in (button("\U000F0141", lambda: self.shift(-1), "flat", "icon", tooltip="Previous month"),
                  self.title,
                  button("\U000F0142", lambda: self.shift(1), "flat", "icon", tooltip="Next month")):
            head.append(b)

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
    (city, _), *others = zones()
    cards = [Here(city), *(There(name, tz) for name, tz in others)]
    cal = Calendar()
    box = vbox(*cards, cal)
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
    elif keyval == Gdk.KEY_Home:
        cal.go_today()
    else:
        return False
    return True


if __name__ == "__main__":
    run(build, CSS, on_key)
