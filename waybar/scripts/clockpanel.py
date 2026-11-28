#!/usr/bin/env -S python3 -B
"""Clock drawer: drops down under the bar's clock (its on-click; run again to close).

Local time + a second time zone side by side, and a month calendar with ISO
week numbers below. Calendar: scroll, ‹ › or ←/→ to change month; click the
month title (or press t / Home) for today.
"""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import fs, C, RADIUS, GLib, Gtk, Gdk, label, card, run

import calendar
from datetime import date, datetime
from zoneinfo import ZoneInfo

# ── Settings ────────────────────────────────────────────
ZONES = [("London", None), ("Tokyo", "Asia/Tokyo")]  # None = local time

CSS = f"""
.zone .time {{ color: {C['bright']}; font-size: {fs(30)}px; font-weight: 700; }}
.zone .secs {{ color: {C['muted']}; font-size: {fs(16)}px; font-weight: 700; }}
.zone .sub  {{ font-size: {fs(12)}px; }}
.zone .off  {{ font-size: {fs(12)}px; }}

.cal-head {{ margin: 14px 0 6px 0; }}
.cal-head button.month {{ color: {C['bright']}; font-size: {fs(14)}px; font-weight: 700; padding: 0 10px; }}

.cal label {{ font-size: {fs(14)}px; min-width: 34px; min-height: 28px; }}
.cal .dow   {{ color: {C['teal']}; font-weight: 700; font-size: {fs(12)}px; }}
.cal .wkh   {{ color: {C['muted']}; font-size: {fs(11)}px; }}
.cal .wk    {{ color: {C['muted']}; font-size: {fs(12)}px; border-right: 1px solid {C['border']}; }}
.cal .day   {{ color: {C['fg']}; border-radius: {RADIUS}px; }}
.cal .wkend {{ color: {C['subtle']}; }}
.cal .other {{ color: {C['black_hi']}; }}
.cal .today {{ color: {C['crust']}; background: {C['accent']}; font-weight: 700; }}
.cal .thisweek {{ color: {C['accent']}; font-weight: 700; }}
"""


def fmt_offset(tz):
    """'+2h' / '−1h30' relative to local time, or 'local'."""
    if tz is None:
        return "local"
    local = datetime.now().astimezone().utcoffset()
    diff = int((datetime.now(tz).utcoffset() - local).total_seconds() // 60)
    if diff == 0:
        return "same time"
    h, m = divmod(abs(diff), 60)
    return ("+" if diff > 0 else "−") + f"{h}h" + (f"{m:02d}" if m else "")


class Zone(Gtk.Box):
    def __init__(self, city, tzname):
        super().__init__(hexpand=True)
        self.tz = ZoneInfo(tzname) if tzname else None
        top = Gtk.Box(spacing=8)
        top.append(label(city.upper(), "caption", hexpand=True))
        self.off = label("", "off", "muted", xalign=1)
        top.append(self.off)
        row = Gtk.Box(spacing=4)
        self.time = label("", "time", "mono")
        self.secs = label("", "secs", "mono", valign=Gtk.Align.END, margin_bottom=5)
        row.append(self.time)
        row.append(self.secs)
        self.sub = label("", "sub", "subtle")
        c = card(top, row, self.sub, hexpand=True)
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
        self.title = Gtk.Button(hexpand=True, tooltip_text="Back to today")
        self.title.add_css_class("month")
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
        self.title.set_label(date(self.year, self.month, 1).strftime("%B %Y"))

        self.put("wk", 0, 0, "wkh")
        for i, name in enumerate(calendar.day_abbr):  # Mon … Sun
            self.put(name[:2], i + 1, 0, "dow")

        weeks = calendar.Calendar(firstweekday=0).monthdatescalendar(self.year, self.month)
        while len(weeks) < 6:  # constant height
            last = weeks[-1][-1]
            weeks.append([date.fromordinal(last.toordinal() + i + 1) for i in range(7)])
        this_week = today.isocalendar()[:2]
        for r, week in enumerate(weeks, start=1):
            wk = week[0].isocalendar()
            self.put(str(wk[1]), 0, r, "wk", *(["thisweek"] if wk[:2] == this_week else []))
            for c, d in enumerate(week):
                cls = ["day"]
                if d.month != self.month:
                    cls.append("other")
                elif d == today:
                    cls.append("today")
                elif c >= 5:
                    cls.append("wkend")
                self.put(str(d.day), c + 1, r, *cls)


cal = None


def build(_win):
    global cal
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    zones_box = Gtk.Box(spacing=10, homogeneous=True)
    zones = [Zone(city, tz) for city, tz in ZONES]
    for z in zones:
        zones_box.append(z)
    cal = Calendar()
    box.append(zones_box)
    box.append(cal)

    state = {"day": date.today()}

    def tick():
        for z in zones:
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
