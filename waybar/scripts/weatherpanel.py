#!/usr/bin/env -S python3 -B
"""Weather drawer: drops down under the bar's weather (its on-click; run again to close).

Usage: weatherpanel.py [city]   (default: rice.toml [weather], shares weather.py's cache)
Shows current conditions, today's details, the next hours and a 3-day forecast, one
drawer wide. Opens instantly from the cache; refreshes in the background if it's stale.
"""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (XXS, XS, S, M, L, SIZE, GLib, Gtk, label, card, hbox, vbox, header, button, footer, background,
                   bar_signal, in_terminal, run, section)

import contextlib
import datetime as dt
import os
import time
import urllib.parse

import weather as W  # fetch() and the icons; reads the city from argv like the bar does
from common import time_format

TIME = time_format()                               # times of day as the bar's clock shows them
HOUR = TIME if TIME == "%H:%M" else "%-I %p"       # the narrow hour cards: 15:00 or 3 PM

# Text and colours are kit classes; only the forecast's own layout is here: the
# hour cards are narrow columns (DESIGN.md → The kit). The day rows line their values
# up by size groups (forecast()).
CSS = f"""
.hour       {{ padding: {S}px 0; }}
"""


def with_classes(widget, *classes):
    for c in classes:
        widget.add_css_class(c)
    return widget


def icon(code, night, *classes, **kw):
    """The condition's glyph, in teal: the weather is information (DESIGN.md → Colour)."""
    return label(W.icon_for(code, night), "teal", *classes, **kw)


def head(glyph, mtime, refreshing):
    """The drawer's top line: the city, and when the weather was fetched."""
    upd = "Refreshing…" if refreshing else f"Updated {dt.datetime.fromtimestamp(mtime):{TIME}}" if mtime else ""
    return header(glyph, f"Weather · {W.CITY}", upd)


def hero(cur, today, night):
    """Now: the condition, temperature, feels like / high / low."""
    code = cur["weatherCode"]
    left = vbox(label(W.temp(cur, "temp_"), "text-display", "bold", "bright", "mono"),
                label(cur["weatherDesc"][0]["value"].strip(), "bold", wrap=True),   # long words wrap
                valign=Gtk.Align.CENTER, hexpand=True)
    right = vbox(*(hbox(label(k, "text-small", "muted", hexpand=True), label(v, "text-small", "mono", xalign=1), spacing=M)
                   for k, v in (("Feels like", W.temp(cur, "FeelsLike")),
                                ("High", W.temp(today, "maxtemp")),
                                ("Low", W.temp(today, "mintemp")))),
                 spacing=XS, valign=Gtk.Align.CENTER)
    return card(hbox(icon(code, night, "icon", "text-title", valign=Gtk.Align.CENTER), left, right, spacing=M))


def stats(cur, rise, sset):
    """Four facts, two by two."""
    cards = [card(label(key, "text-small", "muted", ellipsize=3),
                  label(val, "text-large", "bold", "bright", ellipsize=3), spacing=XXS)
             for key, val in (("Humidity", f"{cur['humidity']}%"),
                              ("Wind", f"{W.wind(cur)} {cur['winddir16Point']}"),
                              ("Sunrise", f"{rise:{TIME}}" if rise else "--"),
                              ("Sunset", f"{sset:{TIME}}" if sset else "--"))]
    return vbox(*(hbox(*cards[i:i + 2], spacing=S, homogeneous=True) for i in (0, 2)), spacing=S, margin_top=S)


def next_hours(data, now):
    """The next 8 three-hour slots, spilling into tomorrow: two rows of four."""
    slots = []
    for day in data["weather"][:3]:
        d = dt.date.fromisoformat(day["date"])
        for h in day["hourly"]:
            t = dt.datetime.combine(d, dt.time(int(h["time"]) // 100))
            if t > now:
                slots.append((t, h))
    cards = [with_classes(card(label(f"{t:{HOUR}}", "text-small", "muted", "mono", xalign=0.5),
                               icon(h["weatherCode"], t.hour < 7 or t.hour >= 18, "icon", "text-large", xalign=0.5),
                               label(W.temp(h, "temp"), "bold", "bright", "mono", xalign=0.5),
                               label(f"{h['chanceofrain']}%", "text-small", "subtle", "mono", xalign=0.5),
                               spacing=XS), "hour")
             for t, h in slots[:8]]
    return vbox(*(hbox(*cards[i:i + 4], spacing=S, homogeneous=True) for i in range(0, len(cards), 4)), spacing=S)


def forecast(days, today):
    """A row a day, shaped like the kit's rows: the glyph, the day over its condition,
    then the chance of rain, the low and the high. Each column is as wide as its widest
    value (a size group), so the rows line up and still fit one drawer at any text size."""
    columns = [Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL) for _ in range(4)]
    rows = []
    for day in days[:3]:
        d = dt.date.fromisoformat(day["date"])
        mid = day["hourly"][4]  # midday conditions
        rain = max(int(h["chanceofrain"]) for h in day["hourly"])
        values = (icon(mid["weatherCode"], False, "icon", "text-large", xalign=0.5),
                  label(f"\U000F058C {rain}%", "text-small", "subtle", "mono", xalign=1),
                  label(W.temp(day, "mintemp"), "muted", "mono", xalign=1),
                  label(W.temp(day, "maxtemp"), "bold", "bright", "mono", xalign=1))
        for group, w in zip(columns, values):
            group.add_widget(w)
        what = vbox(label("Today" if d == today else f"{d:%a %d}", "bold"),
                    label(mid["weatherDesc"][0]["value"].strip(), "text-small", "subtle", ellipsize=3),
                    valign=Gtk.Align.CENTER, hexpand=True)
        rows.append(with_classes(hbox(values[0], what, *values[1:], spacing=S), "card"))
    return vbox(*rows, spacing=XS)


def build_content(data, mtime, stale, refreshing, unreadable=False):
    if not data:
        why = ("Loading weather…" if refreshing else
               "Couldn't read wttr.in's answer. Try again in a minute." if unreadable else
               "Couldn't reach wttr.in. Try again in a minute.")
        return vbox(head(W.OFFLINE, mtime, refreshing),
                    label(why, "muted", xalign=0.5, justify=Gtk.Justification.CENTER, wrap=True,
                          margin_top=L, margin_bottom=L, max_width_chars=40))
    cur = data["current_condition"][0]
    days = W.days(data)
    now = dt.datetime.now()
    rise, sset, night = W.sun(days[0]["astronomy"][0])
    return vbox(head(W.icon_for(cur["weatherCode"], night), mtime, refreshing),
                hero(cur, days[0], night), stats(cur, rise, sset),
                section("Next hours"), next_hours(data, now),
                section("Forecast"), forecast(days, now.date()),
                label("Couldn't reach wttr.in. Try again in a minute.", "note", wrap=True) if stale else None)


def build(_win):
    outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    outer.set_size_request(SIZE["drawer"], -1)   # one drawer wide (DESIGN.md → Sizes)
    holder = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    outer.append(holder)
    outer.append(footer(button("\U000F0450  Refresh", lambda: update(force=True)),
                        right=[button("\U000F0A33  Full forecast",
                                      lambda: in_terminal("curl", "-s", f"wttr.in/{urllib.parse.quote(W.CITY)}?M",
                                                          hold=True))]))

    def show(data, mtime, stale=False, refreshing=False):
        if (child := holder.get_first_child()):
            holder.remove(child)
        try:
            content = build_content(data, mtime, stale, refreshing)
        except (KeyError, IndexError, TypeError, ValueError):   # not what wttr.in normally sends
            content = build_content(None, mtime, stale, False, unreadable=True)
        holder.append(content)

    def update(force=False):
        data, mtime = W.load_cache()
        fresh = data and time.time() - mtime < W.MAX_AGE
        show(data, mtime, refreshing=not fresh or force)
        if fresh and not force:
            return
        if force:   # mark the cache as old so fetch() goes online but can still fall back to it
            with contextlib.suppress(OSError):
                os.utime(W.CACHE, (0, 0))

        def work():
            new, stale = W.fetch()
            if stale and force and mtime:   # offline: keep the real "updated" time
                with contextlib.suppress(OSError):
                    os.utime(W.CACHE, (mtime, mtime))
            _, m = W.load_cache()
            GLib.idle_add(lambda: show(new or data, m or mtime, stale) or False)
            bar_signal(W.SIGNAL)  # bar picks up the new data

        background(work)

    update()
    return outer


if __name__ == "__main__":
    run(build, CSS)
